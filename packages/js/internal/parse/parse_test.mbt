// Ported from .upstream/blood-browser/pkg/engine/js/parser_tests.blood,
// parser_lazy_tests.blood, and parser_arena_tests.blood, plus MoonBit UTF-16/WTF-8 tests.

///|
fn script(text : String) -> @parse.Program raise @parse.SyntaxError {
  @parse.parse_str(text, @parse.Goal::Script, @parse.Options::default())
}

///|
fn rejects(text : String) -> Bool {
  try {
    ignore(script(text))
    false
  } catch {
    @parse.SyntaxError(..) => true
  }
}

///|
fn rejects_with(
  text : String,
  goal : @parse.Goal,
  options : @parse.Options,
) -> Bool {
  try {
    ignore(@parse.parse_str(text, goal, options))
    false
  } catch {
    @parse.SyntaxError(..) => true
  }
}

///|
test "hoists functions, captures lexicals and records TDZ" {
  let a = script("f(); let x = 1; function f(){return () => x}")
  assert_eq(a.funcs.length(), 3)
  assert_eq(a.list(a.body).length(), 3)
  assert_eq(a.list(a.scopes[0].hoisted).length(), 1)
  assert_eq(a.refs[0].binding, a.refs[2].binding)
  assert_true(a.refs[3].tdz)
  assert_true(a.bindings[a.refs[3].binding.reinterpret_as_int()].captured)
}

///|
test "ordinary statements, patterns, templates and ASI" {
  let p = script(
    "async function f(a, {x=2}){outer:for(let i=0;i<a;i++){if (x) continue outer; else break} try {return await /a/.test(x)} catch(e){throw e} finally {debugger}}",
  )
  assert_eq(p.funcs[1].arity, 2U)
  assert_true(p.funcs[1].is_async)
  let a = script("var g = ({a},...rest)=>a + rest[0]; function h(){return\n1}")
  assert_eq(a.funcs[1].arity, 1U)
  assert_eq(
    a.nodes[a.list(a.funcs[2].body)[0].reinterpret_as_int()].a,
    @parse.NIL,
  )
  assert_true(rejects("throw\n1"))
  assert_true(rejects("function f(x,x){'use strict'}"))
  assert_true(rejects("const x;"))
  assert_true(rejects("a: {continue a}"))
  assert_true(rejects("let x; {var x}"))
}

///|
test "class members and private scopes" {
  let p = script(
    "class A extends B { #x; constructor(){super()} get x(){return this.#x} static {this.y = 1} }",
  )
  assert_eq(p.classes[0].member_count, 3U)
  assert_eq(
    p.funcs[p.classes[0].ctor.reinterpret_as_int()].kind,
    @parse.FuncKind::DerivedConstructor,
  )
  assert_true(p.bindings[p.members[0].binding.reinterpret_as_int()].captured)
  assert_true(rejects("class A { #x; static #x; }"))
  assert_true(rejects("obj.#y"))
  assert_true(rejects("class A { x = arguments }"))
  assert_true(rejects("/a/uv"))
}

///|
test "module tables, attributes, and top-level await" {
  let p = @parse.parse_str(
    "import {x as y} from 'm' with {b:'1',a:'2'}; export * from 'm' with {a:'2',b:'1'}; export {y}; export const {z}=await import('z'); export default z",
    @parse.Goal::Module,
    @parse.Options::default(),
  )
  assert_true(p.has_top_await)
  assert_eq(p.requests.length(), 1)
  assert_eq(p.exports.length(), 4)
  assert_eq(p.exports[1].module_idx, 0U)
  assert_true(p.exports[2].binding != @parse.NIL)
}

///|
test "lookahead and ASI across Unicode separators" {
  let a = script(
    "function f(){ return\u{2028}x } if(false) let\nx=1; class A{ get\n*g(){} static { arguments: ; } }",
  )
  assert_eq(a.members.length(), 3)
  assert_true(rejects("while(1) L: function f(){}"))
  assert_true(rejects("switch(x){case 1: using r = f()}"))
  assert_true(rejects("var a\u{2E2F}"))
  let b = script(
    "var \\u2118a\\u0300; async function f(){for await(async of xs);}",
  )
  assert_true(b.funcs[1].is_async)
  assert_true(rejects("/(/"))
}

///|
test "module import phases and attribute newlines" {
  let p = @parse.parse_str(
    "import source from from 'x'; import defer * as y from 'x'; import 'x'\nwith {}; import.source('x'); import.defer('x')",
    @parse.Goal::Module,
    @parse.Options::default(),
  )
  assert_eq(p.requests.length(), 3)
  assert_eq(p.requests[0].phase, @parse.F_SOURCE)
  assert_eq(p.requests[1].phase, @parse.F_DEFER)
  assert_true(rejects("new import.defer('x')"))
}

///|
test "default parameter references precede body bindings" {
  let a = script(
    "let f = function g(x = g, y = arguments) {var g; let arguments; return g}",
  )
  assert_eq(
    a.bindings[a.refs[2].binding.reinterpret_as_int()].kind,
    @parse.BindKind::FunctionName,
  )
  assert_eq(
    a.bindings[a.refs[4].binding.reinterpret_as_int()].kind,
    @parse.BindKind::Arguments,
  )
  assert_eq(a.refs[7].binding, a.refs[5].binding)
  assert_true(a.refs[2].binding != a.refs[5].binding)
  let b = script("function f(x = () => y) { var y = 1; return x }")
  assert_true(b.funcs[1].scope != b.funcs[1].body_scope)
  assert_eq(b.refs[2].binding, @parse.NIL)
  assert_true(rejects("function f(x) {{var x; let x}}"))
  assert_true(rejects("function f() {} {var f; const f = 1}"))
}

///|
test "arrow parameter captures, eval and with" {
  let a = script("function f(){this; return (x=this)=>x}")
  assert_eq(a.refs[1].binding, a.refs[3].binding)
  assert_true(a.bindings[a.refs[1].binding.reinterpret_as_int()].captured)
  let b = script("let y; function f(){(x=eval(''))=>x; return y}")
  assert_eq(b.refs[b.refs.length() - 1].binding, 0U)
  assert_true(b.bindings[0].captured)
  let c = script("function h(){with (obj) return this.x + y}")
  assert_false(c.refs[2].dynamic)
  assert_true(c.refs[3].dynamic)
  let d = script(
    "const f = (a=async()=>await g())=>a; function await(){'use strict'}",
  )
  assert_eq(d.funcs.length(), 4)
  let e = @parse.parse_str(
    "obj.#x",
    @parse.Goal::Eval,
    @parse.Options::new(direct=true, private_names=["#x"]),
  )
  assert_eq(e.refs[1].binding, @parse.NIL)
  assert_true(
    rejects_with(
      "obj.#y",
      @parse.Goal::Eval,
      @parse.Options::new(direct=true),
    ),
  )
}

///|
test "catch, hoisting, and annex B" {
  let a = script("try {} catch(x) { var x = 1 } x;")
  assert_eq(a.refs[0].binding, a.refs[1].binding)
  assert_true(a.refs[0].binding != a.refs[2].binding)
  let b = script("{function f() { return f }} f();")
  let blk = b.nodes[b.list(b.body)[0].reinterpret_as_int()]
  let inner = b.nodes[b.list(blk.a)[0].reinterpret_as_int()]
  assert_true(inner.c != @parse.NIL)
  assert_eq(b.refs[inner.c.reinterpret_as_int()].binding, b.refs[2].binding)
  assert_eq(b.refs[1].binding, b.refs[inner.b.reinterpret_as_int()].binding)
  assert_true(b.refs[1].binding != b.refs[2].binding)
  let c = script("function f(){return f}")
  assert_eq(c.refs[0].binding, c.refs[1].binding)
}

///|
test "FunctionBody is the text inside a function" {
  let a = @parse.parse_str(
    "return () => this || new.target || arguments",
    @parse.Goal::FunctionBody,
    @parse.Options::default(),
  )
  assert_true(a.funcs[0].uses_this && a.funcs[0].uses_arguments)
  assert_eq(
    a.nodes[a.list(a.body)[0].reinterpret_as_int()].op,
    @parse.Op::Return,
  )
  assert_true(rejects("return x"))
  assert_true(rejects("class C extends B { constructor(){new super()} }"))
  let b = script("async () => 1")
  assert_true(b.refs.is_empty())
}

///|
test "operators, raw and cooked templates, numeric forms, and source positions" {
  let a = script(
    "#!js\n<!-- comment\nlet v = 0xff_ffn; tag`\\u{ZZ}${1.25e2}ok`; a / b / c; x ??= obj?.x",
  )
  assert_eq(a.nums[0], 125.0)
  let list = a.list(a.body)
  assert_eq(list.length(), 4)
  let tag = a.nodes[a.nodes[list[1].reinterpret_as_int()].a.reinterpret_as_int()]
  let tpl = a.nodes[tag.b.reinterpret_as_int()]
  assert_eq(a.list(tpl.a)[0], @parse.NIL)
  assert_eq(a.str_to_string(a.list(tpl.b)[0]), "\\u{ZZ}")
  let div = a.nodes[a.nodes[list[2].reinterpret_as_int()].a.reinterpret_as_int()]
  assert_eq(div.op, @parse.Op::Binary)
  assert_eq(a.nodes[div.a.reinterpret_as_int()].op, @parse.Op::Binary)
  assert_eq(a.text()[div.pos.reinterpret_as_int()], b'/')
  assert_eq(
    a.nodes[a.nodes[list[3].reinterpret_as_int()].a.reinterpret_as_int()].op,
    @parse.Op::AssignCoalesce,
  )
  assert_true(rejects("x && y ?? z"))
  assert_true(rejects("new x?.y"))
  assert_true(rejects("x?.y = 1"))
  assert_true(rejects("let x = 1__2"))
  assert_true(rejects("let a = 0x_10"))
  assert_true(rejects("`\\8`"))
}

///|
test "resolved stores and TDZ" {
  let a = script("let x; function f(){x ||= 2;}")
  assert_true(a.bindings[0].assigned)
  assert_true(a.bindings[0].captured)
  assert_false(a.refs[0].tdz)
  assert_true(a.refs[2].tdz)
  assert_true(a.refs[2].write)
}

///|
test "increasing precedence nested in parentheses counts toward the stack limit" {
  let sb = StringBuilder(capacity=70000)
  for _ in 0..<2000 {
    sb.write_string("1||1&&1|1^1&1==1<1<<1+1*1**(")
  }
  sb.write_string("1")
  for _ in 0..<2000 {
    sb.write_char(')')
  }
  let diagnostic = try {
    ignore(script(sb.to_string()))
    ""
  } catch {
    @parse.SyntaxError(message~, pos=_) => message
  }
  assert_eq(diagnostic, "Source is nested too deeply")
}

///|
let lazy_hard : String =
  #|'use strict'; let top = 1;
  #|function plain(a, b = () => top, {c, d: [e, ...f]} = {}) { var x = 1; let y = () => x + a; { function inner() { return y } } return inner }
  #|const arrows = [x => x + 1, (x, y = function () { return top }) => ({ x, y }), async (z = class { m() { return z } }) => { await z; for (const q of z) (() => q)() }, async w => w];
  #|class Base { static #n = 1; #p = () => this.#q(); #q() { return Base.#n } static { this.k = () => Base } get v() { return this.#p } set v(x) { top = x } static async *g(a) { yield* a; yield await a } }
  #|class Derived extends Base { constructor(...r) { const f = () => super(...r); f(); this.t = () => this } ['comp' + (() => top)()]() { return super.v } field = function () {}; static other = 5 }
  #|function* gen(n) { try { yield n; label: for (var i = 0; i < n; i++) { switch (i) { case 1: let z = i; yield () => z; break label; default: { const z = 2; yield () => z } } } } catch ({ message }) { yield () => message } finally { top++ } }
  #|const object = { method(a) { return () => a }, get g() { return 't' + /re[/]x/g.source }, async *ag() { }, set s(v) { top = v / 2 / 1 }, key: function named() { return named }, arrow: () => { return { a: 1 } } };

///|
let lazy_loose : String =
  #|var before = typeof f1;
  #|function outer(p) { with (p) { var w = function () { return q } } if (p) { function f1() { return f2() } } else function f2() { return arguments[0] }
  #|    switch (p) { case 1: function f3() { return f1 } } try { f3 } catch (f4) { { function f4() { } } } return eval('p') + (function (a, a) { arguments[1] = 2; return a })(1, 2) }
  #|function dflt(a = eval('1'), b = () => a) { var a; return function () { return a + b() } }

///|
fn each_function(src : String) -> Unit raise {
  let full = @parse.parse_str(
    src,
    @parse.Goal::Script,
    @parse.Options::default(),
  )
  let t = @parse.parse_str(
    src,
    @parse.Goal::Script,
    @parse.Options::new(lazy_parse=true),
  )
  assert_eq(t.funcs.length(), full.funcs.length())
  assert_eq(t.refs, full.refs)
  assert_eq(t.bindings, full.bindings)
  assert_true(t.nodes.length() < full.nodes.length())
  assert_true(t.is_whole())
  let freed = @parse.shed(t)
  assert_true(freed > 0UL)
  assert_false(t.is_whole())
  let scopes = t.scopes.map(fn(s) { s.copy() })
  for fi in 1..<t.funcs.length() {
    let f = fi.reinterpret_as_uint()
    assert_true(@parse.is_absent(t, f))
    let back = @parse.reparse(t, f)
    assert_true(back is Some(_))
    let a = t.funcs[fi]
    let b = full.funcs[fi]
    assert_eq(t.list(a.params).length(), full.list(b.params).length())
    if a.expr_body {
      let x = t.nodes[a.body.reinterpret_as_int()]
      let y = full.nodes[b.body.reinterpret_as_int()]
      assert_eq(x.op, y.op)
      assert_eq(x.pos, y.pos)
    } else {
      assert_eq(t.list(a.body).length(), full.list(b.body).length())
    }
    assert_eq(a.scope, b.scope)
    assert_eq(a.body_scope, b.body_scope)
    assert_eq(a.to, b.to)
    assert_eq(
      t.list(t.scopes[a.scope.reinterpret_as_int()].bindings),
      full.list(full.scopes[b.scope.reinterpret_as_int()].bindings),
    )
    match back {
      Some(undo) => @parse.forget(t, undo)
      None => fail("reparse unexpectedly returned None")
    }
    assert_true(t.nodes.is_empty())
    assert_eq(t.lists.length(), 1)
    assert_eq(t.scopes, scopes)
  }
  assert_eq(t.refs, full.refs)
  assert_eq(t.bindings, full.bindings)
}

///|
test "each function's syntax comes back alone, and leaves nothing behind" {
  each_function(lazy_hard)
  each_function(lazy_loose)
}

///|
test "a dense script keeps its remaining lazy syntax without doubling the arena" {
  let sb = StringBuilder(capacity=700000)
  sb.write_string("(function(){")
  for i in 0..<12000 {
    sb.write_string("function f\{i}(a,b){let y=(a+b)*2;return y>0?y-1:y+1}")
  }
  sb.write_string(" return f11999(1,2); })();")
  let tree = script(sb.to_string())
  assert_eq(tree.funcs.length(), 12002)
  assert_true(tree.nodes.capacity() < tree.nodes.length() * 3 / 2)
}

///|
test "numeric literals edge cases: overflow, underflow, octal, binary, hex, bigint" {
  let a = script(
    "1e400; 0e9999999999; 1e-400; .5; 1.; 0b1010_0101; 0o77_1; 017; 089; 0x1_0000_0000_0000_0000; 123_456n; 0b11n; 0o77n;",
  )
  assert_eq(a.nums[0], 1.0 / 0.0)
  assert_eq(a.nums[1], 0.0)
  assert_eq(a.nums[2], 0.0)
  assert_eq(a.nums[3], 0.5)
  assert_eq(a.nums[4], 1.0)
  assert_eq(a.nums[5], 165.0)
  assert_eq(a.nums[6], 505.0)
  assert_eq(a.nums[7], 15.0)
  assert_eq(a.nums[8], 89.0)
  assert_eq(a.nums[9], 18446744073709551616.0)
  let body = a.list(a.body)
  let n10 = a.nodes[a.nodes[body[10].reinterpret_as_int()].a.reinterpret_as_int()]
  assert_eq(n10.op, @parse.Op::BigInt)
  assert_eq(a.str_to_string(n10.a), "123456")
  let n11 = a.nodes[a.nodes[body[11].reinterpret_as_int()].a.reinterpret_as_int()]
  assert_eq(a.str_to_string(n11.a), "0b11")
  let n12 = a.nodes[a.nodes[body[12].reinterpret_as_int()].a.reinterpret_as_int()]
  assert_eq(a.str_to_string(n12.a), "0o77")
  assert_true(rejects("'use strict'; 017"))
  assert_true(rejects("'use strict'; 089"))
  assert_true(rejects("'use strict'; '\\1'"))
  assert_true(rejects("function f(){ '\\1'; 'use strict'; }"))
}

///|
test "UTF-16 / WTF-8 lone surrogates, astral pairs, and module surrogate error" {
  // Valid surrogate pair U+1F600 and lone surrogate U+D800 inside JS string literals
  let lone_lead = Bytes::from_array([b'\x00', b'\xD8']).to_unchecked_string()
  let lone_trail = Bytes::from_array([b'\x00', b'\xDC']).to_unchecked_string()
  let src = "let a = \"\\uD800\\uDC00\"; let b = \"\{lone_lead}\"; let c = \"\{lone_trail}\"; let \u{10400} = \"😀\";"
  let p = script(src)
  let body = p.list(p.body)
  assert_eq(body.length(), 4)
  // Joined surrogate pair in string escape -> U+10000
  let d0 = p.nodes[p.list(p.nodes[body[0].reinterpret_as_int()].a)[0].reinterpret_as_int()]
  let s0 = p.str_to_string(p.nodes[d0.b.reinterpret_as_int()].a)
  assert_eq(s0, "\u{10000}")
  // Raw lone lead surrogate preserved round-trip through WTF-8
  let d1 = p.nodes[p.list(p.nodes[body[1].reinterpret_as_int()].a)[0].reinterpret_as_int()]
  let s1 = p.str_to_string(p.nodes[d1.b.reinterpret_as_int()].a)
  assert_eq(s1.length(), 1)
  assert_eq(s1[0], 0xD800)
  // Raw lone trail surrogate preserved round-trip through WTF-8
  let d2 = p.nodes[p.list(p.nodes[body[2].reinterpret_as_int()].a)[0].reinterpret_as_int()]
  let s2 = p.str_to_string(p.nodes[d2.b.reinterpret_as_int()].a)
  assert_eq(s2.length(), 1)
  assert_eq(s2[0], 0xDC00)
  // Unpaired surrogate in module export name must be rejected
  assert_true(
    rejects_with(
      "const x = 1; export { x as \"\\uD800\" }",
      @parse.Goal::Module,
      @parse.Options::default(),
    ),
  )
}

///|
test "web_compat, dynamic_params_end, using, and accessor edge cases" {
  assert_true(rejects("f() = 1"))
  let wc = @parse.parse_str(
    "f() = 1; f() += 2; ++f(); f()++; for (f() in o) {} for (f() of o) {} async() = 1;",
    @parse.Goal::Script,
    @parse.Options::new(web_compat=true),
  )
  assert_eq(wc.list(wc.body).length(), 7)
  // Strict mode, logical assignment, optional chains, and tagged templates stay early SyntaxErrors
  for bad in [
    "\"use strict\"; f() = 1",
    "\"use strict\"; f()++",
    "\"use strict\"; ++f()",
    "\"use strict\"; for (f() in o) {}",
    "\"use strict\"; for (f() of o) {}",
    "f() &&= 1",
    "f?.() = 1",
    "f()`` = 1",
    "[f() = 1] = []",
    "({ x: f() = 1 } = {})",
    "[f()] = []",
  ] {
    assert_true(
      rejects_with(
        bad,
        @parse.Goal::Script,
        @parse.Options::new(web_compat=true),
      ),
    )
  }
  // dynamic_params_end checks closing paren position of func 1
  let dyn_src = "(function anonymous(a,b\n) {\nreturn a+b\n})"
  let dyn_ok = @parse.parse_str(
    dyn_src,
    @parse.Goal::Script,
    @parse.Options::new(dynamic_params_end=24),
  )
  assert_eq(dyn_ok.funcs.length(), 2)
  assert_true(
    rejects_with(
      "(function anonymous(a){}) /*",
      @parse.Goal::Script,
      @parse.Options::new(dynamic_params_end=25),
    ),
  )
  // using / await using and accessor fields
  let u = script(
    "{ using a = x; } async function f(){ await using b = y; for (using c of xs) {} for await (await using d of ys) {} }",
  )
  assert_eq(u.funcs.length(), 2)
  let acc = script("class C { accessor x = 1; accessor\ny = 2; }")
  assert_eq(acc.members.length(), 3)
  assert_eq(acc.members[0].kind, @parse.MemberKind::Accessor)
  assert_eq(acc.members[1].kind, @parse.MemberKind::Field)
  assert_eq(acc.members[2].kind, @parse.MemberKind::Field)
}

///|
fn nothing_dangles(t : @parse.Program) -> Bool {
  for i in 0..<t.spans.length() {
    if i != 0 && !t.spans[i].absent {
      continue
    }
    let f = t.funcs[i]
    if !(f.params == 0U || f.params == @parse.GONE) || f.body != @parse.GONE {
      return false
    }
  }
  for i in 0..<t.scopes.length() {
    let s = t.scopes[i]
    if !(s.bindings == 0U || s.bindings == @parse.GONE) ||
      !(s.hoisted == 0U || s.hoisted == @parse.GONE) {
      return false
    }
  }
  for i in 0..<t.classes.length() {
    let c = t.classes[i]
    if !(c.heritage == @parse.NIL || c.heritage == @parse.GONE) {
      return false
    }
  }
  for i in 0..<t.members.length() {
    let m = t.members[i]
    if !m.private && !(m.key == @parse.NIL || m.key == @parse.GONE) {
      return false
    }
  }
  true
}

///|
test "shed leaves nothing dangling and parse_bytes / parse_owned / names_bytes work" {
  let shed_src =
    #|function make(B){return class C extends B{#p=()=>this.#q(2);#q(x){return x*this.base} f=function(){return 1}; ['k'+(()=>3)()](){return super.m()+1} static #s=4; static{this.t=()=>C.#s} get v(){return this.#p()} set v(x){this.w=x} static make(){return new this()} constructor(...r){const go=()=>super(...r);go();this.late=()=>this.v} }}
    #|class Base{base=5;m(){return 10}} class Plain extends Base{} class Lone{a=1;b=()=>this.a}
    #|function* g(n){try{let x=yield n;yield ()=>x+n;yield* h(n)}finally{log.push('f')}}
    #|async function* ag(){yield 1;await null;yield (()=>2)()}
  each_function(shed_src)
  let t = @parse.parse_str(
    shed_src,
    @parse.Goal::Script,
    @parse.Options::new(lazy_parse=true),
  )
  assert_true(@parse.names_bytes(t.names) > 0UL)
  ignore(@parse.shed(t))
  assert_true(nothing_dangles(t))
  // Exercise parse_bytes and parse (ArrayView[Byte]) and parse_owned
  let b1 = @parse.parse_bytes(
    b"const x = 42; x + 1;",
    @parse.Goal::Script,
    @parse.Options::default(),
  )
  assert_eq(b1.nums[0], 42.0)
  let raw = @parse.str_to_wtf8("let y = 'hello';")
  let b2 = @parse.parse(
    raw[:],
    @parse.Goal::Script,
    @parse.Options::default(),
  )
  assert_eq(b2.list(b2.body).length(), 1)
  let b3 = @parse.parse_owned(
    raw,
    @parse.Goal::Script,
    @parse.Options::default(),
  )
  assert_eq(b3.list(b3.body).length(), 1)
  assert_eq(@parse.wtf8_to_string(b3.text()), "let y = 'hello';")
}
