// Target 5 — Differential Sanity Fuzzing vs. Node/V8 (>= 2,000 valid programs).
// Generates deterministic, side-effect-free ES2026 programs across 15 feature categories
// and wraps output via a canonical JSON serializer so MoonSurf Native and Node/V8
// can be compared bit-for-bit!

///|
let diff_fmt_prelude : String =
  #|function __fmt(v) {
  #|  if (v === undefined) return '["U"]';
  #|  if (v === null) return 'null';
  #|  if (typeof v === 'number') {
  #|    if (Number.isNaN(v)) return '["NaN"]';
  #|    if (v === Infinity) return '["Inf"]';
  #|    if (v === -Infinity) return '["-Inf"]';
  #|    if (Object.is(v, -0)) return '["-0"]';
  #|    return String(v);
  #|  }
  #|  if (typeof v === 'bigint') return '["BI","' + v.toString() + '"]';
  #|  if (typeof v === 'symbol') return '["S",' + JSON.stringify(v.description ?? '') + ']';
  #|  if (Array.isArray(v)) {
  #|    let out = '[';
  #|    for (let i = 0; i < v.length; i++) {
  #|      if (i > 0) out += ',';
  #|      out += (i in v) ? __fmt(v[i]) : '["H"]';
  #|    }
  #|    return out + ']';
  #|  }
  #|  if (typeof v === 'object') {
  #|    const ks = Object.keys(v).sort();
  #|    let out = '{';
  #|    for (let i = 0; i < ks.length; i++) {
  #|      if (i > 0) out += ',';
  #|      out += JSON.stringify(ks[i]) + ':' + __fmt(v[ks[i]]);
  #|    }
  #|    return out + '}';
  #|  }
  #|  return JSON.stringify(v);
  #|}
  #|try { __fmt((() => {

///|
let diff_fmt_epilogue : String =
  #|})()); } catch (e) { JSON.stringify(['ERR', e && e.name ? String(e.name) : String(e)]); }

///|
fn gen_num_lit(rng : Rng) -> String {
  match rng.next_int(14) {
    0 => "0"
    1 => "-0"
    2 => "1"
    3 => "-1"
    4 => "NaN"
    5 => "Infinity"
    6 => "-Infinity"
    7 => "0.5"
    8 => "-0.5"
    9 => "2147483647"
    10 => "-2147483648"
    11 => "4294967295"
    12 => "9007199254740991"
    _ => rng.next_range(-1000, 1000).to_string()
  }
}

///|
fn gen_diff_arith(rng : Rng) -> String {
  let a = gen_num_lit(rng)
  let b = gen_num_lit(rng)
  let c = gen_num_lit(rng)
  let op1 = rng.pick_ro(["+", "-", "*", "/", "%", "|", "&", "^", "<<", ">>", ">>>"])
  let op2 = rng.pick_ro(["+", "-", "*", "/", "%", "|", "&", "^", "<<", ">>", ">>>"])
  let mfn = rng.pick_ro([
    "Math.abs", "Math.ceil", "Math.floor", "Math.trunc", "Math.round", "Math.sign",
    "Math.clz32", "Math.fround", "Math.f16round", "Math.cbrt", "Math.sqrt",
  ])
  "const a=(\{a}), b=(\{b}), c=(\{c}); return [a \{op1} b, (a \{op1} b) \{op2} c, ~a, -a, +b, \{mfn}(a), Math.imul(a, b), Math.min(a, b, c), Math.max(a, b, c), Object.is(a, b), a === b, a == b, a < b, (a | 0) ** (Math.abs(b | 0) % 5)];"
}

///|
fn gen_diff_array(rng : Rng) -> String {
  let n = rng.next_range(2, 8)
  let sb = StringBuilder()
  sb.write_string("const arr = [")
  for i = 0; i < n; i = i + 1 {
    if i > 0 { sb.write_string(", ") }
    if rng.chance(1, 6) {
      // Sparse hole
      sb.write_string("")
    } else {
      sb.write_string(rng.next_range(-10, 15).to_string())
    }
  }
  sb.write_string("]; ")
  let i1 = rng.next_range(-4, 6)
  let i2 = rng.next_range(-4, 8)
  let v = rng.next_range(0, 99)
  sb.write_string(
    "const a1 = arr.slice(\{i1}, \{i2}); " +
    "const a2 = arr.map((x, i) => x * 2 + i); " +
    "const a3 = arr.filter(x => x > 0); " +
    "const a4 = arr.toSorted((x, y) => (x ?? 0) - (y ?? 0)); " +
    "const a5 = arr.toReversed(); " +
    "const a6 = arr.toSpliced(\{rng.next_range(0, n)}, \{rng.next_range(0, 3)}, \{v}, \{v + 1}); " +
    "const a7 = arr.flatMap(x => [x, x + 1]); " +
    "const copy = arr.slice(); copy.copyWithin(\{rng.next_range(0, n)}, \{rng.next_range(0, n)}, \{rng.next_range(0, n)}); " +
    "const red = arr.reduce((acc, x) => acc + (x || 0), 0); " +
    "const redR = arr.reduceRight((acc, x) => acc - (x || 0), 10); " +
    "return [a1, a2, a3, a4, a5, a6, a7, copy, red, redR, arr.at(\{i1}), arr.indexOf(\{rng.next_range(-5, 10)}), arr.includes(\{rng.next_range(-5, 10)}), arr.join('|')];",
  )
  sb.to_string()
}

///|
fn gen_diff_string(rng : Rng) -> String {
  let pool : ReadOnlyArray[String] = [
    "hello world", "  foo\\tbar\\n  ", "a,b,,c,d", "AbCdEf123", "caf\\u00e9",
    "cafe\\u0301", "a\\uD83D\\uDE00b", "xyzxyzxyz", "", "000123000", "ßİi",
  ]
  let s1 = rng.pick_ro(pool)
  let s2 = rng.pick_ro(["a", "b", ",", " ", "xy", "e", "", "0"])
  let i1 = rng.next_range(-5, 12)
  let i2 = rng.next_range(-5, 12)
  let pad = rng.next_range(0, 16)
  let rep = rng.next_range(0, 4)
  "const s = '\{s1}', t = '\{s2}'; " +
  "return [s.length, s.slice(\{i1}, \{i2}), s.substring(\{i1}, \{i2}), s.split(t), s.replace(t, '#'), s.replaceAll(t, '@'), " +
  "s.padStart(\{pad}, '_+'), s.padEnd(\{pad}, '+-'), s.trim(), s.trimStart(), s.trimEnd(), " +
  "s.indexOf(t, \{i1}), s.lastIndexOf(t, \{i2}), s.includes(t), s.startsWith(t), s.endsWith(t), " +
  "s.repeat(\{rep}), s.at(\{i1}), s.charCodeAt(\{rng.next_range(0, 12)}), s.codePointAt(\{rng.next_range(0, 12)}), " +
  "s.normalize('NFC'), s.normalize('NFD'), s.toLowerCase(), s.toUpperCase()];"
}

///|
fn gen_diff_object(rng : Rng) -> String {
  let k1 = rng.pick_ro(["a", "b", "0", "10", "2", "z"])
  let k2 = rng.pick_ro(["b", "c", "1", "0", "x", "y"])
  let v1 = rng.next_range(-5, 20)
  let v2 = rng.next_range(-5, 20)
  "const proto = { p: \{v1}, [\{json_escape(k1)}]: 99 }; " +
  "const o = Object.create(proto); " +
  "o[\{json_escape(k1)}] = \{v1}; o[\{json_escape(k2)}] = \{v2}; o[3] = 'three'; o[1] = 'one'; " +
  "Object.defineProperty(o, 'hid', { value: 77, enumerable: false, configurable: true }); " +
  "Object.defineProperty(o, 'g', { get() { return this[\{json_escape(k2)}] + 1; }, enumerable: true }); " +
  "const assigned = Object.assign({ init: 0 }, o); " +
  "const fromE = Object.fromEntries(Object.entries(o)); " +
  "const grouped = Object.groupBy([1, 2, 3, 4, 5], x => x % 2 === 0 ? 'e' : 'o'); " +
  "return [Object.keys(o), Object.getOwnPropertyNames(o), Object.values(o), Object.entries(o), Object.hasOwn(o, 'p'), Object.hasOwn(o, 'hid'), assigned, fromE, grouped, Reflect.ownKeys(o)];"
}

///|
fn gen_diff_map_set(rng : Rng) -> String {
  let a1 = rng.next_range(0, 6)
  let a2 = rng.next_range(0, 6)
  let a3 = rng.next_range(0, 6)
  let b1 = rng.next_range(0, 6)
  let b2 = rng.next_range(0, 6)
  let b3 = rng.next_range(0, 6)
  "const m = new Map([[-0, 'zero'], [NaN, 'nan'], [\{a1}, 'a'], [\{a2}, 'b']]); " +
  "m.set(0, 'plus-zero'); m.delete(\{a1}); m.set(\{a3}, 'c'); " +
  "const s1 = new Set([\{a1}, \{a2}, \{a3}, NaN, -0]); " +
  "const s2 = new Set([\{b1}, \{b2}, \{b3}, 0]); " +
  "const mg = Map.groupBy([1, 2, 3, 4, 5], x => x % 3); " +
  "return [[...m.entries()], m.get(0), m.get(NaN), m.size, " +
  "[...s1.union(s2)], [...s1.intersection(s2)], [...s1.difference(s2)], [...s1.symmetricDifference(s2)], " +
  "s1.isSubsetOf(s2), s1.isSupersetOf(s2), s1.isDisjointFrom(s2), [...mg.entries()]];"
}

///|
fn gen_diff_json(rng : Rng) -> String {
  let n1 = rng.next_range(-50, 50)
  let n2 = rng.next_range(-50, 50)
  let sp = rng.pick_ro(["0", "2", "'--'", "undefined"])
  "const obj = { a: \{n1}, b: [\{n2}, undefined, NaN, -0, null, true, 'hi\\n\"q\"'], c: { toJSON() { return \{n1 + n2}; } }, d: JSON.rawJSON('12345678901234567890') }; " +
  "const s1 = JSON.stringify(obj, null, \{sp}); " +
  "const s2 = JSON.stringify(obj, ['a', 'c']); " +
  "const s3 = JSON.stringify(obj, (k, v) => typeof v === 'number' ? v + 1 : v); " +
  "const p1 = JSON.parse(s1, (k, v) => typeof v === 'number' ? v * 2 : v); " +
  "return [s1, s2, s3, p1];"
}

///|
fn gen_diff_regexp(rng : Rng) -> String {
  let pats : ReadOnlyArray[(String, String, String)] = [
    ("(a+)(b+)", "gi", "AAbb aB aabb"),
    ("(?<w>[a-z]+)-(?<n>\\d+)", "dg", "foo-12 bar-345"),
    ("(?<=foo)\\d+", "g", "foo1 bar2 foo34"),
    ("(?<!foo)\\d+", "g", "foo1 bar2 baz3"),
    ("(\\w+)\\s+\\1", "i", "the THE quick"),
    ("[\\p{ASCII}&&\\p{Decimal_Number}]+", "gv", "abc123def45"),
    ("(?i:abc)def", "", "ABCdef ABCDEF"),
    ("a|ab", "g", "ab a ab"),
    ("(?:(?<a>x)|(?<a>y))\\k<a>", "g", "xx yy xy"),
    ("^\\w+", "gm", "one\\ntwo\\nthree"),
  ]
  let item = rng.pick_ro(pats)
  let pat = json_escape(item.0)
  let fl = json_escape(item.1)
  let inp = json_escape(item.2)
  "const r = new RegExp(\{pat}, \{fl}); const s = \{inp}; " +
  "const ex = r.exec(s); r.lastIndex = 0; " +
  "const m = s.match(r); r.lastIndex = 0; " +
  "const rep = s.replace(r, '[$&:$1]'); " +
  "const spl = s.split(r); " +
  "const srch = s.search(r); " +
  "return [ex ? [ex[0], ex.index, ex.groups ?? null, ex.indices ?? null] : null, m, rep, spl, srch, RegExp.escape('a+b(c)[d]')];"
}

///|
fn gen_diff_bigint(rng : Rng) -> String {
  let a = rng.next_range(-100000, 100000)
  let b = rng.next_range(-1000, 1000)
  let b_nz = if b == 0 { 7 } else { b }
  let sh = rng.next_range(0, 64)
  let rad = rng.pick_ro([2, 8, 10, 16, 36])
  "const a = BigInt(\{a}) * 1000000007n + 13n, b = BigInt(\{b_nz}); " +
  "return [a + b, a - b, a * b, a / b, a % b, a & b, a | b, a ^ b, ~a, a << \{sh}n, a >> \{sh}n, " +
  "BigInt.asIntN(32, a), BigInt.asUintN(32, a), a.toString(\{rad}), a < \{a}, a == \{a}, (b % 5n) ** 4n];"
}

///|
fn gen_diff_date(rng : Rng) -> String {
  let y = rng.next_range(1970, 2040)
  let mo = rng.next_range(0, 13)
  let d = rng.next_range(-2, 32)
  let h = rng.next_range(-1, 25)
  let mi = rng.next_range(0, 60)
  let sc = rng.next_range(0, 60)
  let ms = rng.next_range(0, 999)
  "const t = Date.UTC(\{y}, \{mo}, \{d}, \{h}, \{mi}, \{sc}, \{ms}); " +
  "const dt = new Date(t); " +
  "const iso = dt.toISOString(); " +
  "const parsed = Date.parse(iso); " +
  "dt.setUTCMonth(dt.getUTCMonth() + 1); " +
  "return [t, iso, parsed === t, dt.getUTCFullYear(), dt.getUTCMonth(), dt.getUTCDate(), dt.getUTCDay(), dt.getUTCHours(), dt.toISOString()];"
}

///|
fn gen_diff_proxy(rng : Rng) -> String {
  let base = rng.next_range(1, 50)
  let mul = rng.next_range(2, 5)
  "const log = []; const tgt = { a: \{base}, b: \{base + 1} }; " +
  "const p = new Proxy(tgt, { " +
  "  get(t, k, r) { log.push('get:' + String(k)); const v = Reflect.get(t, k, r); return typeof v === 'number' ? v * \{mul} : v; }, " +
  "  set(t, k, v, r) { log.push('set:' + String(k)); return Reflect.set(t, k, v + 1, r); }, " +
  "  has(t, k) { log.push('has:' + String(k)); return Reflect.has(t, k); }, " +
  "  deleteProperty(t, k) { log.push('del:' + String(k)); return Reflect.deleteProperty(t, k); }, " +
  "  ownKeys(t) { log.push('keys'); return Reflect.ownKeys(t); } " +
  "}); " +
  "const g1 = p.a; p.c = 10; const h1 = 'b' in p; const d1 = delete p.b; const ks = Object.keys(p); " +
  "return [g1, tgt.c, h1, d1, ks, log];"
}

///|
fn gen_diff_destructuring(rng : Rng) -> String {
  let x = rng.next_range(-20, 20)
  let y = rng.next_range(-20, 20)
  let z = rng.next_range(-20, 20)
  let k = rng.pick_ro(["alpha", "beta", "0"])
  "const log = []; const key = () => { log.push('k'); return \{json_escape(k)}; }; " +
  "const src = { \{json_escape(k)}: [undefined, \{x}, \{y}, \{z}], extra: 9 }; " +
  "const { [key()]: [a = (log.push('defA'), 100), b, ...rest], extra: ex = 0, ...orest } = src; " +
  "let p = \{x}, q = \{y}; [p, q] = [q, p]; " +
  "const fn = ({ u = 1, v = u + \{z} } = {}) => [u, v]; " +
  "return [a, b, rest, ex, orest, p, q, fn(), fn({ u: \{x} }), log];"
}

///|
fn gen_diff_closures_try(rng : Rng) -> String {
  let n = rng.next_range(3, 8)
  let throw_at = rng.next_range(0, n)
  let override_fin = rng.next_bool()
  let fin_stmt = if override_fin {
    "if (i === \{throw_at}) return -99;"
  } else {
    "trace.push('f' + i);"
  }
  "const trace = []; const fns = []; " +
  "for (let i = 0; i < \{n}; i++) { fns.push(() => i * i); } " +
  "function run(i) { " +
  "  try { trace.push('t' + i); if (i === \{throw_at}) throw new RangeError('e' + i); return i + 10; } " +
  "  catch (e) { trace.push('c' + e.name); return i + 100; } " +
  "  finally { \{fin_stmt} } " +
  "} " +
  "const outs = []; for (let i = 0; i < \{n}; i++) outs.push(run(i)); " +
  "return [fns.map(f => f()), outs, trace];"
}

///|
fn gen_diff_class_gen(rng : Rng) -> String {
  let start = rng.next_range(1, 20)
  let step = rng.next_range(1, 5)
  "class Base { #v; constructor(v) { this.#v = v; } getV() { return this.#v; } add(x) { this.#v += x; return this.#v; } } " +
  "class Sub extends Base { #s = \{step}; constructor(v) { super(v); } next() { return super.add(this.#s); } } " +
  "const sub = new Sub(\{start}); " +
  "function* inner() { try { yield sub.next(); yield sub.next(); } finally { sub.next(); } } " +
  "function* outer() { const r = yield* inner(); return [r, sub.getV()]; } " +
  "const it = outer(); const a = it.next(); const b = it.return('done'); const c = it.next(); " +
  "return [a, b, c, sub.getV()];"
}

///|
fn gen_diff_typed_iter(rng : Rng) -> String {
  let b0 = rng.next_range(0, 255)
  let b1 = rng.next_range(0, 255)
  let b2 = rng.next_range(0, 255)
  let b3 = rng.next_range(0, 255)
  let take_n = rng.next_range(1, 5)
  "const u8 = new Uint8Array([\{b0}, \{b1}, \{b2}, \{b3}]); " +
  "const b64 = u8.toBase64(); const hex = u8.toHex(); " +
  "const back1 = Array.from(Uint8Array.fromBase64(b64)); " +
  "const back2 = Array.from(Uint8Array.fromHex(hex)); " +
  "const dv = new DataView(u8.buffer); " +
  "const f16 = new Float16Array([1.5, -2.25, 0.1, 65504]); " +
  "const it = Iterator.from([1, 2, 3, 4, 5, 6]).map(x => x * 3).filter(x => x % 2 === 0).drop(1).take(\{take_n}).toArray(); " +
  "return [b64, hex, back1, back2, dv.getInt32(0, true), dv.getUint32(0, false), Array.from(f16), it];"
}

///|
fn gen_diff_mixed(rng : Rng) -> String {
  // Combine closures + destructuring + Proxy + BigInt + Array/Map/JSON in one program
  let seed_v = rng.next_range(1, 30)
  "const state = new Map(); " +
  "const data = Array.from({ length: 6 }, (_, i) => ({ id: i, v: (i + \{seed_v}) * (i % 2 ? -1 : 1) })); " +
  "for (const { id, v } of data) { state.set(id, v); } " +
  "const sorted = data.toSorted((a, b) => a.v - b.v).map(({ id, v }) => id + ':' + v); " +
  "const bi = data.reduce((acc, { v }) => acc + BigInt(v), 0n); " +
  "return [sorted, [...state.entries()], bi, JSON.stringify(sorted)];"
}

///|
///|
fn gen_diff_temporal(rng : Rng) -> String {
  let y = rng.next_range(1970, 2040)
  let mo = rng.next_range(1, 12)
  let d = rng.next_range(1, 28)
  let add_d = rng.next_range(-40, 40)
  let add_m = rng.next_range(-15, 15)
  let h = rng.next_range(0, 23)
  let mi = rng.next_range(0, 59)
  let sc = rng.next_range(0, 59)
  "const pd = Temporal.PlainDate.from({ year: \{y}, month: \{mo}, day: \{d} }); " +
  "const pd2 = pd.add({ months: \{add_m}, days: \{add_d} }); " +
  "const pt = Temporal.PlainTime.from({ hour: \{h}, minute: \{mi}, second: \{sc} }); " +
  "const pdt = pd.toPlainDateTime(pt); " +
  "const dur = pd.until(pd2); " +
  "const inst = Temporal.Instant.fromEpochMilliseconds(Date.UTC(\{y}, \{mo - 1}, \{d}, \{h}, \{mi}, \{sc})); " +
  "return [pd.toString(), pd2.toString(), pd.dayOfWeek, pd.dayOfYear, pd.daysInMonth, pd.inLeapYear, pt.toString(), pdt.round({ smallestUnit: 'minute' }).toString(), dur.toString(), inst.toString()];"
}

///|
fn gen_diff_coercion_num(rng : Rng) -> String {
  let x = gen_num_lit(rng)
  let y = rng.pick_ro(["''", "'0'", "' -12.5 '", "'0x1a'", "'NaN'", "null", "undefined", "true", "false", "[]", "[1]", "[1,2]", "{}"])
  let rad = rng.pick_ro([2, 8, 10, 16, 36])
  let digs = rng.next_range(0, 8)
  "const x = (\{x}), y = (\{y}); " +
  "const safeFixed = (n) => { try { return n.toFixed(\{digs}); } catch (e) { return e.name; } }; " +
  "const safePrec = (n) => { try { return n.toPrecision(\{digs + 1}); } catch (e) { return e.name; } }; " +
  "return [x == y, x === y, x < y, x + y, Number(y), parseInt(String(y), \{rad}), parseFloat(String(y)), x.toString(\{rad}), safeFixed(x), safePrec(x), encodeURIComponent(String(y)), Boolean(y), typeof y];"
}

///|
fn gen_diff_disposable_err(rng : Rng) -> String {
  let n = rng.next_range(1, 5)
  let throw_i = rng.next_range(0, n)
  "const log = []; let caught = null; " +
  "try { " +
  "  const ds = new DisposableStack(); " +
  "  for (let i = 0; i < \{n}; i++) { " +
  "    ds.defer(() => { log.push('d' + i); if (i === \{throw_i}) throw new TypeError('t' + i); }); " +
  "  } " +
  "  ds.dispose(); " +
  "} catch (e) { caught = [e.name, e.message, e.error ? e.error.name : null, e.suppressed ? e.suppressed.name : null]; } " +
  "return [log, caught];"
}

///|
///|
fn gen_diff_random_expr(rng : Rng) -> String {
  let vals : ReadOnlyArray[String] = [
    "0", "-0", "1", "-1", "2", "NaN", "Infinity", "-Infinity", "''", "'0'",
    "'1'", "'a'", "true", "false", "null", "undefined", "[]", "[0]", "[1,2]",
    "{}",
  ]
  let a = rng.pick_ro(vals)
  let b = rng.pick_ro(vals)
  let c = rng.pick_ro(vals)
  let op1 = rng.pick_ro(["+", "-", "*", "/", "%", "==", "!=", "===", "<", "<=", ">", ">=", "&&", "||", "??", "|", "&", "^", "<<", ">>", ">>>"])
  let op2 = rng.pick_ro(["+", "-", "*", "==", "===", "<", "&&", "||", "??"])
  "const a=(\{a}), b=(\{b}), c=(\{c}); " +
  "return [a \{op1} b, (a \{op1} b) \{op2} c, !a, !!b, typeof a, a ?? b ?? c, a ? b : c, Object.is(a, b)];"
}

///|
fn gen_diff_rx_special(rng : Rng) -> String {
  let hay = rng.pick_ro(["abc123def456ghi", "foo_bar_baz", "aaa-bbb-aaa", "a1b2c3", "x\\ny\\nz"])
  let pat = rng.pick_ro(["(?<d>\\d+)", "([a-z])(\\d)", "(a+)", "\\w+", "(?<=_)\\w+"])
  let repl = rng.pick_ro(["$$-$&-$`-$'-$1", "[$<d>:$&]", "$2$1", "X$&Y"])
  let lim = rng.next_range(0, 5)
  "const s = \{json_escape(hay)}; const r = new RegExp(\{json_escape(pat)}, 'g'); " +
  "return [s.replace(r, \{json_escape(repl)}), s.replaceAll(r, \{json_escape(repl)}), s.split(r, \{lim}), [...s.matchAll(r)].map(m => [m[0], m.index, m.groups ?? null])];"
}

///|
fn gen_diff_f16_dataview(rng : Rng) -> String {
  let n1 = rng.pick_ro(["0", "-0", "1", "-1", "0.1", "0.5", "1.337", "65504", "65520", "-65504", "1e-5", "5.96e-8", "NaN", "Infinity", "-Infinity"])
  let n2 = rng.pick_ro(["0", "1.5", "-2.75", "1024.5", "0.00006103515625", "3.14159265"])
  let le = if rng.next_bool() { "true" } else { "false" }
  "const ab = new ArrayBuffer(16); const dv = new DataView(ab); " +
  "dv.setFloat16(0, \{n1}, \{le}); dv.setFloat16(2, \{n2}, \{le}); " +
  "dv.setFloat32(4, \{n1}, \{le}); dv.setFloat64(8, \{n2}, \{le}); " +
  "const f16 = new Float16Array(ab, 0, 4); " +
  "return [dv.getFloat16(0, \{le}), dv.getFloat16(2, \{le}), dv.getFloat32(4, \{le}), dv.getFloat64(8, \{le}), Array.from(f16), Math.f16round(\{n1}), Math.f16round(\{n2})];"
}

///|
fn target5_generate(rng : Rng, case_idx : Int) -> String {
  let body = match case_idx % 20 {
    0 => gen_diff_arith(rng)
    1 => gen_diff_array(rng)
    2 => gen_diff_string(rng)
    3 => gen_diff_object(rng)
    4 => gen_diff_map_set(rng)
    5 => gen_diff_json(rng)
    6 => gen_diff_regexp(rng)
    7 => gen_diff_bigint(rng)
    8 => gen_diff_date(rng)
    9 => gen_diff_proxy(rng)
    10 => gen_diff_destructuring(rng)
    11 => gen_diff_closures_try(rng)
    12 => gen_diff_class_gen(rng)
    13 => gen_diff_typed_iter(rng)
    14 => gen_diff_temporal(rng)
    15 => gen_diff_coercion_num(rng)
    16 => gen_diff_disposable_err(rng)
    17 => gen_diff_random_expr(rng)
    18 => gen_diff_rx_special(rng)
    _ =>
      if rng.next_bool() {
        gen_diff_f16_dataview(rng)
      } else {
        gen_diff_mixed(rng)
      }
  }
  diff_fmt_prelude + body + diff_fmt_epilogue
}

///|
fn target5_limits() -> @js.SandboxLimits {
  {
    max_steps: 500_000UL,
    heap_limit: 4 * 1024 * 1024,
    max_string_len: 256 * 1024,
    max_array_len: 65_536,
    max_pending_promises: 256,
    max_value_depth: 64,
  }
}

///|
fn target5_run_case(master_seed : UInt64, case_idx : Int) -> (String, String, UInt64) {
  let rng = Rng::for_case(master_seed, 5, case_idx)
  let code = target5_generate(rng, case_idx)
  let t0 = fuzz_now_ns()
  let rt = @js.Runtime::new(limits=target5_limits())
  let out = try {
    rt.eval_to_string(code, name="diff.js")
  } catch {
    @js.JsError(message~, ..) => "UNCAUGHT:\{message}"
  }
  rt.dispose()
  let elapsed_ns = fuzz_now_ns() - t0
  (code, out, elapsed_ns)
}
