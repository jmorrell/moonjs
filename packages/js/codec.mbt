// Compact, versioned binary bytecode codec for `CompiledScript` (`to_bytes` / `from_bytes`),
// ahead-of-time function precompilation, and fast runtime linking/relocation.
//
// Dead-code design:
// - Runtime consumers (e.g. WasmGC web profiles) only call `CompiledScript::from_bytes`
//   and `Runtime::eval_compiled*`; `precompile_program` and `CompiledScript::to_bytes`
//   are tree-shaken out completely.
// - `from_bytes` validates every length, offset, index, opcode, jump target, and register
//   bound in a single pass so malformed or truncated bytes always raise `JsError`.

///|
const BC_MAGIC_0 : Byte = b'M'

///|
const BC_MAGIC_1 : Byte = b'S'

///|
const BC_MAGIC_2 : Byte = b'B'

///|
const BC_MAGIC_3 : Byte = b'C'

///|
const BC_VERSION : Byte = b'\x01'

///|
const BC_FLAG_STRICT : Byte = b'\x01'

///|
const BC_FLAG_HAS_NAME : Byte = b'\x04'

///|
/// Wire-format pseudo-op base for `OP_JFCMP` relations 12..19 (encoded as 140..147).
const BC_OP_JFCMP_BASE : UInt32 = 140U

///|
/// Wire-format inline constant load opcodes (eliminates per-function constant tables).
const BC_OP_LOAD_UNDEF : UInt32 = 150U

///|
const BC_OP_LOAD_NULL : UInt32 = 151U

///|
const BC_OP_LOAD_FALSE : UInt32 = 152U

///|
const BC_OP_LOAD_TRUE : UInt32 = 153U

///|
const BC_OP_LOAD_EMPTY : UInt32 = 154U

///|
const BC_OP_LOAD_INT : UInt32 = 155U

///|
const BC_OP_LOAD_STR : UInt32 = 156U

///|
const BC_OP_TABLE_LEN : Int = 157

///|
const BC_MAX_REGS : UInt32 = 65535U

///|
const BC_MAX_ENV_SLOTS : UInt32 = 4096U

///|
/// Per-opcode wire descriptor table (0..156):
///   low nibble (& 0x0F):
///     0 = no operands (a=0, b=0, c=0)
///     1 = (a)
///     2 = (a, b)
///     3 = (a, b, c)
///     4 = (b) only (OP_JMP, where a=0, c=0)
///     0x0F = invalid / reserved wire opcode
///   bit 4 (0x10): `b` is a register delta-encoded as `b - a`
let bc_op_desc : Bytes = b"\x12\x02\x13\x13\x13\x13\x13\x13\x13\x13\x13\x13\x13\x13\x13\x13\x13\x13\x13\x13\x13\x13\x13\x13\x13\x04\x02\x02\x02\x02\x13\x13\x13\x13\x13\x01\x03\x12\x12\x13\x02\x13\x13\x01\x02\x02\x02\x02\x01\x03\x03\x03\x01\x03\x02\x00\x12\x13\x12\x13\x12\x12\x13\x12\x01\x13\x12\x13\x01\x13\x13\x02\x03\x13\x03\x03\x12\x02\x13\x02\x01\x03\x03\x03\x03\x03\x13\x13\x02\x13\x13\x02\x13\x13\x12\x01\x03\x13\x13\x13\x13\x13\x01\x12\x12\x12\x13\x00\x01\x13\x01\x03\x01\x03\x13\x13\x03\x03\x03\x03\x13\x12\x12\x02\x12\x13\x0f\x0f\x13\x13\x01\x13\x02\x0f\x0f\x0f\x0f\x0f\x0f\x0f\x03\x03\x03\x03\x03\x03\x03\x03\x0f\x0f\x01\x01\x01\x01\x01\x02\x02"

///|
priv enum PreConst {
  Undefined
  Null
  False
  True
  Empty
  Int(Int)
  Num(Double)
  Str(UInt32)
  Template(Array[UInt32], Array[UInt32])
}

///|
fn pre_const_eq(a : PreConst, b : PreConst) -> Bool {
  match (a, b) {
    (Undefined, Undefined)
    | (Null, Null)
    | (False, False)
    | (True, True)
    | (Empty, Empty) => true
    (Int(x), Int(y)) => x == y
    (Num(x), Num(y)) =>
      Value::double(x).bits == Value::double(y).bits
    (Str(x), Str(y)) => x == y
    (Template(c1, r1), Template(c2, r2)) => c1 == c2 && r1 == r2
    _ => false
  }
}

///|
priv struct PreSite {
  key_sid : UInt32
  scratch : Byte
  parameter : Byte
}

///|
priv struct PreEnvProp {
  name_sid : UInt32
  slot : UInt32
  flags : Byte
}

///|
priv struct PreFunc {
  regs : UInt32
  prefix : Byte
  leaf : UInt32
  names_value : Bool
  this_name : UInt32
  mapped_params : Array[UInt32]
  consts : Array[PreConst]
  sites : Array[PreSite]
  records : Array[Array[UInt32]]
  env_shapes : Array[Array[PreEnvProp]]
  ins_count : Int
  // Flat 4-tuple array of length ins_count * 4: [op_word, a, b, c, ...]
  // Jump ops store target instruction index in b; OP_LOAD stores local const idx in b;
  // OP_CLOSURE stores local func idx in b; OP_RECORD / OP_ENV store table idx in b.
  insns : FixedArray[UInt32]
}

///|
priv struct PreGlobalDecl {
  name_sid : UInt32
  flags : Byte // bit 0 = is_var_or_func, bit 1 = is_hoisted_func
}

///|
priv struct PreCompiledUnit {
  stub : @parse.Program
  global_decls : Array[PreGlobalDecl]
  funcs : Array[PreFunc]
  est_bytes : UInt64
}

///|
/// Return a bitmask of which operands of `op` hold string-table indices:
///   bit 0 (1) = `b` is a string ID
///   bit 1 (2) = `c` is a string ID
fn sid_operand_mask(op : UInt32, c_op : UInt32) -> Int {
  match op {
    OP_DECLARE
    | OP_READ
    | OP_WRITE
    | OP_DEL_NAME
    | OP_TOP
    | OP_SET_TOP
    | OP_PRIVATE_KEY
    | OP_RESOLVE
    | OP_BIG => 1
    OP_READ_AT | OP_WRITE_AT => 2
    OP_NAME_VALUE => if c_op == 0U { 1 } else { 0 }
    OP_REGEXP_LITERAL => 3
    _ => 0
  }
}

///|
fn is_jump_op(op : UInt32) -> Bool {
  (op >= OP_JMP && op <= OP_JDEF) ||
  op == OP_TRY ||
  op == OP_JEMPTY ||
  op == OP_FINALLY ||
  op == OP_EXIT ||
  op == OP_START_GEN ||
  op == OP_ENUM_NEXT ||
  op == OP_LOOP_LT ||
  op == OP_JFCMP
}

///|
fn has_rhs_c(op : UInt32) -> Bool {
  (op >= OP_BIN && op < OP_UN) || op == OP_JFCMP || op == OP_LOOP_LT
}

///|
fn func_kind_to_u8(k : @parse.FuncKind) -> UInt32 {
  match k {
    @parse.FuncKind::Normal => 0U
    @parse.FuncKind::Arrow => 1U
    @parse.FuncKind::Method => 2U
    @parse.FuncKind::Getter => 3U
    @parse.FuncKind::Setter => 4U
    @parse.FuncKind::ClassConstructor => 5U
    @parse.FuncKind::DerivedConstructor => 6U
    @parse.FuncKind::FieldInit => 7U
    @parse.FuncKind::StaticBlock => 8U
  }
}

///|
fn func_kind_from_u8(v : UInt32) -> @parse.FuncKind? {
  match v {
    0U => Some(@parse.FuncKind::Normal)
    1U => Some(@parse.FuncKind::Arrow)
    2U => Some(@parse.FuncKind::Method)
    3U => Some(@parse.FuncKind::Getter)
    4U => Some(@parse.FuncKind::Setter)
    5U => Some(@parse.FuncKind::ClassConstructor)
    6U => Some(@parse.FuncKind::DerivedConstructor)
    7U => Some(@parse.FuncKind::FieldInit)
    8U => Some(@parse.FuncKind::StaticBlock)
    _ => None
  }
}

///|
fn member_kind_to_u8(k : @parse.MemberKind) -> UInt32 {
  match k {
    @parse.MemberKind::Method => 0U
    @parse.MemberKind::Getter => 1U
    @parse.MemberKind::Setter => 2U
    @parse.MemberKind::Field => 3U
    @parse.MemberKind::StaticBlock => 4U
    @parse.MemberKind::Accessor => 5U
  }
}

///|
fn member_kind_from_u8(v : UInt32) -> @parse.MemberKind? {
  match v {
    0U => Some(@parse.MemberKind::Method)
    1U => Some(@parse.MemberKind::Getter)
    2U => Some(@parse.MemberKind::Setter)
    3U => Some(@parse.MemberKind::Field)
    4U => Some(@parse.MemberKind::StaticBlock)
    5U => Some(@parse.MemberKind::Accessor)
    _ => None
  }
}

///|
fn make_stub_program(
  strict : Bool,
  strs : Array[@parse.StrRange],
  extra : Array[Byte],
  funcs : Array[@parse.Func],
  classes : Array[@parse.Class],
  members : Array[@parse.Member],
) -> @parse.Program {
  {
    nodes: [],
    lists: [],
    nums: [],
    strs,
    extra,
    funcs,
    classes,
    members,
    scopes: [],
    bindings: [],
    refs: [],
    body: 0U,
    strict,
    is_module: false,
    strip_types: false,
    has_top_await: false,
    requests: [],
    imports: [],
    exports: [],
    source: Array::make(@parse.PADDING, b'\x00'),
    spans: [],
    names: @parse.Names::empty(),
    copies: [],
    in_function: false,
    outer_kind: @parse.FuncKind::Normal,
  }
}

///|
fn make_stub_func(
  name : UInt32,
  kind : @parse.FuncKind,
  is_async : Bool,
  is_generator : Bool,
  strict : Bool,
  simple_params : Bool,
  uses_arguments : Bool,
  arity : UInt32,
  parent : UInt32,
) -> @parse.Func {
  {
    name,
    kind,
    is_async,
    is_generator,
    strict,
    is_expr: false,
    simple_params,
    expr_body: false,
    uses_this: false,
    uses_arguments,
    has_direct_eval: false,
    params: 0U,
    arity,
    body: 0U,
    scope: NIL,
    body_scope: NIL,
    parent,
    from: 0U,
    to: 0U,
  }
}

///|
fn make_stub_class(
  name : UInt32,
  has_heritage : Bool,
  ctor : UInt32,
) -> @parse.Class {
  {
    name,
    heritage: if has_heritage { 0U } else { NIL },
    ctor,
    first_member: 0U,
    member_count: 0U,
    scope: NIL,
    binding: NIL,
    from: 0U,
    to: 0U,
  }
}

///|
fn make_stub_member(
  kind : @parse.MemberKind,
  is_static : Bool,
  private : Bool,
  func : UInt32,
) -> @parse.Member {
  {
    kind,
    is_static,
    computed: false,
    private,
    key: NIL,
    func,
    binding: NIL,
  }
}

// ============================================================================
// Ahead-of-time Precompilation & Binary Encoder (`precompile_program`, `to_bytes`)
// (Tree-shaken out of WasmGC builds that only call `CompiledScript::from_bytes`.)
// ============================================================================

///|
fn cmp_byte_views(a : ArrayView[Byte], b : ArrayView[Byte]) -> Int {
  let n = if a.length() < b.length() { a.length() } else { b.length() }
  for i = 0; i < n; i = i + 1 {
    let da = a[i].to_int()
    let db = b[i].to_int()
    if da != db {
      return da - db
    }
  }
  a.length() - b.length()
}

///|
fn precompile_program(
  tree : @parse.Program,
  name : String,
) -> PreCompiledUnit raise JsError {
  if tree.is_module {
    raise JsError(
      message="SyntaxError: CompiledScript only supports classic scripts",
      terminated=false,
    )
  }
  let nstrs = tree.strs.length()
  let dummy_names : Array[Value] = Array(capacity=nstrs)
  let dummy_keys : Array[Key] = Array(capacity=nstrs)
  for i = 0; i < nstrs; i = i + 1 {
    let iu = i.to_uint64()
    dummy_names.push({ bits: UNMADE | iu })
    dummy_keys.push({ bits: UNMADE | iu })
  }
  let dummy_unit : ScriptUnit = {
    shared_params: Map([]),
    realm: 0U,
    tree,
    precompiled: None,
    name,
    referrer: None,
    first: 0U,
    names: dummy_names,
    keys: dummy_keys,
    bindings: [],
    lines: [],
    loc_cache: Map([]),
    origin: "",
  }

  // Extract global script declarations for `check_global_declarations`.
  let global_decls : Array[PreGlobalDecl] = []
  if !tree.scopes.is_empty() && tree.scopes[0].kind == @parse.ScopeKind::Script {
    let scope = tree.scopes[0]
    let hoisted_set : Map[UInt32, Bool] = Map([])
    let hoisted = tree.list(scope.hoisted)
    for i = 0; i < hoisted.length(); i = i + 1 {
      let node = tree.nodes[u32i(hoisted[i])]
      let sid = tree.refs[u32i(node.b)].name
      hoisted_set.set(sid, true)
    }
    let seen_decl : Map[UInt32, Int] = Map([])
    let bindings = tree.list(scope.bindings)
    for i = 0; i < bindings.length(); i = i + 1 {
      let bind = tree.bindings[u32i(bindings[i])]
      let is_var = bind.kind == @parse.BindKind::Var ||
        bind.kind == @parse.BindKind::Function
      let is_hoisted = hoisted_set.contains(bind.name)
      let f = (if is_var { 1 } else { 0 }) | (if is_hoisted { 2 } else { 0 })
      match seen_decl.get(bind.name) {
        Some(idx) => {
          let prev = global_decls[idx].flags.to_int()
          global_decls[idx] = {
            name_sid: bind.name,
            flags: (prev | f).to_byte(),
          }
        }
        None => {
          seen_decl.set(bind.name, global_decls.length())
          global_decls.push({ name_sid: bind.name, flags: f.to_byte() })
        }
      }
    }
  }

  // Compile every function in `tree.funcs` to relocatable PreFunc.
  let pre_funcs : Array[PreFunc] = Array(capacity=tree.funcs.length())
  for fi = 0; fi < tree.funcs.length(); fi = fi + 1 {
    let f_idx = i2u32(fi)
    let b = Builder::new(0U, 0U, 0U, 0U)
    compile_body(b, dummy_unit, f_idx)
    if b.error.length() > 0 {
      raise JsError(message="SyntaxError: \{b.error}", terminated=false)
    }
    if b.high > BC_MAX_REGS {
      raise JsError(
        message="SyntaxError: Function exceeds precompiled register limit",
        terminated=false,
      )
    }
    let ast = tree.funcs[fi]
    let mut leaf = 0U
    let mut prefix : Byte = b'\x00'
    if ast.simple_params &&
      !ast.is_async &&
      !ast.is_generator &&
      (
        ast.kind == @parse.FuncKind::Normal ||
        ast.kind == @parse.FuncKind::Arrow ||
        ast.kind == @parse.FuncKind::Method
      ) {
      leaf = numeric_leaf(b.code, b.values, 0U)
      let mut p = 0U
      while p < 8U &&
        u32i(p) < b.code.length() &&
        b.code[u32i(p)] == (OP_ARG | ((p + 5U) << 8) | (p << 16)) {
        p = p + 1U
      }
      prefix = p.to_byte()
    }
    let names_value = if ast.kind == @parse.FuncKind::FieldInit {
      anonymous_node(tree, ast.body)
    } else {
      false
    }
    let mut this_name = NIL
    if ast.kind == @parse.FuncKind::DerivedConstructor && ast.scope != NIL {
      let binds = tree.list(tree.scopes[u32i(ast.scope)].bindings)
      for i = 0; i < binds.length(); i = i + 1 {
        let bind = tree.bindings[u32i(binds[i])]
        if bind.kind == @parse.BindKind::This && bind.captured {
          this_name = bind.name
        }
      }
    }
    let mapped_params : Array[UInt32] = []
    if mapped_arguments(ast) {
      let params = tree.list(ast.params)
      for i = 0; i < params.length(); i = i + 1 {
        mapped_params.push(tree.nodes[u32i(params[i])].a)
      }
    }

    // Build PreConst table (including Template slots).
    let tpl_by_slot : Map[Int, UInt32] = Map([])
    for i = 0; i < b.templates.length(); i = i + 1 {
      let (slot_idx, node_idx) = b.templates[i]
      tpl_by_slot.set(u32i(slot_idx), node_idx)
    }
    let consts : Array[PreConst] = Array(capacity=b.values.length())
    for i = 0; i < b.values.length(); i = i + 1 {
      match tpl_by_slot.get(i) {
        Some(node_idx) => {
          let tn = tree.nodes[u32i(node_idx)]
          let clist = tree.list(tn.a)
          let rlist = tree.list(tn.b)
          let cooked : Array[UInt32] = Array(capacity=clist.length())
          let raw : Array[UInt32] = Array(capacity=rlist.length())
          for k = 0; k < clist.length(); k = k + 1 {
            cooked.push(clist[k])
            raw.push(rlist[k])
          }
          consts.push(PreConst::Template(cooked, raw))
        }
        None => {
          let v = b.values[i]
          if is_unmade(v.bits) {
            consts.push(PreConst::Str(v.bits.to_uint()))
          } else if v.bits == val_undefined.bits {
            consts.push(PreConst::Undefined)
          } else if v.bits == val_null.bits {
            consts.push(PreConst::Null)
          } else if v.bits == val_false.bits {
            consts.push(PreConst::False)
          } else if v.bits == val_true.bits {
            consts.push(PreConst::True)
          } else if v.bits == val_empty.bits {
            consts.push(PreConst::Empty)
          } else if v.is_int() {
            consts.push(PreConst::Int(v.as_int()))
          } else {
            consts.push(PreConst::Num(v.as_num()))
          }
        }
      }
    }

    // Build PreSite table.
    let sites : Array[PreSite] = Array(capacity=b.sites.length())
    for i = 0; i < b.sites.length(); i = i + 1 {
      let st = b.sites[i]
      sites.push({
        key_sid: st.key.bits.to_uint(),
        scratch: st.scratch,
        parameter: st.parameter,
      })
    }

    // Unpack b.code words into logical 4-tuples + resolve records/env_shapes/jumps.
    let code_len = b.code.length()
    let word_to_ins = FixedArray::make(code_len, 0U)
    let raw_insns : Array[UInt32] = Array(capacity=code_len * 2)
    let pre_records : Array[Array[UInt32]] = []
    let pre_env_shapes : Array[Array[PreEnvProp]] = []
    let mut rec_cur = 0
    let mut env_cur = 0
    let mut w = 0
    let mut ins_i = 0
    while w < code_len {
      word_to_ins[w] = i2u32(ins_i)
      let w0 = b.code[w]
      let mut op_word : UInt32 = 0U
      let mut a : UInt32 = 0U
      let mut b_op : UInt32 = 0U
      let mut c_op : UInt32 = 0U
      let w_start = w
      if (w0 & 128U) == 0U {
        op_word = w0 & 127U
        a = (w0 >> 8) & 255U
        b_op = (w0 >> 16) & 255U
        c_op = w0 >> 24
        w = w + 1
      } else {
        let base_op = w0 & 127U
        op_word = if base_op == OP_RARE {
          (w0 >> 8) & 255U
        } else if base_op == OP_JFCMP {
          w0 & 0xFF00_007FU
        } else {
          base_op
        }
        a = b.code[w + 1]
        b_op = b.code[w + 2]
        c_op = b.code[w + 3]
        w = w + 4
      }
      let op = op_word & 255U
      if op == OP_LOAD {
        b_op = b_op | (c_op << 8)
        c_op = 0U
      } else if op == OP_CHECK || op == OP_CONST_ERR {
        b_op = 0U
      } else if op == OP_RECORD {
        let patch_at = i2u32(w_start + 2)
        if rec_cur >= b.records.length() || b.records[rec_cur].0 != patch_at {
          raise JsError(
            message="Internal bytecode error: mismatched OP_RECORD table",
            terminated=false,
          )
        }
        let list_idx = b.records[rec_cur].1
        rec_cur = rec_cur + 1
        let ids = tree.list(list_idx)
        let keys : Array[UInt32] = Array(capacity=ids.length())
        for k = 0; k < ids.length(); k = k + 1 {
          let key_node = tree.nodes[u32i(ids[k])].a
          keys.push(tree.nodes[u32i(key_node)].a)
        }
        b_op = i2u32(pre_records.length())
        pre_records.push(keys)
      } else if op == OP_ENV {
        let patch_at = i2u32(w_start + 2)
        if env_cur >= b.env_shapes.length() ||
          b.env_shapes[env_cur].0 != patch_at {
          raise JsError(
            message="Internal bytecode error: mismatched OP_ENV table",
            terminated=false,
          )
        }
        let sid = b.env_shapes[env_cur].1
        env_cur = env_cur + 1
        let scope = tree.scopes[u32i(sid)]
        let list = tree.list(scope.bindings)
        let props : Array[PreEnvProp] = []
        for k = 0; k < list.length(); k = k + 1 {
          let bind = tree.bindings[u32i(list[k])]
          if !bind.captured {
            continue
          }
          let flags = match binding_mode(scope.kind, bind.kind) {
            2U => CONFIGURABLE
            3U => WRITABLE | ENUMERABLE
            4U => ENUMERABLE
            _ => HIDDEN
          }
          props.push({
            name_sid: bind.name,
            slot: bind.slot,
            flags: flags.to_byte(),
          })
        }
        if i2u32(props.length()) > BC_MAX_ENV_SLOTS {
          raise JsError(
            message="SyntaxError: Scope exceeds precompiled capture limit",
            terminated=false,
          )
        }
        b_op = i2u32(pre_env_shapes.length())
        pre_env_shapes.push(props)
      }
      raw_insns.push(op_word)
      raw_insns.push(a)
      raw_insns.push(b_op)
      raw_insns.push(c_op)
      ins_i = ins_i + 1
    }
    let ins_count = ins_i
    let insns = FixedArray::make(ins_count * 4, 0U)
    for k = 0; k < ins_count; k = k + 1 {
      let off = k * 4
      let op_word = raw_insns[off]
      let op = op_word & 255U
      insns[off] = op_word
      insns[off + 1] = raw_insns[off + 1]
      let mut b_op = raw_insns[off + 2]
      if is_jump_op(op) {
        let wi = u32i(b_op)
        if wi >= code_len {
          raise JsError(
            message="Internal bytecode error: out-of-range jump target",
            terminated=false,
          )
        }
        b_op = word_to_ins[wi]
      }
      insns[off + 2] = b_op
      insns[off + 3] = raw_insns[off + 3]
    }
    pre_funcs.push({
      regs: b.high,
      prefix,
      leaf,
      names_value,
      this_name,
      mapped_params,
      consts,
      sites,
      records: pre_records,
      env_shapes: pre_env_shapes,
      ins_count,
      insns,
    })
  }

  // Compact string pool: top 128 hot strings get 1-byte ULEB128 IDs (0..127);
  // remaining strings are sorted lexicographically to maximize LZ77 prefix sharing.
  let freqs = FixedArray::make(nstrs, 0)
  let mark_sid = fn(sid : UInt32) -> Unit {
    if sid != NIL {
      let i = u32i(sid)
      if i < nstrs {
        freqs[i] = freqs[i] + 1
      }
    }
  }
  for d in global_decls {
    mark_sid(d.name_sid)
  }
  for c in tree.classes {
    mark_sid(c.name)
  }
  for fi = 0; fi < tree.funcs.length(); fi = fi + 1 {
    mark_sid(tree.funcs[fi].name)
    let pf = pre_funcs[fi]
    mark_sid(pf.this_name)
    for mp in pf.mapped_params {
      mark_sid(mp)
    }
    for cv in pf.consts {
      match cv {
        PreConst::Str(sid) => mark_sid(sid)
        PreConst::Template(cooked, raw) => {
          for s in cooked {
            mark_sid(s)
          }
          for s in raw {
            mark_sid(s)
          }
        }
        _ => ()
      }
    }
    for st in pf.sites {
      mark_sid(st.key_sid)
    }
    for rec in pf.records {
      for sid in rec {
        mark_sid(sid)
      }
    }
    for es in pf.env_shapes {
      for ep in es {
        mark_sid(ep.name_sid)
      }
    }
    for k = 0; k < pf.ins_count; k = k + 1 {
      let off = k * 4
      let op = pf.insns[off] & 255U
      let mask = sid_operand_mask(op, pf.insns[off + 3])
      if (mask & 1) != 0 {
        mark_sid(pf.insns[off + 2])
      }
      if (mask & 2) != 0 {
        mark_sid(pf.insns[off + 3])
      }
    }
  }

  let used_sids : Array[Int] = []
  for i = 0; i < nstrs; i = i + 1 {
    if freqs[i] > 0 {
      used_sids.push(i)
    }
  }
  used_sids.sort_by(fn(a, b) {
    let fa = freqs[a]
    let fb = freqs[b]
    if fa != fb {
      fb - fa
    } else {
      a - b
    }
  })
  // Lex-sort tail beyond ID 127 so shared prefixes compress tightly in gzip.
  if used_sids.length() > 128 {
    let tail : Array[Int] = Array(capacity=used_sids.length() - 128)
    for i = 128; i < used_sids.length(); i = i + 1 {
      tail.push(used_sids[i])
    }
    tail.sort_by(fn(a, b) {
      let c = cmp_byte_views(tree.str(i2u32(a)), tree.str(i2u32(b)))
      if c != 0 { c } else { a - b }
    })
    for i = 0; i < tail.length(); i = i + 1 {
      used_sids[128 + i] = tail[i]
    }
  }
  let remap = FixedArray::make(nstrs, NIL)
  let new_strs : Array[@parse.StrRange] = Array(capacity=used_sids.length())
  let new_extra : Array[Byte] = []
  for new_i = 0; new_i < used_sids.length(); new_i = new_i + 1 {
    let old_i = used_sids[new_i]
    remap[old_i] = i2u32(new_i)
    let src_view = tree.str(i2u32(old_i))
    let from = i2u32(new_extra.length()) | 0x8000_0000U
    let len = i2u32(src_view.length())
    for k = 0; k < src_view.length(); k = k + 1 {
      new_extra.push(src_view[k])
    }
    new_strs.push({ from, len })
  }
  let map_sid = fn(sid : UInt32) -> UInt32 {
    if sid == NIL { NIL } else { remap[u32i(sid)] }
  }

  for i = 0; i < global_decls.length(); i = i + 1 {
    global_decls[i] = {
      name_sid: map_sid(global_decls[i].name_sid),
      flags: global_decls[i].flags,
    }
  }
  let stub_classes : Array[@parse.Class] = Array(capacity=tree.classes.length())
  for c in tree.classes {
    stub_classes.push(make_stub_class(map_sid(c.name), c.heritage != NIL, c.ctor))
  }
  let stub_members : Array[@parse.Member] = Array(capacity=tree.members.length())
  for m in tree.members {
    stub_members.push(make_stub_member(m.kind, m.is_static, m.private, m.func))
  }
  let stub_funcs : Array[@parse.Func] = Array(capacity=tree.funcs.length())
  let mut est_bytes : UInt64 = 384UL +
    new_strs.length().to_uint64() * 40UL +
    new_extra.length().to_uint64() +
    tree.funcs.length().to_uint64() * 116UL +
    stub_classes.length().to_uint64() * 44UL +
    stub_members.length().to_uint64() * 16UL
  for fi = 0; fi < tree.funcs.length(); fi = fi + 1 {
    let f = tree.funcs[fi]
    stub_funcs.push(
      make_stub_func(
        map_sid(f.name),
        f.kind,
        f.is_async,
        f.is_generator,
        f.strict,
        f.simple_params,
        f.uses_arguments,
        f.arity,
        f.parent,
      ),
    )
    let pf = pre_funcs[fi]
    let mapped_params : Array[UInt32] = Array(capacity=pf.mapped_params.length())
    for mp in pf.mapped_params {
      mapped_params.push(map_sid(mp))
    }
    let consts : Array[PreConst] = Array(capacity=pf.consts.length())
    for cv in pf.consts {
      match cv {
        PreConst::Str(sid) => consts.push(PreConst::Str(map_sid(sid)))
        PreConst::Template(cooked, raw) => {
          let c2 : Array[UInt32] = Array(capacity=cooked.length())
          let r2 : Array[UInt32] = Array(capacity=raw.length())
          for k = 0; k < cooked.length(); k = k + 1 {
            c2.push(map_sid(cooked[k]))
            r2.push(map_sid(raw[k]))
          }
          consts.push(PreConst::Template(c2, r2))
        }
        other => consts.push(other)
      }
    }
    let sites : Array[PreSite] = Array(capacity=pf.sites.length())
    for st in pf.sites {
      sites.push({
        key_sid: map_sid(st.key_sid),
        scratch: st.scratch,
        parameter: st.parameter,
      })
    }
    let records : Array[Array[UInt32]] = Array(capacity=pf.records.length())
    for rec in pf.records {
      let r2 : Array[UInt32] = Array(capacity=rec.length())
      for sid in rec {
        r2.push(map_sid(sid))
      }
      records.push(r2)
    }
    let env_shapes : Array[Array[PreEnvProp]] = Array(
      capacity=pf.env_shapes.length(),
    )
    for es in pf.env_shapes {
      let e2 : Array[PreEnvProp] = Array(capacity=es.length())
      for ep in es {
        e2.push({
          name_sid: map_sid(ep.name_sid),
          slot: ep.slot,
          flags: ep.flags,
        })
      }
      env_shapes.push(e2)
    }
    for k = 0; k < pf.ins_count; k = k + 1 {
      let off = k * 4
      let op = pf.insns[off] & 255U
      let mask = sid_operand_mask(op, pf.insns[off + 3])
      if (mask & 1) != 0 {
        pf.insns[off + 2] = map_sid(pf.insns[off + 2])
      }
      if (mask & 2) != 0 {
        pf.insns[off + 3] = map_sid(pf.insns[off + 3])
      }
    }
    est_bytes = est_bytes +
      pf.ins_count.to_uint64() * 8UL +
      consts.length().to_uint64() * 8UL +
      sites.length().to_uint64() * 16UL
    pre_funcs[fi] = {
      regs: pf.regs,
      prefix: pf.prefix,
      leaf: pf.leaf,
      names_value: pf.names_value,
      this_name: map_sid(pf.this_name),
      mapped_params,
      consts,
      sites,
      records,
      env_shapes,
      ins_count: pf.ins_count,
      insns: pf.insns,
    }
  }
  let stub = make_stub_program(
    tree.strict,
    new_strs,
    new_extra,
    stub_funcs,
    stub_classes,
    stub_members,
  )
  { stub, global_decls, funcs: pre_funcs, est_bytes }
}

///|
fn write_uleb(out : Array[Byte], v0 : UInt32) -> Unit {
  let mut v = v0
  while v >= 0x80U {
    out.push(((v & 0x7FU) | 0x80U).to_byte())
    v = v >> 7
  }
  out.push(v.to_byte())
}

///|
fn write_uleb64(out : Array[Byte], v0 : UInt64) -> Unit {
  let mut v = v0
  while v >= 0x80UL {
    out.push(((v & 0x7FUL) | 0x80UL).to_byte())
    v = v >> 7
  }
  out.push(v.to_byte())
}

///|
fn zigzag_encode(v : Int) -> UInt32 {
  let u = v.reinterpret_as_uint()
  let sign = (v >> 31).reinterpret_as_uint()
  (u << 1) ^ sign
}

///|
fn encode_rhs(c : UInt32) -> UInt64 {
  if c == NIL {
    3UL
  } else if c < 128U {
    c.to_uint64() << 2
  } else if c < RHS_CONST {
    ((c - 128U).to_uint64() << 2) | 1UL
  } else if c < 0x8000_0000U {
    ((c & RHS_CONST.lnot()).to_uint64() << 2) | 2UL
  } else {
    (c & 0x7FFF_FFFFU).to_uint64() << 2
  }
}

///|
fn intern_unit_const(pool : Array[PreConst], cv : PreConst) -> UInt32 {
  // Never deduplicate tagged-template sites across distinct call sites because
  // ES requires each tagged template literal to have its own unique template object.
  match cv {
    PreConst::Template(_, _) => {
      let idx = i2u32(pool.length())
      pool.push(cv)
      return idx
    }
    _ => ()
  }
  for i = 0; i < pool.length(); i = i + 1 {
    if pre_const_eq(pool[i], cv) {
      return i2u32(i)
    }
  }
  let idx = i2u32(pool.length())
  pool.push(cv)
  idx
}

///|
/// Serialize a `CompiledScript` to a compact, versioned binary bytecode payload
/// (magic `"MSBC"`, LEB128 varints, frequency/prefix-ordered UTF-8/WTF-8 string
/// pool, unit-wide shared constant pool, inline literal loads & property sites,
/// delta-encoded registers/jumps/closures, nested functions, and class/scope
/// metadata; source text and line-number tables are omitted).
pub fn CompiledScript::to_bytes(self : CompiledScript) -> Bytes {
  let pre = self.precompiled
  let stub = pre.stub
  let out : Array[Byte] = Array(capacity=4096)

  // Header
  out.push(BC_MAGIC_0)
  out.push(BC_MAGIC_1)
  out.push(BC_MAGIC_2)
  out.push(BC_MAGIC_3)
  out.push(BC_VERSION)
  let name_bytes = string_to_wtf8_bytes(self.name)
  let has_name = !name_bytes.is_empty()
  let mut flags = 0
  if stub.strict {
    flags = flags | BC_FLAG_STRICT.to_int()
  }
  if has_name {
    flags = flags | BC_FLAG_HAS_NAME.to_int()
  }
  out.push(flags.to_byte())
  if has_name {
    write_uleb(out, i2u32(name_bytes.length()))
    for b in name_bytes {
      out.push(b)
    }
  }

  // Section 1: Deduplicated UTF-8/WTF-8 string pool (lengths then contiguous blob)
  write_uleb(out, i2u32(stub.strs.length()))
  write_uleb(out, i2u32(stub.extra.length()))
  for s in stub.strs {
    write_uleb(out, s.len)
  }
  for b in stub.extra {
    out.push(b)
  }

  // Section 2: Global script declarations
  write_uleb(out, i2u32(pre.global_decls.length()))
  for d in pre.global_decls {
    write_uleb(out, d.name_sid)
    out.push(d.flags)
  }

  // Section 3: Classes and members
  write_uleb(out, i2u32(stub.classes.length()))
  for c in stub.classes {
    let mut cf = 0
    if c.name != NIL {
      cf = cf | 1
    }
    if c.heritage != NIL {
      cf = cf | 2
    }
    if c.ctor != NIL {
      cf = cf | 4
    }
    out.push(cf.to_byte())
    if c.name != NIL {
      write_uleb(out, c.name)
    }
    if c.ctor != NIL {
      write_uleb(out, c.ctor)
    }
  }
  write_uleb(out, i2u32(stub.members.length()))
  for m in stub.members {
    let mut mf = member_kind_to_u8(m.kind).reinterpret_as_int()
    if m.is_static {
      mf = mf | 8
    }
    if m.private {
      mf = mf | 16
    }
    if m.func != NIL {
      mf = mf | 32
    }
    out.push(mf.to_byte())
    if m.func != NIL {
      write_uleb(out, m.func)
    }
  }

  // Encode all functions into a temporary buffer while populating the shared
  // unit-wide constant pool (for Double, Template, and RHS_CONST constants).
  let unit_consts : Array[PreConst] = []
  let fn_buf : Array[Byte] = Array(capacity=4096)
  let mut prev_clos = 0
  write_uleb(fn_buf, i2u32(pre.funcs.length()))
  for fi = 0; fi < pre.funcs.length(); fi = fi + 1 {
    let f = stub.funcs[fi]
    let pf = pre.funcs[fi]
    let mut f0 = func_kind_to_u8(f.kind).reinterpret_as_int()
    if f.is_async {
      f0 = f0 | 16
    }
    if f.is_generator {
      f0 = f0 | 32
    }
    if f.strict {
      f0 = f0 | 64
    }
    if f.simple_params {
      f0 = f0 | 128
    }
    fn_buf.push(f0.to_byte())

    let mut f1 = 0
    if f.uses_arguments {
      f1 = f1 | 1
    }
    if f.name != NIL {
      f1 = f1 | 2
    }
    if f.parent != NIL {
      f1 = f1 | 4
    }
    if pf.names_value {
      f1 = f1 | 8
    }
    if pf.this_name != NIL {
      f1 = f1 | 16
    }
    if !pf.mapped_params.is_empty() {
      f1 = f1 | 32
    }
    if pf.leaf != 0U {
      f1 = f1 | 64
    }
    if f.arity != 0U {
      f1 = f1 | 128
    }
    fn_buf.push(f1.to_byte())

    if f.name != NIL {
      write_uleb(fn_buf, f.name)
    }
    if f.arity != 0U {
      write_uleb(fn_buf, f.arity)
    }
    if f.parent != NIL {
      write_uleb(fn_buf, f.parent)
    }
    if pf.this_name != NIL {
      write_uleb(fn_buf, pf.this_name)
    }
    if !pf.mapped_params.is_empty() {
      write_uleb(fn_buf, i2u32(pf.mapped_params.length()))
      for mp in pf.mapped_params {
        write_uleb(fn_buf, mp)
      }
    }
    if pf.leaf != 0U {
      write_uleb(fn_buf, pf.leaf)
    }
    write_uleb(fn_buf, pf.regs)
    fn_buf.push(pf.prefix)

    // Record literal shapes
    write_uleb(fn_buf, i2u32(pf.records.length()))
    for rec in pf.records {
      write_uleb(fn_buf, i2u32(rec.length()))
      for sid in rec {
        write_uleb(fn_buf, sid)
      }
    }

    // Captured environment shapes
    write_uleb(fn_buf, i2u32(pf.env_shapes.length()))
    for es in pf.env_shapes {
      write_uleb(fn_buf, i2u32(es.length()))
      for ep in es {
        write_uleb(fn_buf, ep.name_sid)
        write_uleb(fn_buf, ep.slot)
        fn_buf.push(ep.flags)
      }
    }

    // Instructions (eliding `prefix` leading OP_ARG instructions)
    let start_k = pf.prefix.to_int()
    let body_count = pf.ins_count - start_k
    write_uleb(fn_buf, i2u32(body_count))
    let mut prev_a = 0
    for k = start_k; k < pf.ins_count; k = k + 1 {
      let off = k * 4
      let op_word = pf.insns[off]
      let op = op_word & 255U
      let a = pf.insns[off + 1]
      let b_op = pf.insns[off + 2]
      let c_op = pf.insns[off + 3]

      if op == OP_LOAD {
        let a_i = a.reinterpret_as_int()
        let a_enc = zigzag_encode(a_i - prev_a)
        prev_a = a_i
        match pf.consts[u32i(b_op)] {
          PreConst::Undefined => {
            fn_buf.push(BC_OP_LOAD_UNDEF.to_byte())
            write_uleb(fn_buf, a_enc)
          }
          PreConst::Null => {
            fn_buf.push(BC_OP_LOAD_NULL.to_byte())
            write_uleb(fn_buf, a_enc)
          }
          PreConst::False => {
            fn_buf.push(BC_OP_LOAD_FALSE.to_byte())
            write_uleb(fn_buf, a_enc)
          }
          PreConst::True => {
            fn_buf.push(BC_OP_LOAD_TRUE.to_byte())
            write_uleb(fn_buf, a_enc)
          }
          PreConst::Empty => {
            fn_buf.push(BC_OP_LOAD_EMPTY.to_byte())
            write_uleb(fn_buf, a_enc)
          }
          PreConst::Int(iv) => {
            fn_buf.push(BC_OP_LOAD_INT.to_byte())
            write_uleb(fn_buf, a_enc)
            write_uleb(fn_buf, zigzag_encode(iv))
          }
          PreConst::Str(sid) => {
            fn_buf.push(BC_OP_LOAD_STR.to_byte())
            write_uleb(fn_buf, a_enc)
            write_uleb(fn_buf, sid)
          }
          other => {
            let uc_idx = intern_unit_const(unit_consts, other)
            fn_buf.push(OP_LOAD.to_byte())
            write_uleb(fn_buf, a_enc)
            write_uleb(fn_buf, uc_idx)
          }
        }
        continue
      }

      let wire_op = if op == OP_JFCMP {
        BC_OP_JFCMP_BASE + ((op_word >> 24) - 12U)
      } else {
        op
      }
      fn_buf.push(wire_op.to_byte())
      let desc = bc_op_desc[u32i(wire_op)].to_int()
      let arity = desc & 0x0F
      let b_is_reg = (desc & 0x10) != 0

      if arity == 4 {
        // OP_JMP: only relative target b
        write_uleb(fn_buf, zigzag_encode(b_op.reinterpret_as_int() - k))
      } else {
        if arity >= 1 {
          let a_i = a.reinterpret_as_int()
          write_uleb(fn_buf, zigzag_encode(a_i - prev_a))
          prev_a = a_i
        }
        if arity >= 2 {
          if is_jump_op(op) {
            write_uleb(fn_buf, zigzag_encode(b_op.reinterpret_as_int() - k))
          } else if op == OP_CLOSURE {
            let fn_i = b_op.reinterpret_as_int()
            write_uleb(fn_buf, zigzag_encode(fn_i - prev_clos))
            prev_clos = fn_i
          } else if b_is_reg {
            write_uleb(
              fn_buf,
              zigzag_encode(b_op.reinterpret_as_int() - a.reinterpret_as_int()),
            )
          } else {
            write_uleb(fn_buf, b_op)
          }
        }
        if arity >= 3 {
          if op == OP_GET || op == OP_PUT {
            write_uleb(fn_buf, pf.sites[u32i(c_op)].key_sid)
          } else if op == OP_INVOKE {
            let st = pf.sites[u32i(c_op)]
            write_uleb(fn_buf, st.key_sid)
            write_uleb(
              fn_buf,
              zigzag_encode(st.scratch.to_int() - a.reinterpret_as_int()),
            )
            fn_buf.push(st.parameter)
          } else if has_rhs_c(op) {
            let c_enc = if c_op >= RHS_CONST && c_op < 0x8000_0000U {
              let local_c = c_op & RHS_CONST.lnot()
              let uc_idx = intern_unit_const(unit_consts, pf.consts[u32i(local_c)])
              (uc_idx.to_uint64() << 2) | 2UL
            } else {
              encode_rhs(c_op)
            }
            write_uleb64(fn_buf, c_enc)
          } else {
            write_uleb(fn_buf, c_op)
          }
        }
      }
    }
  }

  // Section 4: Unit-wide shared constant pool
  write_uleb(out, i2u32(unit_consts.length()))
  for cv in unit_consts {
    match cv {
      PreConst::Undefined => out.push(b'\x00')
      PreConst::Null => out.push(b'\x01')
      PreConst::False => out.push(b'\x02')
      PreConst::True => out.push(b'\x03')
      PreConst::Empty => out.push(b'\x04')
      PreConst::Int(n) => {
        out.push(b'\x05')
        write_uleb(out, zigzag_encode(n))
      }
      PreConst::Num(d) => {
        out.push(b'\x06')
        let bits = Value::double(d).bits
        for sh = 0; sh < 64; sh = sh + 8 {
          out.push(((bits >> sh) & 0xFFUL).to_byte())
        }
      }
      PreConst::Str(sid) => {
        out.push(b'\x07')
        write_uleb(out, sid)
      }
      PreConst::Template(cooked, raw) => {
        out.push(b'\x08')
        write_uleb(out, i2u32(cooked.length()))
        for k = 0; k < cooked.length(); k = k + 1 {
          let cs = cooked[k]
          write_uleb(out, if cs == NIL { 0U } else { cs + 1U })
          write_uleb(out, raw[k])
        }
      }
    }
  }

  // Section 5: Functions
  for b in fn_buf {
    out.push(b)
  }
  Bytes::from_array(out)
}

// ============================================================================
// Fast Single-Pass Bounds-Checked Decoder (`CompiledScript::from_bytes`)
// ============================================================================

///|
priv struct BcReader {
  data : Bytes
  mut pos : Int
}

///|
fn bc_err(msg : String) -> JsError {
  JsError(message="Invalid bytecode: \{msg}", terminated=false)
}

///|
fn BcReader::remaining(self : BcReader) -> Int {
  self.data.length() - self.pos
}

///|
fn BcReader::read_u8(self : BcReader) -> Byte raise JsError {
  if self.pos >= self.data.length() {
    raise bc_err("unexpected end of input")
  }
  let b = self.data[self.pos]
  self.pos = self.pos + 1
  b
}

///|
fn BcReader::read_uleb(self : BcReader) -> UInt32 raise JsError {
  if self.pos < self.data.length() {
    let b0 = self.data[self.pos].to_uint()
    if b0 < 0x80U {
      self.pos = self.pos + 1
      return b0
    }
  }
  let mut result : UInt32 = 0U
  let mut shift = 0
  for i = 0; i < 5; i = i + 1 {
    let byte = self.read_u8().to_uint()
    let low = byte & 0x7FU
    if i == 4 && low > 0x0FU {
      raise bc_err("varint overflow")
    }
    result = result | (low << shift)
    if (byte & 0x80U) == 0U {
      return result
    }
    shift = shift + 7
  }
  raise bc_err("unterminated varint")
}

///|
fn BcReader::read_uleb64(self : BcReader) -> UInt64 raise JsError {
  if self.pos < self.data.length() {
    let b0 = self.data[self.pos].to_uint64()
    if b0 < 0x80UL {
      self.pos = self.pos + 1
      return b0
    }
  }
  let mut result : UInt64 = 0UL
  let mut shift = 0
  for i = 0; i < 6; i = i + 1 {
    let byte = self.read_u8().to_uint64()
    let low = byte & 0x7FUL
    if i == 5 && low > 0x01UL {
      raise bc_err("rhs varint overflow")
    }
    result = result | (low << shift)
    if (byte & 0x80UL) == 0UL {
      return result
    }
    shift = shift + 7
  }
  raise bc_err("unterminated rhs varint")
}

///|
fn BcReader::read_count(self : BcReader, min_item_bytes : Int) -> Int raise JsError {
  let n_u = self.read_uleb()
  let n = n_u.reinterpret_as_int()
  if n < 0 {
    raise bc_err("count overflow")
  }
  if min_item_bytes > 0 && n > self.remaining() / min_item_bytes {
    raise bc_err("count exceeds remaining input")
  }
  n
}

///|
fn zigzag_decode(u : UInt32) -> Int {
  ((u >> 1) ^ (0U - (u & 1U))).reinterpret_as_int()
}

///|
fn BcReader::read_f64(self : BcReader) -> Double raise JsError {
  if self.remaining() < 8 {
    raise bc_err("truncated float64")
  }
  let mut bits : UInt64 = 0UL
  for sh = 0; sh < 64; sh = sh + 8 {
    bits = bits | (self.data[self.pos].to_uint64() << sh)
    self.pos = self.pos + 1
  }
  // Canonicalize NaN via `Value::double` so hostile payloads cannot forge NaN-box tags.
  Value::double(bits.reinterpret_as_double()).as_num()
}

///|
fn push_fn_const(consts : Array[PreConst], cv : PreConst) -> UInt32 {
  let idx = i2u32(consts.length())
  consts.push(cv)
  idx
}

///|
fn decode_rhs(
  encoded : UInt64,
  allow_nil : Bool,
  regs : UInt32,
  unit_consts : Array[PreConst],
  fn_consts : Array[PreConst],
) -> UInt32 raise JsError {
  let tag = encoded & 3UL
  let payload = encoded >> 2
  match tag {
    0UL => {
      if payload >= regs.to_uint64() {
        raise bc_err("rhs register out of range")
      }
      rhs_reg(payload.to_uint())
    }
    1UL => {
      if payload >= 0x3FFF_FF80UL {
        raise bc_err("rhs inline int out of range")
      }
      payload.to_uint() + 128U
    }
    2UL => {
      if payload >= unit_consts.length().to_uint64() {
        raise bc_err("rhs const index out of range")
      }
      let local_idx = push_fn_const(fn_consts, unit_consts[payload.to_int()])
      RHS_CONST | local_idx
    }
    _ => {
      if !allow_nil || encoded != 3UL {
        raise bc_err("invalid rhs sentinel")
      }
      NIL
    }
  }
}

///|
fn check_reg(r : UInt32, regs : UInt32) -> Unit raise JsError {
  if r >= regs {
    raise bc_err("register out of range")
  }
}

///|
fn check_sid(sid : UInt32, str_count : UInt32) -> Unit raise JsError {
  if sid >= str_count {
    raise bc_err("string index out of range")
  }
}

///|
/// Validate remaining operand invariants not already enforced during decoding
/// (where `a < regs`, `b_is_reg` -> `b < regs`, `is_jump_op` -> `b < ins_count`,
/// `OP_CLOSURE` -> `b < func_count`, `OP_LOAD` -> `b < const_count`,
/// `OP_GET`/`OP_PUT`/`OP_INVOKE` -> `c < site_count`, and `has_rhs_c` -> valid `c`).
fn validate_instruction(
  op : UInt32,
  a : UInt32,
  b : UInt32,
  c : UInt32,
  regs : UInt32,
  str_count : UInt32,
  class_count : UInt32,
  member_count : UInt32,
  records : Array[Array[UInt32]],
  env_shapes : Array[Array[PreEnvProp]],
  sites : Array[PreSite],
) -> Unit raise JsError {
  let sid_mask = sid_operand_mask(op, c)
  if (sid_mask & 1) != 0 {
    check_sid(b, str_count)
  }
  if (sid_mask & 2) != 0 {
    check_sid(c, str_count)
  }
  match op {
    OP_INDEX
    | OP_SETINDEX
    | OP_DEL
    | OP_DEFINE
    | OP_UNPACK
    | OP_PROTO
    | OP_ACCESS
    | OP_METHOD
    | OP_HOME
    | OP_DELEGATE => check_reg(c, regs)
    OP_SUPER_GET
    | OP_SUPER_SET
    | OP_CALL_LIST
    | OP_NEW_LIST
    | OP_DIRECT_LIST
    | OP_SUPER_CALL => {
      check_reg(c, regs)
      if b + 1U >= regs || b + 1U < b {
        raise bc_err("register pair out of range")
      }
    }
    OP_ASYNC_DELEGATE =>
      if c + 1U >= regs || c + 1U < c {
        raise bc_err("async_delegate register pair out of range")
      }
    OP_DISPOSE_NEXT =>
      if b + 1U >= regs || b + 1U < b {
        raise bc_err("dispose_next register pair out of range")
      }
    OP_UN => if c > 6U { raise bc_err("invalid unary op") }
    OP_FINALLY | OP_RESUME | OP_SUPPRESS =>
      if a + 5U > regs || a + 5U < a {
        raise bc_err("finally/resume/suppress register window out of range")
      }
    OP_EXIT =>
      if c > 65535U {
        raise bc_err("exit handler depth out of range")
      }
    OP_INVOKE => {
      let st = sites[u32i(c)]
      let scr = st.scratch.to_uint()
      let param = st.parameter.to_uint()
      let need = if param == 0U { 2U } else { 3U }
      if scr + need > regs || (param != 0U && param - 1U >= regs) {
        raise bc_err("invoke register window out of range")
      }
    }
    OP_ARRAY =>
      if b > 0U && (c + b > regs || c + b < c) {
        raise bc_err("array literal register range out of range")
      }
    OP_RECORD => {
      if b >= i2u32(records.length()) {
        raise bc_err("record shape index out of range")
      }
      let n = i2u32(records[u32i(b)].length())
      if c + n > regs || c + n < c {
        raise bc_err("record literal register range out of range")
      }
    }
    OP_CALL | OP_NEW | OP_BARE_CALL | OP_DIRECT =>
      if c > regs || b + 2U > regs || b + 2U + c > regs || b + 2U + c < b {
        raise bc_err("call argument window out of range")
      }
    OP_RAISE | OP_SUPER_BASE => if b > 1U { raise bc_err("invalid flag") }
    OP_SCOPE => if b > 3U { raise bc_err("invalid scope marker") }
    OP_ENV =>
      if b >= i2u32(env_shapes.length()) || (c & 127U) > 3U || c > 131U {
        raise bc_err("invalid env operands")
      }
    OP_DECLARE => if c > 4U { raise bc_err("invalid declare mode") }
    OP_READ | OP_WRITE => if c > 3U { raise bc_err("invalid read/write mode") }
    OP_TOP | OP_SET_TOP =>
      if (c & 127U) != 0U || c > TOP_OPTIONAL {
        raise bc_err("invalid top level depth")
      }
    OP_CONST_ERR | OP_UPDATE | OP_BRAND | OP_STEP_LOCAL =>
      if c > 1U {
        raise bc_err("invalid flag")
      }
    OP_NEXT => if c > 3U { raise bc_err("invalid next mode") }
    OP_CLOSE_ITER =>
      if c > 1U || (c == 1U && b >= regs) {
        raise bc_err("invalid close_iter operands")
      }
    OP_CLEAR =>
      if b > regs || a + b > regs || a + b < a || c > 1U {
        raise bc_err("clear register range out of range")
      }
    OP_SCOPED =>
      if b > 255U || c >= BC_MAX_ENV_SLOTS {
        raise bc_err("scoped slot out of range")
      }
    OP_SET_SCOPED =>
      if b > 511U || c >= BC_MAX_ENV_SLOTS {
        raise bc_err("set_scoped slot out of range")
      }
    OP_START_GEN | OP_PAUSE | OP_PAUSE_DELEGATE | OP_AWAIT_VALUE =>
      if c < 5U || c > regs {
        raise bc_err("resumable register count out of range")
      }
    OP_UNWRAP_ITER => if c > 2U { raise bc_err("invalid unwrap_iter mode") }
    OP_NAME_VALUE =>
      if c == 1U {
        check_reg(b, regs)
      } else if c != 0U {
        raise bc_err("invalid name_value mode")
      }
    OP_ENUM_NEXT =>
      if c < 1U || c + 1U >= regs {
        raise bc_err("enum_next cursor out of range")
      }
    OP_ACQUIRE => if c < 3U || c > 4U { raise bc_err("invalid acquire kind") }
    OP_CLASS_NEW =>
      if c >= class_count {
        raise bc_err("class index out of range")
      }
    OP_CLASS_MEMBER =>
      if c >= member_count {
        raise bc_err("member index out of range")
      }
    _ => ()
  }
}

///|
/// Decode and validate a pre-compiled `CompiledScript` from its binary bytecode
/// representation in a single pass. Always raises `JsError` on truncated, version-
/// mismatched, or structurally invalid inputs without panicking.
///
/// Trust boundary: `from_bytes` enforces wire framing, index/register bounds, and
/// structural invariants (suitable for trusted build-generated bytecode such as
/// embedded web bootstraps); it does not perform full type-state verification for
/// untrusted adversarial bytecode.
pub fn CompiledScript::from_bytes(
  data : Bytes,
) -> CompiledScript raise JsError {
  if data.length() < 6 {
    raise bc_err("truncated header")
  }
  if data[0] != BC_MAGIC_0 ||
    data[1] != BC_MAGIC_1 ||
    data[2] != BC_MAGIC_2 ||
    data[3] != BC_MAGIC_3 {
    raise bc_err("bad magic header")
  }
  if data[4] != BC_VERSION {
    raise bc_err("unsupported bytecode version")
  }
  let flags = data[5]
  if (flags.to_int() & (BC_FLAG_STRICT.to_int() | BC_FLAG_HAS_NAME.to_int()).lnot()) !=
    0 {
    raise bc_err("unknown header flags")
  }
  let strict = (flags & BC_FLAG_STRICT) != b'\x00'
  let has_name = (flags & BC_FLAG_HAS_NAME) != b'\x00'
  let r : BcReader = { data, pos: 6 }

  let name = if has_name {
    let nlen = r.read_count(1)
    let nb : Array[Byte] = Array(capacity=nlen)
    for _i = 0; _i < nlen; _i = _i + 1 {
      nb.push(r.read_u8())
    }
    @parse.wtf8_to_string(nb[:])
  } else {
    ""
  }

  // Section 1: String pool
  let str_count = r.read_count(1)
  let str_count_u = i2u32(str_count)
  let total_str_bytes = r.read_count(1)
  let strs : Array[@parse.StrRange] = Array(capacity=str_count)
  let mut off = 0
  for _i = 0; _i < str_count; _i = _i + 1 {
    let slen_u = r.read_uleb()
    let slen = slen_u.reinterpret_as_int()
    if slen < 0 || slen > total_str_bytes - off {
      raise bc_err("string pool length mismatch")
    }
    strs.push({ from: i2u32(off) | 0x8000_0000U, len: slen_u })
    off = off + slen
  }
  if off != total_str_bytes {
    raise bc_err("string pool total byte mismatch")
  }
  if r.remaining() < total_str_bytes {
    raise bc_err("truncated string pool")
  }
  let extra = Array::make(total_str_bytes, b'\x00')
  let base_pos = r.pos
  for i = 0; i < total_str_bytes; i = i + 1 {
    extra[i] = r.data[base_pos + i]
  }
  r.pos = base_pos + total_str_bytes

  // Section 2: Global declarations
  let decl_count = r.read_count(2)
  let global_decls : Array[PreGlobalDecl] = Array(capacity=decl_count)
  for _i = 0; _i < decl_count; _i = _i + 1 {
    let sid = r.read_uleb()
    check_sid(sid, str_count_u)
    let df = r.read_u8()
    if df.to_int() > 3 {
      raise bc_err("invalid global decl flags")
    }
    global_decls.push({ name_sid: sid, flags: df })
  }

  // Section 3: Classes & members
  let class_count = r.read_count(1)
  let class_count_u = i2u32(class_count)
  let classes : Array[@parse.Class] = Array(capacity=class_count)
  for _i = 0; _i < class_count; _i = _i + 1 {
    let cf = r.read_u8().to_int()
    if cf > 7 {
      raise bc_err("invalid class flags")
    }
    let cname = if (cf & 1) != 0 {
      let sid = r.read_uleb()
      check_sid(sid, str_count_u)
      sid
    } else {
      NIL
    }
    let has_heritage = (cf & 2) != 0
    let ctor = if (cf & 4) != 0 { r.read_uleb() } else { NIL }
    classes.push(make_stub_class(cname, has_heritage, ctor))
  }
  let member_count = r.read_count(1)
  let member_count_u = i2u32(member_count)
  let members : Array[@parse.Member] = Array(capacity=member_count)
  for _i = 0; _i < member_count; _i = _i + 1 {
    let mf = r.read_u8().to_int()
    if mf > 63 {
      raise bc_err("invalid member flags")
    }
    let kind = match member_kind_from_u8(i2u32(mf & 7)) {
      Some(k) => k
      None => raise bc_err("invalid member kind")
    }
    let is_static = (mf & 8) != 0
    let private = (mf & 16) != 0
    let func = if (mf & 32) != 0 { r.read_uleb() } else { NIL }
    members.push(make_stub_member(kind, is_static, private, func))
  }

  // Section 4: Unit-wide shared constant pool
  let unit_const_count = r.read_count(1)
  let unit_consts : Array[PreConst] = Array(capacity=unit_const_count)
  for _k = 0; _k < unit_const_count; _k = _k + 1 {
    let tag = r.read_u8().to_int()
    match tag {
      0 => unit_consts.push(PreConst::Undefined)
      1 => unit_consts.push(PreConst::Null)
      2 => unit_consts.push(PreConst::False)
      3 => unit_consts.push(PreConst::True)
      4 => unit_consts.push(PreConst::Empty)
      5 => unit_consts.push(PreConst::Int(zigzag_decode(r.read_uleb())))
      6 => unit_consts.push(PreConst::Num(r.read_f64()))
      7 => {
        let sid = r.read_uleb()
        check_sid(sid, str_count_u)
        unit_consts.push(PreConst::Str(sid))
      }
      8 => {
        let tn = r.read_count(2)
        let cooked : Array[UInt32] = Array(capacity=tn)
        let raw : Array[UInt32] = Array(capacity=tn)
        for _j = 0; _j < tn; _j = _j + 1 {
          let cs1 = r.read_uleb()
          let cs = if cs1 == 0U {
            NIL
          } else {
            let sid = cs1 - 1U
            check_sid(sid, str_count_u)
            sid
          }
          let rs = r.read_uleb()
          check_sid(rs, str_count_u)
          cooked.push(cs)
          raw.push(rs)
        }
        unit_consts.push(PreConst::Template(cooked, raw))
      }
      _ => raise bc_err("unknown constant tag")
    }
  }

  // Section 5: Functions
  let func_count = r.read_count(4)
  if func_count < 1 {
    raise bc_err("missing top-level function")
  }
  let func_count_u = i2u32(func_count)
  for c in classes {
    if c.ctor != NIL && c.ctor >= func_count_u {
      raise bc_err("class constructor function out of range")
    }
  }
  for m in members {
    if m.func != NIL && m.func >= func_count_u {
      raise bc_err("class member function out of range")
    }
  }

  let stub_funcs : Array[@parse.Func] = Array(capacity=func_count)
  let pre_funcs : Array[PreFunc] = Array(capacity=func_count)
  let mut prev_clos = 0
  let mut est_bytes : UInt64 = 384UL +
    str_count.to_uint64() * 40UL +
    total_str_bytes.to_uint64() +
    func_count.to_uint64() * 116UL +
    class_count.to_uint64() * 44UL +
    member_count.to_uint64() * 16UL

  for _fi = 0; _fi < func_count; _fi = _fi + 1 {
    let f0 = r.read_u8().to_int()
    let f1 = r.read_u8().to_int()
    let kind = match func_kind_from_u8(i2u32(f0 & 15)) {
      Some(k) => k
      None => raise bc_err("invalid function kind")
    }
    let is_async = (f0 & 16) != 0
    let is_generator = (f0 & 32) != 0
    let f_strict = (f0 & 64) != 0
    let simple_params = (f0 & 128) != 0

    let uses_arguments = (f1 & 1) != 0
    let fname = if (f1 & 2) != 0 {
      let sid = r.read_uleb()
      check_sid(sid, str_count_u)
      sid
    } else {
      NIL
    }
    let arity = if (f1 & 128) != 0 { r.read_uleb() } else { 0U }
    let parent = if (f1 & 4) != 0 {
      let p = r.read_uleb()
      if p >= func_count_u {
        raise bc_err("function parent out of range")
      }
      p
    } else {
      NIL
    }
    let names_value = (f1 & 8) != 0
    let this_name = if (f1 & 16) != 0 {
      let sid = r.read_uleb()
      check_sid(sid, str_count_u)
      sid
    } else {
      NIL
    }
    let mapped_params : Array[UInt32] = if (f1 & 32) != 0 {
      let mpc = r.read_count(1)
      let arr : Array[UInt32] = Array(capacity=mpc)
      for _k = 0; _k < mpc; _k = _k + 1 {
        let sid = r.read_uleb()
        check_sid(sid, str_count_u)
        arr.push(sid)
      }
      arr
    } else {
      []
    }
    let leaf = if (f1 & 64) != 0 {
      let lv = r.read_uleb()
      let lop = lv & 255U
      if lop < OP_BIN || lop >= OP_BIN + 20U || (lv >> 24) != 0U {
        raise bc_err("invalid numeric leaf descriptor")
      }
      lv
    } else {
      0U
    }
    let regs = r.read_uleb()
    if regs < 5U || regs > BC_MAX_REGS {
      raise bc_err("invalid register count")
    }
    let prefix = r.read_u8()
    let prefix_i = prefix.to_int()
    if prefix_i > 8 || (prefix_i > 0 && 5U + i2u32(prefix_i) > regs) {
      raise bc_err("invalid arg prefix")
    }

    // Record shapes (capped at 32 non-index distinct keys, matching `record_literal`)
    let rec_count = r.read_count(1)
    let records : Array[Array[UInt32]] = Array(capacity=rec_count)
    for _k = 0; _k < rec_count; _k = _k + 1 {
      let kn = r.read_count(1)
      if kn == 0 || kn > 32 {
        raise bc_err("record shape key count out of range")
      }
      let keys : Array[UInt32] = Array(capacity=kn)
      for j = 0; j < kn; j = j + 1 {
        let sid = r.read_uleb()
        check_sid(sid, str_count_u)
        let sr = strs[u32i(sid)]
        let slen = sr.len.reinterpret_as_int()
        if slen > 0 && slen <= 10 {
          let b0 = extra[(sr.from & 0x7FFF_FFFFU).reinterpret_as_int()]
          if b0 >= b'0' && b0 <= b'9' {
            raise bc_err("record shape index-like key")
          }
        }
        for prev = 0; prev < j; prev = prev + 1 {
          if keys[prev] == sid {
            raise bc_err("duplicate key in record shape")
          }
        }
        keys.push(sid)
      }
      records.push(keys)
    }

    // Env shapes
    let env_count = r.read_count(1)
    let env_shapes : Array[Array[PreEnvProp]] = Array(capacity=env_count)
    for _k = 0; _k < env_count; _k = _k + 1 {
      let pn = r.read_count(3)
      if i2u32(pn) > BC_MAX_ENV_SLOTS {
        raise bc_err("env shape exceeds slot limit")
      }
      let props : Array[PreEnvProp] = Array(capacity=pn)
      for _j = 0; _j < pn; _j = _j + 1 {
        let sid = r.read_uleb()
        check_sid(sid, str_count_u)
        let slot = r.read_uleb()
        if slot >= i2u32(pn) {
          raise bc_err("env prop slot out of range")
        }
        let pf = r.read_u8()
        if pf.to_int() > 7 {
          raise bc_err("invalid env prop flags")
        }
        props.push({ name_sid: sid, slot, flags: pf })
      }
      env_shapes.push(props)
    }

    // Instructions: synthesize `prefix` leading OP_ARGs, then decode body_count
    let body_count = r.read_count(1)
    let ins_count = prefix_i + body_count
    if ins_count < 1 || body_count < 1 {
      raise bc_err("empty function bytecode")
    }
    let consts : Array[PreConst] = []
    let sites : Array[PreSite] = []
    let insns = FixedArray::make(ins_count * 4, 0U)
    for p = 0; p < prefix_i; p = p + 1 {
      let off = p * 4
      let pu = i2u32(p)
      insns[off] = OP_ARG
      insns[off + 1] = pu + 5U
      insns[off + 2] = pu
      insns[off + 3] = 0U
    }
    let mut prev_a = 0
    let mut c_undef : UInt32 = NIL
    let mut c_null : UInt32 = NIL
    let mut c_false : UInt32 = NIL
    let mut c_true : UInt32 = NIL
    let mut c_empty : UInt32 = NIL
    for k = prefix_i; k < ins_count; k = k + 1 {
      let wire_op = r.read_u8().to_int()
      if wire_op >= BC_OP_TABLE_LEN {
        raise bc_err("unknown opcode")
      }
      let desc = bc_op_desc[wire_op].to_int()
      let arity = desc & 0x0F
      let b_is_reg = (desc & 0x10) != 0
      if arity == 0x0F {
        raise bc_err("reserved opcode")
      }
      let wire_op_u = i2u32(wire_op)

      if wire_op_u >= BC_OP_LOAD_UNDEF {
        let a64 = prev_a.to_int64() + zigzag_decode(r.read_uleb()).to_int64()
        if a64 < 0L || a64 >= regs.to_int64() {
          raise bc_err("register out of range")
        }
        let a = i2u32(a64.to_int())
        prev_a = a64.to_int()
        let cidx : UInt32 = match wire_op_u {
          BC_OP_LOAD_UNDEF => {
            if c_undef == NIL {
              c_undef = push_fn_const(consts, PreConst::Undefined)
            }
            c_undef
          }
          BC_OP_LOAD_NULL => {
            if c_null == NIL {
              c_null = push_fn_const(consts, PreConst::Null)
            }
            c_null
          }
          BC_OP_LOAD_FALSE => {
            if c_false == NIL {
              c_false = push_fn_const(consts, PreConst::False)
            }
            c_false
          }
          BC_OP_LOAD_TRUE => {
            if c_true == NIL {
              c_true = push_fn_const(consts, PreConst::True)
            }
            c_true
          }
          BC_OP_LOAD_EMPTY => {
            if c_empty == NIL {
              c_empty = push_fn_const(consts, PreConst::Empty)
            }
            c_empty
          }
          BC_OP_LOAD_INT =>
            push_fn_const(consts, PreConst::Int(zigzag_decode(r.read_uleb())))
          _ => {
            let sid = r.read_uleb()
            check_sid(sid, str_count_u)
            push_fn_const(consts, PreConst::Str(sid))
          }
        }
        let off = k * 4
        insns[off] = OP_LOAD
        insns[off + 1] = a
        insns[off + 2] = cidx
        insns[off + 3] = 0U
        continue
      }

      let op_word = if wire_op_u >= BC_OP_JFCMP_BASE {
        let rel = wire_op_u - BC_OP_JFCMP_BASE + 12U
        OP_JFCMP | (rel << 24)
      } else {
        wire_op_u
      }
      let op = op_word & 255U
      let mut a : UInt32 = 0U
      let mut b_op : UInt32 = 0U
      let mut c_op : UInt32 = 0U

      if arity == 4 {
        let target64 = k.to_int64() + zigzag_decode(r.read_uleb()).to_int64()
        if target64 < 0L || target64 >= ins_count.to_int64() {
          raise bc_err("jump target out of range")
        }
        b_op = i2u32(target64.to_int())
      } else {
        if arity >= 1 {
          let a64 = prev_a.to_int64() + zigzag_decode(r.read_uleb()).to_int64()
          if a64 < 0L || a64 >= regs.to_int64() {
            raise bc_err("register out of range")
          }
          a = i2u32(a64.to_int())
          prev_a = a64.to_int()
        }
        if arity >= 2 {
          if is_jump_op(op) {
            let target64 = k.to_int64() + zigzag_decode(r.read_uleb()).to_int64()
            if target64 < 0L || target64 >= ins_count.to_int64() {
              raise bc_err("jump target out of range")
            }
            b_op = i2u32(target64.to_int())
          } else if op == OP_CLOSURE {
            let f64 = prev_clos.to_int64() +
              zigzag_decode(r.read_uleb()).to_int64()
            if f64 < 0L || f64 >= func_count.to_int64() {
              raise bc_err("closure function index out of range")
            }
            prev_clos = f64.to_int()
            b_op = i2u32(prev_clos)
          } else if op == OP_LOAD {
            let uc_idx = r.read_uleb()
            if uc_idx >= i2u32(unit_consts.length()) {
              raise bc_err("unit const index out of range")
            }
            b_op = push_fn_const(consts, unit_consts[u32i(uc_idx)])
          } else if b_is_reg {
            let b64 = a.to_int64() + zigzag_decode(r.read_uleb()).to_int64()
            if b64 < 0L || b64 >= regs.to_int64() {
              raise bc_err("register out of range")
            }
            b_op = i2u32(b64.to_int())
          } else {
            b_op = r.read_uleb()
          }
        }
        if arity >= 3 {
          if op == OP_GET || op == OP_PUT {
            let key_sid = r.read_uleb()
            check_sid(key_sid, str_count_u)
            c_op = i2u32(sites.length())
            sites.push({ key_sid, scratch: b'\x00', parameter: b'\x00' })
          } else if op == OP_INVOKE {
            let key_sid = r.read_uleb()
            check_sid(key_sid, str_count_u)
            let scr64 = a.to_int64() + zigzag_decode(r.read_uleb()).to_int64()
            if scr64 < 0L || scr64 > 255L {
              raise bc_err("invoke scratch out of range")
            }
            let param = r.read_u8()
            c_op = i2u32(sites.length())
            sites.push({
              key_sid,
              scratch: scr64.to_int().to_byte(),
              parameter: param,
            })
          } else if has_rhs_c(op) {
            c_op = decode_rhs(
              r.read_uleb64(),
              op == OP_JFCMP,
              regs,
              unit_consts,
              consts,
            )
          } else {
            c_op = r.read_uleb()
          }
        }
      }
      validate_instruction(
        op,
        a,
        b_op,
        c_op,
        regs,
        str_count_u,
        class_count_u,
        member_count_u,
        records,
        env_shapes,
        sites,
      )
      let off = k * 4
      insns[off] = op_word
      insns[off + 1] = a
      insns[off + 2] = b_op
      insns[off + 3] = c_op
    }

    // Verify execution cannot fall off the end of the function's bytecode.
    let last_op = insns[(ins_count - 1) * 4] & 255U
    if last_op != OP_RET && last_op != OP_RAISE && last_op != OP_JMP {
      raise bc_err("unterminated function bytecode")
    }

    stub_funcs.push(
      make_stub_func(
        fname,
        kind,
        is_async,
        is_generator,
        f_strict,
        simple_params,
        uses_arguments,
        arity,
        parent,
      ),
    )
    est_bytes = est_bytes +
      ins_count.to_uint64() * 8UL +
      consts.length().to_uint64() * 8UL +
      sites.length().to_uint64() * 16UL
    pre_funcs.push({
      regs,
      prefix,
      leaf,
      names_value,
      this_name,
      mapped_params,
      consts,
      sites,
      records,
      env_shapes,
      ins_count,
      insns,
    })
  }
  if r.pos != data.length() {
    raise bc_err("trailing bytes after bytecode")
  }
  // Reject cycles in function parent chains (prevents infinite loops in super/eval lookup).
  let color = FixedArray::make(func_count, b'\x00')
  for start = 0; start < func_count; start = start + 1 {
    if color[start] != b'\x00' {
      continue
    }
    let mut cur = start
    while cur >= 0 {
      if color[cur] == b'\x01' {
        raise bc_err("cycle in function parent chain")
      }
      if color[cur] == b'\x02' {
        break
      }
      color[cur] = b'\x01'
      let p = stub_funcs[cur].parent
      cur = if p == NIL { -1 } else { u32i(p) }
    }
    let mut mark = start
    while mark >= 0 && color[mark] == b'\x01' {
      color[mark] = b'\x02'
      let p = stub_funcs[mark].parent
      mark = if p == NIL { -1 } else { u32i(p) }
    }
  }
  let stub = make_stub_program(
    strict,
    strs,
    extra,
    stub_funcs,
    classes,
    members,
  )
  let unit : PreCompiledUnit = {
    stub,
    global_decls,
    funcs: pre_funcs,
    est_bytes,
  }
  { precompiled: unit, name }
}

// ============================================================================
// Runtime Linking & Lazy Per-Function Bytecode Materialization
// ============================================================================

///|
fn Runtime::eval_compiled(
  self : Runtime,
  script : CompiledScript,
) -> Value raise Throw {
  let first = self.link_precompiled(script.precompiled, script.name)
  let index = self.funcs[u32i(first)].unit
  self.check_precompiled_global_declarations(index, script.precompiled)
  let env = self.realms[u32i(self.realm)].lexical
  let f = self.closure(first, env)
  self.call_open(f, self.global(), [])
}

///|
fn Runtime::link_precompiled(
  self : Runtime,
  pre : PreCompiledUnit,
  name : String,
) -> UInt32 raise Throw {
  let syntax_bytes = pre.est_bytes
  if self.live_bytes + self.debt + syntax_bytes > self.heap_limit {
    if self.no_gc == 0U {
      self.collect()
    }
    if self.live_bytes + self.debt + syntax_bytes > self.heap_limit {
      self.terminated = true
      self.termination_reason = "JavaScript heap limit exceeded"
      raise self.range_error("JavaScript heap limit exceeded")
    }
  }
  let tree = pre.stub
  let first = i2u32(self.funcs.length())
  let unit = i2u32(self.units.length())
  let nstrs = tree.strs.length()
  let names : Array[Value] = Array(capacity=nstrs)
  let keys : Array[Key] = Array(capacity=nstrs)
  let bindings : Array[NameIC] = Array(capacity=nstrs)
  for i = 0; i < nstrs; i = i + 1 {
    let iu = i.to_uint64()
    names.push({ bits: UNMADE | iu })
    keys.push({ bits: UNMADE | iu })
    bindings.push(NameIC::empty())
  }
  for i = 0; i < tree.funcs.length(); i = i + 1 {
    let f = tree.funcs[i]
    let pf = pre.funcs[i]
    let ctor = i != 0 &&
      !f.is_async &&
      !f.is_generator &&
      (
        f.kind == @parse.FuncKind::Normal ||
        f.kind == @parse.FuncKind::ClassConstructor ||
        f.kind == @parse.FuncKind::DerivedConstructor
      )
    self.funcs.push({
      unit,
      index: i2u32(i),
      start: NIL,
      regs: 0U,
      ctor,
      strict: f.strict,
      kind: f.kind,
      generator: f.is_generator,
      async_fn: f.is_async,
      prefix: b'\x00',
      leaf: 0U,
      first_site: 0U,
      names_value: pf.names_value,
      this_name: pf.this_name,
    })
  }
  self.charge_syntax(syntax_bytes)
  self.units.push({
    shared_params: Map([]),
    realm: self.realm,
    tree,
    precompiled: Some(pre),
    name,
    referrer: None,
    first,
    names,
    keys,
    bindings,
    lines: [],
    loc_cache: Map([]),
    origin: "",
  })
  first
}

///|
fn Runtime::check_precompiled_global_declarations(
  self : Runtime,
  unit : UInt32,
  pre : PreCompiledUnit,
) -> Unit raise Throw {
  if pre.global_decls.is_empty() {
    return
  }
  let global = self.global()
  let lexical = self.realms[u32i(self.realm)].lexical
  let hoisted_keys : Array[Key] = []
  for d in pre.global_decls {
    let key = self.unit_key(unit, d.name_sid)
    if self.find_prop(self.shape_of(lexical.ix()), key) != NIL {
      raise self.redeclared(key)
    }
    let variable = (d.flags.to_int() & 1) != 0
    let hoisted = (d.flags.to_int() & 2) != 0
    if hoisted {
      hoisted_keys.push(key)
    }
    match self.get_own(global.ix(), key) {
      Some(desc) =>
        if (desc.flags & CONFIGURABLE) == 0U {
          if !variable {
            raise self.redeclared(key)
          }
          if hoisted &&
            (desc.flags & (WRITABLE | ENUMERABLE)) != (WRITABLE | ENUMERABLE) {
            raise self.type_error("Cannot declare global function")
          }
        }
      None =>
        if variable && !self.is_extensible(global.ix()) {
          raise self.type_error("Global object is not extensible")
        }
    }
  }
  for key in hoisted_keys {
    match self.get_own(global.ix(), key) {
      Some(desc) =>
        if (desc.flags & CONFIGURABLE) != 0U {
          self.define_flags(global, key, val_undefined, WRITABLE | ENUMERABLE)
        }
      None => ()
    }
  }
}

///|
fn Runtime::scope_shape_from_def(
  self : Runtime,
  unit : UInt32,
  env_props : Array[PreEnvProp],
) -> UInt32 {
  let props : Array[Prop] = Array(capacity=env_props.length())
  for i = 0; i < env_props.length(); i = i + 1 {
    let ep = env_props[i]
    props.push({
      key: self.unit_key(unit, ep.name_sid).bits,
      slot: ep.slot,
      flags: ep.flags.to_uint(),
    })
  }
  self.build_env_shape(props)
}

///|
fn Runtime::compile_precompiled(
  self : Runtime,
  number : UInt32,
  pre : PreCompiledUnit,
) -> Unit raise Throw {
  let info = self.funcs[u32i(number)]
  let unit = info.unit
  let u = self.units[u32i(unit)]
  let pf = pre.funcs[u32i(info.index)]

  let origin = i2u32(self.code.length())
  let const_base = i2u32(self.consts.length())
  let site_base = i2u32(self.sites.length())
  let first = u.first

  // 1. Materialize constants (check string limits before committing).
  let values : Array[Value] = Array(capacity=pf.consts.length())
  for i = 0; i < pf.consts.length(); i = i + 1 {
    match pf.consts[i] {
      PreConst::Undefined => values.push(val_undefined)
      PreConst::Null => values.push(val_null)
      PreConst::False => values.push(val_false)
      PreConst::True => values.push(val_true)
      PreConst::Empty => values.push(val_empty)
      PreConst::Int(n) => values.push(Value::int(n))
      PreConst::Num(d) => values.push(Value::double(d))
      PreConst::Str(sid) => {
        self.check_wtf8_str_len(u.tree.str(sid))
        values.push(self.unit_name(unit, sid))
      }
      PreConst::Template(cooked, raw) =>
        values.push(self.template_object_from_sids(unit, cooked[:], raw[:]))
    }
  }

  // 2. Materialize inline-cache sites.
  let sites : Array[Site] = Array(capacity=pf.sites.length())
  for i = 0; i < pf.sites.length(); i = i + 1 {
    let ps = pf.sites[i]
    let st = Site::new(self.unit_key(unit, ps.key_sid))
    st.scratch = ps.scratch
    st.parameter = ps.parameter
    sites.push(st)
  }

  // 3. Pass 1: compute exact word offset of every instruction after relocation.
  // Jump ops, OP_RECORD, and OP_ENV always emit wide (4 words) so Pass 1 is single-shot.
  let n = pf.ins_count
  let word_off = FixedArray::make(n, 0U)
  let mut cur_w : UInt32 = 0U
  for i = 0; i < n; i = i + 1 {
    word_off[i] = cur_w
    let off = i * 4
    let op_word = pf.insns[off]
    let op = op_word & 255U
    let a = pf.insns[off + 1]
    let b = pf.insns[off + 2]
    let c = pf.insns[off + 3]
    let wide = if is_jump_op(op) ||
      op == OP_RECORD ||
      op == OP_ENV ||
      op >= 128U {
      true
    } else if op == OP_LOAD {
      let cn = b + const_base
      (a | (cn & 255U) | (cn >> 8)) >= 256U
    } else if op == OP_CLOSURE {
      (a | (b + first)) >= 256U
    } else if op >= OP_BIN && op < OP_UN {
      let c2 = if c >= RHS_CONST && c < 0x8000_0000U {
        RHS_CONST | ((c & RHS_CONST.lnot()) + const_base)
      } else {
        c
      }
      (a | b | c2) >= 256U
    } else {
      (a | b | c) >= 256U
    }
    cur_w = cur_w + (if wide { 4U } else { 1U })
  }

  // 4. Pass 2: emit relocated bytecode words directly into self.code.
  let emitted_words = cur_w
  for i = 0; i < n; i = i + 1 {
    let off = i * 4
    let op_word = pf.insns[off]
    let op = op_word & 255U
    let a = pf.insns[off + 1]
    let mut b = pf.insns[off + 2]
    let mut c = pf.insns[off + 3]
    let force_wide = is_jump_op(op) || op == OP_RECORD || op == OP_ENV
    if is_jump_op(op) {
      b = origin + word_off[u32i(b)]
      if has_rhs_c(op) && c >= RHS_CONST && c < 0x8000_0000U {
        c = RHS_CONST | ((c & RHS_CONST.lnot()) + const_base)
      }
    } else if op == OP_RECORD {
      b = self.literal_shape_from_keys(unit, pf.records[u32i(b)][:])
    } else if op == OP_ENV {
      b = self.scope_shape_from_def(unit, pf.env_shapes[u32i(b)])
    } else if op == OP_LOAD {
      let cn = b + const_base
      b = cn & 255U
      c = cn >> 8
    } else if op == OP_CLOSURE {
      b = b + first
    } else if op >= OP_BIN && op < OP_UN {
      if c >= RHS_CONST && c < 0x8000_0000U {
        c = RHS_CONST | ((c & RHS_CONST.lnot()) + const_base)
      }
    }
    if !force_wide && op < 128U && (a | b | c) < 256U {
      self.code.push(op_word | (a << 8) | (b << 16) | (c << 24))
    } else {
      let head_word = if op >= 128U && op < 256U {
        OP_RARE | 128U | (op << 8)
      } else {
        op_word | 128U
      }
      self.code.push(head_word)
      self.code.push(a)
      self.code.push(b)
      self.code.push(c)
    }
  }

  for i = 0; i < sites.length(); i = i + 1 {
    self.sites.push(sites[i])
  }
  for i = 0; i < values.length(); i = i + 1 {
    self.consts.push(values[i])
  }
  if !pf.mapped_params.is_empty() {
    u.shared_params.set(info.index, pf.mapped_params)
  }
  info.leaf = pf.leaf
  info.prefix = pf.prefix
  info.first_site = site_base
  info.start = origin
  info.regs = pf.regs
  self.charge_metadata(
    emitted_words.to_uint64() * 4UL +
    sites.length().to_uint64() * 64UL +
    values.length().to_uint64() * 8UL,
  )
}
