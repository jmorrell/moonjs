// Comprehensive Milestone B1 test suite: core VM semantics, GC, Promises,
// capability-clean JsHostBridge, and adversarial SandboxLimits containment.

///|
fn eval_str(src : String) -> String raise {
  let rt = @moonjs.Runtime::new()
  rt.eval_to_string(src)
}

///|
fn eval_val(src : String) -> @moonjs.JsValue raise {
  let rt = @moonjs.Runtime::new()
  rt.eval(src)
}

///|
test "b1: arithmetic, bitwise, comparisons, and typeof" {
  assert_eq(eval_str("1 + 2 * 3"), "7")
  assert_eq(eval_str("(10 - 3) * (4 + 2) / 3"), "14")
  assert_eq(eval_str("2 ** 10"), "1024")
  assert_eq(eval_str("(-1) >>> 0"), "4294967295")
  assert_eq(eval_str("(0xFF & 0x0F) | 0x30"), "63")
  assert_eq(eval_str("NaN === NaN"), "false")
  assert_eq(eval_str("Object.is(NaN, NaN) && !Object.is(0, -0)"), "true")
  assert_eq(
    eval_str(
      "typeof 42 + ',' + typeof 'a' + ',' + typeof null + ',' + typeof undefined + ',' + typeof (() => {})",
    ),
    "number,string,object,undefined,function",
  )
  assert_eq(
    eval_str("123456789012345678901234567890n + 10n"),
    "123456789012345678901234567900",
  )
  assert_eq(eval_str("typeof 1n"), "bigint")
}

///|
test "b1: strings, UTF-16, template literals, and String methods" {
  assert_eq(eval_str("'hello' + ' ' + 'world'"), "hello world")
  assert_eq(eval_str("let x = 6; `ans=${x * 7}`"), "ans=42")
  assert_eq(eval_str("'abcdef'.slice(1, -1)"), "bcde")
  assert_eq(eval_str("'  hi \\t\\n '.trim()"), "hi")
  assert_eq(eval_str("'a,b,c'.split(',').join('-')"), "a-b-c")
  assert_eq(eval_str("'ab'.repeat(4)"), "abababab")
  assert_eq(
    eval_str("'hello'.toUpperCase() + ':' + 'WORLD'.toLowerCase()"),
    "HELLO:world",
  )
  assert_eq(eval_str("'😀'.length + ':' + '😀'.codePointAt(0)"), "2:128512")
}

///|
test "b1: objects, prototypes, descriptors, getters/setters, and symbols" {
  let s1 =
    #|const proto = { greet() { return 'hi ' + this.name; } };
    #|const obj = Object.create(proto);
    #|obj.name = 'moonsurf';
    #|obj.greet()
  assert_eq(eval_str(s1), "hi moonsurf")

  let s2 =
    #|let backing = 10;
    #|const box = {
    #|  get val() { return backing * 2; },
    #|  set val(v) { backing = v + 1; }
    #|};
    #|box.val = 20;
    #|box.val
  assert_eq(eval_str(s2), "42")

  let s3 =
    #|const s = Symbol('k');
    #|const o = { [s]: 99, a: 1, b: 2 };
    #|Object.keys(o).join(',') + ':' + o[s]
  assert_eq(eval_str(s3), "a,b:99")
}

///|
test "b1: closures, recursion, rest/spread, destructuring, arrows" {
  let s1 =
    #|function makeCounter(start) {
    #|  let n = start;
    #|  return (step = 1) => { n += step; return n; };
    #|}
    #|const c = makeCounter(10);
    #|c() + ',' + c(5) + ',' + c(2)
  assert_eq(eval_str(s1), "11,16,18")

  let s2 =
    #|function fib(n) { return n <= 1 ? n : fib(n - 1) + fib(n - 2); }
    #|fib(15)
  assert_eq(eval_str(s2), "610")

  let s3 =
    #|const [first, , ...rest] = [10, 20, 30, 40];
    #|const { a, b: renamed = 7 } = { a: 3 };
    #|`${first}|${rest.join('+')}|${a}|${renamed}`
  assert_eq(eval_str(s3), "10|30+40|3|7")

  let s4 =
    #|const sum = (...xs) => xs.reduce((acc, x) => acc + x, 0);
    #|sum(1, ...[2, 3, 4], 5)
  assert_eq(eval_str(s4), "15")
}

///|
test "b1: classes, inheritance, super, static and private fields" {
  let src =
    #|class Animal {
    #|  #sound;
    #|  static kind = 'living';
    #|  constructor(name, sound) {
    #|    this.name = name;
    #|    this.#sound = sound;
    #|  }
    #|  speak() { return this.name + ':' + this.#sound; }
    #|}
    #|class Dog extends Animal {
    #|  constructor(name) { super(name, 'woof'); }
    #|  speak() { return super.speak() + '!'; }
    #|}
    #|const d = new Dog('Rex');
    #|`${Dog.kind}|${d instanceof Animal}|${d instanceof Dog}|${d.speak()}`
  assert_eq(eval_str(src), "living|true|true|Rex:woof!")
}

///|
test "b1: exceptions, try/catch/finally, control flow, for-in, for-of" {
  let s1 =
    #|let log = [];
    #|try {
    #|  log.push('try');
    #|  throw new TypeError('boom');
    #|} catch (e) {
    #|  log.push(e.name + ':' + e.message);
    #|} finally {
    #|  log.push('finally');
    #|}
    #|log.join('|')
  assert_eq(eval_str(s1), "try|TypeError:boom|finally")

  let s2 =
    #|let sum = 0;
    #|for (const x of [1, 2, 3, 4, 5]) {
    #|  if (x === 3) continue;
    #|  sum += x;
    #|}
    #|const ks = [];
    #|for (const k in { x: 1, y: 2 }) ks.push(k);
    #|sum + ':' + ks.join(',')
  assert_eq(eval_str(s2), "12:x,y")

  assert_eq(eval_str("eval('let z = 21; z * 2')"), "42")
}

///|
test "b1: JSON, Math, Array higher-order methods, and JsValue marshaling" {
  assert_eq(
    eval_str("JSON.stringify(JSON.parse('{\"a\":[1,true,null,\"x\"]}'))"),
    "{\"a\":[1,true,null,\"x\"]}",
  )
  assert_eq(
    eval_str("[1,2,3,4,5].filter(x => x % 2 === 1).map(x => x * 10).join(',')"),
    "10,30,50",
  )
  assert_eq(
    eval_str("Math.floor(Math.sqrt(81)) + Math.max(1, 5, 3)"),
    "14",
  )
  let v = eval_val("({ ok: true, n: 42, arr: [1, 'two', null] })")
  match v {
    @moonjs.JsValue::Object(m) => {
      assert_eq(m.get("ok"), Some(@moonjs.JsValue::Bool(true)))
      assert_eq(m.get("n"), Some(@moonjs.JsValue::Number(42.0)))
      assert_eq(
        m.get("arr"),
        Some(
          @moonjs.JsValue::Array([
            @moonjs.JsValue::Number(1.0),
            @moonjs.JsValue::String("two"),
            @moonjs.JsValue::Null,
          ]),
        ),
      )
    }
    _ => fail("expected JsValue::Object")
  }
}

///|
test "b1: Promises and microtask job draining" {
  let rt = @moonjs.Runtime::new()
  let src =
    #|globalThis.out = [];
    #|Promise.resolve(10)
    #|  .then(x => x + 5)
    #|  .then(x => { out.push('a:' + x); return Promise.reject('err'); })
    #|  .catch(e => { out.push('c:' + e); return 99; })
    #|  .then(x => { out.push('b:' + x); });
    #|Promise.all([Promise.resolve(1), Promise.resolve(2), 3])
    #|  .then(xs => out.push('all:' + xs.join('+')));
  let _ = rt.eval(src)
  assert_eq(rt.eval_to_string("out.join('|')"), "a:15|all:1+2+3|c:err|b:99")
}

///|
test "b1: GC stress preserves live graphs and reclaims garbage" {
  let rt = @moonjs.Runtime::new()
  let src =
    #|globalThis.kept = { items: [] };
    #|for (let i = 0; i < 200; i++) {
    #|  const tmp = { s: 'garbage-' + i, a: [i, i + 1, i + 2] };
    #|  if (i % 20 === 0) kept.items.push({ id: i, tag: 'live-' + i });
    #|}
  let _ = rt.eval(src)
  rt.collect()
  rt.collect()
  assert_eq(
    rt.eval_to_string(
      "kept.items.length + ':' + kept.items[0].tag + ':' + kept.items[9].tag",
    ),
    "10:live-0:live-180",
  )
}

///|
test "b1: adversarial infinite loop stopped by max_steps and uncatchable" {
  let limits = { ..@moonjs.SandboxLimits::default(), max_steps: 5_000UL }
  let rt = @moonjs.Runtime::new(limits~)
  let mut caught = false
  let mut was_terminated = false
  try {
    let _ = rt.eval("try { while (true) {} } catch (e) { 'escaped' }")
  } catch {
    @moonjs.JsError(message~, terminated~) => {
      caught = true
      was_terminated = terminated
      assert_true(message.contains("step limit"))
    }
  }
  assert_true(caught)
  assert_true(was_terminated)
  assert_true(rt.is_terminated())
}

///|
test "b1: adversarial string/array OOM bombs stopped inside built-ins" {
  let limits = {
    ..@moonjs.SandboxLimits::default(),
    max_string_len: 1024,
    max_array_len: 1024,
  }
  let rt = @moonjs.Runtime::new(limits~)

  let mut repeat_blocked = false
  try {
    let _ = rt.eval("'a'.repeat(1e9)")
  } catch {
    @moonjs.JsError(message~, ..) => {
      repeat_blocked = true
      assert_true(message.contains("string length"))
    }
  }
  assert_true(repeat_blocked)

  let mut array_blocked = false
  try {
    let _ = rt.eval("new Array(1e9)")
  } catch {
    @moonjs.JsError(message~, ..) => {
      array_blocked = true
      assert_true(message.contains("Array length"))
    }
  }
  assert_true(array_blocked)

  let mut concat_blocked = false
  try {
    let _ = rt.eval(
      "let s = 'x'; for (let i = 0; i < 30; i++) s = s + s; s.length",
    )
  } catch {
    @moonjs.JsError(message~, ..) => {
      concat_blocked = true
      assert_true(message.contains("string length"))
    }
  }
  assert_true(concat_blocked)

  let mut join_blocked = false
  try {
    let _ = rt.eval(
      "const a = []; for (let i = 0; i < 200; i++) a.push('0123456789'); a.join('')",
    )
  } catch {
    @moonjs.JsError(message~, ..) => {
      join_blocked = true
      assert_true(message.contains("string length"))
    }
  }
  assert_true(join_blocked)
}

///|
test "b1: adversarial deep recursion, value depth, pending promises, heap limit" {
  let rt_rec = @moonjs.Runtime::new()
  let mut rec_blocked = false
  try {
    let _ = rt_rec.eval("function f() { return f(); } f()")
  } catch {
    @moonjs.JsError(message~, ..) => {
      rec_blocked = true
      assert_true(message.contains("call stack"))
    }
  }
  assert_true(rec_blocked)

  let limits_depth = {
    ..@moonjs.SandboxLimits::default(),
    max_value_depth: 16,
  }
  let rt_depth = @moonjs.Runtime::new(limits=limits_depth)
  let mut depth_blocked = false
  try {
    let _ = rt_depth.eval(
      "let o = {}; let c = o; for (let i = 0; i < 40; i++) { c.next = {}; c = c.next; } JSON.stringify(o)",
    )
  } catch {
    @moonjs.JsError(message~, ..) => {
      depth_blocked = true
      assert_true(message.contains("depth"))
    }
  }
  assert_true(depth_blocked)

  let limits_prom = {
    ..@moonjs.SandboxLimits::default(),
    max_pending_promises: 20,
  }
  let rt_prom = @moonjs.Runtime::new(limits=limits_prom)
  let mut prom_blocked = false
  try {
    let _ = rt_prom.eval("for (let i = 0; i < 50; i++) new Promise(() => {})")
  } catch {
    @moonjs.JsError(message~, ..) => {
      prom_blocked = true
      assert_true(message.contains("Pending promise limit"))
    }
  }
  assert_true(prom_blocked)

  let limits_heap = {
    ..@moonjs.SandboxLimits::default(),
    max_steps: 100_000_000UL,
    heap_limit: 512 * 1024,
  }
  let rt_heap = @moonjs.Runtime::new(limits=limits_heap)
  let mut heap_blocked = false
  try {
    let _ = rt_heap.eval(
      "const leak = []; for (let i = 0; i < 50000; i++) leak.push({ a: i, b: 'payload-' + i, c: [1, 2, 3, 4] });",
    )
  } catch {
    @moonjs.JsError(message~, terminated~) => {
      heap_blocked = true
      assert_true(terminated)
      assert_true(message.contains("heap limit"))
    }
  }
  assert_true(heap_blocked)
}

///|
priv struct TestBridge {
  mut calls : Int
  cancel_after : Int
  mut next_token : Int
  log : Array[String]
}

///|
impl @moonjs.JsHostBridge for TestBridge with call_host(self, name, args) {
  self.log.push(name)
  if name == "add" {
    match (args.get(0), args.get(1)) {
      (
        Some(@moonjs.JsValue::Number(a)),
        Some(@moonjs.JsValue::Number(b)),
      ) => @moonjs.HostResult::Ok(@moonjs.JsValue::Number(a + b))
      _ => @moonjs.HostResult::Err("add expects two numbers")
    }
  } else if name == "fail_op" {
    @moonjs.HostResult::Err("permission denied")
  } else if name == "fetch_async" {
    let tok = self.next_token
    self.next_token = self.next_token + 1
    @moonjs.HostResult::Pending(tok)
  } else {
    @moonjs.HostResult::Err("unknown host op: \{name}")
  }
}

///|
impl @moonjs.JsHostBridge for TestBridge with check_cancelled(self) {
  if self.cancel_after > 0 {
    self.calls = self.calls + 1
    return self.calls >= self.cancel_after
  }
  false
}

///|
impl @moonjs.JsHostBridge for TestBridge with intl_call(
  _self,
  _op,
  _locale,
  _options_json,
  _value,
) {
  @moonjs.IntlResult::Unsupported
}

///|
test "b1: capability-clean isolation, sync/async host bridge, and AbortSignal cancellation" {
  assert_eq(
    eval_str(
      "typeof fetch + ',' + typeof process + ',' + typeof require + ',' + typeof window",
    ),
    "undefined,undefined,undefined,undefined",
  )

  let bridge : TestBridge = {
    calls: 0,
    cancel_after: 0,
    next_token: 100,
    log: [],
  }
  let rt = @moonjs.Runtime::new(bridge~)
  rt.define_host_function("hostAdd", host_name="add", arity=2)
  rt.define_host_function("hostFail", host_name="fail_op", arity=0)
  rt.define_host_function("hostFetch", host_name="fetch_async", arity=1)
  rt.set_global_js_value("HOST_TAG", @moonjs.JsValue::String("sandbox-1"))

  assert_eq(
    rt.eval_to_string("hostAdd(19, 23) + ':' + HOST_TAG"),
    "42:sandbox-1",
  )
  assert_eq(
    rt.eval_to_string("try { hostFail(); 'ok' } catch (e) { e.message }"),
    "permission denied",
  )

  let async_src =
    #|globalThis.asyncRes = [];
    #|hostFetch('https://a.test').then(v => asyncRes.push('ok:' + v));
    #|hostFetch('https://b.test').catch(e => asyncRes.push('err:' + e.message));
  let _ = rt.eval(async_src)
  let tokens = rt.pending_host_tokens()
  assert_eq(tokens.length(), 2)
  rt.collect()
  assert_true(
    rt.resolve_host_pending(100, @moonjs.JsValue::String("payload-A")),
  )
  assert_true(rt.reject_host_pending(101, "network-denied"))
  rt.drain_jobs()
  assert_eq(rt.pending_host_tokens().length(), 0)
  assert_eq(
    rt.eval_to_string("asyncRes.join('|')"),
    "ok:payload-A|err:network-denied",
  )

  let cancel_bridge : TestBridge = {
    calls: 0,
    cancel_after: 3,
    next_token: 1,
    log: [],
  }
  let rt_cancel = @moonjs.Runtime::new(bridge=cancel_bridge)
  let mut cancelled = false
  try {
    let _ = rt_cancel.eval("try { while (true) {} } catch (e) { 'escaped' }")
  } catch {
    @moonjs.JsError(message~, terminated~) => {
      cancelled = true
      assert_true(terminated)
      assert_true(message.contains("cancelled"))
    }
  }
  assert_true(cancelled)
  assert_true(rt_cancel.is_terminated())
}


///|
test "b2: generators, async/await, async generators, and Iterator helpers" {
  let rt = @moonjs.Runtime::new()
  let s1 =
    #|function* range(n) { for (let i = 0; i < n; i++) yield i; }
    #|function* combined() { yield 10; yield* range(3); yield 20; }
    #|[...combined()].join(',')
  assert_eq(rt.eval_to_string(s1), "10,0,1,2,20")

  let s2 =
    #|globalThis.asyncOut = [];
    #|async function* agen() {
    #|  yield await Promise.resolve(1);
    #|  yield await Promise.resolve(2);
    #|  yield 3;
    #|}
    #|(async () => {
    #|  for await (const x of agen()) asyncOut.push(x * 10);
    #|})();
  let _ = rt.eval(s2)
  assert_eq(rt.eval_to_string("asyncOut.join(',')"), "10,20,30")

  let s3 =
    #|Iterator.from([1, 2, 3, 4, 5, 6])
    #|  .filter(x => x % 2 === 0)
    #|  .map(x => x * 10)
    #|  .drop(1)
    #|  .take(2)
    #|  .toArray()
    #|  .join('|')
  assert_eq(rt.eval_to_string(s3), "40|60")
}

///|
test "b2: RegExp ES2026 features and ReDoS step-budget containment" {
  let rt = @moonjs.Runtime::new()
  let s1 =
    #|const r = /(?<word>[a-z]+)(\d+)/dg;
    #|const m = r.exec('..abc42..');
    #|[m[0], m.groups.word, m[2], m.indices[1].join('-')].join('|')
  assert_eq(rt.eval_to_string(s1), "abc42|abc|42|2-5")
  assert_eq(
    rt.eval_to_string("/^[\\p{ASCII}--[0-9]]+$/v.test('abcXYZ')"),
    "true",
  )
  assert_eq(
    rt.eval_to_string(
      "'foo12bar34'.replace(/([a-z]+)(\\d+)/g, (_, a, b) => a.toUpperCase() + (+b * 2))",
    ),
    "FOO24BAR68",
  )

  // ReDoS containment: pathological backreference/nested quantifier with tight step budget
  let limits = { ..@moonjs.SandboxLimits::default(), max_steps: 2_000UL }
  let rt_redos = @moonjs.Runtime::new(limits~)
  let mut blocked = false
  try {
    let _ = rt_redos.eval(
      "/(a+)+\\1$/.test('aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa!')",
    )
  } catch {
    @moonjs.JsError(terminated~, ..) => {
      blocked = terminated
    }
  }
  assert_true(blocked)
  assert_true(rt_redos.is_terminated())
}

///|
test "b2: Proxy/Reflect, Collections, Set ops, WeakRef, TypedArrays, structuredClone" {
  let rt = @moonjs.Runtime::new(web_globals=true)
  let s1 =
    #|const log = [];
    #|const p = new Proxy({ x: 3 }, {
    #|  get(t, k) { log.push('g:' + String(k)); return Reflect.get(t, k) * 7; },
    #|  has(t, k) { log.push('h:' + String(k)); return Reflect.has(t, k); }
    #|});
    #|`${p.x}|${'x' in p}|${log.join(',')}`
  assert_eq(rt.eval_to_string(s1), "21|true|g:x,h:x")

  let s2 =
    #|const a = new Set([1, 2, 3]), b = new Set([2, 3, 4]);
    #|[
    #|  [...a.union(b)].join(','),
    #|  [...a.intersection(b)].join(','),
    #|  [...a.difference(b)].join(','),
    #|  [...a.symmetricDifference(b)].join(','),
    #|  a.isSubsetOf(new Set([1,2,3,4]))
    #|].join('|')
  assert_eq(rt.eval_to_string(s2), "1,2,3,4|2,3|1|1,4|true")

  let s3 =
    #|const ab = new ArrayBuffer(16);
    #|const dv = new DataView(ab);
    #|dv.setFloat64(0, Math.PI, true);
    #|const f64 = new Float64Array(ab);
    #|const u8 = Uint8Array.fromHex('deadbeef');
    #|const f16 = new Float16Array([1.5, -2.25]);
    #|const cloned = structuredClone({ m: new Map([['k', u8]]) });
    #|[f64[0] === Math.PI, u8.toBase64(), cloned.m.get('k').toHex(), f16[0] + f16[1]].join('|')
  assert_eq(rt.eval_to_string(s3), "true|3q2+7w==|deadbeef|-0.75")

  // ArrayBuffer allocation bomb blocked by heap_limit
  let limits = { ..@moonjs.SandboxLimits::default(), heap_limit: 512 * 1024 }
  let rt_ab = @moonjs.Runtime::new(limits~)
  let mut ab_blocked = false
  try {
    let _ = rt_ab.eval("new ArrayBuffer(64 * 1024 * 1024)")
  } catch {
    @moonjs.JsError(..) => ab_blocked = true
  }
  assert_true(ab_blocked)
}

///|
test "b2: using/DisposableStack, ShadowRealm, Modules, Date, Temporal, URI" {
  let rt = @moonjs.Runtime::new()
  let s1 =
    #|const log = [];
    #|{
    #|  using r1 = { [Symbol.dispose]() { log.push('r1'); } };
    #|  using r2 = { [Symbol.dispose]() { log.push('r2'); } };
    #|  log.push('body');
    #|}
    #|log.join(',')
  assert_eq(rt.eval_to_string(s1), "body,r2,r1")

  let s2 =
    #|const sr = new ShadowRealm();
    #|const mul = sr.evaluate('(a, b) => a * b');
    #|mul(6, 7)
  assert_eq(rt.eval_to_string(s2), "42")

  let s3 =
    #|const d = Temporal.PlainDate.from('2026-01-31').add({ months: 1 });
    #|const dur = Temporal.Duration.from({ hours: 1, minutes: 90 }).round({ largestUnit: 'hour' });
    #|d.toString() + '|' + dur.toString() + '|' + decodeURIComponent(encodeURIComponent('hi é😀'))
  assert_eq(rt.eval_to_string(s3), "2026-02-28|PT2H30M|hi é😀")

  // Sandboxed in-memory ES Modules (zero ambient FS authority)
  rt.add_module_source(
    "https://sandbox.test/lib.js",
    "export let count = 10; export function inc(n) { count += n; return count; }",
  )
  rt.add_module_source(
    "https://sandbox.test/data.json",
    "{\"label\":\"ok\"}",
  )
  let mod_src =
    #|import { count, inc } from './lib.js';
    #|import data from './data.json' with { type: 'json' };
    #|globalThis.modResult = `${count}:${inc(5)}:${count}:${data.label}`;
  let _ = try {
    let _ = rt.run_module(mod_src, "https://sandbox.test/main.js")
    rt.drain_jobs()
  } catch {
    e => fail("module failed: \{e}")
  }
  assert_eq(rt.eval_to_string("modResult"), "10:15:15:ok")
}

///|
priv struct IntlMockBridge {
  calls : Array[String]
}

///|
impl @moonjs.JsHostBridge for IntlMockBridge with call_host(
  _self,
  name,
  _args,
) {
  @moonjs.HostResult::Err("no host fn \{name}")
}

///|
impl @moonjs.JsHostBridge for IntlMockBridge with check_cancelled(_self) {
  false
}

///|
impl @moonjs.JsHostBridge for IntlMockBridge with intl_call(
  self,
  op,
  locale,
  options_json,
  value,
) {
  self.calls.push("\{op}|\{locale}|\{options_json}|\{value}")
  if op == "NumberFormat.format" {
    @moonjs.IntlResult::Ok("EUR:\{value}@\{locale}")
  } else if op == "Collator.compare" || op == "String.localeCompare" {
    @moonjs.IntlResult::Ok("-1")
  } else {
    @moonjs.IntlResult::Unsupported
  }
}

///|
test "b2: host-delegated Intl.* via JsHostBridge.intl_call" {
  let bridge : IntlMockBridge = { calls: [] }
  let rt = @moonjs.Runtime::new(bridge~)
  let s =
    #|const nf = new Intl.NumberFormat('de-DE', { style: 'currency', currency: 'EUR' });
    #|const cmp = new Intl.Collator('sv-SE').compare('z', 'a');
    #|nf.format(1234.5) + '|' + cmp
  assert_eq(rt.eval_to_string(s), "EUR:1234.5@de-DE|-1")
  assert_eq(bridge.calls.length(), 2)
  assert_true(bridge.calls[0].has_prefix("Collator.compare|sv-SE|"))
  assert_true(bridge.calls[1].has_prefix("NumberFormat.format|de-DE|"))
}

///|
test "b3-security: completion value survives GC during microtask drain" {
  let limits = {
    ..@moonjs.SandboxLimits::default(),
    heap_limit: 2 * 1024 * 1024,
  }
  let rt = @moonjs.Runtime::new(limits~)
  let script =
    #|Promise.resolve().then(() => {
    #|  for (let i = 0; i < 4000; i++) ({ junk: 'x'.repeat(256), n: i });
    #|});
    #|({ a: 'hello' + 1, b: [10, 20] });
  let v = rt.eval(script)
  match v {
    @moonjs.JsValue::Object(m) => {
      assert_eq(m.get("a"), Some(@moonjs.JsValue::String("hello1")))
      assert_eq(
        m.get("b"),
        Some(
          @moonjs.JsValue::Array([
            @moonjs.JsValue::Number(10.0),
            @moonjs.JsValue::Number(20.0),
          ]),
        ),
      )
    }
    _ => fail("expected Object")
  }

  let s2 =
    #|Promise.resolve().then(() => {
    #|  for (let i = 0; i < 4000; i++) ({ junk: 'y'.repeat(256), n: i });
    #|});
    #|'survived-' + (21 * 2);
  assert_eq(rt.eval_to_string(s2), "survived-42")
}

///|
test "b3-security: marshaling DAG and sparse-array bombs are bounded" {
  let limits = {
    ..@moonjs.SandboxLimits::default(),
    max_steps: 200_000UL,
    heap_limit: 2 * 1024 * 1024,
  }
  let rt_dag = @moonjs.Runtime::new(limits~)
  let mut dag_blocked = false
  try {
    let _ = rt_dag.eval(
      "let a = [1]; for (let i = 0; i < 22; i++) a = [a, a]; a",
    )
  } catch {
    @moonjs.JsError(..) => dag_blocked = true
  }
  assert_true(dag_blocked)

  let rt_sparse = @moonjs.Runtime::new(limits~)
  let mut sparse_blocked = false
  try {
    let _ = rt_sparse.eval("const q = []; q.length = 4000000; q")
  } catch {
    @moonjs.JsError(..) => sparse_blocked = true
  }
  assert_true(sparse_blocked)
}

///|
test "b3-security: native array loops charge step fuel" {
  let limits = {
    ..@moonjs.SandboxLimits::default(),
    max_steps: 50_000UL,
  }
  let rt = @moonjs.Runtime::new(limits~)
  let mut blocked = false
  try {
    let _ = rt.eval(
      "const a = new Array(200000); for (let i = 0; i < 5; i++) a.fill(i);",
    )
  } catch {
    @moonjs.JsError(terminated~, ..) => blocked = terminated
  }
  assert_true(blocked)
  assert_true(rt.is_terminated())
}

///|
test "b3-security: non-positive limits fail closed instead of unlimited" {
  let arr_limits = {
    ..@moonjs.SandboxLimits::default(),
    max_array_len: -1,
  }
  let rt_arr = @moonjs.Runtime::new(limits=arr_limits)
  let mut arr_blocked = false
  try {
    let _ = rt_arr.eval("new Array(1)")
  } catch {
    @moonjs.JsError(..) => arr_blocked = true
  }
  assert_true(arr_blocked)

  let prom_limits = {
    ..@moonjs.SandboxLimits::default(),
    max_pending_promises: 0,
  }
  let rt_prom = @moonjs.Runtime::new(limits=prom_limits)
  let mut prom_blocked = false
  try {
    let _ = rt_prom.eval("new Promise(() => {})")
  } catch {
    @moonjs.JsError(..) => prom_blocked = true
  }
  assert_true(prom_blocked)
}

///|
test "b3-security: GC sweep reclaims dead pending promise count" {
  let limits = {
    ..@moonjs.SandboxLimits::default(),
    max_pending_promises: 50,
  }
  let rt = @moonjs.Runtime::new(limits~)
  for i = 0; i < 10; i = i + 1 {
    let _ = rt.eval("for (let k = 0; k < 20; k++) new Promise(() => {});")
    rt.collect()
  }
  assert_eq(rt.eval_to_string("'ok'"), "ok")
}

///|
test "b3-security: case conversion enforces max_string_len and heap_limit terminates wide strings" {
  let str_limits = {
    ..@moonjs.SandboxLimits::default(),
    max_string_len: 1000,
  }
  let rt_case = @moonjs.Runtime::new(limits=str_limits)
  let mut case_blocked = false
  try {
    let _ = rt_case.eval("'\\u00DF'.repeat(800).toLocaleUpperCase()")
  } catch {
    @moonjs.JsError(..) => case_blocked = true
  }
  assert_true(case_blocked)

  let heap_limits = {
    ..@moonjs.SandboxLimits::default(),
    max_steps: 50_000_000UL,
    heap_limit: 512 * 1024,
  }
  let rt_wide = @moonjs.Runtime::new(limits=heap_limits)
  let mut wide_terminated = false
  try {
    let _ = rt_wide.eval(
      "const a = []; for (let i = 0; i < 20000; i++) a.push('\\u2603'.repeat(64) + i);",
    )
  } catch {
    @moonjs.JsError(terminated~, ..) => wide_terminated = terminated
  }
  assert_true(wide_terminated)
}

///|
test "b3-security: eval_async_start/finish unwraps Promise and reports unhandled rejections" {
  let rt = @moonjs.Runtime::new()
  // Sync fulfilled Promise
  assert_eq(
    rt.eval_async_start("(async () => 21 * 2)()"),
    Some(@moonjs.JsValue::Number(42.0)),
  )
  assert_eq(rt.take_unhandled_error(), None)

  // Sync rejected Promise raises JsError directly and is marked handled
  let mut rej_msg = ""
  try {
    let _ = rt.eval_async_start("(async () => { throw new Error('boom'); })()")
  } catch {
    @moonjs.JsError(message~, ..) => rej_msg = message
  }
  assert_true(rej_msg.contains("boom"))
  assert_eq(rt.take_unhandled_error(), None)

  // Detached unhandled rejection is captured by take_unhandled_error
  let _ = rt.eval("Promise.reject(new Error('detached-fail')); 1")
  match rt.take_unhandled_error() {
    Some(msg) => assert_true(msg.contains("detached-fail"))
    None => fail("expected unhandled rejection message")
  }
  assert_eq(rt.take_unhandled_error(), None)
}

///|
test "astra: root idempotency, cross-runtime isolation, and rejected async completion" {
  let rt1 = @moonjs.Runtime::new()
  let rt2 = @moonjs.Runtime::new()
  let s = rt1.str("hello")
  let r1 = rt1.root(s)
  assert_true(rt1.owns(r1))
  assert_false(rt2.owns(r1))
  // Double-unroot must be idempotent and not duplicate free_roots entries
  rt1.unroot(r1)
  rt1.unroot(r1)
  assert_false(rt1.owns(r1))
  let a = rt1.root(rt1.str("alpha"))
  let b = rt1.root(rt1.str("beta"))
  assert_true(a.ix != b.ix)
  rt1.unroot(a)
  rt1.unroot(b)

  // Rejected async completion must not corrupt root free list
  let mut caught = false
  try {
    let _ = rt1.eval_async_start("(async () => { throw new Error('x'); })()")
  } catch {
    @moonjs.JsError(..) => caught = true
  }
  assert_true(caught)
  let c = rt1.root(rt1.str("c"))
  let d = rt1.root(rt1.str("d"))
  assert_true(c.ix != d.ix)
  assert_eq(rt1.to_mbt_string(rt1.rooted(c)), "c")
  assert_eq(rt1.to_mbt_string(rt1.rooted(d)), "d")
  rt1.unroot(c)
  rt1.unroot(d)
}

///|
test "astra: module source bytes persist across GC" {
  let rt = @moonjs.Runtime::new()
  rt.collect()
  let before = rt.heap_bytes()
  rt.add_module_source("mod:big", "export const x = '" + "a".repeat(10000) + "';")
  rt.collect()
  let after = rt.heap_bytes()
  assert_true(after >= before + 18000UL)
}

///|
test "astra: set_global_js_value enforces heap limit immediately" {
  let limits = {
    ..@moonjs.SandboxLimits::default(),
    heap_limit: 180_000,
  }
  let rt = @moonjs.Runtime::new(limits~)
  let mut failed = false
  try {
    rt.set_global_js_value("first", @moonjs.JsValue::String("a".repeat(45000)))
    rt.set_global_js_value("second", @moonjs.JsValue::String("b".repeat(45000)))
  } catch {
    @moonjs.JsError(terminated~, ..) => failed = terminated
  }
  assert_true(failed)
}

///|
test "astra: checked async promises, rest/typed-view array limits, and marshal node decoupling" {
  let p_limits = {
    ..@moonjs.SandboxLimits::default(),
    max_pending_promises: 0,
  }
  let rt_p = @moonjs.Runtime::new(limits=p_limits)
  let mut async_blocked = false
  try {
    let _ = rt_p.eval("(async () => 7)()")
  } catch {
    @moonjs.JsError(..) => async_blocked = true
  }
  assert_true(async_blocked)

  let a_limits = {
    ..@moonjs.SandboxLimits::default(),
    max_array_len: 2,
  }
  let rt_a = @moonjs.Runtime::new(limits=a_limits)
  // Decoupled marshal budget: scalars and exact-limit arrays succeed
  assert_eq(rt_a.eval("42"), @moonjs.JsValue::Number(42.0))
  assert_eq(
    rt_a.eval("[1, 2]"),
    @moonjs.JsValue::Array([
      @moonjs.JsValue::Number(1.0),
      @moonjs.JsValue::Number(2.0),
    ]),
  )
  // Rest parameters enforce max_array_len
  let mut rest_blocked = false
  try {
    let _ = rt_a.eval("function f(...xs) { return xs.length; } f(1, 2, 3)")
  } catch {
    @moonjs.JsError(..) => rest_blocked = true
  }
  assert_true(rest_blocked)
  // TypedArray view over ArrayBuffer enforces max_array_len
  let mut view_blocked = false
  try {
    let _ = rt_a.eval("new Uint8Array(new ArrayBuffer(3))")
  } catch {
    @moonjs.JsError(..) => view_blocked = true
  }
  assert_true(view_blocked)
}

///|
test "astra: take_unhandled_error pops one rejection at a time" {
  let rt = @moonjs.Runtime::new()
  let _ = rt.eval(
    "Promise.reject(new Error('first')); Promise.reject(new Error('second')); 1",
  )
  match rt.take_unhandled_error() {
    Some(m) => assert_true(m.contains("first"))
    None => fail("expected first unhandled rejection")
  }
  match rt.take_unhandled_error() {
    Some(m) => assert_true(m.contains("second"))
    None => fail("expected second unhandled rejection")
  }
  assert_eq(rt.take_unhandled_error(), None)
}

///|
test "astra: proportional loop fuel and cumulative regexp work accounting" {
  let rt_small = @moonjs.Runtime::new()
  let _ = rt_small.eval("globalThis.a = new Array(2000).fill(0); 0")
  rt_small.reset_budget()
  let _ = rt_small.eval("a.fill(1, 1024, 1025); 0")
  let s1 = rt_small.steps_used()
  assert_true(s1 < 200UL)

  let rt_re1 = @moonjs.Runtime::new()
  let _ = rt_re1.eval("/(a+)+\\1$/.test('a'.repeat(6) + '!')")
  let re1 = rt_re1.steps_used()
  let rt_re2 = @moonjs.Runtime::new()
  let _ = rt_re2.eval("/(a+)+\\1$/.test('a'.repeat(12) + '!')")
  let re2 = rt_re2.steps_used()
  assert_true(re2 > re1)
}

///|
struct CancelOnceBridge {
  mut calls : Int
  mut cancel_after : Int
}

///|
impl @moonjs.JsHostBridge for CancelOnceBridge with call_host(
  _self,
  name,
  _args,
) {
  @moonjs.HostResult::Err("unknown host op: \{name}")
}

///|
impl @moonjs.JsHostBridge for CancelOnceBridge with check_cancelled(self) {
  if self.cancel_after > 0 {
    self.calls = self.calls + 1
    return self.calls >= self.cancel_after
  }
  false
}

///|
impl @moonjs.JsHostBridge for CancelOnceBridge with intl_call(
  _self,
  _op,
  _locale,
  _options_json,
  _value,
) {
  @moonjs.IntlResult::Unsupported
}

///|
struct DupTokenBridge {}

///|
impl @moonjs.JsHostBridge for DupTokenBridge with call_host(
  _self,
  _name,
  _args,
) {
  @moonjs.HostResult::Pending(7)
}

///|
impl @moonjs.JsHostBridge for DupTokenBridge with check_cancelled(_self) {
  false
}

///|
impl @moonjs.JsHostBridge for DupTokenBridge with intl_call(
  _self,
  _op,
  _locale,
  _options_json,
  _value,
) {
  @moonjs.IntlResult::Unsupported
}

///|
test "r2: GC safety under low-heap spread, map, and nested object import (C1/C2)" {
  // Opus C1 repro 1: [...a] with 30,000 elements under 4 MiB heap
  let spread_limits = {
    ..@moonjs.SandboxLimits::default(),
    heap_limit: 4 * 1024 * 1024,
  }
  let rt_sp = @moonjs.Runtime::new(limits=spread_limits)
  let sp_len = rt_sp.eval(
    "const a = []; for (let i = 0; i < 30000; i++) a.push(i); ([...a]).length",
  )
  assert_eq(sp_len, @moonjs.JsValue::Number(30000.0))

  // Opus C1 repro 2: [1,2].map allocating garbage under 1 MiB heap must not corrupt results
  let map_limits = {
    ..@moonjs.SandboxLimits::default(),
    heap_limit: 1024 * 1024,
  }
  let rt_map = @moonjs.Runtime::new(limits=map_limits)
  let mapped = rt_map.eval_to_string(
    "JSON.stringify([1, 2].map(x => { for (let i = 0; i < 400; i++) ({ g: 'z'.repeat(128), i }); return { x }; }))",
  )
  assert_eq(mapped, "[{\"x\":1},{\"x\":2}]")

  // Opus C2 / Astra GC-02: importing nested host object must not corrupt property keys
  let imp_limits = {
    ..@moonjs.SandboxLimits::default(),
    heap_limit: 2 * 1024 * 1024,
  }
  let rt_imp = @moonjs.Runtime::new(limits=imp_limits)
  let _ = rt_imp.eval(
    "for (let i = 0; i < 2000; i++) ({ junk: 'j'.repeat(128) }); 0",
  )
  let obj : Map[String, @moonjs.JsValue] = Map([])
  for k = 0; k < 25; k = k + 1 {
    let arr : Array[@moonjs.JsValue] = []
    for j = 0; j < 40; j = j + 1 {
      arr.push(@moonjs.JsValue::String("s\{k}_\{j}"))
    }
    obj.set("outer_key_\{k}", @moonjs.JsValue::Array(arr))
  }
  rt_imp.set_global_js_value("gv", @moonjs.JsValue::Object(obj))
  let ok_keys = rt_imp.eval(
    "Object.keys(gv).every((k, i) => k.startsWith('outer_key_') && gv[k].length === 40) && Object.keys(gv).length === 25",
  )
  assert_eq(ok_keys, @moonjs.JsValue::Bool(true))
}

///|
test "r2: generational Root handles, recycled heap accounting, buffer limit, and module bytes" {
  // Astra GC-01: stale Root must not become valid again after slot reuse
  let rt = @moonjs.Runtime::new()
  let a = rt.root(rt.str("alpha"))
  rt.unroot(a)
  let b = rt.root(rt.str("beta"))
  assert_false(rt.owns(a))
  assert_true(rt.owns(b))
  rt.unroot(a) // must NOT release b
  assert_true(rt.owns(b))
  assert_eq(rt.to_mbt_string(rt.rooted(b)), "beta")
  rt.unroot(b)

  // Astra GC-04: reused arena memory is charged before next GC
  let rt_h = @moonjs.Runtime::new()
  let _ = rt_h.eval("(() => { const a = new Array(20000).fill(1); return a.length; })()")
  rt_h.collect()
  let after_gc = rt_h.heap_bytes()
  let _ = rt_h.eval("globalThis.reused = new Array(20000).fill(2); reused.length")
  let before_next_gc = rt_h.heap_bytes()
  assert_true(before_next_gc > after_gc + 100_000UL)

  // Astra GC-05: ArrayBuffer check accounts for existing managed heap
  let buf_limits = {
    ..@moonjs.SandboxLimits::default(),
    heap_limit: 512 * 1024,
  }
  let rt_buf = @moonjs.Runtime::new(limits=buf_limits)
  let mut buf_blocked = false
  try {
    let _ = rt_buf.eval("new ArrayBuffer(524288)")
  } catch {
    @moonjs.JsError(..) => buf_blocked = true
  }
  assert_true(buf_blocked)

  // Astra GC-07: shrinking module source immediately reduces heap_bytes before GC
  let rt_m = @moonjs.Runtime::new()
  rt_m.collect()
  rt_m.add_module_source("mod:shrink", "export const s = '" + "x".repeat(8000) + "';")
  let large = rt_m.heap_bytes()
  rt_m.add_module_source("mod:shrink", "export const s = '';")
  let small = rt_m.heap_bytes()
  assert_true(small + 10000UL < large)

  // Astra GC-08: set_global_js_value fails explicitly on non-configurable Infinity
  let mut def_failed = false
  try {
    rt.set_global_js_value("Infinity", @moonjs.JsValue::Number(42.0))
  } catch {
    @moonjs.JsError(..) => def_failed = true
  }
  assert_true(def_failed)
  assert_eq(rt.eval("Infinity === 1/0"), @moonjs.JsValue::Bool(true))
}

///|
test "r2: promises, modules, termination cleanup, and duplicate pending tokens" {
  // VM-02 / DeepSeek #1: dynamic import respects max_pending_promises = 0
  let p0 = { ..@moonjs.SandboxLimits::default(), max_pending_promises: 0 }
  let rt_p0 = @moonjs.Runtime::new(limits=p0)
  rt_p0.add_module_source("mod:m", "export default 1;")
  let mut imp_blocked = false
  try {
    let _ = rt_p0.eval("import('mod:m')")
  } catch {
    @moonjs.JsError(..) => imp_blocked = true
  }
  assert_true(imp_blocked)

  // VM-03: failed module graph does not strand a pending promise
  let p1 = { ..@moonjs.SandboxLimits::default(), max_pending_promises: 1 }
  let rt_p1 = @moonjs.Runtime::new(limits=p1)
  let mut mod_failed = false
  try {
    let _ = rt_p1.run_module("import 'missing';", "entry.js")
  } catch {
    _ => mod_failed = true
  }
  assert_true(mod_failed)
  assert_eq(rt_p1.eval("new Promise(r => r(7)); 7"), @moonjs.JsValue::Number(7.0))

  // VM-04 / C19: custom Promise species .then enforces max_pending_promises
  let p2 = { ..@moonjs.SandboxLimits::default(), max_pending_promises: 2 }
  let rt_sp = @moonjs.Runtime::new(limits=p2)
  let mut species_blocked = false
  try {
    let _ = rt_sp.eval(
      "const p = Promise.resolve(1); p.constructor = { [Symbol.species]: function(exec) { exec(()=>{}, ()=>{}); } }; for (let i = 0; i < 10; i++) p.then(()=>{});",
    )
  } catch {
    @moonjs.JsError(..) => species_blocked = true
  }
  assert_true(species_blocked)

  // Opus C9: jobs queued before termination do NOT run after reset_budget()
  let step_lim = { ..@moonjs.SandboxLimits::default(), max_steps: 5000UL }
  let rt_c9 = @moonjs.Runtime::new(limits=step_lim)
  let mut term = false
  try {
    let _ = rt_c9.eval(
      "globalThis.leaked = false; Promise.resolve().then(() => { leaked = true; }); while (true) {}",
    )
  } catch {
    @moonjs.JsError(terminated~, ..) => term = terminated
  }
  assert_true(term)
  rt_c9.reset_budget()
  assert_eq(rt_c9.eval("leaked"), @moonjs.JsValue::Bool(false))

  // Opus C10: cancellation during module load does not permanently poison cache
  let bridge : CancelOnceBridge = { calls: 0, cancel_after: 1 }
  let rt_c10 = @moonjs.Runtime::new(bridge~)
  rt_c10.add_module_source("mod:a", "export const x = 42;")
  let mut c10_term = false
  try {
    let _ = rt_c10.eval_async_start("import('mod:a').then(m => m.x)")
  } catch {
    @moonjs.JsError(terminated~, ..) => c10_term = terminated
  }
  assert_true(c10_term)
  bridge.cancel_after = 0
  rt_c10.reset_budget()
  assert_eq(
    rt_c10.eval_async_start("import('mod:a').then(m => m.x)"),
    Some(@moonjs.JsValue::Number(42.0)),
  )

  // Astra FFI-13: duplicate active pending host token rejected
  let rt_dup = @moonjs.Runtime::new(bridge=DupTokenBridge::{  })
  rt_dup.define_host_function("dup")
  let mut dup_err = ""
  try {
    let _ = rt_dup.eval("dup(); dup()")
  } catch {
    @moonjs.JsError(message~, ..) => dup_err = message
  }
  assert_true(dup_err.contains("Duplicate"))

  // Astra FFI-12: cloned SharedArrayBuffer marshals non-empty bytes
  let rt_sab = @moonjs.Runtime::new(web_globals=true)
  let sab_bytes = rt_sab.eval(
    "const s = new SharedArrayBuffer(3); new Uint8Array(s).set([7, 8, 9]); structuredClone(s)",
  )
  assert_eq(sab_bytes, @moonjs.JsValue::Bytes(b"\x07\x08\x09"))
}

///|
test "r2: BigInt/JSON/TypedArray/Intl/literal bounds and proportional fuel" {
  // DeepSeek #2 #1/#2: BigInt -> String enforces max_string_len pre-alloc
  let str_lim = { ..@moonjs.SandboxLimits::default(), max_string_len: 100 }
  let rt_bi = @moonjs.Runtime::new(limits=str_lim)
  let mut bi_blocked = false
  try {
    let _ = rt_bi.eval("String(1n << 4000n)")
  } catch {
    @moonjs.JsError(..) => bi_blocked = true
  }
  assert_true(bi_blocked)

  // Opus C5: BigInt toString and multiply charge proportional fuel
  let bi_step_lim = { ..@moonjs.SandboxLimits::default(), max_steps: 50_000UL }
  let rt_bi_cpu = @moonjs.Runtime::new(limits=bi_step_lim)
  let mut bi_cpu_term = false
  try {
    let _ = rt_bi_cpu.eval("(1n << 60000n).toString()")
  } catch {
    @moonjs.JsError(terminated~, ..) => bi_cpu_term = terminated
  }
  assert_true(bi_cpu_term)

  // Astra VM-05 & VM-06: TypedArray fill and RegExp literal search charge proportional fuel
  let rt_f1 = @moonjs.Runtime::new()
  let _ = rt_f1.eval("globalThis.ta = new Uint8Array(4096); 0")
  rt_f1.reset_budget()
  let _ = rt_f1.eval("ta.fill(1, 0, 1); 0")
  let tf1 = rt_f1.steps_used()
  rt_f1.reset_budget()
  let _ = rt_f1.eval("ta.fill(1, 0, 4096); 0")
  let tf2 = rt_f1.steps_used()
  assert_true(tf2 > tf1 + 200UL)

  let rt_rx = @moonjs.Runtime::new()
  let _ = rt_rx.eval("globalThis.bigS = 'a'.repeat(16000); 0")
  rt_rx.reset_budget()
  let _ = rt_rx.eval("/z/.test('a')")
  let rx1 = rt_rx.steps_used()
  rt_rx.reset_budget()
  let _ = rt_rx.eval("/z/.test(bigS)")
  let rx2 = rt_rx.steps_used()
  assert_true(rx2 > rx1 + 500UL)

  // Astra VM-08: Resizable ArrayBuffer enforces max_array_len on length-tracking view
  let arr2 = { ..@moonjs.SandboxLimits::default(), max_array_len: 2 }
  let rt_rs = @moonjs.Runtime::new(limits=arr2)
  let mut rs_blocked = false
  try {
    let _ = rt_rs.eval(
      "const b = new ArrayBuffer(2, { maxByteLength: 3 }); const v = new Uint8Array(b); b.resize(3); v.length",
    )
  } catch {
    @moonjs.JsError(..) => rs_blocked = true
  }
  assert_true(rs_blocked)

  // Astra VM-09: Object.keys / Object.entries / RegExp indices enforce max_array_len
  let arr1 = { ..@moonjs.SandboxLimits::default(), max_array_len: 1 }
  let rt_a1 = @moonjs.Runtime::new(limits=arr1)
  for code in [
    "Object.keys({ a: 1, b: 2 })",
    "Object.entries({ a: 1 })",
    "/a/d.exec('a')",
    "Intl.supportedValuesOf('currency')",
  ] {
    let mut blocked = false
    try {
      let _ = rt_a1.eval(code)
    } catch {
      @moonjs.JsError(..) => blocked = true
    }
    assert_true(blocked)
  }

  // Astra VM-10: string literal enforces max_string_len
  let str2 = { ..@moonjs.SandboxLimits::default(), max_string_len: 2 }
  let rt_s2 = @moonjs.Runtime::new(limits=str2)
  let mut lit_blocked = false
  try {
    let _ = rt_s2.eval("'abc'.length")
  } catch {
    @moonjs.JsError(..) => lit_blocked = true
  }
  assert_true(lit_blocked)

  // Astra VM-11: JSON.stringify enforces UTF-16 code-unit length, not UTF-8 bytes
  let str16 = { ..@moonjs.SandboxLimits::default(), max_string_len: 16 }
  let rt_j16 = @moonjs.Runtime::new(limits=str16)
  assert_eq(
    rt_j16.eval("JSON.stringify('\\u00e9'.repeat(8)).length"),
    @moonjs.JsValue::Number(10.0),
  )

  // Astra VM-12: structuredClone depth matches JSON.parse depth
  let d0 = { ..@moonjs.SandboxLimits::default(), max_value_depth: 0 }
  let rt_d0 = @moonjs.Runtime::new(limits=d0, web_globals=true)
  let mut sc_blocked = false
  try {
    let _ = rt_d0.eval("structuredClone({ x: 1 })")
  } catch {
    @moonjs.JsError(..) => sc_blocked = true
  }
  assert_true(sc_blocked)

  // Opus C8 & Astra INTL-04: Intl options coerce to scalar, never traverse arbitrary objects
  let rt_intl = @moonjs.Runtime::new()
  assert_eq(
    rt_intl.eval(
      "new Intl.DateTimeFormat('en', { hour12: { get extra() { throw new Error('must not run'); } } }).resolvedOptions().hour12",
    ),
    @moonjs.JsValue::Bool(true),
  )
}

///|
struct TriggerCancelBridge {
  mut armed : Bool
  mut cancel : Bool
  mut runs : Int
}

///|
impl @moonjs.JsHostBridge for TriggerCancelBridge with call_host(
  self,
  name,
  _args,
) {
  if name == "tripCancel" {
    self.runs = self.runs + 1
    if self.armed {
      self.armed = false
      self.cancel = true
    }
    @moonjs.HostResult::Ok(@moonjs.JsValue::Bool(true))
  } else {
    @moonjs.HostResult::Err("unknown")
  }
}

///|
impl @moonjs.JsHostBridge for TriggerCancelBridge with check_cancelled(self) {
  self.cancel
}

///|
impl @moonjs.JsHostBridge for TriggerCancelBridge with intl_call(
  _self,
  _op,
  _locale,
  _options_json,
  _value,
) {
  @moonjs.IntlResult::Unsupported
}

///|
test "r3: module mid-exec rollback, abrupt turn cleanup, link promise reclamation" {
  // Astra H1 (R3): mid-execution cancellation inside module body must roll back
  // module record cleanly so retry after reset_budget() actually re-executes and succeeds.
  let bridge : TriggerCancelBridge = { armed: true, cancel: false, runs: 0 }
  let rt = @moonjs.Runtime::new(bridge~)
  rt.define_host_function("tripCancel")
  rt.add_module_source(
    "mod:mid",
    "tripCancel(); JSON.stringify([1]); export const x = 42;",
  )
  let mut cancelled = false
  try {
    let _ = rt.eval_async_start("import('mod:mid').then(m => m.x)")
  } catch {
    @moonjs.JsError(terminated~, ..) => cancelled = terminated
  }
  assert_true(cancelled)
  assert_eq(bridge.runs, 1)
  bridge.cancel = false
  rt.reset_budget()
  assert_eq(
    rt.eval_async_start("import('mod:mid').then(m => m.x)"),
    Some(@moonjs.JsValue::Number(42.0)),
  )
  assert_eq(bridge.runs, 2)

  // Astra H2 (R4): cancellation AFTER top-level await must roll back unsettled
  // async module record so retry after reset_budget() succeeds.
  let bridge2 : TriggerCancelBridge = { armed: true, cancel: false, runs: 0 }
  let rt_aw = @moonjs.Runtime::new(bridge=bridge2)
  rt_aw.define_host_function("tripCancel")
  rt_aw.add_module_source(
    "mod:await",
    "await 0; tripCancel(); JSON.parse('1'); export const x = 99;",
  )
  let mut aw_cancelled = false
  try {
    let _ = rt_aw.eval_async_start("import('mod:await').then(m => m.x)")
  } catch {
    @moonjs.JsError(terminated~, ..) => aw_cancelled = terminated
  }
  assert_true(aw_cancelled)
  assert_eq(bridge2.runs, 1)
  bridge2.cancel = false
  rt_aw.reset_budget()
  assert_eq(
    rt_aw.eval_async_start("import('mod:await').then(m => m.x)"),
    Some(@moonjs.JsValue::Number(99.0)),
  )
  assert_eq(bridge2.runs, 2)

  // Astra H2 (R3): thrown sync eval must not leak queued jobs or unhandled rejections
  let rt2 = @moonjs.Runtime::new()
  let mut threw = false
  try {
    let _ = rt2.eval(
      "globalThis.x = 0; Promise.resolve().then(() => { x = 1; }); Promise.reject('stale'); throw 'primary';",
    )
  } catch {
    @moonjs.JsError(message~, ..) => threw = message.contains("primary")
  }
  assert_true(threw)
  assert_eq(rt2.take_unhandled_error(), None)
  assert_eq(rt2.eval("x = 2; x"), @moonjs.JsValue::Number(2.0))

  // Astra M1 (R3/R4): direct AND transitive module link failures must not leak
  // pending-promise quota (assert actual missing-export SyntaxError).
  let p3_lim = { ..@moonjs.SandboxLimits::default(), max_pending_promises: 3 }
  let rt3 = @moonjs.Runtime::new(limits=p3_lim)
  rt3.add_module_source("mod:bad", "import { missing } from 'mod:bad';")
  rt3.add_module_source("mod:root", "import 'mod:bad'; export const ok = 1;")
  let mut link_err = ""
  try {
    let _ = rt3.eval_async_start("import('mod:root')")
  } catch {
    @moonjs.JsError(message~, ..) => link_err = message
  }
  assert_true(link_err.contains("does not provide an export"))
  rt3.collect()
  assert_eq(
    rt3.eval_async_start(
      "globalThis.p1 = new Promise(() => {}); globalThis.p2 = new Promise(() => {}); Promise.resolve(7)",
    ),
    Some(@moonjs.JsValue::Number(7.0)),
  )
}

///|
test "r3: resizable ArrayBuffer capacity accounting, shrink/regrow, offset views" {
  // Opus C1 & Astra M5: shrinking to 0 frees backing store and credits live_bytes
  let tight = { ..@moonjs.SandboxLimits::default(), heap_limit: 2 * 1024 * 1024 }
  let rt = @moonjs.Runtime::new(limits=tight)
  assert_eq(
    rt.eval(
      "const keep = []; for (let i = 0; i < 12; i++) { const b = new ArrayBuffer(512 * 1024, { maxByteLength: 512 * 1024 }); b.resize(0); keep.push(b); } keep.length",
    ),
    @moonjs.JsValue::Number(12.0),
  )
  // Shrink-then-regrow under tight heap succeeds (Astra M5)
  let rt_regrow = @moonjs.Runtime::new(limits=tight)
  assert_eq(
    rt_regrow.eval(
      "const b = new ArrayBuffer(1024 * 1024, { maxByteLength: 1024 * 1024 }); b.resize(0); b.resize(1024 * 1024); b.byteLength",
    ),
    @moonjs.JsValue::Number(1048576.0),
  )
  // Astra M4: valid offset view allowed when (size - off) / width <= max_array_len
  let arr2 = { ..@moonjs.SandboxLimits::default(), max_array_len: 2 }
  let rt_off = @moonjs.Runtime::new(limits=arr2)
  assert_eq(
    rt_off.eval(
      "const b = new ArrayBuffer(2, { maxByteLength: 3 }); const v = new Uint8Array(b, 1); b.resize(3); v.length",
    ),
    @moonjs.JsValue::Number(2.0),
  )
  // Growing to 4 bytes makes offset view length 3 > max_array_len (2) -> rejected
  let mut off_blocked = false
  try {
    let _ = rt_off.eval(
      "const b2 = new ArrayBuffer(2, { maxByteLength: 4 }); const v2 = new Uint8Array(b2, 1); b2.resize(4); v2.length",
    )
  } catch {
    @moonjs.JsError(..) => off_blocked = true
  }
  assert_true(off_blocked)
}

///|
test "r3: CPU/heap budget enforcement across straight-line, RegExp, parse, BigInt, WeakMap, GC, JSON, builtins" {
  // Opus H1: straight-line allocation + BigInt left shift
  let lim1 = {
    ..@moonjs.SandboxLimits::default(),
    heap_limit: 1024 * 1024,
    max_steps: 200_000UL,
  }
  let rt_sl = @moonjs.Runtime::new(limits=lim1)
  let sb = StringBuilder()
  sb.write_string("const p = 'a'.repeat(20000), q = 'b'.repeat(20000), r = 'z'; ")
  for _i = 0; _i < 1500; _i = _i + 1 {
    sb.write_string("(p + q) < r;")
  }
  let mut sl_term = false
  try {
    let _ = rt_sl.eval(sb.to_string())
  } catch {
    @moonjs.JsError(terminated~, ..) => sl_term = terminated
  }
  assert_true(sl_term)

  let rt_shl = @moonjs.Runtime::new(limits=lim1)
  let mut shl_term = false
  try {
    let _ = rt_shl.eval("1n << 16000000n")
  } catch {
    @moonjs.JsError(terminated~, ..) => shl_term = terminated
  }
  assert_true(shl_term)

  // Astra M6 & DS2 HIGH-2: 1n**6400n succeeds in O(1), 2n**16777215n hits step budget
  let rt_pow = @moonjs.Runtime::new(
    limits={ ..@moonjs.SandboxLimits::default(), max_steps: 100_000UL },
  )
  assert_eq(rt_pow.eval("1n ** 6400n"), @moonjs.JsValue::BigInt("1"))
  assert_eq(rt_pow.eval("(-1n) ** 6401n"), @moonjs.JsValue::BigInt("-1"))
  assert_eq(rt_pow.eval("2n ** 10n"), @moonjs.JsValue::BigInt("1024"))
  let mut pow2_term = false
  try {
    let _ = rt_pow.eval("2n ** 16777215n")
  } catch {
    @moonjs.JsError(terminated~, ..) => pow2_term = terminated
  }
  assert_true(pow2_term)

  // Opus H5: quadratic decimal BigInt parsing terminates before running
  let rt_bp = @moonjs.Runtime::new(
    limits={ ..@moonjs.SandboxLimits::default(), max_steps: 100_000UL },
  )
  let mut bp_term = false
  try {
    let _ = rt_bp.eval("BigInt('9'.repeat(200000))")
  } catch {
    @moonjs.JsError(terminated~, ..) => bp_term = terminated
  }
  assert_true(bp_term)

  // Opus H2 & H3: RegExp compile budget & backtrack stack cap
  let rt_rx = @moonjs.Runtime::new(
    limits={ ..@moonjs.SandboxLimits::default(), heap_limit: 2 * 1024 * 1024, max_steps: 200_000UL },
  )
  let mut rx_blocked = false
  try {
    let _ = rt_rx.eval("new RegExp('a*'.repeat(200000))")
  } catch {
    @moonjs.JsError(..) => rx_blocked = true
  }
  assert_true(rx_blocked)

  // Opus H4: parser AST node budget blocks eval("1;".repeat(N)) before OOM
  let rt_parse = @moonjs.Runtime::new(
    limits={ ..@moonjs.SandboxLimits::default(), heap_limit: 1024 * 1024, max_steps: 500_000UL },
  )
  let mut parse_term = false
  try {
    let _ = rt_parse.eval("eval('1;'.repeat(200000))")
  } catch {
    @moonjs.JsError(terminated~, ..) => parse_term = terminated
  }
  assert_true(parse_term)

  // Opus H6: linear WeakMap ephemeron marking preserves deep chains across GC
  let rt_wm = @moonjs.Runtime::new()
  let _ = rt_wm.eval(
    "globalThis.wm = new WeakMap(); let p = {}; globalThis.head = p; for (let i = 0; i < 2000; i++) { const n = { idx: i }; wm.set(p, n); p = n; }",
  )
  rt_wm.collect()
  assert_eq(
    rt_wm.eval("let cur = head; for (let i = 0; i < 2000; i++) cur = wm.get(cur); cur.idx"),
    @moonjs.JsValue::Number(1999.0),
  )

  // Opus H7: GC thrashing under nearly-full heap hits step limit cleanly
  let rt_thrash = @moonjs.Runtime::new(
    limits={ ..@moonjs.SandboxLimits::default(), heap_limit: 512 * 1024, max_steps: 200_000UL },
  )
  let mut thrash_term = false
  try {
    let _ = rt_thrash.eval(
      "const hold = []; while (hold.length < 60) hold.push('x'.repeat(4000)); for (let i = 0; i < 50000; i++) { const t = { a: i, b: 'y'.repeat(200) }; }",
    )
  } catch {
    @moonjs.JsError(terminated~, ..) => thrash_term = terminated
  }
  assert_true(thrash_term)

  // Opus H8 & Astra M7: JSON.parse reviver map cap & JSON.stringify omitted property
  let rt_jp = @moonjs.Runtime::new(
    limits={ ..@moonjs.SandboxLimits::default(), heap_limit: 1024 * 1024, max_steps: 500_000UL },
  )
  let mut jp_term = false
  try {
    let _ = rt_jp.eval("JSON.parse('[' + '1,'.repeat(40000) + '1]', (k, v) => v)")
  } catch {
    @moonjs.JsError(terminated~, ..) => jp_term = terminated
  }
  assert_true(jp_term)

  let rt_js = @moonjs.Runtime::new(
    limits={ ..@moonjs.SandboxLimits::default(), max_string_len: 16 },
  )
  assert_eq(
    rt_js.eval("JSON.stringify({ abcdefghijklmnop: undefined })"),
    @moonjs.JsValue::String("{}"),
  )

  // Opus H9, DS2 H1/H3/H5, Opus M2, Opus L1
  let rt_ta = @moonjs.Runtime::new(
    limits={ ..@moonjs.SandboxLimits::default(), max_steps: 50_000UL },
  )
  let mut ta_term = false
  try {
    let _ = rt_ta.eval("const u = new Uint8Array(500000); for (;;) u.indexOf(9);")
  } catch {
    @moonjs.JsError(terminated~, ..) => ta_term = terminated
  }
  assert_true(ta_term)

  let rt_nf = @moonjs.Runtime::new(
    limits={ ..@moonjs.SandboxLimits::default(), max_string_len: 131_072 },
  )
  let mut nf_blocked = false
  try {
    let _ = rt_nf.eval("'\\uFDFA'.repeat(60000).normalize('NFKD')")
  } catch {
    @moonjs.JsError(..) => nf_blocked = true
  }
  assert_true(nf_blocked)

  let rt_win = @moonjs.Runtime::new(
    limits={ ..@moonjs.SandboxLimits::default(), max_steps: 50_000UL },
  )
  let mut win_term = false
  try {
    let _ = rt_win.eval(
      "for (const w of Iterator.from(new Array(5000).fill(1)).windows(2000)) {}",
    )
  } catch {
    @moonjs.JsError(terminated~, ..) => win_term = terminated
  }
  assert_true(win_term)

  let rt_sort = @moonjs.Runtime::new(
    limits={ ..@moonjs.SandboxLimits::default(), max_steps: 50_000UL },
  )
  let mut sort_term = false
  try {
    let _ = rt_sort.eval("const a = new Float64Array(100000); a[0] = 1; a.sort();")
  } catch {
    @moonjs.JsError(terminated~, ..) => sort_term = terminated
  }
  assert_true(sort_term)

  // Symbol.for O(1) registry & Symbol.keyFor
  let rt_sym = @moonjs.Runtime::new()
  assert_eq(
    rt_sym.eval(
      "const s1 = Symbol.for('k1'); const s2 = Symbol.for('k1'); s1 === s2 && Symbol.keyFor(s1) === 'k1' && Symbol.keyFor(Symbol('k1')) === undefined",
    ),
    @moonjs.JsValue::Bool(true),
  )

  // Opus L1: accessor stack overflow is catchable (does not set terminated)
  let rt_acc = @moonjs.Runtime::new()
  assert_eq(
    rt_acc.eval(
      "const o = {}; Object.defineProperty(o, 'x', { get() { return o.x; } }); let caught = false; try { o.x; } catch (e) { caught = e instanceof RangeError; } caught",
    ),
    @moonjs.JsValue::Bool(true),
  )
  assert_false(rt_acc.is_terminated())
}

///|
test "r4: straight-line metering, nested JSON, RegExp literal/fail accounting, ListFormat, typed_encoding, Temporal, Number/Date, Unicode" {
  // Astra H3: straight-line fast bytecode instructions are metered
  let rt_sl = @moonjs.Runtime::new()
  let _ = rt_sl.eval("function f1(x) { x = x + 1; return x; }")
  let sb256 = StringBuilder()
  sb256.write_string("function f256(x) { ")
  for _i = 0; _i < 256; _i = _i + 1 {
    sb256.write_string("x = x + 1; ")
  }
  sb256.write_string("return x; }")
  let _ = rt_sl.eval(sb256.to_string())
  rt_sl.reset_budget()
  let _ = rt_sl.eval("f1(0)")
  let s1 = rt_sl.steps_used()
  rt_sl.reset_budget()
  let _ = rt_sl.eval("f256(0)")
  let s256 = rt_sl.steps_used()
  assert_true(s256 > s1 + 200UL)

  // Astra H4: JSON.stringify meters across nested containers (100x100 = 10,000 items)
  let rt_jn = @moonjs.Runtime::new()
  let _ = rt_jn.eval("globalThis.grid = Array.from({ length: 100 }, () => new Array(100).fill(1)); 0")
  rt_jn.reset_budget()
  let _ = rt_jn.eval("JSON.stringify(grid).length")
  assert_true(rt_jn.steps_used() > 5000UL)

  // Astra H5: RegExp literal validation & failed constructor compilation charge work
  let rt_rxl = @moonjs.Runtime::new(
    limits={ ..@moonjs.SandboxLimits::default(), max_steps: 500UL },
  )
  let mut rxl_term = false
  try {
    let _ = rt_rxl.eval("/\\p{L}/u")
  } catch {
    @moonjs.JsError(terminated~, ..) => rxl_term = terminated
  }
  assert_true(rxl_term)

  let rt_rxf = @moonjs.Runtime::new(
    limits={ ..@moonjs.SandboxLimits::default(), max_steps: 20_000UL },
  )
  let _ = rt_rxf.eval("try { new RegExp('\\\\p{L})', 'u'); } catch {}")
  assert_true(rt_rxf.steps_used() > 5000UL)

  // Astra H6: Intl.ListFormat checks escaped payload size BEFORE allocating & charges work
  let rt_lf = @moonjs.Runtime::new(
    limits={ ..@moonjs.SandboxLimits::default(), heap_limit: 256 * 1024 },
  )
  let _ = rt_lf.eval("globalThis.ctrl = '\\u0001'.repeat(2048); 0")
  rt_lf.reset_budget()
  let mut lf_err = false
  try {
    let _ = rt_lf.eval("new Intl.ListFormat('en').format(new Array(24).fill(ctrl))")
  } catch {
    @moonjs.JsError(..) => lf_err = true
  }
  assert_true(lf_err)
  assert_true(rt_lf.steps_used() > 2000UL)

  // Astra H7 & H8: Uint8Array.fromHex exact capacity + initial buffer & hex/base64 fuel
  let rt_buf = @moonjs.Runtime::new(
    limits={ ..@moonjs.SandboxLimits::default(), max_steps: 1_000UL },
  )
  let mut buf_term = false
  try {
    let _ = rt_buf.eval("new ArrayBuffer(65536)")
  } catch {
    @moonjs.JsError(terminated~, ..) => buf_term = terminated
  }
  assert_true(buf_term)

  let rt_hex = @moonjs.Runtime::new()
  assert_eq(
    rt_hex.eval("Uint8Array.fromHex('00'.repeat(513)).length"),
    @moonjs.JsValue::Number(513.0),
  )

  // Astra M2: failed source admission does not permanently poison runtime heap
  let rt_adm = @moonjs.Runtime::new(
    limits={ ..@moonjs.SandboxLimits::default(), heap_limit: 204_800 },
  )
  let mut adm_term = false
  try {
    let _ = rt_adm.eval("1;".repeat(1100))
  } catch {
    @moonjs.JsError(terminated~, ..) => adm_term = terminated
  }
  assert_true(adm_term)
  rt_adm.collect()
  rt_adm.reset_budget()
  assert_eq(rt_adm.eval("1 + 1"), @moonjs.JsValue::Number(2.0))

  // Astra M4: Unicode chunking preserves final sigma & halfwidth kana NFKC composition
  let rt_uni = @moonjs.Runtime::new()
  assert_eq(
    rt_uni.eval("('A'.repeat(4095) + '\\u03A3A').toLowerCase().slice(-3)"),
    @moonjs.JsValue::String("a\u03c3a"),
  )
  assert_eq(
    rt_uni.eval("('x'.repeat(4095) + '\\uFF76\\uFF9E').normalize('NFKC').slice(-3)"),
    @moonjs.JsValue::String("xx\u30ac"),
  )

  // DS2 HIGH-1..HIGH-6: replaceAll $`, rx_find zero-match, b64 whitespace, Temporal caps, Number/Date parse
  let lim50k = { ..@moonjs.SandboxLimits::default(), max_steps: 50_000UL }
  for trigger in [
    "'a'.repeat(5000).replaceAll('a', '$`')",
    "'y'.repeat(1000000).replaceAll('x', 'z')",
    "Uint8Array.fromBase64(' '.repeat(1000000))",
    "parseInt('9'.repeat(500000))",
    "Number('9'.repeat(500000))",
    "Date.parse('a'.repeat(500000))",
  ] {
    let rt_t = @moonjs.Runtime::new(limits=lim50k)
    let mut term = false
    try {
      let _ = rt_t.eval(trigger)
    } catch {
      @moonjs.JsError(terminated~, ..) => term = terminated
    }
    assert_true(term)
  }

  let rt_tp = @moonjs.Runtime::new()
  for tp_code in [
    "Temporal.Duration.from('P' + '1'.repeat(10000) + 'D')",
    "new Temporal.PlainDate(2020, 1, 1).withCalendar('a'.repeat(10000))",
    "Temporal.ZonedDateTime.from({ year: 2020, month: 1, day: 1, timeZone: 'a'.repeat(10000) })",
  ] {
    let mut blocked = false
    try {
      let _ = rt_tp.eval(tp_code)
    } catch {
      @moonjs.JsError(..) => blocked = true
    }
    assert_true(blocked)
  }
}

///|
test "r5: Intl.Segmenter metering, Date(str) fuel, cancel_all_host_pending O(1) error, module rollback bindings" {
  // DS2 M1: Intl.Segmenter fallback loop meters steps and respects max_array_len
  let rt_seg = @moonjs.Runtime::new(
    limits={ ..@moonjs.SandboxLimits::default(), max_steps: 20_000UL },
  )
  let mut seg_term = false
  try {
    let _ = rt_seg.eval(
      "new Intl.Segmenter('en', { granularity: 'word' }).segment('a '.repeat(200000))",
    )
  } catch {
    @moonjs.JsError(terminated~, ..) => seg_term = terminated
  }
  assert_true(seg_term)

  let rt_seg_arr = @moonjs.Runtime::new(
    limits={ ..@moonjs.SandboxLimits::default(), max_array_len: 100 },
  )
  let mut seg_arr_err = false
  try {
    let _ = rt_seg_arr.eval(
      "new Intl.Segmenter('en', { granularity: 'grapheme' }).segment('a'.repeat(500))",
    )
  } catch {
    @moonjs.JsError(..) => seg_arr_err = true
  }
  assert_true(seg_arr_err)

  // DS2 L2: new Date(longString) enforces step budget immediately
  let rt_dt = @moonjs.Runtime::new(
    limits={ ..@moonjs.SandboxLimits::default(), max_steps: 20_000UL },
  )
  let mut dt_term = false
  try {
    let _ = rt_dt.eval("new Date('a'.repeat(500000))")
  } catch {
    @moonjs.JsError(terminated~, ..) => dt_term = terminated
  }
  assert_true(dt_term)

  // Astra R5-H1: cancel_all_host_pending uses one stackless error (no Error.prototype.name blowup)
  let pend_bridge : PendingTokBridge = { next_tok: 1 }
  let rt_cn = @moonjs.Runtime::new(
    bridge=pend_bridge,
    limits={ ..@moonjs.SandboxLimits::default(), heap_limit: 262_144 },
  )
  rt_cn.define_host_function("f")
  let _ = rt_cn.eval(
    "Error.prototype.name = 'e'.repeat(8192); globalThis.arr = []; for (let i = 0; i < 24; i++) arr.push(f()); 42",
  )
  let cancelled = rt_cn.cancel_all_host_pending("cancelled")
  assert_eq(cancelled, 24)
  rt_cn.reset_budget()
  rt_cn.collect()
  assert_eq(rt_cn.eval("arr.length"), @moonjs.JsValue::Number(24.0))
  assert_false(rt_cn.is_terminated())

  // Astra R5-H2: module rollback resets local var & const TDZ bindings
  let bridge : TriggerCancelBridge = { armed: true, cancel: false, runs: 0 }
  let rt_mod = @moonjs.Runtime::new(bridge~)
  rt_mod.define_host_function("tripCancel")
  rt_mod.add_module_source(
    "mod:fresh",
    "export let tdzOk = false; try { typeof x; } catch (e) { tdzOk = e instanceof ReferenceError; } export var visits = (visits || 0) + 1; const x = 42; await 0; tripCancel(); JSON.parse('1'); export const y = x + visits;",
  )
  let mut mod_term = false
  try {
    let _ = rt_mod.eval_async_start("import('mod:fresh')")
  } catch {
    @moonjs.JsError(terminated~, ..) => mod_term = terminated
  }
  assert_true(mod_term)
  bridge.cancel = false
  rt_mod.reset_budget()
  let res = rt_mod.eval_async_start("import('mod:fresh').then(m => m.tdzOk + ':' + m.visits + ':' + m.y)")
  assert_eq(res, Some(@moonjs.JsValue::String("true:1:43")))
}

///|
struct PendingTokBridge {
  mut next_tok : Int
}

///|
impl @moonjs.JsHostBridge for PendingTokBridge with call_host(
  self,
  name,
  _args,
) {
  if name == "f" {
    let t = self.next_tok
    self.next_tok = t + 1
    @moonjs.HostResult::Pending(t)
  } else {
    @moonjs.HostResult::Err("unknown")
  }
}

///|
impl @moonjs.JsHostBridge for PendingTokBridge with check_cancelled(_self) {
  false
}

///|
impl @moonjs.JsHostBridge for PendingTokBridge with intl_call(
  _self,
  _op,
  _locale,
  _options_json,
  _value,
) {
  @moonjs.IntlResult::Unsupported
}

///|
test "r6: cyclic proxy proto C1, module SCC/gen/TLA H1-H4, error stack H5, marshal H6, enum H7, M1-M7" {
  // C1: cyclic transparent proxy prototype chain must not hang
  for expr in [
    "p instanceof Object",
    "Object.prototype.isPrototypeOf(p)",
    "for (let k in p) {}",
    "p.__lookupGetter__('x')",
  ] {
    let rt = @moonjs.Runtime::new(
      limits={ ..@moonjs.SandboxLimits::default(), max_steps: 200UL },
    )
    let mut failed = false
    try {
      let _ = rt.eval(
        "const t = {}; const p = new Proxy(t, {}); Object.setPrototypeOf(t, p); " +
        expr,
      )
    } catch {
      @moonjs.JsError(..) => failed = true
    }
    assert_true(failed)
  }

  // H5: error stack formatting bounded by maxStringLen and heapLimit
  let rt_stk = @moonjs.Runtime::new(
    limits={
      ..@moonjs.SandboxLimits::default(),
      max_string_len: 8192,
      heap_limit: 262_144,
    },
  )
  let stk_len = rt_stk.eval(
    "Error.stackTraceLimit = 64; const o = { constructor: { name: 'A'.repeat(6000) } }; function f(n) { return n <= 0 ? new Error('boom').stack.length : f.call(o, n - 1); } f(32)",
  )
  match stk_len {
    @moonjs.JsValue::Number(n) => assert_true(n <= 8192.0)
    _ => assert_true(false)
  }
  assert_true(rt_stk.heap_bytes() <= 262_144UL)

  // H7: Object.getOwnPropertyDescriptors & for-in on large TypedArray enforce fuel & heap
  let rt_enum = @moonjs.Runtime::new(
    limits={ ..@moonjs.SandboxLimits::default(), heap_limit: 262_144 },
  )
  let _ = rt_enum.eval("globalThis.ta = new Uint8Array(8000); 0")
  let mut enum_term = false
  try {
    let _ = rt_enum.eval("Object.getOwnPropertyDescriptors(ta)")
  } catch {
    @moonjs.JsError(terminated~, ..) => enum_term = terminated
  }
  assert_true(enum_term)
  assert_true(rt_enum.heap_bytes() < 400_000UL)

  // M2: pending custom-species reactions respect maxPendingPromises
  let rt_sp = @moonjs.Runtime::new(
    limits={ ..@moonjs.SandboxLimits::default(), max_pending_promises: 2 },
  )
  let mut sp_err = false
  try {
    let _ = rt_sp.eval(
      "class MyP extends Promise { static get [Symbol.species]() { return function(exec) { exec(()=>{}, ()=>{}); }; } } const p = new MyP(()=>{}); for (let i = 0; i < 10; i++) p.then(()=>{});",
    )
  } catch {
    @moonjs.JsError(..) => sp_err = true
  }
  assert_true(sp_err)

  // M3: abrupt throw after exceeding maxSteps terminates instead of masking as normal throw
  let rt_m3 = @moonjs.Runtime::new(
    limits={ ..@moonjs.SandboxLimits::default(), max_steps: 60UL },
  )
  let sb = StringBuilder()
  sb.write_string("let x = 0; ")
  for _i = 0; _i < 40; _i = _i + 1 {
    sb.write_string("x = x + 1; ")
  }
  sb.write_string("throw 'oops';")
  let mut m3_term = false
  try {
    let _ = rt_m3.eval(sb.to_string())
  } catch {
    @moonjs.JsError(terminated~, ..) => m3_term = terminated
  }
  assert_true(m3_term)

  // M4: built-ins enforce maxArrayLen
  let rt_m4 = @moonjs.Runtime::new(
    limits={ ..@moonjs.SandboxLimits::default(), max_array_len: 1 },
  )
  for code in [
    "new AggregateError([1, 2, 3], 'm')",
    "(new Proxy(() => 1, { apply(t, th, a) { return a.length; } }))(1, 2, 3)",
    "new Map([['a', 1]]).entries().next()",
    "new Intl.NumberFormat('en').formatToParts(1234.5)",
  ] {
    let mut blocked = false
    try {
      let _ = rt_m4.eval(code)
    } catch {
      @moonjs.JsError(..) => blocked = true
    }
    assert_true(blocked)
  }

  // M5: dense array storage checked before allocation
  let rt_m5 = @moonjs.Runtime::new(
    limits={ ..@moonjs.SandboxLimits::default(), heap_limit: 262_144 },
    web_globals=true,
  )
  let mut m5_term = false
  try {
    let _ = rt_m5.eval("structuredClone(Array(90000))")
  } catch {
    @moonjs.JsError(terminated~, ..) => m5_term = terminated
  }
  assert_true(m5_term)
  assert_true(rt_m5.heap_bytes() < 300_000UL)
}

///|
test "r7: GC-safe object_list/new_array_sized, rope str_prefix, 2-mod cycle timeout, TLA async_promise release, proto metering" {
  // DS1-H1 & DS1-H2: near-full heap must never sweep unrooted to_object wrappers
  let rt_gc = @moonjs.Runtime::new(
    limits={ ..@moonjs.SandboxLimits::default(), heap_limit: 262_144 },
  )
  assert_eq(
    rt_gc.eval(
      "let ok = true; for (let i = 0; i < 60; i++) { const d = Object.getOwnPropertyDescriptors('abcd'); const s = Array.prototype.slice.call('abcd'); if (d[0].value !== 'a' || s.length !== 4 || s[3] !== 'd') ok = false; } ok",
    ),
    @moonjs.JsValue::Bool(true),
  )

  // Astra R7 #1: str_prefix reads rope prefix without flattening 40KB ropes across 24 frames
  let rt_rp = @moonjs.Runtime::new(
    limits={
      ..@moonjs.SandboxLimits::default(),
      heap_limit: 262_144,
      max_string_len: 65_536,
    },
  )
  let rlen = rt_rp.eval(
    "Error.stackTraceLimit = 40; const name = 'x'.repeat(40000); function f(n) { return n <= 0 ? new Error('test').stack.length : f.call({ constructor: { name: name + '!' } }, n - 1); } f(24)",
  )
  match rlen {
    @moonjs.JsValue::Number(n) => assert_true(n > 0.0 && n <= 8192.0)
    _ => assert_true(false)
  }
  assert_true(rt_rp.heap_bytes() <= 262_144UL)

  // Astra R7 #4: 5000-hop ordinary prototype chain lookup is metered
  let rt_pr = @moonjs.Runtime::new()
  let _ = rt_pr.eval("globalThis.o = {}; for (let i = 0; i < 5000; i++) o = Object.create(o); 0")
  rt_pr.reset_budget()
  let _ = rt_pr.eval("'miss' in o")
  assert_true(rt_pr.steps_used() > 4000UL)
  rt_pr.reset_budget()
  let _ = rt_pr.eval("o.miss")
  assert_true(rt_pr.steps_used() > 4000UL)

  // R8 polish: heterogeneous left-deep rope error prefix preserves exact order
  let rt_rope = @moonjs.Runtime::new()
  let rope_stk = rt_rope.eval(
    "let s = 'A0'; for (let i = 1; i <= 300; i++) s = s + ('|' + i); Error.prototype.name = s; new Error('x').stack",
  )
  match rope_stk {
    @moonjs.JsValue::String(st) =>
      assert_true(st.has_prefix("A0|1|2|3|4|5|6|7|8|9|10|11|12|13|14|15"))
    _ => assert_true(false)
  }
}

///|
test "compile_script + run_compiled reuse across runtimes and Runtime::dispose" {
  let compiled = @moonjs.compile_script(
    "const double = (n) => n * 2; double(21)",
    name="<compiled>",
  )
  let rt1 = @moonjs.Runtime::new()
  assert_eq(rt1.run_compiled(compiled), @moonjs.JsValue::Number(42.0))
  rt1.dispose()
  assert_true(rt1.is_terminated())
  // reset_budget() must not re-arm a disposed runtime, and eval must fail cleanly
  rt1.reset_budget()
  assert_true(rt1.is_terminated())
  let mut post_dispose_err = false
  try {
    let _ = rt1.eval("1 + 1")
  } catch {
    @moonjs.JsError(terminated~, ..) => post_dispose_err = terminated
  }
  assert_true(post_dispose_err)

  // Re-running the same CompiledScript in a fresh Runtime produces the same result
  let rt2 = @moonjs.Runtime::new()
  assert_eq(rt2.run_compiled(compiled), @moonjs.JsValue::Number(42.0))
  // eval_compiled_roots handles sparse/descriptor-backed arrays via full property lookup
  let sparse = @moonjs.compile_script(
    "const a = []; Object.defineProperty(a, 0, { get() { return () => 7; } }); a[1] = () => 9; a",
  )
  let roots = rt2.eval_compiled_roots(sparse, 2)
  assert_eq(roots.length(), 2)
  assert_eq(rt2.call_rooted_js(roots[0], []), @moonjs.JsValue::Number(7.0))
  assert_eq(rt2.call_rooted_js(roots[1], []), @moonjs.JsValue::Number(9.0))
  rt2.dispose()

  // Syntax errors surface cleanly from compile_script
  let mut bad = false
  try {
    let _ = @moonjs.compile_script("function (")
  } catch {
    @moonjs.JsError(message~, ..) => bad = message.contains("SyntaxError")
  }
  assert_true(bad)
}

///|
test "CompiledScript to_bytes/from_bytes round-trip across complex ES features" {
  let complex_src =
    #|var globalVar = 10;
    #|function hoistedFn(x) { return x + 1; }
    #|
    #|// Closures, nested lexical scopes, numeric leaf, prefix args
    #|const addLeaf = (a, b) => a + b;
    #|function makeCounter(start) {
    #|  let n = start;
    #|  return {
    #|    inc(by = 1) { n += by; return n; },
    #|    val() { return n; },
    #|  };
    #|}
    #|
    #|// Classes, inheritance, derived arrow super(), static block, private fields, default ctor
    #|class Base {
    #|  static tag = "B";
    #|  static { Base.tag += "!"; }
    #|  #secret;
    #|  constructor(v) { this.#secret = v * 2; }
    #|  get secret() { return this.#secret; }
    #|  static hasSecret(o) { return #secret in o; }
    #|  greet() { return "base:" + this.#secret; }
    #|}
    #|class Derived extends Base {
    #|  constructor(v) {
    #|    const init = () => super(v);
    #|    init();
    #|    this.extra = v + 3;
    #|  }
    #|  greet() { return super.greet() + "+" + this.extra; }
    #|}
    #|class DefaultSub extends Base {}
    #|
    #|// Generators & yield*
    #|function* subGen() { yield 2; yield 3; }
    #|function* mainGen() { yield 1; yield* subGen(); return 4; }
    #|
    #|// Try/catch/finally + labeled break/continue across finally
    #|function testControl() {
    #|  let log = "";
    #|  outer: for (let i = 0; i < 4; i++) {
    #|    try {
    #|      if (i === 1) continue outer;
    #|      if (i === 3) break outer;
    #|      log += i;
    #|    } finally {
    #|      log += "F";
    #|    }
    #|  }
    #|  try { throw new Error("boom"); } catch (e) { log += ":" + e.message; }
    #|  return log;
    #|}
    #|
    #|// RegExp, template & tagged template (including invalid escape raw-only)
    #|function tag(strings, ...vals) {
    #|  return [strings[0] === undefined, strings.raw[0], vals[0]].join("|");
    #|}
    #|const rxMatches = "Ab12cd34".match(/[a-z]+\d+/gi).join(",");
    #|const taggedRes = tag`\unicode${42}`;
    #|const tplRes = `v=${addLeaf(20, 22)}`;
    #|
    #|// Proxy, BigInt, special numbers, large inline int
    #|const px = new Proxy({ a: 1 }, { get(t, k) { return k in t ? t[k] * 10 : -1; } });
    #|const bigSum = 90071992547409931234567890n + 10n;
    #|const negZeroOk = Object.is(-0.0, -0);
    #|const bigInline = (addLeaf(0, 0) + 1000000000) === 1000000000;
    #|const piOk = Math.abs(3.141592653589793 - Math.PI) < 1e-12;
    #|
    #|// Destructuring (array holes/defaults/rest + nested object computed/rest)
    #|const kName = "dyn";
    #|const [h0, , h2 = 99, ...hRest] = [7, 8, undefined, 10, 11];
    #|const { [kName]: dynVal, nested: { p = 5 }, ...oRest } = { dyn: "ok", nested: {}, z: 3 };
    #|
    #|// for..in, for..of, switch, counted loop, sloppy mapped arguments
    #|let inKeys = "";
    #|const objForIn = { x: 1, y: 2 };
    #|for (const k in objForIn) inKeys += k;
    #|let ofSum = 0;
    #|for (const x of [1, 2, 3, 4]) ofSum += x;
    #|let loopSum = 0;
    #|for (let i = 0; i < 10; i++) loopSum += i;
    #|function sw(x) { switch (x) { case 1: return "one"; case 2: return "two"; default: return "other"; } }
    #|function mappedArgs(a) { arguments[0] = 77; return a; }
    #|function withTest(o) { with (o) { return alpha + 1; } }
    #|
    #|// Async/await
    #|async function runAsync() {
    #|  const a = await Promise.resolve(19);
    #|  const b = await Promise.resolve(23);
    #|  return a + b;
    #|}
    #|
    #|const c = makeCounter(5);
    #|c.inc(3);
    #|const d = new Derived(6);
    #|const ds = new DefaultSub(4);
    #|const gVals = [...mainGen()];
    #|const fnStr = Function.prototype.toString.call(hoistedFn);
    #|const clsStr = Function.prototype.toString.call(DefaultSub);
    #|
    #|runAsync().then((asyncVal) => ({
    #|  globalVar: globalVar + hoistedFn(4),
    #|  counter: c.val(),
    #|  derived: d.greet() + ":" + Base.tag + ":" + Base.hasSecret(d) + ":" + ds.secret,
    #|  gen: gVals.join(","),
    #|  ctrl: testControl(),
    #|  rx: rxMatches,
    #|  tagged: taggedRes,
    #|  tpl: tplRes,
    #|  proxy: px.a + ":" + px.missing,
    #|  big: bigSum.toString(),
    #|  nums: [negZeroOk, bigInline, piOk].join(","),
    #|  destr: [h0, h2, hRest.join("-"), dynVal, p, oRest.z].join("|"),
    #|  loops: [inKeys, ofSum, loopSum, sw(2), mappedArgs(1), withTest({ alpha: 41 })].join("|"),
    #|  asyncVal,
    #|}))

  // Compile -> to_bytes -> from_bytes -> fresh Runtime, and compare strictly with direct eval
  let wrapped_src = complex_src +
    ".then((r) => { globalThis.__out = JSON.stringify(r); })"
  let compiled = @moonjs.compile_script(wrapped_src, name="<complex>")
  let bytes = compiled.to_bytes()
  assert_true(bytes.length() > 64)
  let decoded = @moonjs.CompiledScript::from_bytes(bytes)
  // Re-serializing decoded script must produce identical bytes
  assert_eq(decoded.to_bytes(), bytes)

  let rt_bc = @moonjs.Runtime::new()
  let _ = rt_bc.run_compiled(decoded)
  let out_bc = rt_bc.eval("globalThis.__out")
  let to_str_ok = rt_bc.eval(
    "Function.prototype.toString.call(hoistedFn).includes('[native code]') && Function.prototype.toString.call(DefaultSub).includes('[native code]')",
  )
  assert_eq(to_str_ok, @moonjs.JsValue::Bool(true))

  let rt_ref = @moonjs.Runtime::new()
  let _ = rt_ref.eval(wrapped_src)
  let out_ref = rt_ref.eval("globalThis.__out")
  // Strict full parity between direct eval and precompiled bytecode round-trip
  assert_eq(out_bc, out_ref)
  match out_bc {
    @moonjs.JsValue::String(s) => {
      assert_true(s.contains("\"globalVar\":15"))
      assert_true(s.contains("\"counter\":8"))
      assert_true(s.contains("\"derived\":\"base:12+9:B!:true:8\""))
      assert_true(s.contains("\"gen\":\"1,2,3\""))
      assert_true(s.contains("\"ctrl\":\"0FF2FF:boom\""))
      assert_true(s.contains("\"rx\":\"Ab12,cd34\""))
      assert_true(s.contains("\"tagged\":\"true|\\\\unicode|42\""))
      assert_true(s.contains("\"tpl\":\"v=42\""))
      assert_true(s.contains("\"proxy\":\"10:-1\""))
      assert_true(s.contains("\"big\":\"90071992547409931234567900\""))
      assert_true(s.contains("\"nums\":\"true,true,true\""))
      assert_true(s.contains("\"destr\":\"7|99|10-11|ok|5|3\""))
      assert_true(s.contains("\"loops\":\"xy|10|45|two|77|42\""))
      assert_true(s.contains("\"asyncVal\":42"))
    }
    _ => assert_true(false)
  }

  // Empty script name must round-trip deterministically
  let empty_name = @moonjs.compile_script("1 + 2", name="")
  let empty_bytes = empty_name.to_bytes()
  assert_eq(
    @moonjs.CompiledScript::from_bytes(empty_bytes).to_bytes(),
    empty_bytes,
  )

  rt_bc.dispose()
  rt_ref.dispose()
}

///|
test "CompiledScript multi-unit relocation (>256 funcs/consts) and global redeclaration" {
  let rt = @moonjs.Runtime::new()
  let unit = @moonjs.CompiledScript::from_bytes(
    @moonjs.compile_script(
      "(() => { const f1 = (x) => x + 1; const f2 = (x) => f1(x) + 'a'; return f2(2); })()",
    ).to_bytes(),
  )
  // Link >140 times (>420 functions, >420 constants) to force wide OP_CLOSURE and OP_LOAD relocation
  for i = 0; i < 140; i = i + 1 {
    assert_eq(rt.run_compiled(unit), @moonjs.JsValue::String("3a"))
  }

  // Top-level lexical redeclaration must still be rejected across precompiled scripts
  let decl_a = @moonjs.CompiledScript::from_bytes(
    @moonjs.compile_script("let uniqueGlobalX = 1; uniqueGlobalX").to_bytes(),
  )
  assert_eq(rt.run_compiled(decl_a), @moonjs.JsValue::Number(1.0))
  let mut redecl_err = false
  try {
    let _ = rt.run_compiled(decl_a)
  } catch {
    @moonjs.JsError(message~, ..) =>
      redecl_err = message.contains("already been declared")
  }
  assert_true(redecl_err)
  rt.dispose()
}

///|
test "CompiledScript::from_bytes rejects malformed, truncated, and adversarial bytes" {
  let expect_err = fn(bs : Bytes) -> Unit raise {
    let mut failed = false
    try {
      let _ = @moonjs.CompiledScript::from_bytes(bs)
    } catch {
      @moonjs.JsError(..) => failed = true
    }
    assert_true(failed)
  }

  // 1. Empty / short / bad magic / bad version / bad flags
  expect_err(b"")
  expect_err(b"MSB")
  expect_err(b"NOPE\x01\x00")
  expect_err(b"MSBC\x00\x00")
  expect_err(b"MSBC\x02\x00")
  expect_err(b"MSBC\x01\x02")
  expect_err(b"MSBC\x01\x80")

  // 2. Oversized count DoS header
  expect_err(b"MSBC\x01\x00\xff\xff\xff\xff\x0f\x00")

  // 3. Exhaustive prefix truncation on a real compiled script (every single cut point!)
  let sample = @moonjs.compile_script(
    "const fn = (a, b) => { try { return a + b; } catch (e) { return 0; } }; fn(3, 4)",
    name="<trunc>",
  ).to_bytes()
  for cut = 0; cut < sample.length(); cut = cut + 1 {
    let prefix = FixedArray::make(cut, b'\x00')
    for i = 0; i < cut; i = i + 1 {
      prefix[i] = sample[i]
    }
    expect_err(Bytes::from_array(prefix))
  }

  // 4. Trailing garbage byte after valid payload
  let extra = FixedArray::make(sample.length() + 1, b'\x00')
  for i = 0; i < sample.length(); i = i + 1 {
    extra[i] = sample[i]
  }
  extra[sample.length()] = b'\x42'
  expect_err(Bytes::from_array(extra))

  // 5. Crafted NaN-box-forging float64 payload (0xFFFB_0000_0000_0001 = TAG_OBJECT)
  // must be canonicalized to NaN (number), never interpreted as a VM object pointer!
  let nan_src = @moonjs.compile_script("1.5").to_bytes()
  // Locate IEEE-754 little-endian bytes of 1.5 (0x3FF8_0000_0000_0000) and replace with 0xFFFB_0000_0000_0001
  let mutated = FixedArray::make(nan_src.length(), b'\x00')
  for i = 0; i < nan_src.length(); i = i + 1 {
    mutated[i] = nan_src[i]
  }
  let mut patched = false
  for i = 0; i + 8 <= mutated.length(); i = i + 1 {
    if mutated[i] == b'\x00' &&
      mutated[i + 1] == b'\x00' &&
      mutated[i + 2] == b'\x00' &&
      mutated[i + 3] == b'\x00' &&
      mutated[i + 4] == b'\x00' &&
      mutated[i + 5] == b'\x00' &&
      mutated[i + 6] == b'\xf8' &&
      mutated[i + 7] == b'\x3f' {
      mutated[i] = b'\x01'
      mutated[i + 6] = b'\xfb'
      mutated[i + 7] = b'\xff'
      patched = true
      break
    }
  }
  assert_true(patched)
  let forged = @moonjs.CompiledScript::from_bytes(Bytes::from_array(mutated))
  let rt = @moonjs.Runtime::new()
  match rt.run_compiled(forged) {
    @moonjs.JsValue::Number(n) => assert_true(n.is_nan())
    _ => assert_true(false)
  }
  rt.dispose()

  // 6. Crafted high-bit OP_RECORD index (0x8000_0000) must raise JsError, never panic
  // Header: MSBC v1 flags=0, 0 strs, 0 decls, 0 classes, 0 members, 0 unit_consts,
  // 1 func: f0=0, f1=0, regs=5, prefix=0, 0 records, 0 env_shapes, 2 insns:
  //   ins0: OP_RECORD(116=0x74), a_delta=0, b=0x80000000 (\x80\x80\x80\x80\x08), c=0
  //   ins1: OP_RET(43=0x2b), a_delta=0
  expect_err(
    b"MSBC\x01\x00\x00\x00\x00\x00\x00\x00\x01\x00\x00\x05\x00\x00\x00\x02\x74\x00\x80\x80\x80\x80\x08\x00\x2b\x00",
  )

  // 7. Crafted high-bit OP_ENV index (0x8000_0000) must raise JsError, never panic
  expect_err(
    b"MSBC\x01\x00\x00\x00\x00\x00\x00\x00\x01\x00\x00\x05\x00\x00\x00\x02\x54\x00\x80\x80\x80\x80\x08\x00\x2b\x00",
  )

  // 8. Crafted function parent self-cycle (func 0 has parent=0) must raise JsError
  // f0=1 (Arrow), f1=4 (has_parent), parent=0, regs=5, prefix=0, 0 recs, 0 envs, 1 insn: OP_RET 0
  expect_err(
    b"MSBC\x01\x00\x00\x00\x00\x00\x00\x00\x01\x01\x04\x00\x05\x00\x00\x00\x01\x2b\x00",
  )

  // 9. Single-byte corruption sweep across a small script must never panic
  let small = @moonjs.compile_script("const o = { a: 1 }; o.a + 2").to_bytes()
  for i = 0; i < small.length(); i = i + 1 {
    for flip in [b'\x00', b'\x7f', b'\x80', b'\xff'] {
      if small[i] == flip {
        continue
      }
      let buf = FixedArray::make(small.length(), b'\x00')
      for j = 0; j < small.length(); j = j + 1 {
        buf[j] = small[j]
      }
      buf[i] = flip
      try {
        let _ = @moonjs.CompiledScript::from_bytes(Bytes::from_array(buf))
      } catch {
        @moonjs.JsError(..) => ()
      }
    }
  }
}

///|
test "ES2026 conformance: Annex B call-LHS, Temporal edges, and opt-in clock" {
  let rt = @moonjs.Runtime::new()
  // 1. Annex B sloppy call-expression LHS throws runtime ReferenceError after calling callee
  assert_eq(
    rt.eval_to_string(
      (
        #|let log = [];
        #|function f() { log.push("f"); return { valueOf() { log.push("v"); return 1; } }; }
        #|function g() { log.push("g"); return 2; }
        #|function check(fn) {
        #|  try { fn(); return "no-throw"; } catch (e) { return e instanceof ReferenceError ? "ref" : e.name; }
        #|}
        #|let r = [
        #|  check(() => { f() = g(); }),
        #|  check(() => { f() += g(); }),
        #|  check(() => { ++f(); }),
        #|  check(() => { f()++; }),
        #|  check(() => { for (f() in [1]) {} }),
        #|  check(() => { for (f() of [1]) {} }),
        #|  (function() { for (f() of []) {} return "empty-ok"; })(),
        #|];
        #|r.join(",") + "|" + log.join("")
      ),
    ),
    "ref,ref,ref,ref,ref,ref,empty-ok|ffffff",
  )

  // 2. Temporal edge cases: disambiguation, exact total, cross-unit round, ranges, options order
  assert_eq(
    rt.eval_to_string(
      (
        #|let res = [];
        #|res.push(Temporal.PlainTime.from("000000[UTC]").toString());
        #|res.push(Temporal.Duration.compare(new Temporal.Duration(1, 2), new Temporal.Duration(1, 2)));
        #|res.push(new Temporal.Duration(0, 0, 0, 0, 25).round({ largestUnit: "auto" }).hours);
        #|res.push(new Temporal.Duration(0, 0, 5, 5).total({ unit: "months", relativeTo: "1972-01-31" }));
        #|res.push(new Temporal.PlainDateTime(1970, 1, 1).until(
        #|  new Temporal.PlainDateTime(1971, 12, 31, 23, 59, 59, 999, 999, 999),
        #|  { largestUnit: "years", smallestUnit: "microseconds", roundingMode: "expand" }
        #|).years);
        #|res.push(new Temporal.PlainDateTime(2024, 2, 1).until(
        #|  new Temporal.PlainDateTime(2024, 1, 1, 0, 15),
        #|  { largestUnit: "month", smallestUnit: "hour", roundingMode: "expand" }
        #|).toString());
        #|res.push(new Temporal.PlainDateTime(2023, 1, 31).until(
        #|  new Temporal.PlainDateTime(2023, 2, 27, 23, 55),
        #|  { largestUnit: "month", smallestUnit: "hour", roundingMode: "expand" }
        #|).toString());
        #|res.push(new Temporal.PlainDateTime(2023, 1, 31).until(
        #|  new Temporal.PlainDateTime(2023, 2, 28, 0, 30),
        #|  { largestUnit: "month", smallestUnit: "hour", roundingMode: "trunc" }
        #|).toString());
        #|const maxZdt = new Temporal.ZonedDateTime(864n * 10n ** 19n, "UTC");
        #|res.push(maxZdt.until(maxZdt, { largestUnit: "day", smallestUnit: "hour" }).toString());
        #|let autoLog = [];
        #|try {
        #|  new Temporal.Instant(0n).toString({
        #|    get smallestUnit() { autoLog.push("s"); return "auto"; },
        #|    get timeZone() { autoLog.push("z"); return "UTC"; }
        #|  });
        #|} catch (e) { autoLog.push(e.name); }
        #|res.push(autoLog.join(":"));
        #|let errs = [];
        #|for (const fn of [
        #|  () => new Temporal.PlainDateTime(-271821, 4, 19, 0, 0, 0, 1).toString({ smallestUnit: "second" }),
        #|  () => new Temporal.ZonedDateTime(0n, "1997-12-04T12:34[+01:00]", "iso8601"),
        #|  () => new Temporal.ZonedDateTime(0n, "UTC").getTimeZoneTransition({}),
        #|  () => new Temporal.ZonedDateTime(864n * 10n ** 19n, "UTC").hoursInDay,
        #|  () => new Temporal.ZonedDateTime(864n * 10n ** 19n, "UTC").round({ smallestUnit: "day" }),
        #|  () => Temporal.ZonedDateTime.from("-271821-04-19T23:00-01:00[-01:00]", { offset: "reject" }),
        #|  () => Temporal.Duration.from("P1D").total({ unit: "day", relativeTo: "-271821-04-19" }),
        #|  () => Temporal.Duration.from("PT1H").round({ largestUnit: "", smallestUnit: "minute" }),
        #|  () => new Temporal.Instant(0n).toString({ smallestUnit: "" }),
        #|]) {
        #|  try { fn(); errs.push("ok"); } catch (e) { errs.push(e.name); }
        #|}
        #|res.join(",") + "|" + errs.join(",")
      ),
    ),
    "00:00:00,0,25,1.3548387096774193,2,-P1M,P1M,P28D,PT0S,s:z:RangeError|RangeError,RangeError,RangeError,RangeError,RangeError,RangeError,RangeError,RangeError,RangeError",
  )

  // 3. Opt-in clock callback advances Date.now() and Temporal.Now only when explicitly installed
  assert_eq(rt.eval_to_string("Date.now() === Date.now()"), "true")
  let mut ticks = 1000.0
  rt.set_clock(Some(fn() {
    ticks = ticks + 10.0
    ticks
  }))
  assert_eq(
    rt.eval_to_string(
      "const a = Date.now(); const b = Temporal.Now.instant().epochMilliseconds; b - a",
    ),
    "10",
  )
  rt.set_clock(None)
  assert_eq(rt.eval_to_string("Date.now() === Date.now()"), "true")
  rt.dispose()
}

///|
fn fuzz_hex_to_bytes(hex : String) -> Bytes {
  let n = hex.length() / 2
  let out = FixedArray::make(n, b'\x00')
  fn nib(u : Int) -> Int {
    if u >= 48 && u <= 57 {
      u - 48
    } else if u >= 97 && u <= 102 {
      u - 87
    } else {
      u - 55
    }
  }
  for i = 0; i < n; i = i + 1 {
    let hi = nib(hex.code_unit_at(i * 2).to_int())
    let lo = nib(hex.code_unit_at(i * 2 + 1).to_int())
    out[i] = ((hi << 4) | lo).to_byte()
  }
  Bytes::from_array(out)
}

///|
test "fuzz-regression: MSBC val_empty conversion recursion & malformed bytecode opcodes never crash" {
  // 1. Target 2 seed=20261228 case=11814: val_empty reaching to_number_slow previously
  //    triggered infinite mutual recursion and a C stack overflow (SIGSEGV).
  let blob_11814 = fuzz_hex_to_bytes(
    "4d53424301040873656564322e6a730202010178630200000100000000028000080000000f4a0a0101120000004a000101310001029b0002330000012800026f000100330001014b00010073090a004b0c010073010200020900142b0081040006000000074b00000002000005550000004b0a00002b0096092b00",
  )
  // 2. Target 2 seed=20261228 case=2170: OP_LEAVE popping root env followed by OP_DECLARE
  //    previously panicked in ordinary_get_own (SIGABRT).
  let blob_2170 = fuzz_hex_to_bytes(
    "4d534243010104040101010161627830010001000003055e06000000000000f83f07000180000d0001010001010000070d10080e0d10020851200700093c01043004270014046d0800010409010276060101770c00014b0b0200060805192b02",
  )
  // 3. Minimal synthesized MSBC blobs exercising OP_LOAD_EMPTY -> to_string/to_number/to_object,
  //    OP_REJECT_ASYNC outside async frame, OP_READ_AT on Int(999999), OP_ENUM_NEXT on non-shape Int,
  //    and OP_RESUME with forged PC register.
  let blob_empty_ops = fuzz_hex_to_bytes(
    "4d5342430100010101610000000001800006000000049a003c0000180000002b00",
  )
  let blob_reject_async = fuzz_hex_to_bytes(
    "4d53424301000101016100000000018000060000000266002b00",
  )
  let blob_read_at_int = fuzz_hex_to_bytes(
    "4d5342430100010101610000000001800006000000039b00fe887a5c0000002b00",
  )
  let blob_enum_next_int = fuzz_hex_to_bytes(
    "4d5342430100010101610000000001800008000000039b06fe887a710602032b00",
  )
  let blob_resume_forged = fuzz_hex_to_bytes(
    "4d534243010001010161000000000180000c0000000497029b02fe887a50032b00",
  )
  // 4. libFuzzer + ASan/UBSan MSBC crashers: mutated generator bytecode overwriting
  //    register r3 (callee slot) before suspension previously panicked in
  //    Runtime::resume_frame (`self.hidden(f, 0U)` on non-function value).
  let blob_gen_r3_clobber_1 = fuzz_hex_to_bytes(
    "4d53424301040873656564342e6a730101016701000300000002800008000000094a0a01003200000128000233000001240900004b0c00007301020026090a2b00a00600004008000024600004052b004f0a3096099b00026100140b1c14081b00042c13002b069b14049b02062415020a361817961796144e13180a64001a001b1a066219140e19071a14002b1337000a099602960b9b000e6100140b1c14081b00042c13002b00500a96092b00",
  )
  let blob_gen_r3_clobber_2 = fuzz_hex_to_bytes(
    "4d53424301040873656564342e6a730101016701000300000002800008000000094a0a01003200000128000233000001240900004b0c00007301020026090a2b00a00600004008000024600004052b004f0a3096099b0002610014281c14081b00042c13002b069b14049b02062415020a361817961596144e13180a64001a001b1a066219140e19071a14002b1337000a099602960b9b00086100140b1c14081b00042c13002b00500a96092b00",
  )
  let blobs : Array[Bytes] = [
    blob_11814, blob_2170, blob_empty_ops, blob_reject_async, blob_read_at_int,
    blob_enum_next_int, blob_resume_forged, blob_gen_r3_clobber_1,
    blob_gen_r3_clobber_2,
  ]
  let limits : @moonjs.SandboxLimits = {
    max_steps: 25_000UL,
    heap_limit: 2 * 1024 * 1024,
    max_string_len: 65_536,
    max_array_len: 16_384,
    max_pending_promises: 64,
    max_value_depth: 64,
  }
  for blob in blobs {
    let decoded = try {
      Some(@moonjs.CompiledScript::from_bytes(blob))
    } catch {
      @moonjs.JsError(..) => None
    }
    match decoded {
      Some(script) => {
        let rt = @moonjs.Runtime::new(limits~)
        let _ = try {
          let _ = rt.run_compiled(script)
          true
        } catch {
          @moonjs.JsError(..) => false
        }
        rt.dispose()
      }
      None => ()
    }
  }
}

///|
test "strip_types: runtime execution, `this` param erasure, exact line numbers, modules, and MJSN snapshot" {
  // 1. Runtime execution of full erasable TypeScript + `this` param erasure + fn.length + arguments
  let rt = @moonjs.Runtime::new(strip_types=true)
  let src_core =
    #|type Pair<A, B> = readonly [A, B];
    #|interface Ctx { factor: number }
    #|function scale(this: Ctx, a: number, b?: number, ...rest: readonly number[]): number {
    #|  return this.factor * (a + (b ?? 0) + rest.reduce((s: number, x: number): number => s + x, 0)) + arguments.length * 1000;
    #|}
    #|function overload(x: string): number;
    #|function overload(x: number): number;
    #|function overload(x: string | number): number {
    #|  return typeof x === "string" ? x.length : x * 2;
    #|}
    #|abstract class Counter<T extends number> {
    #|  abstract step(): T;
    #|  declare ghostField: string;
    #|  public value: number = 0;
    #|  [key: string]: unknown;
    #|  protected bump(delta?: number): number {
    #|    this.value += (delta ?? 1) as number;
    #|    return this.value satisfies number;
    #|  }
    #|}
    #|class StepCounter extends Counter<number> {
    #|  override step(): number { return this.bump(5); }
    #|}
    #|const id = <T,>(x: T): T => x;
    #|const c = new StepCounter();
    #|const hasGhost = Object.hasOwn(c, "ghostField");
    #|const p: Pair<number, number> = [scale.length, scale.call({ factor: 10 }, 2, 3, 4)] as const;
    #|const d1 = (1 < 2 && 3 > 2) && (2 < 3 > 0);
    #|const d2 = id<number>(7) + overload("abc") + overload(4) + c.step();
    #|JSON.stringify({ p, hasGhost, d1, d2 });
  let out = rt.eval(src_core)
  // scale.length == 2 (this erased, a + b? counted, ...rest not counted)
  // scale.call({factor:10}, 2, 3, 4) = 10*(2+3+4) + 3*1000 = 3090
  // d2 = 7 + 3 + 8 + 5 = 23
  assert_eq(
    out,
    @moonjs.JsValue::String(
      "{\"p\":[2,3090],\"hasGhost\":false,\"d1\":true,\"d2\":23}",
    ),
  )

  // 2. Exact line numbers preserved in Error().stack despite multi-line type declarations!
  let src_stack =
    #|type MultiLine = {
    #|  a: string;
    #|  b: number;
    #|};
    #|interface Another {
    #|  x: boolean;
    #|}
    #|function boom(arg: MultiLine): never {
    #|  throw new Error("kaboom");
    #|}
    #|let caught = "";
    #|try {
    #|  boom({ a: "hi", b: 1 });
    #|} catch (e: unknown) {
    #|  caught = (e as Error).stack!;
    #|}
    #|caught;
  let stack = rt.eval(src_stack, name="demo.ts")
  match stack {
    @moonjs.JsValue::String(s) => assert_true(s.contains("demo.ts:9:"))
    _ => fail("expected stack string")
  }

  // 3. eval() and new Function() honor strip_types on TS runtime
  assert_eq(
    rt.eval("eval('const x: number = 40; (x + 2) as number')"),
    @moonjs.JsValue::Number(42.0),
  )
  assert_eq(
    rt.eval("(new Function('a: number', 'b: number', 'return (a + b) as number'))(20, 22)"),
    @moonjs.JsValue::Number(42.0),
  )

  // 4. ES modules with `import type` (missing module never loaded!) & `export type`
  let rt_mod = @moonjs.Runtime::new(strip_types=true)
  let mod_math =
    #|export type Num = number;
    #|export const add = (a: Num, b: Num): Num => a + b;
  let mod_main =
    #|import type { DoesNotExist } from "mod:never-loaded.ts";
    #|import { type Num, add } from "mod:math.ts";
    #|export type Result = { total: Num; ghost?: DoesNotExist };
    #|export const total: Num = add(19, 23);
  rt_mod.add_module_source("mod:math.ts", mod_math)
  rt_mod.add_module_source("mod:main.ts", mod_main)
  let p = rt_mod.eval_async_start(
    "import('mod:main.ts').then((m: { total: number }) => m.total)",
  )
  assert_eq(p, Some(@moonjs.JsValue::Number(42.0)))
  rt_mod.dispose()

  // 5. Plain JS runtime rejects TS syntax by default (`strip_types=false`)
  let rt_js = @moonjs.Runtime::new()
  let rejected = try {
    let _ = rt_js.eval("const x: number = 1; x")
    false
  } catch {
    @moonjs.JsError(..) => true
  }
  assert_true(rejected)
  rt_js.dispose()
  rt.dispose()

  // 6. Resumable SandboxSession with strip_types=true pauses, serializes MJSN v1, and resumes!
  //    (a) Typical TS approval pause stays ~358 B (zero snapshot overhead from strip_types flag bit)
  let ns_app : Map[String, Array[(String, Int)]] = Map([("tools", [("approve", 1)])])
  let sa1 = @moonjs.SandboxSession::new(namespaces=ns_app, strip_types=true)
  let sa_src =
    #|type Outcome = "shipped" | "cancelled";
    #|const ok = (await tools.approve("deploy")) as boolean;
    #|return (ok ? "shipped" : "cancelled") satisfies Outcome;
  let _ = sa1.start(sa_src)
  let snap_small = sa1.to_bytes()
  assert_true(snap_small.length() <= 400)
  sa1.dispose()

  //    (b) TS snapshot using eval() preserves strip_types=true across pause & restore
  let ns : Map[String, Array[(String, Int)]] = Map([("tools", [("fetch", 1)])])
  let s1 = @moonjs.SandboxSession::new(namespaces=ns, strip_types=true)
  let src_snap =
    #|interface Reply { score: number }
    #|const reply = (await tools.fetch("item-1")) as Reply;
    #|return eval(`const bonus: number = 10; (${reply.score} + bonus) as number`);
  let r1 = s1.start(src_snap)
  let call_id = match r1 {
    @moonjs.SandboxStepResult::Suspended(calls, _, _) => {
      assert_eq(calls.length(), 1)
      calls[0].promise_id
    }
    _ => fail("expected suspended session")
  }
  let snap = s1.to_bytes()
  assert_true(snap.length() <= 800)
  s1.dispose()

  // Restore without specifying expected_strip_types -> inherits strip_types=true from MJSN flag!
  let s2 = @moonjs.SandboxSession::from_bytes(snap)
  let reply_map : Map[String, @moonjs.JsValue] = Map([
    ("score", @moonjs.JsValue::Number(32.0)),
  ])
  let r2 = s2.step([
    @moonjs.HostCallResolution::ok(call_id, @moonjs.JsValue::Object(reply_map)),
  ])
  match r2 {
    @moonjs.SandboxStepResult::Completed(v, _, _) =>
      assert_eq(v, @moonjs.JsValue::Number(42.0))
    _ => fail("expected completed session after TS snapshot restore")
  }
  s2.dispose()

  // Mismatched expected_strip_types must reject snapshot cleanly
  let mismatch = try {
    let _ = @moonjs.SandboxSession::from_bytes(
      snap,
      expected_strip_types=Some(false),
    )
    false
  } catch {
    @moonjs.JsError(message~, ..) => message.contains("stripTypes")
  }
  assert_true(mismatch)
}
