// Target 2 — `MSBC` v1 Bytecode Decoder & Execution Fuzzer (`CompiledScript::from_bytes`, >= 25,000 cases).
// Combines:
//  1) Surgical 1-2 byte mutations on valid compiled MSBC v1 blobs (high pass rate into VM!)
//  2) Framing-valid adversarial MSBC v1 synthesizer (cyclic parent pointers, random opcodes/operands,
//     extreme counts/indices, template/env/record/class/generator/leaf combinations!)
//  3) Multi-byte mutations + ULEB128/zigzag extremes + truncations + splices
//  4) Pure random bytes & crafted magic headers
// Whenever `from_bytes` returns Ok(script), ALSO executes it under tight SandboxLimits!

///|
let msbc_op_desc : Bytes = b"\x12\x02\x13\x13\x13\x13\x13\x13\x13\x13\x13\x13\x13\x13\x13\x13\x13\x13\x13\x13\x13\x13\x13\x13\x13\x04\x02\x02\x02\x02\x13\x13\x13\x13\x13\x01\x03\x12\x12\x13\x02\x13\x13\x01\x02\x02\x02\x02\x01\x03\x03\x03\x01\x03\x02\x00\x12\x13\x12\x13\x12\x12\x13\x12\x01\x13\x12\x13\x01\x13\x13\x02\x03\x13\x03\x03\x12\x02\x13\x02\x01\x03\x03\x03\x03\x03\x13\x13\x02\x13\x13\x02\x13\x13\x12\x01\x03\x13\x13\x13\x13\x13\x01\x12\x12\x12\x13\x00\x01\x13\x01\x03\x01\x03\x13\x13\x03\x03\x03\x03\x13\x12\x12\x02\x12\x13\x0f\x0f\x13\x13\x01\x13\x02\x0f\x0f\x0f\x0f\x0f\x0f\x0f\x03\x03\x03\x03\x03\x03\x03\x03\x0f\x0f\x01\x01\x01\x01\x01\x02\x02"

///|
let msbc_seed_sources : ReadOnlyArray[String] = [
  "1 + 2 * 3;",
  "function f(a, b = a + 1, ...r) { return [a, b, r, arguments.length]; } f(1, undefined, 3, 4);",
  "let x = 1; const c = () => { x += 1; return x; }; c() + c();",
  "class A { #p = 10; static #s = 20; m() { return this.#p; } } class B extends A { m() { return super.m() + 1; } } new B().m();",
  "async function af(x) { try { return await Promise.resolve(x + 1); } finally { x += 2; } } af(5);",
  "function* g() { try { yield 1; yield* [2, 3]; } finally { yield 4; } } [...g()];",
  "const tag = (s, ...v) => s.raw.join(',') + ':' + v.join(','); tag`a\\nb${1}c${2}`;",
  "/(a+)(?<g>b+)/gi.exec('aabbb');",
  "const a = 12345678901234567890n + 1n; a << 4n;",
  "try { throw new TypeError('e'); } catch (e) { e.message; } finally { 1; }",
  "for (const [k, v] of Object.entries({ a: 1, b: 2 })) { k + v; }",
  "for (const k in { x: 1, y: 2 }) { k; }",
  "{ using s = new DisposableStack(); s.defer(() => {}); }",
  "switch (2) { case 1: 'a'; break; case 2: 'b'; break; default: 'c'; }",
  "let a0=0,a1=1,a2=2,a3=3,a4=4,a5=5,a6=6,a7=7,a8=8,a9=9; let o={k0:a0,k1:a1,k2:a2,k3:a3,k4:a4,k5:a5,k6:a6,k7:a7,k8:a8,k9:a9}; o.k0+o.k9;",
  "const fn = (function outer(x){ return function mid(y){ return function inner(z){ return x+y+z; }; }; })(1)(2); fn(3);",
  "function leaf(a, b) { return a + b; } leaf(3, 4);",
]

///|
fn build_msbc_corpus() -> Array[Bytes] {
  let out : Array[Bytes] = []
  for i = 0; i < msbc_seed_sources.length(); i = i + 1 {
    let src = msbc_seed_sources[i]
    let compiled = try {
      Some(@js.compile_script(src, name="seed\{i}.js"))
    } catch {
      @js.JsError(..) => None
    }
    match compiled {
      Some(c) => out.push(c.to_bytes())
      None => ()
    }
  }
  // Wide register script (> 260 locals)
  let sb = StringBuilder()
  for i = 0; i < 270; i = i + 1 {
    sb.write_string("let v\{i}=\{i};")
  }
  sb.write_string("v0+v269;")
  let wide = try {
    Some(@js.compile_script(sb.to_string(), name="wide.js"))
  } catch {
    @js.JsError(..) => None
  }
  match wide {
    Some(c) => out.push(c.to_bytes())
    None => ()
  }
  out
}

///|
/// Synthesize a structurally well-framed MSBC v1 blob with adversarial bytecode,
/// optional cyclic function parent pointers, weird leaf flags, classes, env shapes,
/// and arbitrary valid-index opcode sequences so `from_bytes` accepts and EXECUTES it!
fn synth_adversarial_msbc(rng : Rng) -> Bytes {
  let out : Array[Byte] = [b'M', b'S', b'B', b'C', b'\x01']
  let strict_flag = if rng.next_bool() { 1 } else { 0 }
  out.push(strict_flag.to_byte())

  // Section 1: String pool (4 strings: "a", "b", "x", "0")
  let str_count = 4
  write_uleb32(out, 4U)
  write_uleb32(out, 4U)
  for _i = 0; _i < str_count; _i = _i + 1 {
    write_uleb32(out, 1U)
  }
  out.push(b'a')
  out.push(b'b')
  out.push(b'x')
  out.push(b'0')

  // Section 2: Global declarations (0..2)
  let decl_n = rng.next_range(0, 2)
  write_uleb32(out, decl_n.reinterpret_as_uint())
  for i = 0; i < decl_n; i = i + 1 {
    write_uleb32(out, i.reinterpret_as_uint())
    out.push(rng.next_range(0, 3).to_byte())
  }

  // Section 3: Classes (0..2) and Members (0..2)
  let func_count = rng.next_range(1, 3)
  let cls_n = rng.next_range(0, 2)
  write_uleb32(out, cls_n.reinterpret_as_uint())
  for _i = 0; _i < cls_n; _i = _i + 1 {
    let has_name = rng.next_bool()
    let has_her = rng.next_bool()
    let has_ctor = rng.next_bool()
    let cf = (if has_name { 1 } else { 0 }) |
      (if has_her { 2 } else { 0 }) |
      (if has_ctor { 4 } else { 0 })
    out.push(cf.to_byte())
    if has_name { write_uleb32(out, rng.next_int(str_count).reinterpret_as_uint()) }
    if has_ctor { write_uleb32(out, rng.next_int(func_count).reinterpret_as_uint()) }
  }
  let mem_n = rng.next_range(0, 2)
  write_uleb32(out, mem_n.reinterpret_as_uint())
  for _i = 0; _i < mem_n; _i = _i + 1 {
    let kind = rng.next_range(0, 4)
    let is_st = if rng.next_bool() { 8 } else { 0 }
    let is_pr = if rng.next_bool() { 16 } else { 0 }
    let has_fn = rng.next_bool()
    let mf = kind | is_st | is_pr | (if has_fn { 32 } else { 0 })
    out.push(mf.to_byte())
    if has_fn { write_uleb32(out, rng.next_int(func_count).reinterpret_as_uint()) }
  }

  // Section 4: Unit-wide const pool (3 consts: Int, Num, Str)
  let const_n = 3
  write_uleb32(out, 3U)
  out.push(b'\x05')
  write_uleb32(out, zigzag32(rng.next_range(-100, 100)))
  out.push(b'\x06')
  // f64 1.5 LE
  out.push(b'\x00'); out.push(b'\x00'); out.push(b'\x00'); out.push(b'\x00')
  out.push(b'\x00'); out.push(b'\x00'); out.push(b'\xF8'); out.push(b'\x3F')
  out.push(b'\x07')
  write_uleb32(out, 0U)

  // Section 5: Functions
  write_uleb32(out, func_count.reinterpret_as_uint())
  let mut prev_clos = 0
  for fi = 0; fi < func_count; fi = fi + 1 {
    let fkind = if fi == 0 { 0 } else { rng.next_range(0, 6) }
    let is_async = if fi > 0 && rng.chance(1, 3) { 16 } else { 0 }
    let is_gen = if fi > 0 && rng.chance(1, 3) { 32 } else { 0 }
    let f0 = fkind | is_async | is_gen | (if rng.next_bool() { 64 } else { 0 }) | 128
    // Optionally inject cyclic parent pointers (parent == fi or parent == (fi + 1) % func_count)!
    let set_parent = rng.chance(1, 3)
    let set_leaf = fi > 0 && rng.chance(1, 4)
    let f1 = (if set_parent { 4 } else { 0 }) | (if set_leaf { 64 } else { 0 })
    out.push(f0.to_byte())
    out.push(f1.to_byte())
    if set_parent {
      let p = if rng.next_bool() { fi } else { (fi + 1) % func_count }
      write_uleb32(out, p.reinterpret_as_uint())
    }
    if set_leaf {
      // OP_BIN is 2; leaf descriptor has op in 2..21, reg indices in bytes 1..2
      let lv = rng.next_range(2, 21).reinterpret_as_uint() |
        (rng.next_range(0, 3).reinterpret_as_uint() << 8) |
        (rng.next_range(0, 3).reinterpret_as_uint() << 16)
      write_uleb32(out, lv)
    }
    let regs = rng.next_range(6, 16)
    write_uleb32(out, regs.reinterpret_as_uint())
    out.push(b'\x00') // prefix = 0

    // 1 record shape
    write_uleb32(out, 1U)
    write_uleb32(out, 1U)
    write_uleb32(out, 0U)

    // 1 env shape
    write_uleb32(out, 1U)
    write_uleb32(out, 1U)
    write_uleb32(out, 0U)
    write_uleb32(out, 0U)
    out.push(b'\x07') // PLAIN

    // Instruction stream (4..18 instructions, ending with OP_RET=43)
    let ins_n = rng.next_range(4, 18)
    write_uleb32(out, ins_n.reinterpret_as_uint())
    let mut prev_a = 0
    for k = 0; k < ins_n; k = k + 1 {
      let wire_op = if k == ins_n - 1 {
        43 // OP_RET
      } else if k == 0 && rng.chance(1, 3) {
        // Seed register with big int (exercises non-object register checks!)
        155 // BC_OP_LOAD_INT
      } else if k == 1 && func_count > 1 && rng.chance(1, 3) {
        40 // OP_CLOSURE
      } else {
        // Pick a valid wire op from 0..156 where desc != 0x0F
        let mut candidate = rng.next_int(157)
        if msbc_op_desc[candidate].to_int() == 0x0F {
          candidate = rng.next_int(126)
        }
        // Avoid ops whose extra table/flag requirements reject immediately when empty
        if candidate == 128 && cls_n == 0 {
          candidate = 155
        } else if candidate == 129 && mem_n == 0 {
          candidate = 155
        }
        candidate
      }
      out.push(wire_op.to_byte())
      let desc = msbc_op_desc[wire_op].to_int()
      let arity = desc & 0x0F
      let b_is_reg = (desc & 0x10) != 0
      let is_jmp = (wire_op >= 25 && wire_op <= 29) ||
        wire_op == 54 ||
        wire_op == 77 ||
        wire_op == 117 ||
        (wire_op >= 140 && wire_op <= 147)
      let has_rhs = (wire_op >= 2 && wire_op <= 23) ||
        wire_op == 117 ||
        (wire_op >= 140 && wire_op <= 147)

      if arity == 4 {
        // OP_JMP (25): relative target
        let tgt = rng.next_int(ins_n)
        write_uleb32(out, zigzag32(tgt - k))
      } else {
        let a_i = if arity >= 1 {
          let r = if wire_op == 74 {
            // OP_CLEAR: a + b <= regs
            rng.next_int(regs - 1)
          } else if wire_op == 79 || wire_op == 80 || wire_op == 122 {
            // OP_FINALLY / OP_RESUME / OP_SUPPRESS: a + 5 <= regs
            rng.next_int(regs - 5)
          } else {
            rng.next_int(regs)
          }
          write_uleb32(out, zigzag32(r - prev_a))
          prev_a = r
          r
        } else {
          0
        }
        if arity >= 2 {
          if is_jmp {
            let tgt = rng.next_int(ins_n)
            write_uleb32(out, zigzag32(tgt - k))
          } else if wire_op == 40 {
            // OP_CLOSURE
            let fn_i = rng.next_int(func_count)
            write_uleb32(out, zigzag32(fn_i - prev_clos))
            prev_clos = fn_i
          } else if wire_op == 1 {
            // OP_LOAD (unit const idx)
            write_uleb32(out, rng.next_int(const_n).reinterpret_as_uint())
          } else if wire_op == 155 {
            // BC_OP_LOAD_INT (include huge ints like 9999999 that exceed heap/shape bounds!)
            let iv = if rng.chance(1, 3) {
              rng.pick_ro([0, -1, 999999, 100000000, 0x7FFF_FFFF, -2147483648])
            } else {
              rng.next_range(-100, 100)
            }
            write_uleb32(out, zigzag32(iv))
          } else if wire_op == 156 {
            // BC_OP_LOAD_STR
            write_uleb32(out, rng.next_int(str_count).reinterpret_as_uint())
          } else if wire_op == 116 || wire_op == 84 {
            // OP_RECORD / OP_ENV -> index 0
            write_uleb32(out, 0U)
          } else if wire_op == 74 {
            // OP_CLEAR: b <= regs - a
            write_uleb32(out, rng.next_range(0, regs - a_i).reinterpret_as_uint())
          } else if wire_op == 36 {
            // OP_ARRAY: b = count (0..2)
            write_uleb32(out, rng.next_range(0, 2).reinterpret_as_uint())
          } else if wire_op == 44 || wire_op == 123 {
            // OP_RAISE / OP_SUPER_BASE: b <= 1
            write_uleb32(out, rng.next_range(0, 1).reinterpret_as_uint())
          } else if wire_op == 47 {
            // OP_SCOPE: b <= 3
            write_uleb32(out, rng.next_range(0, 3).reinterpret_as_uint())
          } else if wire_op == 49 || wire_op == 50 || wire_op == 51 || wire_op == 71 || wire_op == 75 || wire_op == 85 || wire_op == 88 || wire_op == 91 || wire_op == 119 || wire_op == 132 {
            // sid in b
            write_uleb32(out, rng.next_int(str_count).reinterpret_as_uint())
          } else if wire_op == 82 || wire_op == 83 {
            // OP_SCOPED / OP_SET_SCOPED: depth b
            write_uleb32(out, rng.next_range(0, 3).reinterpret_as_uint())
          } else if wire_op == 72 {
            // OP_CLOSE_ITER: reg b
            write_uleb32(out, rng.next_int(regs).reinterpret_as_uint())
          } else if b_is_reg {
            let b_i = if wire_op == 41 || wire_op == 42 || wire_op == 78 || wire_op == 115 {
              // OP_CALL / OP_NEW / OP_DIRECT / OP_BARE_CALL: b + 2 + c <= regs
              rng.next_int(regs - 3)
            } else if wire_op == 86 || wire_op == 87 || wire_op == 69 || wire_op == 70 || wire_op == 121 || wire_op == 125 || wire_op == 131 {
              // b + 1 < regs
              rng.next_int(regs - 2)
            } else {
              rng.next_int(regs)
            }
            write_uleb32(out, zigzag32(b_i - a_i))
          } else {
            write_uleb32(out, rng.next_range(0, 2).reinterpret_as_uint())
          }
        }
        if arity >= 3 {
          if wire_op == 30 || wire_op == 31 {
            // OP_GET / OP_PUT: inline key_sid
            write_uleb32(out, rng.next_int(str_count).reinterpret_as_uint())
          } else if wire_op == 114 {
            // OP_INVOKE: key_sid, zigzag(scr - a), param_u8
            write_uleb32(out, rng.next_int(str_count).reinterpret_as_uint())
            let scr = rng.next_int(regs - 3)
            write_uleb32(out, zigzag32(scr - a_i))
            out.push(0)
          } else if has_rhs {
            let enc : UInt32 = match rng.next_int(3) {
              0 => (rng.next_int(regs).reinterpret_as_uint() << 2)
              1 => (rng.next_range(0, 20).reinterpret_as_uint() << 2) | 1U
              _ => (rng.next_int(const_n).reinterpret_as_uint() << 2) | 2U
            }
            write_uleb32(out, enc)
          } else {
            let c_u = match wire_op {
              24 => rng.next_range(0, 6).reinterpret_as_uint() // OP_UN
              36 => rng.next_range(0, regs - 3).reinterpret_as_uint() // OP_ARRAY
              41 | 42 | 78 | 115 => rng.next_range(0, 1).reinterpret_as_uint() // calls
              49 => rng.next_range(0, 4).reinterpret_as_uint() // OP_DECLARE
              50 | 51 => rng.next_range(0, 3).reinterpret_as_uint() // OP_READ/WRITE
              53 | 67 | 72 | 74 | 89 | 118 => rng.next_range(0, 1).reinterpret_as_uint()
              57 => rng.next_range(0, 3).reinterpret_as_uint() // OP_NEXT
              75 | 85 => 0U // OP_TOP/SET_TOP
              81 => rng.next_range(0, 3).reinterpret_as_uint() // OP_EXIT
              82 | 83 => rng.next_range(0, 2).reinterpret_as_uint() // OP_SCOPED/SET_SCOPED
              84 => rng.next_range(0, 3).reinterpret_as_uint() // OP_ENV
              96 | 97 | 98 | 101 => rng.next_range(5, regs).reinterpret_as_uint() // gen/await
              100 => rng.next_range(0, 2).reinterpret_as_uint() // OP_UNWRAP_ITER
              106 => rng.next_int(regs - 2).reinterpret_as_uint() // OP_ASYNC_DELEGATE
              111 => 0U // OP_NAME_VALUE
              113 => rng.next_range(1, regs - 2).reinterpret_as_uint() // OP_ENUM_NEXT
              116 => rng.next_range(0, regs - 2).reinterpret_as_uint() // OP_RECORD
              119 => rng.next_int(str_count).reinterpret_as_uint() // OP_REGEXP_LITERAL
              120 => rng.next_range(3, 4).reinterpret_as_uint() // OP_ACQUIRE
              128 => rng.next_int(cls_n).reinterpret_as_uint() // OP_CLASS_NEW
              129 => rng.next_int(mem_n).reinterpret_as_uint() // OP_CLASS_MEMBER
              _ => rng.next_int(regs).reinterpret_as_uint()
            }
            write_uleb32(out, c_u)
          }
        }
      }
    }
  }
  Bytes::from_array(out)
}

///|
fn gen_crafted_msbc(rng : Rng) -> Bytes {
  let out : Array[Byte] = [b'M', b'S', b'B', b'C', b'\x01']
  let flag = if rng.chance(3, 4) {
    rng.pick_ro([b'\x00', b'\x01', b'\x04', b'\x05'])
  } else {
    rng.next_byte()
  }
  out.push(flag)
  let payload_len = rng.next_range(0, 512)
  for _i = 0; _i < payload_len; _i = _i + 1 {
    let r = rng.next_int(10)
    if r < 3 {
      let vi = rng.pick_ro(interesting_varints)
      for j = 0; j < vi.length(); j = j + 1 { out.push(vi[j]) }
    } else if r < 6 {
      out.push(
        rng.pick_ro([
          b'\x00', b'\x01', b'\x19', b'\x37', b'\x6B', b'\x7E', b'\x7F', b'\x80',
          b'\x84', b'\x85', b'\x8B', b'\x8C', b'\x93', b'\x94', b'\x95', b'\x96',
          b'\x9C', b'\x9D', b'\xFE', b'\xFF',
        ]),
      )
    } else {
      out.push(rng.next_byte())
    }
  }
  Bytes::from_array(out)
}

///|
fn target2_generate(rng : Rng, corpus : Array[Bytes]) -> Bytes {
  let kind = rng.next_int(100)
  if kind < 35 {
    // Surgical 1-2 byte mutations on valid MSBC blobs (preserves framing!)
    let b1 = corpus[rng.next_int(corpus.length())]
    Bytes::from_array(mutate_bytes_surgical(rng, b1, 6))
  } else if kind < 65 {
    // Valid-framing adversarial MSBC bytecode synthesizer (cyclic parents, random opcodes!)
    let base = synth_adversarial_msbc(rng)
    if rng.chance(1, 4) {
      Bytes::from_array(mutate_bytes_surgical(rng, base, 6))
    } else {
      base
    }
  } else if kind < 88 {
    // Aggressive multi-byte / varint / truncation / splice mutations
    let b1 = corpus[rng.next_int(corpus.length())]
    let b2 = corpus[rng.next_int(corpus.length())]
    let min_off = if rng.chance(4, 5) { 5 } else { 0 }
    Bytes::from_array(mutate_bytes_generic(rng, b1, b2, min_off))
  } else if kind < 95 {
    gen_crafted_msbc(rng)
  } else {
    let len = rng.next_range(0, 1024)
    let arr : Array[Byte] = Array(capacity=len)
    for _i = 0; _i < len; _i = _i + 1 { arr.push(rng.next_byte()) }
    Bytes::from_array(arr)
  }
}

///|
fn target2_run_case(
  master_seed : UInt64,
  case_idx : Int,
  corpus : Array[Bytes],
) -> (Bool, Bool, UInt64, Bytes) {
  let rng = Rng::for_case(master_seed, 2, case_idx)
  let blob = target2_generate(rng, corpus)
  let t0 = fuzz_now_ns()
  let decoded = try {
    Some(@js.CompiledScript::from_bytes(blob))
  } catch {
    @js.JsError(..) => None
  }
  let mut exec_ok = false
  match decoded {
    Some(script) => {
      if (case_idx & 7) == 0 {
        let _ = script.to_bytes()
      }
      let rt = @js.Runtime::new(limits=target1_limits())
      exec_ok = try {
        let _ = rt.run_compiled(script)
        true
      } catch {
        @js.JsError(..) => false
      }
      rt.dispose()
    }
    None => ()
  }
  let elapsed_ns = fuzz_now_ns() - t0
  (decoded is Some(_), exec_ok, elapsed_ns, blob)
}
