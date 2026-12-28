// Target 1 — Raw & Mutated JS Parser / Compiler / VM Fuzzer (>= 40,000 cases).
// Mix of grammar-guided ES2026 programs, mutated seed corpus, structural nesting
// bombs, and raw token/Unicode stress inputs run under tight SandboxLimits.

///|
let vm_seed_corpus : ReadOnlyArray[String] = [
  // Closures, TDZ, eval, with, mapped arguments
  "function f(a, b = () => a) { var a = 2; return [a, b(), arguments[0]]; } f(1);",
  "(function(a) { arguments[0] = 99; return a; })(1);",
  "'use strict'; (function(a) { arguments[0] = 99; return a; })(1);",
  "let x = 1; { try { x; } catch(e) {} let x = 2; eval('var y = x + 1'); }",
  "with ({ a: 1, b: 2 }) { let f = () => a + b; delete a; f(); }",
  "new Function('a', 'b=a+1', 'return eval(\"a+b\")')(10);",
  "(0, eval)('var g = 42; g');",
  // Proxy + Reflect traps on prototypes, arrays, getters, revocable
  "const p = new Proxy({ a: 1 }, { get(t, k, r) { return Reflect.get(t, k, r); }, set(t, k, v) { return Reflect.set(t, k, v); }, ownKeys(t) { return Reflect.ownKeys(t); } }); Object.assign({}, p); for (let k in p) {} JSON.stringify(p);",
  "const { proxy, revoke } = Proxy.revocable([1, 2, 3], { get(t, k) { if (k === '1') revoke(); return t[k]; } }); try { proxy.map(x => x + 1); } catch (e) {}",
  "const h = { getPrototypeOf() { return p; } }; const p = new Proxy({}, h); try { ({}) instanceof p; } catch (e) {} try { Object.prototype.isPrototypeOf.call(p, {}); } catch (e) {}",
  "const arr = [1, 2, 3, 4]; const p = new Proxy(arr, { get(t, k, r) { if (k === 'length') return 1000000; return Reflect.get(t, k, r); } }); try { Array.prototype.join.call(p, ','); } catch (e) {}",
  "const p = new Proxy(function(x){ return x; }, { apply(t, th, a) { return Reflect.apply(t, th, a) + 1; }, construct(t, a, nt) { return { a, nt }; } }); p(5); new p(6);",
  // async/await + generators + yield* + try/catch/finally
  "function* g1() { try { yield 1; yield 2; } finally { yield 3; } } function* g2() { return yield* g1(); } const it = g2(); it.next(); it.return(99); it.next();",
  "async function* ag() { try { yield await Promise.resolve(1); yield await Promise.reject(2); } catch (e) { yield e + 10; } finally { yield 99; } } (async () => { for await (const v of ag()) {} })();",
  "async function f() { try { return await Promise.all([Promise.resolve(1), Promise.reject(2)]); } catch (e) { return e; } finally { await 0; } } f();",
  "function* g() { try { yield 1; } catch (e) { yield e; } finally { throw new Error('fin'); } } const it = g(); it.next(); try { it.throw('boom'); } catch (e) {}",
  // Classes + #private + super + static blocks + extends null / Proxy
  "class A { #x = 1; static #s = 2; static { this.#s += 1; } getX() { return this.#x; } m() { return 'A'; } } class B extends A { #y = 2; m() { return super.m() + this.#y + this.getX(); } } new B().m();",
  "class NullSub extends null { constructor() { return Object.create(new.target.prototype); } } new NullSub();",
  "class ArrSub extends Array { static get [Symbol.species]() { return Array; } } new ArrSub(1, 2, 3).map(x => x * 2);",
  "class Brand { #p = 1; static has(o) { return #p in o; } } Brand.has(new Brand()); Brand.has({});",
  // Destructuring defaults + rest + computed keys
  "const k = 'foo'; const { [k]: [a = 1, ...rest] = [10, 20, 30], b = a + 1 } = { foo: [undefined, 2, 3] }; [a, rest, b];",
  "let a = 1, b = 2; [a, b] = [b, a]; ({ a: [b = 5] } = { a: [] });",
  "const obj = { get x() { throw 1; } }; try { const { x, ...r } = obj; } catch (e) {}",
  // BigInt + TypedArray + DataView + detached / resizable ArrayBuffer
  "const ab = new ArrayBuffer(16, { maxByteLength: 64 }); const u8 = new Uint8Array(ab); const f16 = new Float16Array(ab); const dv = new DataView(ab); dv.setBigInt64(0, 1234567890123456789n, true); ab.resize(32); u8.set([1,2,3]); const ab2 = ab.transfer(8); try { u8[0]; } catch (e) {} ab2.byteLength;",
  "const u8 = Uint8Array.fromBase64('SGVsbG8='); u8.toHex(); Uint8Array.fromHex('deadbeef').toBase64();",
  "let x = (1n << 1000n) - 1n; BigInt.asIntN(64, x); BigInt.asUintN(64, -x); (x ** 2n).toString(36);",
  "const ta = new Int32Array([5, 1, 4, 2, 3]); ta.sort((a, b) => { if (a === 4) ta.buffer.transfer(); return a - b; });",
  // Temporal
  "const d = Temporal.PlainDate.from('2026-02-28').add({ days: 1, months: 2 }); const dt = d.toPlainDateTime('12:34:56.789'); dt.round({ smallestUnit: 'minute' }).toString();",
  "const inst = Temporal.Instant.from('2026-01-01T00:00:00Z'); const zdt = inst.toZonedDateTimeISO('UTC'); zdt.since(zdt.subtract({ hours: 5 })).total({ unit: 'second' });",
  "Temporal.Duration.from({ years: 1, months: 2, days: 3, hours: 4 }).round({ largestUnit: 'day', relativeTo: '2026-01-01' }).toString();",
  "Temporal.PlainYearMonth.from({ year: 2026, month: 12 }).add({ months: 1 }).toString(); Temporal.PlainMonthDay.from('02-29').toPlainDate({ year: 2024 }).toString();",
  // using / await using / DisposableStack / AsyncDisposableStack
  "{ using s = new DisposableStack(); s.defer(() => {}); s.use({ [Symbol.dispose]() { throw new Error('d1'); } }); s.use({ [Symbol.dispose]() { throw new Error('d2'); } }); }",
  "(async () => { await using s = new AsyncDisposableStack(); s.defer(async () => {}); s.adopt(1, () => {}); })();",
  // ShadowRealm
  "const r = new ShadowRealm(); const fn = r.evaluate('(x) => x * 2'); fn(21);",
  "const r = new ShadowRealm(); try { r.evaluate('throw new TypeError(\"cross\")'); } catch (e) { e.name; }",
  // RegExp
  "/(?<a1>a+)(?i:b+)\\k<a1>/dgv.exec('aaaBBaaa');",
  "new RegExp('[\\\\p{ASCII}&&\\\\p{Decimal_Number}]', 'v').exec('5');",
  "'abc123def456'.replace(/(?<n>\\d+)/g, (_, n, off, s, g) => g.n + ':' + off);",
  "'a,b,,c'.split(/(,)/); [...'aba'.matchAll(/a/g)]; RegExp.escape('a+b*c?^$.()|[]{}');",
  // Iterator helpers + Set methods
  "Iterator.from([1, 2, 3, 4, 5]).map(x => x * 2).filter(x => x > 4).drop(1).take(2).toArray();",
  "Iterator.zip([[1, 2], ['a', 'b', 'c']], { mode: 'longest', padding: [0, ''] }).toArray();",
  "Iterator.concat([1, 2], new Set([3, 4])).flatMap(x => [x, -x]).reduce((a, b) => a + b, 0);",
  "const a = new Set([1, 2, 3]), b = new Set([2, 3, 4]); [a.union(b).size, a.intersection(b).size, a.difference(b).size, a.symmetricDifference(b).size, a.isSubsetOf(b), a.isDisjointFrom(b)];",
  "const badSetLike = { size: 2, has() { return true; }, keys() { return { next() { return { value: 1, done: false }; } }; } }; try { new Set([1]).intersection(badSetLike); } catch (e) {}",
  // JSON / structuredClone
  "const o = { a: 1 }; o.self = o; structuredClone(o);",
  "JSON.parse('{\"a\":1,\"b\":[2,3]}', function(k, v, ctx) { if (k === 'a') this.c = 9; return v; });",
  "JSON.stringify({ a: JSON.rawJSON('12345678901234567890'), b: [1, undefined, 2] }, (k, v) => v, 2);",
  // Promise + custom species + hostile thenable
  "class MyP extends Promise {} MyP.resolve(1).then(x => x + 1);",
  "Promise.try(() => 42); const { promise, resolve } = Promise.withResolvers(); resolve(7); promise;",
  "const thenable = { get then() { throw new Error('then-bomb'); } }; Promise.resolve(thenable).catch(() => 'ok');",
  // WeakMap / WeakRef / Object.groupBy / Array sparse
  "const wm = new WeakMap(); const k = {}; wm.set(k, 123); const wr = new WeakRef(k); wr.deref() === k;",
  "Object.groupBy([1, 2, 3, 4], x => x % 2 ? 'odd' : 'even'); Map.groupBy(['a', 'bb', 'c'], s => s.length);",
  "const a = []; a[1000] = 1; a.splice(0, 1, 2, 3); a.flat(2); a.toSpliced(0, 1); a.with(0, 9);",
  // Unicode, surrogates, BOM, zero-width, escapes
  "\uFEFFconst \\u{61}\\u200C = '\\uD800\\uDFFF\\uD800'; \\u{61}\\u200C.normalize('NFKD').isWellFormed();",
  "const s = 'a\\uD800b'; s.toWellFormed(); encodeURIComponent('hello'); try { encodeURI('\\uD800'); } catch (e) {}",
  // Sandbox stress / adversarial patterns
  "let s = 'a'; for (let i = 0; i < 40; i++) s = s + s;",
  "try { 'x'.repeat(1e9); } catch (e) {}",
  "try { new Array(1e9); } catch (e) {}",
  "try { let a = [1]; for (let i = 0; i < 30; i++) a = [a, a]; JSON.stringify(a); } catch (e) {}",
  "function r(n) { return r(n + 1); } try { r(0); } catch (e) {}",
  "while (true) {}",
  "try { while (true) {} } catch (e) { 'escaped'; }",
  "const o = {}; for (let i = 0; i < 500; i++) o['k' + i] = i; Object.entries(o);",
  "let b = 1n; for (let i = 0; i < 100; i++) b = b * 1000000007n + 1n; b.toString(16);",
  "const a = [1, 2, 3]; a.sort(() => { a.length = 0; a.push(9, 8, 7, 6); return -1; });",
  "const m = new Map([[1, 'a'], [2, 'b']]); for (const [k, v] of m) { m.delete(k); if (m.size < 20) m.set(k + 2, v); }",
  "const o = { get toString() { return () => o + ''; } }; try { '' + o; } catch (e) {}",
  "const d = new Date('2026-02-30T25:99:99.999Z'); d.toISOString();",
  "new Intl.NumberFormat('en-US', { style: 'currency', currency: 'USD' }).format(1234.56);",
  "Object.defineProperty(Array.prototype, '0', { get() { return 42; }, configurable: true }); [ , 1].map(x => x);",
  "const a = [1, 2, 3]; Object.freeze(a); try { a.push(4); } catch (e) {} try { a.reverse(); } catch (e) {}",
  "class C { static [Symbol.hasInstance](x) { return true; } } ({}) instanceof C;",
  "const sym = Symbol.for('fuzz'); const o = { [sym]: 1 }; Reflect.ownKeys(o);",
  "eval('function f(){ return 1; }'); f();",
  "switch (2) { case 1: break; default: case 2: let x = 3; break; }",
  "lbl: for (let i = 0; i < 3; i++) { try { if (i === 1) continue lbl; if (i === 2) break lbl; } finally { i += 0; } }",
  // Extra adversarial VM / GC / TypedArray / Temporal / BigInt / Unicode / Proxy / Module stress seeds
  "const ab = new ArrayBuffer(32, { maxByteLength: 64 }); const ta = new Uint32Array(ab); ta.set([1,2,3,4,5,6,7,8]); ta.copyWithin(0, { valueOf() { ab.resize(8); return 2; } });",
  "const ab = new ArrayBuffer(32, { maxByteLength: 64 }); const ta = new Int16Array(ab); ta.fill({ valueOf() { ab.transfer(); return 7; } });",
  "const u8 = new Uint8Array(8); u8.setFromBase64('SGVsbG8gd29ybGQ='); u8.setFromHex('deadbeef01020304');",
  "const a = []; a.length = 0xFFFFFFFF; try { a.unshift(1); } catch (e) {} try { a.push(1); } catch (e) {} try { a.splice(0, 0, 1); } catch (e) {}",
  "const a = [1, 2, 3]; a.constructor = { [Symbol.species]: function(n) { return new Proxy({}, { defineProperty() { return false; } }); } }; try { a.map(x => x); } catch (e) {}",
  "const p = new Proxy({ a: 1, b: 2 }, { ownKeys() { return ['a', 'b', 'c']; }, getOwnPropertyDescriptor(t, k) { return { enumerable: true, configurable: true, value: 1 }; } }); Object.entries(p); Object.getOwnPropertyDescriptors(p);",
  "try { Temporal.PlainDate.from('+275760-09-13').add({ days: 1 }); } catch (e) {} Temporal.Instant.fromEpochNanoseconds(8640000000000000000000n).toString();",
  "Temporal.Duration.from('P999999Y999999M999999DT999999H999999M999999.999999999S').toString();",
  "try { Temporal.ZonedDateTime.from('2026-01-01T00:00:00+00:00[UTC]').withTimeZone('+23:59').toString(); } catch (e) {}",
  "try { '\\uFDFA'.repeat(2000).normalize('NFKD'); } catch (e) {} try { '\\u0301'.repeat(4000).normalize('NFC'); } catch (e) {}",
  "try { BigInt('0x' + 'f'.repeat(16000)).toString(36); } catch (e) {} try { (1n << 1000000n).toString(10); } catch (e) {}",
  "Number('0.' + '0'.repeat(10000) + '1'); parseFloat('1e' + '9'.repeat(1000)); (1.23456).toFixed(100); (1e-20).toPrecision(100);",
  "const r = /a/g; Object.defineProperty(r, 'lastIndex', { value: { valueOf() { return 1e9; } } }); try { r.exec('aaa'); } catch (e) {}",
  "const o = {}; let cur = o; for (let i = 0; i < 6000; i++) { const n = {}; Object.setPrototypeOf(n, cur); cur = n; } cur.x;",
  "const d = new Date(8.64e15); d.setUTCFullYear(-271821); d.toISOString(); Date.parse('2026-01-01T00:00:00.00000000000000000000Z');",
  "const f = new Function('a', 'b', 'return a + b'); const b = f.bind(null, 1).bind(null, 2); b();",
  "const s = new Set([1, 2, 3]); const o = { size: 1e9, has() { return true; }, keys() { return [1, 2][Symbol.iterator](); } }; s.intersection(o); s.isSubsetOf(o);",
  "const wm = new WeakMap(); let k = {}; for (let i = 0; i < 200; i++) { const n = {}; wm.set(k, n); k = n; }",
  "function* g() { using d = new DisposableStack(); d.defer(() => {}); yield 1; yield 2; } const it = g(); it.next(); it.return(0);",
  "try { JSON.parse('['.repeat(400) + ']'.repeat(400)); } catch (e) {}",
  "try { eval('('.repeat(400) + '1' + ')'.repeat(400)); } catch (e) {}",
  "const sr = new ShadowRealm(); try { const f = sr.evaluate('() => { const r2 = new ShadowRealm(); return r2.evaluate(\"x => x+1\")(41); }'); f(); } catch (e) {}",
  // Fuel-bypass & stack-overflow adversarial stress probes
  "try { const a = new Array(50000).fill(1); a.sort((x, y) => y - x); } catch (e) {}",
  "try { const a = new Array(50000).fill(1); a.toSorted(); } catch (e) {}",
  "try { const a = new Array(50000).fill('ab'); a.join(','); } catch (e) {}",
  "try { const a = new Array(50000).fill(1); a.reverse(); a.copyWithin(1, 0); a.indexOf(9); a.lastIndexOf(9); a.includes(9); } catch (e) {}",
  "try { const a = new Array(50000).fill([1, 2]); a.flat(2); } catch (e) {}",
  "try { const s = 'a'.repeat(100000); s.replaceAll('a', 'bb'); } catch (e) {}",
  "try { const s = 'a'.repeat(100000); s.split('a'); } catch (e) {}",
  "try { const s = 'a'.repeat(100000); s.localeCompare('a'.repeat(100000)); } catch (e) {}",
  "try { const s = 'A'.repeat(100000); s.toLowerCase(); s.toUpperCase(); s.toLocaleLowerCase(); s.toLocaleUpperCase(); } catch (e) {}",
  "try { const s = ' '.repeat(100000) + 'x' + ' '.repeat(100000); s.trim(); } catch (e) {}",
  "try { const u = new Uint8Array(60000); u.toBase64(); u.toHex(); } catch (e) {}",
  "try { Uint8Array.fromBase64('AAAA'.repeat(20000)); } catch (e) {}",
  "try { Uint8Array.fromHex('ff'.repeat(40000)); } catch (e) {}",
  "try { const u = new Float64Array(40000); u.sort(); } catch (e) {}",
  "try { JSON.parse('[' + '1,'.repeat(30000) + '1]'); } catch (e) {}",
  "try { JSON.stringify(new Array(30000).fill(1)); } catch (e) {}",
  "try { structuredClone(new Array(30000).fill(1)); } catch (e) {}",
  "try { BigInt('9'.repeat(40000)); } catch (e) {}",
  "try { const a = (1n << 50000n) + 7n; const b = (1n << 25000n) + 3n; a / b; a % b; a * b; } catch (e) {}",
  "try { (3n ** 40000n).toString(10); } catch (e) {}",
  "try { parseInt('9'.repeat(50000), 10); parseFloat('0.' + '0'.repeat(50000) + '1'); } catch (e) {}",
  "try { Date.parse(' '.repeat(50000) + '2026-01-01'); } catch (e) {}",
  "try { Temporal.PlainDate.from('2026-01-01' + '[UTC]'.repeat(1000)); } catch (e) {}",
  "try { new RegExp('(a|b)'.repeat(1000)).test('ab'.repeat(500)); } catch (e) {}",
  "try { new RegExp('a|'.repeat(3000) + 'b').test('c'.repeat(500)); } catch (e) {}",
  "try { new RegExp('[' + 'a-z0-9'.repeat(2000) + ']+').test('z'.repeat(1000)); } catch (e) {}",
  "try { new RegExp('\\\\p{Letter}'.repeat(200), 'u').test('a'.repeat(200)); } catch (e) {}",
  "try { eval('1+'.repeat(20000) + '1'); } catch (e) {}",
  "try { eval('('.repeat(4000) + '1' + ')'.repeat(4000)); } catch (e) {}",
  "try { eval('['.repeat(4000) + '1' + ']'.repeat(4000)); } catch (e) {}",
  "try { eval('{'.repeat(4000) + '}' .repeat(4000)); } catch (e) {}",
  "try { JSON.parse('['.repeat(4000) + ']'.repeat(4000)); } catch (e) {}",
  "try { JSON.parse('{\"a\":'.repeat(4000) + '1' + '}'.repeat(4000)); } catch (e) {}",
  "try { const m = new Map(); for (let i = 0; i < 3000; i++) m.set(i, i); structuredClone(m); } catch (e) {}",
  "try { const o = {}; for (let i = 0; i < 3000; i++) o['k' + i] = i; Object.assign({}, o); Object.fromEntries(Object.entries(o)); } catch (e) {}",
  "try { encodeURIComponent('\\u00e9'.repeat(30000)); } catch (e) {}",
  "try { decodeURIComponent('%20'.repeat(30000)); } catch (e) {}",
]

///|
let js_idents : ReadOnlyArray[String] = [
  "a", "b", "c", "x", "y", "z", "f", "g", "o", "p", "r", "s", "t", "v", "k",
  "_", "$", "arguments", "eval", "this",
]

///|
let js_binops : ReadOnlyArray[String] = [
  "+", "-", "*", "/", "%", "**", "==", "!=", "===", "!==", "<", "<=", ">", ">=",
  "&", "|", "^", "<<", ">>", ">>>", "&&", "||", "??", "in", "instanceof", ",",
]

///|
let js_unops : ReadOnlyArray[String] = [
  "!", "~", "+", "-", "typeof ", "void ", "delete ",
]

///|
let js_tokens : ReadOnlyArray[String] = [
  "(", ")", "[", "]", "{", "}", ";", ",", ".", "?.", "...", "=>", ":", "?",
  "=", "+=", "??=", "&&=", "||=", "**=", ">>>=", "==", "===", "!=", "+", "-",
  "*", "/", "%", "**", "&", "|", "^", "~", "!", "++", "--", "let", "const",
  "var", "function", "function*", "async", "await", "yield", "yield*", "class",
  "extends", "super", "new", "new.target", "return", "throw", "try", "catch",
  "finally", "if", "else", "for", "of", "in", "while", "do", "switch", "case",
  "default", "break", "continue", "with", "using", "import", "export", "from",
  "as", "static", "get", "set", "#p", "this", "null", "true", "false",
  "undefined", "NaN", "Infinity", "0", "1", "-0", "1e309", "0n", "99999999999999999999999n",
  "'a'", "\"b\"", "`x${a}`", "/a+/gu", "/*", "*/", "//", "\\u{61}", "\uFEFF",
  "\u200C", "\u2028", "\\uD800", "\\uDFFF", "\u0000", "a", "b", "x", "eval",
  "arguments", "Proxy", "Reflect", "Symbol", "BigInt", "Array", "Object",
  "Promise", "RegExp", "Map", "Set", "WeakMap", "Temporal", "Uint8Array",
  "ArrayBuffer", "DataView", "JSON", "Math", "Date", "Error", "ShadowRealm",
]

///|
fn gen_expr(rng : Rng, depth : Int) -> String {
  if depth <= 0 || rng.chance(1, 3) {
    match rng.next_int(18) {
      0 => rng.pick_ro(js_idents)
      1 => rng.next_range(-100, 100).to_string()
      2 =>
        rng.pick_ro([
          "0", "-0", "NaN", "Infinity", "-Infinity", "1e308", "2147483647",
          "-2147483648", "0.1", "9007199254740993",
        ])
      3 => rng.pick_ro(["0n", "1n", "-1n", "64n", "123456789012345678901234567890n"])
      4 => rng.pick_ro(["''", "'abc'", "'\\uD800'", "'a\\0b'", "'__proto__'"])
      5 => rng.pick_ro(["true", "false", "null", "undefined"])
      6 => "[]"
      7 => "{}"
      8 => "[1, , 3]"
      9 => "{ a: 1, get b() { return 2; }, [Symbol.toPrimitive]() { return 3; } }"
      10 => "new Map([[1, 2]])"
      11 => "new Set([1, 2, 3])"
      12 => "new Uint8Array([1, 2, 3, 4])"
      13 => "new ArrayBuffer(16)"
      14 => "/(a+)+/gi"
      15 => "Promise.resolve(1)"
      16 => "Symbol('s')"
      _ => "(() => 1)"
    }
  } else {
    let d = depth - 1
    match rng.next_int(18) {
      0 => "(\{gen_expr(rng, d)} \{rng.pick_ro(js_binops)} \{gen_expr(rng, d)})"
      1 => "(\{rng.pick_ro(js_unops)}(\{gen_expr(rng, d)}))"
      2 => "(\{gen_expr(rng, d)} ? \{gen_expr(rng, d)} : \{gen_expr(rng, d)})"
      3 => "[\{gen_expr(rng, d)}, ...[\{gen_expr(rng, d)}]]"
      4 => "{ [\{gen_expr(rng, d)}]: \{gen_expr(rng, d)}, ...(\{gen_expr(rng, d)}) }"
      5 => "(\{gen_expr(rng, d)})?.[\{gen_expr(rng, d)}]"
      6 => "(\{gen_expr(rng, d)})(\{gen_expr(rng, d)})"
      7 => "`x${\{gen_expr(rng, d)}}y`"
      8 => "(function(p = \{gen_expr(rng, d)}, ...r) { return [p, r, arguments.length]; })(\{gen_expr(rng, d)})"
      9 => "new Proxy(\{gen_expr(rng, d)}, { get(t, k, r) { return Reflect.get(t, k, r); }, has(t, k) { return Reflect.has(t, k); } })"
      10 => "JSON.stringify(\{gen_expr(rng, d)})"
      11 => "structuredClone(\{gen_expr(rng, d)})"
      12 => "Object.keys(\{gen_expr(rng, d)})"
      13 => "Array.from(\{gen_expr(rng, d)})"
      14 => "Reflect.ownKeys(\{gen_expr(rng, d)})"
      15 => "Iterator.from([\{gen_expr(rng, d)}]).map(v => v).toArray()"
      16 => "Promise.all([\{gen_expr(rng, d)}])"
      _ => "((x = \{gen_expr(rng, d)}) => x)(\{gen_expr(rng, d)})"
    }
  }
}

///|
fn gen_stmt(rng : Rng, depth : Int) -> String {
  if depth <= 0 {
    return "try { \{gen_expr(rng, 2)}; } catch (e) {}"
  }
  let d = depth - 1
  match rng.next_int(16) {
    0 => "let \{rng.pick_ro(["a", "b", "c", "x", "y"])} = \{gen_expr(rng, 2)};"
    1 => "var \{rng.pick_ro(["a", "b", "x", "v"])} = \{gen_expr(rng, 2)};"
    2 => "try { \{gen_stmt(rng, d)} } catch (e) { \{gen_expr(rng, 1)}; } finally { \{gen_expr(rng, 1)}; }"
    3 => "for (let i = 0; i < \{rng.next_range(1, 5)}; i++) { \{gen_stmt(rng, d)} }"
    4 => "for (const v of [1, 2, 3]) { \{gen_stmt(rng, d)} }"
    5 => "for (const k in (\{gen_expr(rng, 1)})) { \{gen_expr(rng, 1)}; }"
    6 => "if (\{gen_expr(rng, 1)}) { \{gen_stmt(rng, d)} } else { \{gen_stmt(rng, d)} }"
    7 => "function* g\{depth}(p = 1) { try { yield p; yield* [2, 3]; } finally { \{gen_expr(rng, 1)}; } } [...g\{depth}()];"
    8 => "async function af\{depth}() { try { return await (\{gen_expr(rng, 2)}); } catch (e) { return e; } finally { await 0; } } af\{depth}();"
    9 => "class C\{depth} { #f = \{gen_expr(rng, 1)}; static { this.k = 1; } m() { return this.#f; } } new C\{depth}().m();"
    10 => "const { a: da = 1, ...dr } = (\{gen_expr(rng, 2)}) ?? {};"
    11 => "const [ea = 1, , ...er] = [\{gen_expr(rng, 1)}, \{gen_expr(rng, 1)}];"
    12 => "{ using ds = new DisposableStack(); ds.defer(() => { \{gen_expr(rng, 1)}; }); \{gen_stmt(rng, d)} }"
    13 => "try { eval(\{json_escape(gen_expr(rng, 2))}); } catch (e) {}"
    14 => "switch (\{gen_expr(rng, 1)}) { case 0: \{gen_stmt(rng, d)} break; default: \{gen_expr(rng, 1)}; }"
    _ => "try { \{gen_expr(rng, 3)}; } catch (e) {}"
  }
}

///|
fn gen_grammar_program(rng : Rng) -> String {
  let sb = StringBuilder()
  if rng.chance(1, 3) {
    sb.write_string("'use strict';\n")
  }
  let n_stmts = rng.next_range(2, 6)
  for _i = 0; _i < n_stmts; _i = _i + 1 {
    sb.write_string(gen_stmt(rng, rng.next_range(1, 3)))
    sb.write_char('\n')
  }
  sb.to_string()
}

///|
fn gen_deep_nesting(rng : Rng) -> String {
  let depth = rng.next_range(100, 4000)
  let sb = StringBuilder(capacity=depth * 6)
  match rng.next_int(13) {
    0 => {
      for _i = 0; _i < depth; _i = _i + 1 { sb.write_char('(') }
      sb.write_char('1')
      for _i = 0; _i < depth; _i = _i + 1 { sb.write_char(')') }
    }
    1 => {
      for _i = 0; _i < depth; _i = _i + 1 { sb.write_char('[') }
      sb.write_char('1')
      for _i = 0; _i < depth; _i = _i + 1 { sb.write_char(']') }
    }
    2 => {
      for _i = 0; _i < depth; _i = _i + 1 { sb.write_string("{a:") }
      sb.write_char('1')
      for _i = 0; _i < depth; _i = _i + 1 { sb.write_char('}') }
    }
    3 => {
      for _i = 0; _i < depth; _i = _i + 1 { sb.write_string("try{") }
      sb.write_string("1;")
      for _i = 0; _i < depth; _i = _i + 1 { sb.write_string("}catch{}") }
    }
    4 => {
      for _i = 0; _i < depth; _i = _i + 1 { sb.write_string("()=>") }
      sb.write_char('1')
    }
    5 => {
      sb.write_char('a')
      for _i = 0; _i < depth; _i = _i + 1 { sb.write_string("?.b") }
    }
    6 => {
      sb.write_string("1")
      for _i = 0; _i < depth; _i = _i + 1 { sb.write_string("+1") }
    }
    7 => {
      for _i = 0; _i < depth; _i = _i + 1 { sb.write_string("`${") }
      sb.write_char('1')
      for _i = 0; _i < depth; _i = _i + 1 { sb.write_string("}`") }
    }
    8 => {
      // Huge numeric literal / bigint literal / string literal
      sb.write_string("let x = ")
      if rng.next_bool() {
        sb.write_string("9")
        for _i = 0; _i < depth * 4; _i = _i + 1 { sb.write_char('9') }
        if rng.next_bool() { sb.write_char('n') } else { sb.write_string(".5e99999") }
      } else {
        sb.write_string("0x")
        for _i = 0; _i < depth * 4; _i = _i + 1 { sb.write_char('f') }
        sb.write_char('n')
      }
      sb.write_char(';')
    }
    9 => {
      // Deeply nested function declarations / closures
      for i = 0; i < depth; i = i + 1 { sb.write_string("function f\{i}(){") }
      sb.write_string("return 1;")
      for _i = 0; _i < depth; _i = _i + 1 { sb.write_char('}') }
    }
    10 => {
      // Deeply nested if/else chains
      for _i = 0; _i < depth; _i = _i + 1 { sb.write_string("if(1)") }
      sb.write_string("1;")
    }
    11 => {
      // Deeply nested destructuring patterns
      sb.write_string("let ")
      for _i = 0; _i < depth; _i = _i + 1 { sb.write_string("[") }
      sb.write_char('x')
      for _i = 0; _i < depth; _i = _i + 1 { sb.write_string("]") }
      sb.write_string(" = 0;")
    }
    _ => {
      // Unterminated strings/comments/templates/regexps
      let prefix = rng.pick_ro([
        "/*", "'unterminated\\", "\"unterminated", "`unterminated${1+", "/[unterminated",
        "function f(", "class C extends ", "let {a: [b = ",
      ])
      sb.write_string(prefix)
      for _i = 0; _i < depth; _i = _i + 1 {
        sb.write_string(rng.pick_ro(["a", "\\", "$", "{", "(", "[", "\\uD800", "/"]))
      }
    }
  }
  sb.to_string()
}

///|
fn mutate_js_source(rng : Rng, src : String, other : String) -> String {
  let units : Array[Int] = Array(capacity=src.length() + 32)
  for i = 0; i < src.length(); i = i + 1 {
    units.push(src.code_unit_at(i).to_int())
  }
  let ops = rng.next_range(1, 6)
  for _o = 0; _o < ops; _o = _o + 1 {
    let n = units.length()
    match rng.next_int(9) {
      0 if n > 0 => {
        // Flip bit in a code unit (may create lone surrogates / control chars!)
        let idx = rng.next_int(n)
        let bit = 1 << rng.next_int(16)
        units[idx] = (units[idx] ^ bit) & 0xFFFF
      }
      1 if n > 0 => {
        // Insert random JS token at random position
        let idx = rng.next_int(n + 1)
        let tok = rng.pick_ro(js_tokens)
        let next : Array[Int] = Array(capacity=n + tok.length() + 2)
        for j = 0; j < idx; j = j + 1 { next.push(units[j]) }
        next.push(32)
        for j = 0; j < tok.length(); j = j + 1 {
          next.push(tok.code_unit_at(j).to_int())
        }
        next.push(32)
        for j = idx; j < n; j = j + 1 { next.push(units[j]) }
        units.clear()
        for u in next { units.push(u) }
      }
      2 if n > 2 => {
        // Delete slice
        let idx = rng.next_int(n - 1)
        let dlen = rng.next_range(1, if n - idx < 24 { n - idx } else { 24 })
        let next : Array[Int] = Array(capacity=n - dlen)
        for j = 0; j < idx; j = j + 1 { next.push(units[j]) }
        for j = idx + dlen; j < n; j = j + 1 { next.push(units[j]) }
        units.clear()
        for u in next { units.push(u) }
      }
      3 if n > 4 && n < 8192 => {
        // Duplicate slice
        let idx = rng.next_int(n - 2)
        let clen = rng.next_range(1, if n - idx < 48 { n - idx } else { 48 })
        let dst = rng.next_int(n + 1)
        let next : Array[Int] = Array(capacity=n + clen)
        for j = 0; j < dst; j = j + 1 { next.push(units[j]) }
        for j = 0; j < clen; j = j + 1 { next.push(units[idx + j]) }
        for j = dst; j < n; j = j + 1 { next.push(units[j]) }
        units.clear()
        for u in next { units.push(u) }
      }
      4 if n > 1 && other.length() > 1 => {
        // Splice with another corpus entry
        let cut1 = rng.next_int(n)
        let cut2 = rng.next_int(other.length())
        let next : Array[Int] = Array(capacity=cut1 + other.length() - cut2)
        for j = 0; j < cut1; j = j + 1 { next.push(units[j]) }
        for j = cut2; j < other.length(); j = j + 1 {
          next.push(other.code_unit_at(j).to_int())
        }
        units.clear()
        for u in next { units.push(u) }
      }
      5 if n > 0 => {
        // Truncate
        let cut = rng.next_int(n)
        while units.length() > cut {
          let _ = units.pop()
        }
      }
      6 if n > 0 => {
        // Replace single char with special punctuation or surrogate
        let idx = rng.next_int(n)
        units[idx] = rng.pick_ro([
          0, 10, 13, 34, 39, 40, 41, 47, 59, 91, 92, 93, 96, 123, 125, 0x200C,
          0x2028, 0x2029, 0xD800, 0xDFFF, 0xFEFF, 0xFFFF,
        ])
      }
      7 => {
        // Prepend/append wrapping construct
        let wrap = rng.pick_ro([
          ("async function f(){", "} f();"),
          ("function* g(){", "} [...g()];"),
          ("class X {", "} new X();"),
          ("eval(", ");"),
          ("'use strict'; ", ""),
          ("with({a:1}){", "}"),
        ])
        let next : Array[Int] = Array(capacity=n + wrap.0.length() + wrap.1.length())
        for j = 0; j < wrap.0.length(); j = j + 1 {
          next.push(wrap.0.code_unit_at(j).to_int())
        }
        for u in units { next.push(u) }
        for j = 0; j < wrap.1.length(); j = j + 1 {
          next.push(wrap.1.code_unit_at(j).to_int())
        }
        units.clear()
        for u in next { units.push(u) }
      }
      _ => ()
    }
  }
  let sb = StringBuilder(capacity=units.length())
  for u in units {
    sb.write_char(u.unsafe_to_char())
  }
  sb.to_string()
}

///|
fn gen_random_tokens(rng : Rng) -> String {
  let count = rng.next_range(1, 60)
  let sb = StringBuilder(capacity=count * 4)
  for _i = 0; _i < count; _i = _i + 1 {
    if rng.chance(1, 10) {
      let u = rng.next_int(0x10000)
      sb.write_char(u.unsafe_to_char())
    } else {
      sb.write_string(rng.pick_ro(js_tokens))
      if rng.next_bool() {
        sb.write_char(' ')
      }
    }
  }
  sb.to_string()
}

///|
///|
fn gen_temporal_fuzz(rng : Rng) -> String {
  let y = rng.pick_ro(["-271821", "-000001", "0000", "1970", "2024", "2026", "9999", "+275760", "+999999"])
  let m = rng.pick_ro(["00", "01", "02", "12", "13", "99"])
  let d = rng.pick_ro(["00", "01", "28", "29", "30", "31", "32"])
  let h = rng.pick_ro(["00", "12", "23", "24", "99"])
  let mi = rng.pick_ro(["00", "30", "59", "60"])
  let sc = rng.pick_ro(["00", "59", "60", "61"])
  let frac = rng.pick_ro(["", ".0", ".123456789", ".999999999999"])
  let off = rng.pick_ro(["", "Z", "+00:00", "-00:00", "+23:59", "-23:59:59.999999999", "+99:00"])
  let ann = rng.pick_ro(["", "[UTC]", "[+05:30]", "[u-ca=iso8601]", "[!u-ca=gregory]", "[UTC][u-ca=iso8601]"])
  let iso = "\{y}-\{m}-\{d}T\{h}:\{mi}:\{sc}\{frac}\{off}\{ann}"
  let unit = rng.pick_ro(["'year'", "'month'", "'week'", "'day'", "'hour'", "'minute'", "'second'", "'millisecond'", "'microsecond'", "'nanosecond'"])
  let rmode = rng.pick_ro(["'ceil'", "'floor'", "'expand'", "'trunc'", "'halfCeil'", "'halfFloor'", "'halfExpand'", "'halfTrunc'", "'halfEven'"])
  let num_val = rng.pick_ro(["0", "-0", "1", "-1", "100", "-100", "1e9", "1e20", "1e308", "NaN", "Infinity"])
  match rng.next_int(6) {
    0 => "try { const x = Temporal.PlainDateTime.from(\{json_escape(iso)}); x.add({ days: \{num_val}, hours: \{num_val} }).round({ smallestUnit: \{unit}, roundingMode: \{rmode} }).toString(); } catch (e) {}"
    1 => "try { const x = Temporal.ZonedDateTime.from(\{json_escape(iso)}); x.with({ hour: \{num_val} }).round({ smallestUnit: \{unit} }).toString(); } catch (e) {}"
    2 => "try { const x = Temporal.Instant.from(\{json_escape(iso)}); x.add({ nanoseconds: \{num_val} }).round({ smallestUnit: \{unit} }).toString(); } catch (e) {}"
    3 => "try { const d = Temporal.Duration.from({ years: \{num_val}, months: \{num_val}, days: \{num_val}, nanoseconds: \{num_val} }); d.round({ smallestUnit: \{unit}, largestUnit: \{unit}, relativeTo: '2026-01-01' }).toString(); } catch (e) {}"
    4 => "try { const a = Temporal.PlainDate.from(\{json_escape(iso)}); const b = Temporal.PlainDate.from('2026-02-28'); a.until(b, { largestUnit: \{unit} }).toString(); a.since(b).toString(); } catch (e) {}"
    _ => "try { const dt = new Date(\{json_escape(iso)}); dt.toISOString(); dt.setUTCFullYear(\{num_val}); } catch (e) {}"
  }
}

///|
fn target1_generate(rng : Rng) -> (String, Int) {
  let mode = rng.next_int(100)
  let src = if mode < 34 {
    gen_grammar_program(rng)
  } else if mode < 72 {
    let s1 = rng.pick_ro(vm_seed_corpus)
    let s2 = rng.pick_ro(vm_seed_corpus)
    if rng.chance(1, 12) {
      s1 // Unmutated seed occasionally
    } else {
      mutate_js_source(rng, s1, s2)
    }
  } else if mode < 82 {
    gen_deep_nesting(rng)
  } else if mode < 90 {
    gen_temporal_fuzz(rng)
  } else {
    gen_random_tokens(rng)
  }
  // exec_mode: 0=eval (65%), 1=eval_async (15%), 2=compile+run_compiled (15%), 3=run_module (5%)
  let em = rng.next_int(20)
  let exec_mode = if em < 13 {
    0
  } else if em < 16 {
    1
  } else if em < 19 {
    2
  } else {
    3
  }
  (src, exec_mode)
}

///|
fn target1_limits() -> @js.SandboxLimits {
  {
    max_steps: 25_000UL,
    heap_limit: 2 * 1024 * 1024,
    max_string_len: 256 * 1024,
    max_array_len: 65_536,
    max_pending_promises: 256,
    max_value_depth: 64,
  }
}

///|
fn target1_run_case(master_seed : UInt64, case_idx : Int) -> (Bool, UInt64, String) {
  let rng = Rng::for_case(master_seed, 1, case_idx)
  let (src, exec_mode) = target1_generate(rng)
  let gc_stress = rng.chance(1, 5)
  let limits : @js.SandboxLimits = if gc_stress {
    {
      max_steps: 4_000UL,
      heap_limit: 512 * 1024,
      max_string_len: 128 * 1024,
      max_array_len: 16_384,
      max_pending_promises: 128,
      max_value_depth: 64,
    }
  } else {
    target1_limits()
  }
  let t0 = fuzz_now_ns()
  let rt = @js.Runtime::new(limits~, web_globals=true)
  if gc_stress {
    rt.set_gc_stress(true)
  }
  // Occasionally fuzz TZif parser via Runtime::set_date_zone
  if (case_idx & 63) == 63 {
    let tz_len = rng.next_range(0, 256)
    let tz : Array[Byte] = Array(capacity=tz_len)
    if tz_len >= 4 && rng.next_bool() {
      tz.push(b'T'); tz.push(b'Z'); tz.push(b'i'); tz.push(b'f')
      for _j = 4; _j < tz_len; _j = _j + 1 { tz.push(rng.next_byte()) }
    } else {
      for _j = 0; _j < tz_len; _j = _j + 1 { tz.push(rng.next_byte()) }
    }
    let _ = rt.set_date_zone("Fuzz/Zone", Bytes::from_array(tz)[:])
  }
  let ok = if exec_mode == 0 {
    try {
      let _ = rt.eval(src, name="fuzz.js")
      true
    } catch {
      @js.JsError(..) => false
    }
  } else if exec_mode == 1 {
    try {
      match rt.eval_async_start(src, name="fuzz.js") {
        Some(_) => true
        None => {
          rt.drain_jobs()
          let _ = rt.eval_async_finish()
          true
        }
      }
    } catch {
      @js.JsError(..) => false
    }
  } else if exec_mode == 2 {
    try {
      let compiled = @js.compile_script(src, name="fuzz.js")
      let _ = rt.run_compiled(compiled)
      true
    } catch {
      @js.JsError(..) => false
    }
  } else {
    try {
      let _ = rt.run_module("https://fuzz.test/mod.js", src, inline=true)
      rt.run_jobs()
      true
    } catch {
      @js.Throw(_) => false
    }
  }
  rt.dispose()
  let elapsed_ns = fuzz_now_ns() - t0
  (ok, elapsed_ns, src)
}
