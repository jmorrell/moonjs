// Comprehensive parser unit tests for opt-in erasable TypeScript syntax (`strip_types: true`).

///|
fn ts_script(text : String) -> @parse.Program raise @parse.SyntaxError {
  @parse.parse_str(
    text,
    @parse.Goal::Script,
    @parse.Options::new(strip_types=true),
  )
}

///|
fn ts_module(text : String) -> @parse.Program raise @parse.SyntaxError {
  @parse.parse_str(
    text,
    @parse.Goal::Module,
    @parse.Options::new(strip_types=true),
  )
}

///|
fn ts_err_msg(text : String, goal? : @parse.Goal = @parse.Goal::Script) -> String? {
  try {
    ignore(@parse.parse_str(text, goal, @parse.Options::new(strip_types=true)))
    None
  } catch {
    @parse.SyntaxError(message~, ..) => Some(message)
  }
}

///|
fn plain_rejects(text : String, goal? : @parse.Goal = @parse.Goal::Script) -> Bool {
  try {
    ignore(@parse.parse_str(text, goal, @parse.Options::default()))
    false
  } catch {
    @parse.SyntaxError(..) => true
  }
}

///|
test "ts: type aliases, interfaces, ambient declare, overloads, abstract classes" {
  let src =
    #|type Foo<T = unknown> = { readonly a?: T; [k: string]: unknown };
    #|type Union = | "a" | "b" | 1 | -1 | 2n | -2n | true | false | null | void;
    #|type Mapped<T> = { -readonly [K in keyof T as `get_${string & K}`]+?: T[K] };
    #|type Cond<T> = T extends (...args: any[]) => infer R extends string ? R : never;
    #|type Tuple = [string, ...number[], label?: boolean];
    #|type Fn = <T extends Record<string, unknown>>(x: T, ...rest: readonly string[]) => x is T;
    #|type Ctor = abstract new <T>(x: T) => { (y: T): T; new (z: T): T };
    #|type Imp = typeof import("./x.ts").default;
    #|type Sym = unique symbol;
    #|interface Base<T> { id: T; get size(): number; set size(v: number); }
    #|interface Sub<T> extends Base<T>, Record<string, unknown> {
    #|  method<U>(x: U): U;
    #|  readonly [index: number]: string;
    #|}
    #|declare var gVar: number;
    #|declare let gLet: string;
    #|declare const gConst: boolean, gConst2: 42;
    #|declare function gFn<T>(x: T): Promise<T>;
    #|declare async function gAsyncFn(x: string): Promise<void>;
    #|declare class gCls<T> extends Base<T> implements Sub<T> { x: T; m(): void; }
    #|declare abstract class gAbs { abstract run(): void; }
    #|declare type gType = number;
    #|declare interface gIface { a: number }
    #|declare enum gEnum { A, B }
    #|declare const enum gConstEnum { X = 1 }
    #|declare namespace A.B { export const x: number; }
    #|declare module "virtual:mod" { export const y: string; }
    #|declare module "ambient-bare";
    #|declare global { interface Window { __moon: boolean } }
    #|function ov(x: string): number;
    #|function ov(x: number): string;
    #|function ov(x: string | number): number | string { return x; }
    #|abstract class Shape<T> {
    #|  abstract area(): number;
    #|  abstract label: string;
    #|  declare internalTag: string;
    #|  public readonly kind: string = "shape";
    #|  protected value?: T;
    #|  private secret!: number;
    #|  override toString(): string { return this.kind; }
    #|  [key: string]: unknown;
    #|  constructor(x: string);
    #|  constructor(x: number);
    #|  constructor(x: string | number) { this.secret = 1; }
    #|  describe(): string { return this.kind; }
    #|}
    #|const res: number = 1;
  let p = ts_script(src)
  assert_true(p.strip_types)
  // Only `ov` implementation and `Shape` class should produce runtime declarations/functions.
  assert_eq(p.classes.length(), 1)
  // Shape members: kind, value, secret, toString, describe (abstract/declare/index/overload erased!)
  assert_eq(p.classes[0].member_count, 5U)
  assert_true(p.classes[0].ctor != @parse.NIL)
}

///|
test "ts: nested generic >> and >>> splitting and type args" {
  let src =
    #|type Deep = Map<string, Array<Record<string, Set<number>>>>;
    #|type Defaulted<T = Array<Set<number>>> = T;
    #|type NoSpace<T=Array<Set<number>>>=T;
    #|const m = new Map<string, Array<Set<number>>>();
    #|const g = fn<Map<string, Set<number>>>(m);
    #|const t = tag<Array<Set<string>>>`hello ${1}`;
    #|const opt = obj.fn?.<Array<number>>(1);
    #|const inst = fn<Array<number>>;
    #|const cmp = (x as Array<number>) === m;
    #|const cmp2 = x as Array<number>===m;
  let p = ts_script(src)
  assert_eq(p.list(p.body).length(), 10)
}

///|
test "ts: critical disambiguation comparisons vs generic calls vs generic arrows" {
  // Comparisons that must remain BinaryExpression in strip_types=true
  let src_cmp =
    #|const r1 = a < b && c > d;
    #|const r2 = a < b > c;
    #|const r3 = a < b + 1 > (c);
    #|const r4 = (a < b) > (c);
    #|const r5 = async < b;
    #|const r6 = async < b > c;
  let p_cmp = ts_script(src_cmp)
  let body = p_cmp.list(p_cmp.body)
  // r1 initializer is Op::And
  let decl1 = p_cmp.nodes[p_cmp.list(p_cmp.nodes[body[0].reinterpret_as_int()].a)[0].reinterpret_as_int()]
  assert_eq(p_cmp.nodes[decl1.b.reinterpret_as_int()].op, @parse.Op::And)
  // r2 initializer is Op::Binary (>)
  let decl2 = p_cmp.nodes[p_cmp.list(p_cmp.nodes[body[1].reinterpret_as_int()].a)[0].reinterpret_as_int()]
  assert_eq(p_cmp.nodes[decl2.b.reinterpret_as_int()].op, @parse.Op::Binary)
  // r3 initializer is Op::Binary (>)
  let decl3 = p_cmp.nodes[p_cmp.list(p_cmp.nodes[body[2].reinterpret_as_int()].a)[0].reinterpret_as_int()]
  assert_eq(p_cmp.nodes[decl3.b.reinterpret_as_int()].op, @parse.Op::Binary)

  // Generic calls (`fn<T>(x)`, `fn < T > (x)`, `a < b > (c)` in TS mode)
  let src_call =
    #|const c1 = fn<string>(x);
    #|const c2 = fn < T > (x);
    #|const c3 = a < b > (c);
    #|const c4 = obj.fn<A, B>(x);
  let p_call = ts_script(src_call)
  let cbody = p_call.list(p_call.body)
  for i in 0..<4 {
    let d = p_call.nodes[p_call.list(p_call.nodes[cbody[i].reinterpret_as_int()].a)[0].reinterpret_as_int()]
    assert_eq(p_call.nodes[d.b.reinterpret_as_int()].op, @parse.Op::Call)
  }

  // Generic arrows + async generic arrows + ternary disambiguation
  let src_arr =
    #|const f1 = <T>(x: T) => x;
    #|const f2 = <T,>(x: T): T => x;
    #|const f3 = <T extends string>(x: T): T => x;
    #|const f4 = <const T extends readonly number[]>(x: T) => x;
    #|const f5 = async <T>(x: T): Promise<T> => x;
    #|const f6 = (a: string, b?: number, ...rest: readonly string[]): boolean => true;
    #|const f7 = async (a: number): Promise<number> => a + 1;
    #|const f8 = cond ? (x) : y => z;
    #|const f9 = cond ? (x): number => x : 0;
    #|const f10 = a ? b as T : c;
    #|const f11 = x! + y;
    #|const f12 = x !== y;
    #|const f13 = x!
    #|!y;
  let p_arr = ts_script(src_arr)
  let abody = p_arr.list(p_arr.body)
  assert_eq(abody.length(), 14) // f1..f13 + `!y;` statement!
  // f8: cond ? (x) : (y => z) -> Cond with Ident true branch and Arrow false branch
  let d8 = p_arr.nodes[p_arr.list(p_arr.nodes[abody[7].reinterpret_as_int()].a)[0].reinterpret_as_int()]
  let cond8 = p_arr.nodes[d8.b.reinterpret_as_int()]
  assert_eq(cond8.op, @parse.Op::Cond)
  assert_eq(p_arr.nodes[cond8.b.reinterpret_as_int()].op, @parse.Op::Ident)
  assert_eq(p_arr.nodes[cond8.c.reinterpret_as_int()].op, @parse.Op::Arrow)
  // f9: cond ? ((x): number => x) : 0 -> Cond with Arrow true branch and Num false branch
  let d9 = p_arr.nodes[p_arr.list(p_arr.nodes[abody[8].reinterpret_as_int()].a)[0].reinterpret_as_int()]
  let cond9 = p_arr.nodes[d9.b.reinterpret_as_int()]
  assert_eq(cond9.op, @parse.Op::Cond)
  assert_eq(p_arr.nodes[cond9.b.reinterpret_as_int()].op, @parse.Op::Arrow)
  assert_eq(p_arr.nodes[cond9.c.reinterpret_as_int()].op, @parse.Op::Num)
}

///|
test "ts: fake `this: Context` parameter erasure and parameter arity" {
  let src =
    #|function f0(this: Ctx) { return this; }
    #|function f1(this: Ctx, a: number, b?: string, c: number = 1, ...rest: number[]): number { return a; }
    #|const obj = {
    #|  get x(this: Ctx): number { return 1; },
    #|  set x(this: Ctx, v: number) {},
    #|  m<T>(this: Ctx, x: T): T { return x; },
    #|};
  let p = ts_script(src)
  // funcs[0] is program, funcs[1]=f0, funcs[2]=f1, funcs[3]=get x, funcs[4]=set x, funcs[5]=m
  assert_eq(p.funcs[1].arity, 0U)
  assert_eq(p.list(p.funcs[1].params).length(), 0)
  assert_eq(p.funcs[2].arity, 2U)
  assert_eq(p.list(p.funcs[2].params).length(), 4) // a, b, c=1, ...rest (NO `this`!)
  assert_eq(p.funcs[3].arity, 0U)
  assert_eq(p.funcs[4].arity, 1U)
  assert_eq(p.funcs[5].arity, 1U)
}

///|
test "ts: lazy parse and reparse with nested TS functions, generics, and annotations" {
  let src =
    #|function outer<T extends { value: number }>(this: { scale: number }, items: readonly T[]): number {
    #|  type Acc = { sum: number };
    #|  interface Step { delta: number }
    #|  function helper(x: number): number;
    #|  function helper(x: number): number {
    #|    const extra: number = (x as number) satisfies number;
    #|    return extra * 2 + 10 - 10 + 20 - 20 + 30 - 30 + 40 - 40 + 50 - 50 + 60 - 60 + 70 - 70;
    #|  }
    #|  const mapper = <U extends { value: number }>(item: U, idx?: number): number => {
    #|    const base: number = item.value! + (idx ?? 0);
    #|    return helper(base) + 1 - 1 + 2 - 2 + 3 - 3 + 4 - 4 + 5 - 5 + 6 - 6 + 7 - 7 + 8 - 8;
    #|  };
    #|  const acc: Acc = { sum: 0 };
    #|  for (let i: number = 0; i < items.length; i++) {
    #|    acc.sum += mapper<T>(items[i]!, i);
    #|  }
    #|  return acc.sum * this.scale;
    #|}
    #|const asyncGen = async <T>(x: T): Promise<T> => {
    #|  const padding_one: string = "make sure this arrow exceeds KEEP_BELOW threshold for lazy shedding";
    #|  const padding_two: number = padding_one.length as number;
    #|  return (padding_two > 0 ? x : x) as T;
    #|};
  let full = @parse.parse_str(
    src,
    @parse.Goal::Script,
    @parse.Options::new(strip_types=true),
  )
  let lazy_prog = @parse.parse_str(
    src,
    @parse.Goal::Script,
    @parse.Options::new(lazy_parse=true, strip_types=true),
  )
  assert_eq(lazy_prog.funcs.length(), full.funcs.length())
  assert_true(lazy_prog.funcs.length() >= 4)
  for fi in 1..<lazy_prog.funcs.length() {
    let f = fi.reinterpret_as_uint()
    if @parse.is_absent(lazy_prog, f) {
      match @parse.reparse(lazy_prog, f) {
        Some(undo) => {
          assert_eq(
            lazy_prog.list(lazy_prog.funcs[fi].params).length(),
            full.list(full.funcs[fi].params).length(),
          )
          @parse.forget(lazy_prog, undo)
        }
        None => fail("reparse failed for TS lazy function #\{fi}")
      }
    }
  }
}

///|
test "ts: module type-only imports and exports" {
  let src =
    #|import type { A, B } from "./types-only.ts";
    #|import type DefaultT from "./default-type.ts";
    #|import type * as NsT from "./ns-type.ts";
    #|import { type X, val, type Y as Z } from "./mixed.ts";
    #|import { type OnlyA, type OnlyB } from "./side-effect.ts";
    #|import type from "./literal-type-default.ts";
    #|export type { A, B };
    #|export type { C } from "./reexport-types.ts";
    #|export type * from "./reexport-star.ts";
    #|export type * as ReNs from "./reexport-star-ns.ts";
    #|export type Alias<T> = T[];
    #|export interface Iface { x: number }
    #|export declare const amb: number;
    #|export abstract class Base { abstract run(): void; ok(): number { return 1; } }
    #|export function f(x: string): number;
    #|export function f(x: string): number { return x.length; }
    #|export default function def(x: number): number;
    #|export default function def(x: number): number { return x; }
    #|export { type A, val as exportedVal };
  let p = ts_module(src)
  // Runtime requests: ONLY "./mixed.ts", "./side-effect.ts", "./literal-type-default.ts"
  assert_eq(p.requests.length(), 3)
  assert_eq(p.str_to_string(p.requests[0].specifier), "./mixed.ts")
  assert_eq(p.str_to_string(p.requests[1].specifier), "./side-effect.ts")
  assert_eq(p.str_to_string(p.requests[2].specifier), "./literal-type-default.ts")
  // Runtime imports: ONLY `val` and `type` (default import named `type`)
  assert_eq(p.imports.length(), 2)
  // Runtime exports: Base, f, default (def), exportedVal
  assert_eq(p.exports.length(), 4)
}

///|
test "ts: unsupported non-erasable constructs raise clear SyntaxError" {
  match ts_err_msg("enum Color { Red, Green }") {
    Some(msg) => assert_true(msg.contains("enum"))
    None => fail("expected enum to fail")
  }
  match ts_err_msg("const enum Color { Red }") {
    Some(msg) => assert_true(msg.contains("enum"))
    None => fail("expected const enum to fail")
  }
  match ts_err_msg("namespace Foo { export const x = 1; }") {
    Some(msg) => assert_true(msg.contains("namespace"))
    None => fail("expected namespace to fail")
  }
  match ts_err_msg("class C { constructor(public x: number) {} }") {
    Some(msg) => assert_true(msg.contains("constructor parameter properties"))
    None => fail("expected ctor param property to fail")
  }
  match ts_err_msg("class C { constructor(readonly x: number) {} }") {
    Some(msg) => assert_true(msg.contains("constructor parameter properties"))
    None => fail("expected readonly ctor param property to fail")
  }
  match ts_err_msg("export enum E { A }", goal=@parse.Goal::Module) {
    Some(msg) => assert_true(msg.contains("enum"))
    None => fail("expected export enum to fail")
  }
  // Contextual JS variables named `type`, `namespace`, `declare`, `abstract`, `module`, `readonly` still work!
  let ok_src =
    #|const type = 1, namespace = 2, declare = 3, abstract = 4, module = { exports: 5 };
    #|class Ok { constructor(readonly: number) { return readonly; } }
    #|type: while (false) break type;
  ignore(ts_script(ok_src))
}

///|
test "ts: plain JS (strip_types=false) strictly rejects all TS syntax" {
  assert_true(plain_rejects("const x: number = 1;"))
  assert_true(plain_rejects("type Foo = number;"))
  assert_true(plain_rejects("interface Foo { x: number }"))
  assert_true(plain_rejects("const x = 1 as number;"))
  assert_true(plain_rejects("const x = 1 satisfies number;"))
  assert_true(plain_rejects("const x = a!;"))
  assert_true(plain_rejects("const f = <T>(x: T) => x;"))
  assert_true(plain_rejects("function f(this: any, x: number): number { return x; }"))
  assert_true(plain_rejects("abstract class C { abstract f(): void; }"))
  assert_true(
    plain_rejects(
      "import type { A } from './x.ts';",
      goal=@parse.Goal::Module,
    ),
  )
  assert_true(
    plain_rejects(
      "export type { A };",
      goal=@parse.Goal::Module,
    ),
  )
  // Plain JS `a < b > (c)` remains comparison when strip_types=false
  let p = @parse.parse_str(
    "a < b > (c)",
    @parse.Goal::Script,
    @parse.Options::default(),
  )
  let stmt = p.nodes[p.list(p.body)[0].reinterpret_as_int()]
  assert_eq(p.nodes[stmt.a.reinterpret_as_int()].op, @parse.Op::Binary)
}

///|
test "ts: deeply nested types and pathological lookahead respect depth and work budgets" {
  // 1500-deep nested type `Array<Array<...>>` must fail with MAX_DEPTH, never overflow stack
  let sb = StringBuilder()
  sb.write_string("type Deep = ")
  for _ in 0..<1500 {
    sb.write_string("Array<")
  }
  sb.write_string("number")
  for _ in 0..<1500 {
    sb.write_char('>')
  }
  sb.write_char(';')
  match ts_err_msg(sb.to_string()) {
    Some(msg) => assert_true(msg.contains("nested too deeply"))
    None => fail("expected deep nested type to fail cleanly")
  }

  // 2000-chained comparisons `a < a < a ...` must parse in O(N) without blowing step budget
  let sb2 = StringBuilder()
  sb2.write_string("a")
  for _ in 0..<2000 {
    sb2.write_string(" < a")
  }
  let opts = @parse.Options::new(strip_types=true, regex_budget=50_000UL)
  ignore(@parse.parse_str(sb2.to_string(), @parse.Goal::Script, opts))
  assert_true(opts.regex_work < 25_000UL)

  // Tight step budget must abort pathological TS type syntax cleanly
  let sb3 = StringBuilder()
  sb3.write_string("type Huge = ")
  for i in 0..<2000 {
    if i > 0 {
      sb3.write_string(" | ")
    }
    sb3.write_string("number")
  }
  sb3.write_char(';')
  let tight = @parse.Options::new(strip_types=true, regex_budget=50UL)
  let hit_budget = try {
    ignore(@parse.parse_str(sb3.to_string(), @parse.Goal::Script, tight))
    false
  } catch {
    @parse.SyntaxError(message~, ..) => message == "Execution step limit exceeded"
  }
  assert_true(hit_budget)
}

///|
test "ts: cross-model review regressions H1-H6, M1-M4, and << splitting" {
  // H1: function/method with `{` on next line must NOT be erased as overload!
  let s_h1 =
    #|function f()
    #|{
    #|  return 1;
    #|}
    #|class C {
    #|  m(): number
    #|  {
    #|    return 2;
    #|  }
    #|}
  let p_h1 = ts_script(s_h1)
  assert_eq(p_h1.funcs.length(), 3) // program + f + C.m

  // H2: return-typed arrows inside ternary's true branch (nested calls, parens, arrays)
  let s_h2 =
    #|const a = c ? xs.map((x: number): number => x * 2) : [];
    #|const b = c ? [(x: string): string => x] : [];
    #|const d = c ? ((x: number): number => x + 1) : ((x: number): number => x - 1);
    #|const e = a ? (b) => (c) : d => e;
    #|const f = c ? async (x: number): Promise<number> => x : async () => 0;
  ignore(ts_script(s_h2))

  // H3: array/indexed type suffix must NOT cross newlines (ASI preserved)
  let s_h3 =
    #|interface A {
    #|  name: string
    #|  [k: string]: unknown
    #|}
    #|class B {
    #|  x: number
    #|  [Symbol.iterator]() {}
    #|}
    #|let t: number
    #|[a, b] = [b, a]
    #|z as any
    #|[0]
  let p_h3 = ts_script(s_h3)
  assert_eq(p_h3.classes[0].member_count, 2U)
  assert_eq(p_h3.list(p_h3.body).length(), 6)

  // H4: typed arrows inside template literals (including inside outer parens)
  let s_h4 =
    #|(async function() {
    #|  const xs = [1, 2];
    #|  return `${xs.map((x: number) => x + 1)}`;
    #|})();
    #|(a! / b, (x: number) => x);
  ignore(ts_script(s_h4))

  // H6: parenthesized return types `(string | null)` and non-cubic `a<(a<(...))`
  let s_h6 =
    #|const f = (x: string): (string | null) => x;
    #|const g = (x: number): (() => number) => () => x;
  ignore(ts_script(s_h6))
  let sb_h6 = StringBuilder()
  for _ in 0..<250 {
    sb_h6.write_string("a<(")
  }
  sb_h6.write_string("1>2")
  for _ in 0..<250 {
    sb_h6.write_string(")")
  }
  let opts_h6 = @parse.Options::new(strip_types=true, regex_budget=500_000UL)
  let _ = try {
    ignore(@parse.parse_str(sb_h6.to_string(), @parse.Goal::Script, opts_h6))
    true
  } catch {
    @parse.SyntaxError(message~, ..) => message != "Execution step limit exceeded"
  }
  assert_true(opts_h6.regex_work < 200_000UL)

  // M2: private method overloads must not double-bind `#f`
  let s_m2 =
    #|class Priv {
    #|  #f(x: string): number;
    #|  #f(x: number): number;
    #|  #f(x: string | number): number { return 1; }
    #|}
  let p_m2 = ts_script(s_m2)
  assert_eq(p_m2.classes[0].member_count, 1U)

  // M3: `a < b >\n -c` remains comparison BinaryExpression (not instantiation + subtraction!)
  let p_m3 = ts_script("a < b >\n -c")
  let s_m3 = p_m3.nodes[p_m3.list(p_m3.body)[0].reinterpret_as_int()]
  assert_eq(p_m3.nodes[s_m3.a.reinterpret_as_int()].op, @parse.Op::Binary)

  // M4: ternary colon scan must NOT cross into next statement `const q: number = 1`
  let p_m4 = ts_script("const f = c ? (x) : y => y\nconst q: number = 1")
  assert_eq(p_m4.list(p_m4.body).length(), 2)

  // Low: `<<` splitting in nested generic type args and calls, plus `import =` / `export =`
  let s_shl =
    #|type FnArr = Array<<T>(x: T) => T>;
    #|const r = foo<<T>(x: T) => T>(y);
    #|const r2 = obj.foo?.<<T>(x: T) => T>(y);
  ignore(ts_script(s_shl))
  match ts_err_msg("import x = require('foo');", goal=@parse.Goal::Module) {
    Some(msg) => assert_true(msg.contains("import ="))
    None => fail("expected import = error")
  }
  match ts_err_msg("export = 123;", goal=@parse.Goal::Module) {
    Some(msg) => assert_true(msg.contains("export ="))
    None => fail("expected export = error")
  }
}

///|
test "ts: deterministic malformed/nested TS fuzzing sanity (zero panics/crashes)" {
  let frags : Array[String] = [
    "type ", "interface ", "declare ", "abstract ", "class ", "function ", "async ",
    "const ", "let ", "import ", "export ", "enum ", "namespace ", "readonly ",
    "keyof ", "typeof ", "infer ", "extends ", "implements ", "as ", "satisfies ",
    "is ", "asserts ", "this", "number", "string", "unknown", "never", "any",
    "Array<", "Map<", "Set<", "Record<", "<T>", "<T,>", "<<T>(x: T) => T>",
    "(", ")", "[", "]", "{", "}", "<", ">", ">>", ">>>", "=>", ":", "?", "!",
    ";", ",", "|", "&", "=", "`${", "}`", "\n", "a", "b", "#f", "...", "new ",
  ]
  let mut seed : UInt64 = 0x2026_1228_CAFE_BABEUL
  let next_u = fn() -> Int {
    seed = seed * 6364136223846793005UL + 1442695040888963407UL
    ((seed >> 33) % frags.length().to_uint64()).to_int()
  }
  for i in 0..<500 {
    let sb = StringBuilder()
    let len = 4 + (i % 24)
    for _ in 0..<len {
      sb.write_string(frags[next_u()])
    }
    let goal = if (i & 1) == 0 { @parse.Goal::Script } else { @parse.Goal::Module }
    let opts = @parse.Options::new(strip_types=true, regex_budget=50_000UL)
    let _ = try {
      ignore(@parse.parse_str(sb.to_string(), goal, opts))
      true
    } catch {
      @parse.SyntaxError(..) => false
    }
  }
}
