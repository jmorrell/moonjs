// Comprehensive unit tests for CodeModeSandbox (`SandboxSession`),
// `unhandledRejections`, deterministic replay, and `MJSN` v1 Live VM Snapshots.

///|
fn fmt_res(r : @moonjs.SandboxStepResult) -> String {
  match r {
    @moonjs.SandboxStepResult::Completed(v, _, _) =>
      "Completed(\{@moonjs.js_value_to_wire_json(v)})"
    @moonjs.SandboxStepResult::Suspended(cs, _, _) =>
      "Suspended(\{cs.length()})"
    @moonjs.SandboxStepResult::Failed(e, _, _) => "Failed(\{e})"
  }
}

///|
fn test_namespaces() -> Map[String, Array[(String, Int)]] {
  Map([
    ("tools", [("approve", 1), ("fail", 0), ("echo", 1)]),
    ("github", [("issues", 1), ("comments", 1)]),
  ])
}

///|
test "mjsn: simple approval pause -> serialize -> restore -> complete + compact size" {
  let code = "const ok = await tools.approve(\"deploy\"); return ok ? \"shipped\" : \"cancelled\";"
  let s1 = @moonjs.SandboxSession::new(namespaces=test_namespaces())
  let r1 = s1.start(code)
  let pid = match r1 {
    @moonjs.SandboxStepResult::Suspended(calls, logs, unh) => {
      assert_eq(calls.length(), 1)
      assert_eq(calls[0].ns, "tools")
      assert_eq(calls[0].name, "approve")
      assert_eq(calls[0].args, [@moonjs.JsValue::String("deploy")])
      assert_eq(logs.length(), 0)
      assert_eq(unh.length(), 0)
      calls[0].promise_id
    }
    other => fail("expected Suspended, got \{fmt_res(other)}")
  }

  let snap = try {
    s1.to_bytes()
  } catch {
    @moonjs.JsError(message~, ..) => fail("to_bytes failed: \{message}")
  }
  // Target: < 15 KiB (actually well under 2 KiB thanks to intrinsic-baseline diffing!)
  assert_true(snap.length() > 12)
  assert_true(snap.length() < 2048)
  s1.dispose()

  // Restore into a completely fresh SandboxSession and complete with true
  let s2 = try {
    @moonjs.SandboxSession::from_bytes(snap)
  } catch {
    @moonjs.JsError(message~, ..) => fail("from_bytes failed: \{message}")
  }
  assert_eq(s2.pending_calls().length(), 1)
  let r2 = s2.step([@moonjs.HostCallResolution::ok(pid, @moonjs.JsValue::Bool(true))])
  match r2 {
    @moonjs.SandboxStepResult::Completed(val, logs, unh) => {
      assert_eq(val, @moonjs.JsValue::String("shipped"))
      assert_eq(logs.length(), 0)
      assert_eq(unh.length(), 0)
    }
    other => fail("expected Completed(shipped), got \{fmt_res(other)}")
  }

  // Also restore the EXACT same snapshot again and branch to false ("cancelled")!
  let s3 = @moonjs.SandboxSession::from_bytes(snap)
  let r3 = s3.step([@moonjs.HostCallResolution::ok(pid, @moonjs.JsValue::Bool(false))])
  match r3 {
    @moonjs.SandboxStepResult::Completed(val, _, _) =>
      assert_eq(val, @moonjs.JsValue::String("cancelled"))
    other => fail("expected Completed(cancelled), got \{fmt_res(other)}")
  }
}

///|
test "mjsn: concurrent Promise.all across two pause/restore rounds with closures, Map/Set, try/finally, cycles" {
  let code =
    #|let visits = 0;
    #|const inc = () => { visits += 1; return visits; };
    #|const cyclic = { tag: "root" };
    #|cyclic.self = cyclic;
    #|const m = new Map();
    #|m.set(cyclic, "found-cyclic");
    #|m.set("k", 10);
    #|const s = new Set([1, 2, cyclic]);
    #|let cleaned = 0;
    #|async function fetchItem(id) {
    #|  try {
    #|    const cs = await github.comments(id);
    #|    return { id, n: cs.length, v: inc() };
    #|  } finally {
    #|    cleaned += 1;
    #|  }
    #|}
    #|console.log("phase", 1);
    #|const [issues, approved] = await Promise.all([
    #|  github.issues("bug"),
    #|  tools.approve("fetch"),
    #|]);
    #|if (!approved) return "denied";
    #|console.log("phase", 2, issues.length);
    #|const details = await Promise.all(issues.map((i) => fetchItem(i.id)));
    #|return {
    #|  details,
    #|  cleaned,
    #|  visits,
    #|  cyclicOk: cyclic.self === cyclic,
    #|  mapOk: m.get(cyclic) === "found-cyclic" && m.get("k") === 10,
    #|  setOk: s.has(cyclic) && s.size === 3,
    #|};
  let s1 = @moonjs.SandboxSession::new(namespaces=test_namespaces())
  let r1 = s1.start(code)
  let (pid_issues, pid_approve) = match r1 {
    @moonjs.SandboxStepResult::Suspended(calls, logs, _) => {
      assert_eq(calls.length(), 2)
      assert_eq(logs, ["phase 1"])
      (calls[0].promise_id, calls[1].promise_id)
    }
    other => fail("expected Suspended #1, got \{fmt_res(other)}")
  }
  // Snapshot #1 -> destroy -> restore in s2
  let snap1 = s1.to_bytes()
  assert_true(snap1.length() < 8192)
  s1.dispose()

  let s2 = @moonjs.SandboxSession::from_bytes(snap1)
  let r2 = s2.step([
    @moonjs.HostCallResolution::ok(
      pid_issues,
      @moonjs.JsValue::Array([
        @moonjs.JsValue::Object(Map([("id", @moonjs.JsValue::Number(101.0))])),
        @moonjs.JsValue::Object(Map([("id", @moonjs.JsValue::Number(202.0))])),
      ]),
    ),
    @moonjs.HostCallResolution::ok(pid_approve, @moonjs.JsValue::Bool(true)),
  ])
  let (pid_c1, pid_c2) = match r2 {
    @moonjs.SandboxStepResult::Suspended(calls, logs, _) => {
      assert_eq(calls.length(), 2)
      assert_eq(calls[0].ns, "github")
      assert_eq(calls[0].name, "comments")
      assert_eq(calls[0].args, [@moonjs.JsValue::Number(101.0)])
      assert_eq(calls[1].args, [@moonjs.JsValue::Number(202.0)])
      assert_eq(logs, ["phase 1", "phase 2 2"])
      (calls[0].promise_id, calls[1].promise_id)
    }
    other => fail("expected Suspended #2, got \{fmt_res(other)}")
  }

  // Snapshot #2 -> destroy -> restore in s3
  let snap2 = s2.to_bytes()
  assert_true(snap2.length() < 8192)
  s2.dispose()

  let s3 = @moonjs.SandboxSession::from_bytes(snap2)
  let r3 = s3.step([
    @moonjs.HostCallResolution::ok(
      pid_c1,
      @moonjs.JsValue::Array([
        @moonjs.JsValue::String("a"),
        @moonjs.JsValue::String("b"),
      ]),
    ),
    @moonjs.HostCallResolution::ok(
      pid_c2,
      @moonjs.JsValue::Array([@moonjs.JsValue::String("x")]),
    ),
  ])
  match r3 {
    @moonjs.SandboxStepResult::Completed(val, logs, unh) => {
      assert_eq(logs, ["phase 1", "phase 2 2"])
      assert_eq(unh.length(), 0)
      let w = @moonjs.js_value_to_wire_json(val)
      assert_true(w.contains("\"cleaned\":2"))
      assert_true(w.contains("\"visits\":2"))
      assert_true(w.contains("\"cyclicOk\":true"))
      assert_true(w.contains("\"mapOk\":true"))
      assert_true(w.contains("\"setOk\":true"))
      assert_true(w.contains("\"id\":101"))
      assert_true(w.contains("\"id\":202"))
    }
    other => fail("expected Completed, got \{fmt_res(other)}")
  }
}

///|
test "mjsn: rejected host call caught by guest try/catch/finally across snapshot boundary" {
  let code =
    #|let fin = false;
    #|try {
    #|  await tools.fail();
    #|  return "unexpected";
    #|} catch (e) {
    #|  return "recovered:" + e.message + ":" + fin;
    #|} finally {
    #|  fin = true;
    #|}
  let s1 = @moonjs.SandboxSession::new(namespaces=test_namespaces())
  let pid = match s1.start(code) {
    @moonjs.SandboxStepResult::Suspended(calls, _, _) => {
      assert_eq(calls.length(), 1)
      calls[0].promise_id
    }
    other => fail("expected Suspended, got \{fmt_res(other)}")
  }
  let snap = s1.to_bytes()
  s1.dispose()

  let s2 = @moonjs.SandboxSession::from_bytes(snap)
  match s2.step([@moonjs.HostCallResolution::err(pid, "upstream-503")]) {
    @moonjs.SandboxStepResult::Completed(val, _, unh) => {
      assert_eq(val, @moonjs.JsValue::String("recovered:upstream-503:false"))
      assert_eq(unh.length(), 0)
    }
    other => fail("expected Completed, got \{fmt_res(other)}")
  }
}

///|
test "mjsn: unhandledRejections tracking, 100-entry cap, and preservation across pause/resume" {
  // 1. Direct Runtime::take_unhandled_rejections: emit once, handled suppresses, capped at 100
  let rt = @moonjs.Runtime::new()
  let setup_code =
    #|const p1 = Promise.reject(new TypeError("unhandled-one"));
    #|const p2 = Promise.reject(new RangeError("handled-one"));
    #|p2.catch(() => {});
    #|const p3 = Promise.reject(new Error("handled-later"));
    #|Promise.resolve().then(() => p3.then(() => {}, () => {}));
    #|1
  let _ = rt.eval(setup_code)
  let u1 = rt.take_unhandled_rejections()
  assert_eq(u1.length(), 1)
  assert_true(u1[0].contains("TypeError: unhandled-one"))
  // Emitted once per rejected Promise
  assert_eq(rt.take_unhandled_rejections().length(), 0)

  // Cap at 100 entries between drains
  let _ = rt.eval("for (let i = 0; i < 150; i++) Promise.reject(new Error('e' + i)); 0")
  let capped = rt.take_unhandled_rejections()
  assert_eq(capped.length(), 100)
  assert_eq(rt.take_unhandled_rejections().length(), 0)

  // 2. Preserved across pause/resume without flipping Completed to Failed
  let code =
    #|Promise.reject(new TypeError("before-pause"));
    #|const ok = await tools.approve("go");
    #|Promise.reject(new RangeError("after-resume"));
    #|return ok ? "ok" : "no";
  let s1 = @moonjs.SandboxSession::new(namespaces=test_namespaces())
  let pid = match s1.start(code) {
    @moonjs.SandboxStepResult::Suspended(calls, _, unh) => {
      assert_eq(unh.length(), 1)
      assert_true(unh[0].contains("TypeError: before-pause"))
      calls[0].promise_id
    }
    other => fail("expected Suspended, got \{fmt_res(other)}")
  }
  let snap = s1.to_bytes()
  s1.dispose()

  let s2 = @moonjs.SandboxSession::from_bytes(snap)
  match s2.step([@moonjs.HostCallResolution::ok(pid, @moonjs.JsValue::Bool(true))]) {
    @moonjs.SandboxStepResult::Completed(val, _, unh) => {
      assert_eq(val, @moonjs.JsValue::String("ok"))
      assert_eq(unh.length(), 2)
      assert_true(unh[0].contains("TypeError: before-pause"))
      assert_true(unh[1].contains("RangeError: after-resume"))
    }
    other =>
      fail("expected Completed with 2 unhandledRejections, got \{fmt_res(other)}")
  }
}

///|
test "mjsn: deterministic replay (Date.now & Math.random) identical across pause/resume" {
  let det : @moonjs.DeterminismConfig = {
    now_ms: 1700123456789.0,
    seed: 0x1234_5678_9ABC_DEF0UL,
  }
  let code =
    #|const t1 = Date.now();
    #|const r1 = Math.random();
    #|const r2 = Math.random();
    #|await tools.approve("mid");
    #|const t2 = Date.now();
    #|const r3 = Math.random();
    #|const r4 = Math.random();
    #|return [t1, r1, r2, t2, r3, r4];

  // Uninterrupted run (no snapshot)
  let sa = @moonjs.SandboxSession::new(
    namespaces=test_namespaces(),
    determinism=Some(det),
  )
  let pid_a = match sa.start(code) {
    @moonjs.SandboxStepResult::Suspended(calls, _, _) => calls[0].promise_id
    other => fail("expected Suspended a, got \{fmt_res(other)}")
  }
  let expected = match sa.step([@moonjs.HostCallResolution::ok(pid_a, @moonjs.JsValue::Bool(true))]) {
    @moonjs.SandboxStepResult::Completed(v, _, _) => v
    other => fail("expected Completed a, got \{fmt_res(other)}")
  }

  // Paused + serialized + restored run
  let sb = @moonjs.SandboxSession::new(
    namespaces=test_namespaces(),
    determinism=Some(det),
  )
  let pid_b = match sb.start(code) {
    @moonjs.SandboxStepResult::Suspended(calls, _, _) => calls[0].promise_id
    other => fail("expected Suspended b, got \{fmt_res(other)}")
  }
  let snap = try {
    sb.to_bytes()
  } catch {
    @moonjs.JsError(message~, ..) => fail("det to_bytes: \{message}")
  }
  sb.dispose()
  let sc = try {
    @moonjs.SandboxSession::from_bytes(snap)
  } catch {
    @moonjs.JsError(message~, ..) => fail("det from_bytes: \{message}")
  }
  let actual = match sc.step([@moonjs.HostCallResolution::ok(pid_b, @moonjs.JsValue::Bool(true))]) {
    @moonjs.SandboxStepResult::Completed(v, _, _) => v
    other => fail("expected Completed c, got \{fmt_res(other)}")
  }
  assert_eq(actual, expected)
  assert_true(@moonjs.js_value_to_wire_json(actual).contains("1700123456789"))
}

///|
test "mjsn: all rich JS types (RegExp, Date, Error, BigInt, Symbol, TypedArray, Proxy, Class #private, Generator, bound fn, intrinsic patch)" {
  let code =
    #|// Intrinsic mutation + global state
    #|Object.prototype.extraTag = "proto-survived";
    #|globalThis.savedGlobal = 99;
    #|// Primitives, BigInt, Symbols, Boxed, Date, RegExp, Error
    #|const big = 123456789012345678901234567890n;
    #|const negBig = -42n;
    #|const symUnique = Symbol("u");
    #|const symReg = Symbol.for("shared.key");
    #|const dt = new Date(1700000000123);
    #|const rx = /foo(\d+)/g;
    #|rx.exec("foo1 foo2");
    #|const errObj = new TypeError("saved-err");
    #|// Sparse array + getter/setter + frozen object
    #|const sparse = [1, , 3];
    #|sparse.label = "sp";
    #|let accVal = 5;
    #|const accObj = {};
    #|Object.defineProperty(accObj, "x", {
    #|  get() { return accVal * 2; },
    #|  set(v) { accVal = v; },
    #|  enumerable: true,
    #|});
    #|const frozen = Object.freeze({ a: 1 });
    #|// ArrayBuffer + TypedArray + DataView + detached buffer
    #|const ab = new ArrayBuffer(16);
    #|const u8 = new Uint8Array(ab, 4, 8);
    #|u8[0] = 0xAA; u8[7] = 0x55;
    #|const dv = new DataView(ab, 4, 8);
    #|const detached = new ArrayBuffer(4);
    #|detached.transfer();
    #|// WeakMap & WeakSet
    #|const wk = { id: 7 };
    #|const wm = new WeakMap([[wk, "wm-ok"]]);
    #|const ws = new WeakSet([wk]);
    #|// Proxy & bound fn & extracted host method
    #|const prox = new Proxy({ base: 40 }, { get(t, k) { return k === "ans" ? t.base + 2 : t[k]; } });
    #|const add = (a, b) => a + b;
    #|const add10 = add.bind(null, 10);
    #|const savedEcho = tools.echo;
    #|// ES6 Class with #private field
    #|class Box {
    #|  #secret;
    #|  constructor(v) { this.#secret = v; }
    #|  read() { return this.#secret; }
    #|}
    #|const box = new Box("classified");
    #|// Sync generator paused mid-yield
    #|function* counter(start) {
    #|  yield start;
    #|  yield start + 1;
    #|  return start + 2;
    #|}
    #|const gen = counter(10);
    #|const g0 = gen.next().value;
    #|
    #|await tools.approve("freeze-all");
    #|const echoed = await savedEcho("after-restore");
    #|const m2 = rx.exec("foo1 foo2");
    #|accObj.x = 7;
    #|const g1 = gen.next().value;
    #|const g2 = gen.next();
    #|return {
    #|  proto: ({}).extraTag,
    #|  glob: globalThis.savedGlobal,
    #|  big: (big + negBig).toString(),
    #|  symKey: Symbol.keyFor(symReg),
    #|  symSame: Symbol.for("shared.key") === symReg && typeof symUnique === "symbol",
    #|  dateMs: dt.getTime(),
    #|  rxMatch: m2 ? m2[1] : null,
    #|  errMsg: errObj.name + ":" + errObj.message,
    #|  sparseOk: sparse.length === 3 && !(1 in sparse) && sparse[2] === 3 && sparse.label === "sp",
    #|  acc: accObj.x,
    #|  frozen: Object.isFrozen(frozen),
    #|  bytes: [u8[0], u8[7], dv.getUint8(0), detached.detached],
    #|  weakOk: wm.get(wk) === "wm-ok" && ws.has(wk),
    #|  proxAns: prox.ans,
    #|  bound: add10(5),
    #|  echoed,
    #|  priv: box.read(),
    #|  genVals: [g0, g1, g2.value, g2.done],
    #|  toolsFrozen: Object.isFrozen(tools),
    #|};
  let s1 = @moonjs.SandboxSession::new(namespaces=test_namespaces())
  let pid1 = match s1.start(code) {
    @moonjs.SandboxStepResult::Suspended(calls, _, _) => calls[0].promise_id
    other => fail("expected Suspended #1, got \{fmt_res(other)}")
  }
  let snap1 = try {
    s1.to_bytes()
  } catch {
    @moonjs.JsError(message~, ..) => fail("snap1 to_bytes: \{message}")
  }
  s1.dispose()

  let s2 = try {
    @moonjs.SandboxSession::from_bytes(snap1)
  } catch {
    @moonjs.JsError(message~, ..) => fail("snap1 from_bytes: \{message}")
  }
  let pid2 = match s2.step([@moonjs.HostCallResolution::ok(pid1, @moonjs.JsValue::Bool(true))]) {
    @moonjs.SandboxStepResult::Suspended(calls, _, _) => {
      assert_eq(calls.length(), 1)
      assert_eq(calls[0].ns, "tools")
      assert_eq(calls[0].name, "echo")
      assert_eq(calls[0].args, [@moonjs.JsValue::String("after-restore")])
      calls[0].promise_id
    }
    other => fail("expected Suspended #2 (echo), got \{fmt_res(other)}")
  }
  let snap2 = try {
    s2.to_bytes()
  } catch {
    @moonjs.JsError(message~, ..) => fail("snap2 to_bytes: \{message}")
  }
  s2.dispose()

  let s3 = try {
    @moonjs.SandboxSession::from_bytes(snap2)
  } catch {
    @moonjs.JsError(message~, ..) => fail("snap2 from_bytes: \{message}")
  }
  match s3.step([@moonjs.HostCallResolution::ok(pid2, @moonjs.JsValue::String("echo-back"))]) {
    @moonjs.SandboxStepResult::Completed(val, _, unh) => {
      assert_eq(unh.length(), 0)
      let w = @moonjs.js_value_to_wire_json(val)
      assert_true(w.contains("\"proto\":\"proto-survived\""))
      assert_true(w.contains("\"glob\":99"))
      assert_true(w.contains("\"big\":\"123456789012345678901234567848\""))
      assert_true(w.contains("\"symKey\":\"shared.key\""))
      assert_true(w.contains("\"symSame\":true"))
      assert_true(w.contains("\"dateMs\":1700000000123"))
      assert_true(w.contains("\"rxMatch\":\"2\""))
      assert_true(w.contains("\"errMsg\":\"TypeError:saved-err\""))
      assert_true(w.contains("\"sparseOk\":true"))
      assert_true(w.contains("\"acc\":14"))
      assert_true(w.contains("\"frozen\":true"))
      assert_true(w.contains("\"bytes\":[170,85,170,true]"))
      assert_true(w.contains("\"weakOk\":true"))
      assert_true(w.contains("\"proxAns\":42"))
      assert_true(w.contains("\"bound\":15"))
      assert_true(w.contains("\"echoed\":\"echo-back\""))
      assert_true(w.contains("\"priv\":\"classified\""))
      assert_true(w.contains("\"genVals\":[10,11,12,true]"))
      assert_true(w.contains("\"toolsFrozen\":true"))
    }
    other => fail("expected Completed, got \{fmt_res(other)}")
  }
}

///|
test "mjsn: max_steps stops infinite loop after snapshot restore" {
  let code = "const ok = await tools.approve(\"spin\"); if (ok) { while (true) {} } return \"safe\";"
  let s1 = @moonjs.SandboxSession::new(namespaces=test_namespaces())
  let pid = match s1.start(code) {
    @moonjs.SandboxStepResult::Suspended(calls, _, _) => calls[0].promise_id
    other => fail("expected Suspended, got \{fmt_res(other)}")
  }
  let snap = s1.to_bytes()
  s1.dispose()

  let tight : @moonjs.SandboxLimits = {
    ..@moonjs.SandboxLimits::default(),
    max_steps: 5_000UL,
  }
  let s2 = @moonjs.SandboxSession::from_bytes(snap, limits=tight)
  match s2.step([@moonjs.HostCallResolution::ok(pid, @moonjs.JsValue::Bool(true))]) {
    @moonjs.SandboxStepResult::Failed(err, _, _) =>
      assert_true(err.contains("step limit"))
    other => fail("expected Failed(step limit), got \{fmt_res(other)}")
  }
}

///|
fn assert_snapshot_rejected(
  bytes : Bytes,
  limits? : @moonjs.SandboxLimits = @moonjs.SandboxLimits::default(),
) -> Unit raise {
  let res : Result[@moonjs.SandboxSession, @moonjs.JsError] = try {
    Ok(@moonjs.SandboxSession::from_bytes(bytes, limits~))
  } catch {
    e => Err(e)
  }
  match res {
    Ok(_) => fail("expected malformed snapshot to be rejected")
    Err(_) => ()
  }
}

///|
fn rewrite_crc(arr : Array[Byte]) -> Bytes {
  // Compute IEEE CRC32 over arr[12..] and write into arr[8..12]
  let mut crc = 0xFFFF_FFFFU
  for i = 12; i < arr.length(); i = i + 1 {
    let mut b = arr[i].to_uint()
    for _bit = 0; _bit < 8; _bit = _bit + 1 {
      let mix = (crc ^ b) & 1U
      crc = crc >> 1
      if mix != 0U {
        crc = crc ^ 0xEDB8_8320U
      }
      b = b >> 1
    }
  }
  crc = crc ^ 0xFFFF_FFFFU
  arr[8] = crc.to_byte()
  arr[9] = (crc >> 8).to_byte()
  arr[10] = (crc >> 16).to_byte()
  arr[11] = (crc >> 24).to_byte()
  Bytes::from_array(arr)
}

///|
test "mjsn: adversarial, truncated, bit-flipped, trailing, and heap-limit snapshot rejection" {
  // Build a real snapshot to mutate
  let s1 = @moonjs.SandboxSession::new(namespaces=test_namespaces())
  let _ = s1.start("const buf = new Uint8Array(4096); buf[0] = 7; return await tools.approve(\"x\");")
  let snap = s1.to_bytes()
  s1.dispose()

  // 1. Empty & bad headers
  assert_snapshot_rejected(b"")
  assert_snapshot_rejected(b"MJSN")
  assert_snapshot_rejected(b"XXXX\x01\x00\x00\x00\x00\x00\x00\x00")
  assert_snapshot_rejected(b"MJSN\x02\x00\x00\x00\x00\x00\x00\x00")
  assert_snapshot_rejected(b"MJSN\x01\x80\x00\x00\x00\x00\x00\x00")
  assert_snapshot_rejected(b"MJSN\x01\x00\x01\x00\x00\x00\x00\x00")

  // 2. Truncated prefixes
  for cut = 0; cut < snap.length(); cut = cut + (if cut < 40 { 1 } else { 37 }) {
    let part = Bytes::from_array(FixedArray::makei(cut, fn(k) { snap[k] }))
    assert_snapshot_rejected(part)
  }

  // 3. Bit-flips across header & payload (caught by magic/version/flags/CRC32)
  for pos = 0; pos < snap.length(); pos = pos + 29 {
    let mut_arr : Array[Byte] = Array(capacity=snap.length())
    for k = 0; k < snap.length(); k = k + 1 {
      mut_arr.push(snap[k])
    }
    mut_arr[pos] = (mut_arr[pos].to_int() ^ 0x01).to_byte()
    assert_snapshot_rejected(Bytes::from_array(mut_arr))
  }

  // 4. Trailing garbage byte even with valid recomputed CRC32
  let with_tail : Array[Byte] = Array(capacity=snap.length() + 1)
  for k = 0; k < snap.length(); k = k + 1 {
    with_tail.push(snap[k])
  }
  with_tail.push(b'\x00')
  assert_snapshot_rejected(rewrite_crc(with_tail))

  // 5. Conflicting status flags (Completed | Failed) with valid CRC32
  let bad_flags : Array[Byte] = Array(capacity=snap.length())
  for k = 0; k < snap.length(); k = k + 1 {
    bad_flags.push(snap[k])
  }
  bad_flags[5] = b'\x06'
  assert_snapshot_rejected(rewrite_crc(bad_flags))

  // 6. Strict heap_limit enforced on restore (64 KiB cap rejects 128 KiB buffer snapshot!)
  let s_big = @moonjs.SandboxSession::new(namespaces=test_namespaces())
  let _ = s_big.start("const big = new Uint8Array(131072); big[0] = 1; return await tools.approve(\"big\");")
  let big_snap = s_big.to_bytes()
  s_big.dispose()
  let small_lim : @moonjs.SandboxLimits = {
    ..@moonjs.SandboxLimits::default(),
    heap_limit: 65536,
  }
  assert_snapshot_rejected(big_snap, limits=small_lim)
}

///|
fn build_raw_mjsn(payload : Array[Byte], flags? : Byte = b'\x00') -> Bytes {
  let out : Array[Byte] = [
    b'M', b'J', b'S', b'N', b'\x01', flags, b'\x00', b'\x00', b'\x00', b'\x00',
    b'\x00', b'\x00',
  ]
  for b in payload {
    out.push(b)
  }
  rewrite_crc(out)
}

///|
fn minimal_payload_prefix() -> Array[Byte] {
  // Sec1: 0 strings, 0 total bytes
  // Sec2: clock(8B), prng(8B, non-zero), next_promise_id=1, 0 namespaces, 0 logs, 0 unhandled
  // Sec3: 0 units
  let p : Array[Byte] = [b'\x00', b'\x00']
  for _i = 0; _i < 16; _i = _i + 1 {
    p.push(b'\x00')
  }
  p[10] = b'\x01' // valid non-zero PRNG state so semantic tests reach node validation
  p.push(b'\x01') // next_promise_id = 1
  p.push(b'\x00') // 0 namespaces
  p.push(b'\x00') // 0 logs
  p.push(b'\x00') // 0 unhandled_rejections
  p.push(b'\x00') // 0 units
  p
}

///|
test "mjsn: crafted valid-CRC32 semantic attacks (cycles, G_RUNNING, raw cell smuggling, bad tags)" {
  // 1. Prototype cycle: node 0 (CLASS_OBJECT, proto=node 0)
  let p_proto_cyc = minimal_payload_prefix()
  p_proto_cyc.push(b'\x01') // 1 node
  p_proto_cyc.push(b'\x05') // NODE_OBJECT
  p_proto_cyc.push(b'\x10') // CLASS_OBJECT
  p_proto_cyc.push(b'\x00') // oflags
  p_proto_cyc.push(b'\x0C') // VTAG_USER_NODE
  p_proto_cyc.push(b'\x00') // node 0 (self proto cycle!)
  p_proto_cyc.push(b'\x00') // 0 hidden
  p_proto_cyc.push(b'\x00') // 0 elems
  p_proto_cyc.push(b'\x00') // 0 props
  // Sec5: 0 patches; Sec6: 0 pending, 0 priv, 0 unh_prom, 0 jobs, 0 sym_reg
  for _i = 0; _i < 6; _i = _i + 1 {
    p_proto_cyc.push(b'\x00')
  }
  assert_snapshot_rejected(build_raw_mjsn(p_proto_cyc))

  // 2. Lexical env cycle: node 0 (NODE_ENV, outer=node 0)
  let p_env_cyc = minimal_payload_prefix()
  p_env_cyc.push(b'\x01') // 1 node
  p_env_cyc.push(b'\x06') // NODE_ENV
  p_env_cyc.push(b'\x00') // oflags
  p_env_cyc.push(b'\x0C') // h0 = UserNode(0)
  p_env_cyc.push(b'\x00')
  p_env_cyc.push(b'\x00') // h1 = undef
  p_env_cyc.push(b'\x07') // h2 = Raw48(0)
  p_env_cyc.push(b'\x00')
  p_env_cyc.push(b'\x00') // 0 props
  for _i = 0; _i < 6; _i = _i + 1 {
    p_env_cyc.push(b'\x00')
  }
  assert_snapshot_rejected(build_raw_mjsn(p_env_cyc))

  // 3. Generator with forbidden G_RUNNING (state=2)
  let p_gen_run = minimal_payload_prefix()
  p_gen_run.push(b'\x01') // 1 node
  p_gen_run.push(b'\x0A') // NODE_GENERATOR
  p_gen_run.push(b'\x0A') // hcount=10
  p_gen_run.push(b'\x00') // oflags
  p_gen_run.push(b'\x01') // proto = null
  p_gen_run.push(b'\x02') // G_RUNNING (invalid!)
  assert_snapshot_rejected(build_raw_mjsn(p_gen_run))

  // 4. Raw internal cell smuggling into an object data property (VTAG_USER_NODE -> NODE_LIST)
  let p_smuggle = minimal_payload_prefix()
  p_smuggle.push(b'\x02') // 2 nodes
  // node 0: NODE_LIST(0)
  p_smuggle.push(b'\x04')
  p_smuggle.push(b'\x00')
  // node 1: NODE_OBJECT with data prop [0] = UserNode(0) (KIND_LIST!)
  p_smuggle.push(b'\x05')
  p_smuggle.push(b'\x10')
  p_smuggle.push(b'\x00')
  p_smuggle.push(b'\x01') // proto = null
  p_smuggle.push(b'\x00') // 0 hidden
  p_smuggle.push(b'\x00') // 0 elems
  p_smuggle.push(b'\x01') // 1 prop
  p_smuggle.push(b'\x00') // KTAG_INDEX
  p_smuggle.push(b'\x00') // index 0
  p_smuggle.push(b'\x07') // PLAIN (data, not ACCESSOR)
  p_smuggle.push(b'\x0C') // VTAG_USER_NODE
  p_smuggle.push(b'\x00') // node 0 (KIND_LIST!)
  for _i = 0; _i < 6; _i = _i + 1 {
    p_smuggle.push(b'\x00')
  }
  assert_snapshot_rejected(build_raw_mjsn(p_smuggle))

  // 5. Baseline kind mismatch: VTAG_BASE_OBJ pointing to base_idx 0 (empty_string = KIND_STRING!)
  let p_base_mismatch = minimal_payload_prefix()
  p_base_mismatch.push(b'\x01')
  p_base_mismatch.push(b'\x04') // NODE_LIST
  p_base_mismatch.push(b'\x01') // len 1
  p_base_mismatch.push(b'\x08') // VTAG_BASE_OBJ
  p_base_mismatch.push(b'\x00') // base_idx 0 is empty_string (KIND_STRING, NOT object!)
  for _i = 0; _i < 6; _i = _i + 1 {
    p_base_mismatch.push(b'\x00')
  }
  assert_snapshot_rejected(build_raw_mjsn(p_base_mismatch))
}

///|
test "mjsn: async generator, dynamic Function, GC pressure before snapshot, and intrinsic deletion" {
  let code =
    #|delete Math.max;
    #|// Allocate and drop garbage to force GC & text activity before pausing
    #|for (let i = 0; i < 400; i++) {
    #|  const tmp = { s: "garbage-" + i + "-" + "x".repeat(64), a: [i, i + 1] };
    #|}
    #|const dyn = new Function("x", "return x * 3;");
    #|async function* stream() {
    #|  const a = await tools.echo("one");
    #|  yield a + ":1";
    #|  const b = await tools.echo("two");
    #|  yield b + ":2";
    #|}
    #|const it = stream();
    #|const first = await it.next();
    #|const second = await it.next();
    #|return {
    #|  v1: first.value,
    #|  v2: second.value,
    #|  dynVal: dyn(14),
    #|  maxDeleted: !("max" in Math),
    #|};
  let s1 = @moonjs.SandboxSession::new(namespaces=test_namespaces())
  let pid1 = match s1.start(code) {
    @moonjs.SandboxStepResult::Suspended(calls, _, _) => {
      assert_eq(calls.length(), 1)
      assert_eq(calls[0].args, [@moonjs.JsValue::String("one")])
      calls[0].promise_id
    }
    other => fail("expected Suspended #1, got \{fmt_res(other)}")
  }
  let snap1 = s1.to_bytes()
  s1.dispose()

  let s2 = @moonjs.SandboxSession::from_bytes(snap1)
  let pid2 = match s2.step([@moonjs.HostCallResolution::ok(pid1, @moonjs.JsValue::String("A"))]) {
    @moonjs.SandboxStepResult::Suspended(calls, _, _) => {
      assert_eq(calls.length(), 1)
      assert_eq(calls[0].args, [@moonjs.JsValue::String("two")])
      calls[0].promise_id
    }
    other => fail("expected Suspended #2, got \{fmt_res(other)}")
  }
  let snap2 = s2.to_bytes()
  s2.dispose()

  let s3 = @moonjs.SandboxSession::from_bytes(snap2)
  match s3.step([@moonjs.HostCallResolution::ok(pid2, @moonjs.JsValue::String("B"))]) {
    @moonjs.SandboxStepResult::Completed(val, _, unh) => {
      assert_eq(unh.length(), 0)
      let w = @moonjs.js_value_to_wire_json(val)
      assert_true(w.contains("\"v1\":\"A:1\""))
      assert_true(w.contains("\"v2\":\"B:2\""))
      assert_true(w.contains("\"dynVal\":42"))
      assert_true(w.contains("\"maxDeleted\":true"))
    }
    other => fail("expected Completed, got \{fmt_res(other)}")
  }
}

///|
test "mjsn-opus: for..in + await, break/continue through finally await, WeakRef, inherited elems, await(...)" {
  // 1. for..in over plain object paused across await
  let forin_code =
    #|const obj = { a: 1, b: 2, c: 3 };
    #|const seen = [];
    #|for (const k in obj) {
    #|  const v = await tools.echo(k);
    #|  seen.push(k + "=" + v);
    #|}
    #|return seen;
  let sf1 = @moonjs.SandboxSession::new(namespaces=test_namespaces())
  let mut cur_sess = sf1
  let mut cur_res = cur_sess.start(forin_code)
  for step_i = 0; step_i < 3; step_i = step_i + 1 {
    let pid = match cur_res {
      @moonjs.SandboxStepResult::Suspended(calls, _, _) => {
        assert_eq(calls.length(), 1)
        calls[0].promise_id
      }
      other => fail("expected Suspended for..in step \{step_i}, got \{fmt_res(other)}")
    }
    let snap = cur_sess.to_bytes()
    cur_sess.dispose()
    cur_sess = @moonjs.SandboxSession::from_bytes(snap)
    cur_res = cur_sess.step(
      [@moonjs.HostCallResolution::ok(pid, @moonjs.JsValue::String("ok\{step_i}"))],
    )
  }
  match cur_res {
    @moonjs.SandboxStepResult::Completed(val, _, _) =>
      assert_eq(
        val,
        @moonjs.JsValue::Array([
          @moonjs.JsValue::String("a=ok0"),
          @moonjs.JsValue::String("b=ok1"),
          @moonjs.JsValue::String("c=ok2"),
        ]),
      )
    other => fail("expected Completed for..in, got \{fmt_res(other)}")
  }
  cur_sess.dispose()

  // 2. break & continue through finally { await ... } across snapshot boundary!
  let fin_code =
    #|const trace = [];
    #|for (let i = 0; i < 3; i++) {
    #|  try {
    #|    trace.push("body:" + i);
    #|    if (i === 0) continue;
    #|    if (i === 1) break;
    #|  } finally {
    #|    const tag = await tools.echo("fin:" + i);
    #|    trace.push(tag);
    #|  }
    #|}
    #|trace.push("after");
    #|return trace;
  let s_fin1 = @moonjs.SandboxSession::new(namespaces=test_namespaces())
  let pid_f1 = match s_fin1.start(fin_code) {
    @moonjs.SandboxStepResult::Suspended(calls, _, _) => calls[0].promise_id
    other => fail("expected Suspended fin #1, got \{fmt_res(other)}")
  }
  let snap_f1 = s_fin1.to_bytes()
  s_fin1.dispose()
  let s_fin2 = @moonjs.SandboxSession::from_bytes(snap_f1)
  let pid_f2 = match
    s_fin2.step([@moonjs.HostCallResolution::ok(pid_f1, @moonjs.JsValue::String("F0"))]) {
    @moonjs.SandboxStepResult::Suspended(calls, _, _) => calls[0].promise_id
    other => fail("expected Suspended fin #2, got \{fmt_res(other)}")
  }
  let snap_f2 = s_fin2.to_bytes()
  s_fin2.dispose()
  let s_fin3 = @moonjs.SandboxSession::from_bytes(snap_f2)
  match s_fin3.step([@moonjs.HostCallResolution::ok(pid_f2, @moonjs.JsValue::String("F1"))]) {
    @moonjs.SandboxStepResult::Completed(val, _, _) =>
      assert_eq(
        val,
        @moonjs.JsValue::Array([
          @moonjs.JsValue::String("body:0"),
          @moonjs.JsValue::String("F0"),
          @moonjs.JsValue::String("body:1"),
          @moonjs.JsValue::String("F1"),
          @moonjs.JsValue::String("after"),
        ]),
      )
    other => fail("expected Completed finally break/continue, got \{fmt_res(other)}")
  }
  s_fin3.dispose()

  // 3. Live WeakRef + inherited Array.prototype[0] + parenthesized top-level await(...)
  let misc_code =
    #|Array.prototype[0] = "inherited-zero";
    #|const target = { ok: 123 };
    #|const wr = new WeakRef(target);
    #|const holey = [, "one"];
    #|const r = await (tools.approve("paren"));
    #|return { wrOk: wr.deref() === target, h0: holey[0], r };
  let sm1 = @moonjs.SandboxSession::new(namespaces=test_namespaces())
  let pid_m = match sm1.start(misc_code) {
    @moonjs.SandboxStepResult::Suspended(calls, _, _) => calls[0].promise_id
    other => fail("expected Suspended misc, got \{fmt_res(other)}")
  }
  let snap_m = sm1.to_bytes()
  sm1.dispose()
  // Also verify expected_namespaces enforcement on restore!
  let wrong_ns : Map[String, Array[(String, Int)]] = Map([("evil", [("run", 1)])])
  let mismatch : Result[@moonjs.SandboxSession, @moonjs.JsError] = try {
    Ok(
      @moonjs.SandboxSession::from_bytes(
        snap_m,
        expected_namespaces=Some(wrong_ns),
      ),
    )
  } catch {
    e => Err(e)
  }
  match mismatch {
    Ok(_) => fail("expected namespace mismatch to be rejected")
    Err(_) => ()
  }
  let sm2 = @moonjs.SandboxSession::from_bytes(
    snap_m,
    expected_namespaces=Some(test_namespaces()),
  )
  match sm2.step([@moonjs.HostCallResolution::ok(pid_m, @moonjs.JsValue::Bool(true))]) {
    @moonjs.SandboxStepResult::Completed(val, _, _) => {
      let w = @moonjs.js_value_to_wire_json(val)
      assert_true(w.contains("\"wrOk\":true"))
      assert_true(w.contains("\"h0\":\"inherited-zero\""))
      assert_true(w.contains("\"r\":true"))
    }
    other => fail("expected Completed misc, got \{fmt_res(other)}")
  }
  sm2.dispose()
}

///|
test "mjsn-opus: forged LAZY on plain object, bound cycle, and zero PRNG rejected" {
  // 1. Forged OFLAG_LAZY (0x10) on CLASS_OBJECT
  let p_lazy = minimal_payload_prefix()
  p_lazy[2 + 8] = b'\x01' // non-zero PRNG state
  p_lazy.push(b'\x01') // 1 node
  p_lazy.push(b'\x05') // NODE_OBJECT
  p_lazy.push(b'\x10') // CLASS_OBJECT
  p_lazy.push(b'\x10') // OFLAG_LAZY (forbidden on CLASS_OBJECT!)
  p_lazy.push(b'\x01') // proto = null
  p_lazy.push(b'\x00')
  p_lazy.push(b'\x00')
  p_lazy.push(b'\x00')
  for _i = 0; _i < 6; _i = _i + 1 {
    p_lazy.push(b'\x00')
  }
  assert_snapshot_rejected(build_raw_mjsn(p_lazy))

  // 2. Self-referential CLASS_BOUND cycle
  let p_bound = minimal_payload_prefix()
  p_bound[2 + 8] = b'\x01' // non-zero PRNG
  p_bound.push(b'\x02') // 2 nodes: node 0 = empty array, node 1 = bound(target=node 1)
  // node 0: CLASS_ARRAY
  p_bound.push(b'\x05')
  p_bound.push(b'\x11')
  p_bound.push(b'\x00')
  p_bound.push(b'\x01')
  p_bound.push(b'\x01') // 1 hidden
  p_bound.push(b'\x05') // VTAG_INT
  p_bound.push(b'\x00') // 0
  p_bound.push(b'\x00') // 0 elems
  p_bound.push(b'\x00') // 0 props
  // node 1: CLASS_BOUND with hidden[0] = UserNode(1) (self-cycle!)
  p_bound.push(b'\x05')
  p_bound.push(b'\x14')
  p_bound.push(b'\x00')
  p_bound.push(b'\x01')
  p_bound.push(b'\x03') // 3 hidden
  p_bound.push(b'\x0C')
  p_bound.push(b'\x01') // target = node 1 (cycle!)
  p_bound.push(b'\x00') // this = undef
  p_bound.push(b'\x0C')
  p_bound.push(b'\x00') // args = node 0
  p_bound.push(b'\x00')
  p_bound.push(b'\x00')
  for _i = 0; _i < 6; _i = _i + 1 {
    p_bound.push(b'\x00')
  }
  assert_snapshot_rejected(build_raw_mjsn(p_bound))

  // 3. Zero PRNG state rejected
  let p_zero_prng = minimal_payload_prefix()
  p_zero_prng[10] = b'\x00'
  for _i = 0; _i < 7; _i = _i + 1 {
    p_zero_prng.push(b'\x00')
  }
  assert_snapshot_rejected(build_raw_mjsn(p_zero_prng))
}

///|
fn assert_snapshot_rejected_with(
  data : Bytes,
  expected_substr : String,
) -> Unit raise {
  let res : Result[@moonjs.SandboxSession, @moonjs.JsError] = try {
    Ok(@moonjs.SandboxSession::from_bytes(data))
  } catch {
    e => Err(e)
  }
  match res {
    Ok(s) => {
      s.dispose()
      fail("expected snapshot rejection containing '\{expected_substr}', but restored Ok")
    }
    Err(@moonjs.JsError(message~, ..)) =>
      if !message.contains(expected_substr) {
        fail(
          "expected rejection containing '\{expected_substr}', got '\{message}'",
        )
      }
  }
}

///|
test "fuzz-regression: MJSN signed u32 wraparound, async G_HEAD forgery, and structural bounds" {
  // 1. Target 3 seed=20261228 case=862: NODE_GENERATOR with func_id = 0xFFFFFFFF
  //    previously bypassed `u32i(func_id) >= funcs.length()` (-1 >= 0 == false) -> SIGABRT!
  let p_gen_fid = minimal_payload_prefix()
  p_gen_fid[10] = b'\x01'
  p_gen_fid.push(b'\x02') // 2 nodes: node 0 = Promise, node 1 = NODE_GENERATOR
  // node 0: CLASS_PROMISE (0x26), 7 hidden slots (pending)
  p_gen_fid.push(b'\x05'); p_gen_fid.push(b'\x26'); p_gen_fid.push(b'\x00'); p_gen_fid.push(b'\x01')
  p_gen_fid.push(b'\x07')
  p_gen_fid.push(b'\x07'); p_gen_fid.push(b'\x00') // state = pending
  p_gen_fid.push(b'\x00'); p_gen_fid.push(b'\x00'); p_gen_fid.push(b'\x00')
  p_gen_fid.push(b'\x02'); p_gen_fid.push(b'\x00')
  p_gen_fid.push(b'\x07'); p_gen_fid.push(b'\x00') // reaction count = 0
  p_gen_fid.push(b'\x00'); p_gen_fid.push(b'\x00')
  // node 1: NODE_GENERATOR referencing valid Promise (node 0) + func_id = 0xFFFFFFFF
  p_gen_fid.push(b'\x0A') // NODE_GENERATOR
  p_gen_fid.push(b'\x0A') // hcount = 10
  p_gen_fid.push(b'\x00') // oflags
  p_gen_fid.push(b'\x01') // proto = null
  p_gen_fid.push(b'\x06') // gstate = G_AWAIT
  p_gen_fid.push(b'\x00') // gasync = Undef
  p_gen_fid.push(b'\x0C'); p_gen_fid.push(b'\x00') // gpromise = UserNode(0)
  p_gen_fid.push(b'\x07'); p_gen_fid.push(b'\x00') // ghead = Raw48(0)
  p_gen_fid.push(b'\x07'); p_gen_fid.push(b'\x00') // gtail = Raw48(0)
  p_gen_fid.push(b'\x01') // has_frame = 1
  // func_id = 0xFFFFFFFF (ULEB128)
  p_gen_fid.push(b'\xFF'); p_gen_fid.push(b'\xFF'); p_gen_fid.push(b'\xFF')
  p_gen_fid.push(b'\xFF'); p_gen_fid.push(b'\x0F')
  p_gen_fid.push(b'\x00'); p_gen_fid.push(b'\x00'); p_gen_fid.push(b'\x00')
  p_gen_fid.push(b'\x05') // live = 5
  for _i = 0; _i < 5; _i = _i + 1 { p_gen_fid.push(b'\x00') }
  p_gen_fid.push(b'\x00') // handlers = 0
  p_gen_fid.push(b'\x00') // props = 0
  for _i = 0; _i < 6; _i = _i + 1 { p_gen_fid.push(b'\x00') }
  assert_snapshot_rejected_with(
    build_raw_mjsn(p_gen_fid),
    "generator function index out of range",
  )

  // 2. Target 3 seed=20261229 case=14720: 1-byte mutation of async frame G_HEAD from
  //    Raw48(0) to Int(0) previously wrapped (mid_raw - 1) to 0xFFFFFFFF (-1) in resume_async -> SIGABRT!
  let s1 = @moonjs.SandboxSession::new(namespaces=test_namespaces())
  let _ = s1.start("const ok = await tools.approve('deploy'); return ok ? 'yes' : 'no';")
  let valid_snap = s1.to_bytes()
  s1.dispose()
  let mut_bytes : Array[Byte] = Array(capacity=valid_snap.length())
  for i = 0; i < valid_snap.length(); i = i + 1 {
    mut_bytes.push(valid_snap[i])
  }
  let mut patched = false
  for i = 12; i + 10 < mut_bytes.length(); i = i + 1 {
    if mut_bytes[i] == b'\x0A' &&
      mut_bytes[i + 1] == b'\x0A' &&
      mut_bytes[i + 4] == b'\x06' &&
      mut_bytes[i + 5] == b'\x00' &&
      mut_bytes[i + 8] == b'\x07' {
      mut_bytes[i + 8] = b'\x05'
      patched = true
      break
    }
  }
  assert_true(patched)
  assert_snapshot_rejected_with(
    rewrite_crc(mut_bytes),
    "async frame module slots must be zero",
  )

  // 3. CLASS_ARRAY (0x11) with NaN length must be rejected
  let p_nan_arr = minimal_payload_prefix()
  p_nan_arr[10] = b'\x01'
  p_nan_arr.push(b'\x01')
  p_nan_arr.push(b'\x05'); p_nan_arr.push(b'\x11'); p_nan_arr.push(b'\x00'); p_nan_arr.push(b'\x01')
  p_nan_arr.push(b'\x01')
  p_nan_arr.push(b'\x06') // VTAG_DOUBLE = NaN
  p_nan_arr.push(b'\x00'); p_nan_arr.push(b'\x00'); p_nan_arr.push(b'\x00'); p_nan_arr.push(b'\x00')
  p_nan_arr.push(b'\x00'); p_nan_arr.push(b'\x00'); p_nan_arr.push(b'\xF8'); p_nan_arr.push(b'\x7F')
  p_nan_arr.push(b'\x00'); p_nan_arr.push(b'\x00')
  for _i = 0; _i < 6; _i = _i + 1 { p_nan_arr.push(b'\x00') }
  assert_snapshot_rejected_with(build_raw_mjsn(p_nan_arr), "invalid Array length")

  // 4. CLASS_ARRAY (0x11) with elem index 0xFFFFFFFF (NIL) must be rejected
  let p_nil_elem = minimal_payload_prefix()
  p_nil_elem[10] = b'\x01'
  p_nil_elem.push(b'\x01')
  p_nil_elem.push(b'\x05'); p_nil_elem.push(b'\x11'); p_nil_elem.push(b'\x00'); p_nil_elem.push(b'\x01')
  p_nil_elem.push(b'\x01'); p_nil_elem.push(b'\x05'); p_nil_elem.push(b'\x02')
  p_nil_elem.push(b'\x01')
  p_nil_elem.push(b'\xFF'); p_nil_elem.push(b'\xFF'); p_nil_elem.push(b'\xFF')
  p_nil_elem.push(b'\xFF'); p_nil_elem.push(b'\x0F')
  p_nil_elem.push(b'\x05'); p_nil_elem.push(b'\x02')
  p_nil_elem.push(b'\x00')
  for _i = 0; _i < 6; _i = _i + 1 { p_nil_elem.push(b'\x00') }
  assert_snapshot_rejected_with(
    build_raw_mjsn(p_nil_elem),
    "element index exceeds max_array_len",
  )

  // 5. CLASS_TYPED_ARRAY (0x24) with huge byteOffset (1e300) must be rejected
  let p_ta = minimal_payload_prefix()
  p_ta[10] = b'\x01'
  p_ta.push(b'\x02')
  p_ta.push(b'\x09'); p_ta.push(b'\x00'); p_ta.push(b'\x00'); p_ta.push(b'\x01')
  p_ta.push(b'\x00'); p_ta.push(b'\x00'); p_ta.push(b'\x00')
  p_ta.push(b'\x08')
  for _i = 0; _i < 8; _i = _i + 1 { p_ta.push(b'\x00') }
  p_ta.push(b'\x00')
  p_ta.push(b'\x05'); p_ta.push(b'\x24'); p_ta.push(b'\x00'); p_ta.push(b'\x01')
  p_ta.push(b'\x04')
  p_ta.push(b'\x0C'); p_ta.push(b'\x00')
  p_ta.push(b'\x06') // 1e300
  p_ta.push(b'\x9C'); p_ta.push(b'\x75'); p_ta.push(b'\x00'); p_ta.push(b'\x88')
  p_ta.push(b'\x3C'); p_ta.push(b'\xE4'); p_ta.push(b'\x37'); p_ta.push(b'\x7E')
  p_ta.push(b'\x00')
  p_ta.push(b'\x07'); p_ta.push(b'\x04') // Int32Array
  p_ta.push(b'\x00'); p_ta.push(b'\x00')
  for _i = 0; _i < 6; _i = _i + 1 { p_ta.push(b'\x00') }
  assert_snapshot_rejected_with(
    build_raw_mjsn(p_ta),
    "invalid TypedArray/DataView metadata",
  )

  // 6. CLASS_STATE (0x29) STATE_REGEXP_ITERATOR with truncated hidden slot count (3 < 6) must be rejected
  let p_rxit = minimal_payload_prefix()
  p_rxit[10] = b'\x01'
  p_rxit.push(b'\x01')
  p_rxit.push(b'\x05'); p_rxit.push(b'\x29'); p_rxit.push(b'\x00'); p_rxit.push(b'\x01')
  p_rxit.push(b'\x03')
  p_rxit.push(b'\x07'); p_rxit.push(b'\x05') // STATE_REGEXP_ITERATOR = 5
  p_rxit.push(b'\x00'); p_rxit.push(b'\x00')
  p_rxit.push(b'\x00'); p_rxit.push(b'\x00')
  for _i = 0; _i < 6; _i = _i + 1 { p_rxit.push(b'\x00') }
  assert_snapshot_rejected_with(
    build_raw_mjsn(p_rxit),
    "regexp iterator state missing slots",
  )

  // 7. Positive regression: immutable ArrayBuffer (sliceToImmutable / transferToImmutable)
  //    and SharedArrayBuffer with Atomics.waitAsync waiter queue must round-trip cleanly!
  let s_imm = @moonjs.SandboxSession::new(namespaces=test_namespaces())
  let imm_code =
    #|const ab = new ArrayBuffer(4);
    #|new Uint8Array(ab).set([10, 20, 30, 40]);
    #|const imm = ab.sliceToImmutable();
    #|const sab = new SharedArrayBuffer(4);
    #|const i32 = new Int32Array(sab);
    #|const w = Atomics.waitAsync(i32, 0, 0);
    #|const ok = await tools.approve("imm");
    #|Atomics.notify(i32, 0, 1);
    #|return [ok, imm.immutable, new Uint8Array(imm)[2], await w.value];
  let pid_imm = match s_imm.start(imm_code) {
    @moonjs.SandboxStepResult::Suspended(calls, _, _) => calls[0].promise_id
    other => fail("expected Suspended imm, got \{fmt_res(other)}")
  }
  let imm_snap = s_imm.to_bytes()
  s_imm.dispose()
  let s_imm2 = @moonjs.SandboxSession::from_bytes(imm_snap)
  match s_imm2.step([@moonjs.HostCallResolution::ok(pid_imm, @moonjs.JsValue::Bool(true))]) {
    @moonjs.SandboxStepResult::Completed(val, _, _) =>
      assert_eq(
        val,
        @moonjs.JsValue::Array([
          @moonjs.JsValue::Bool(true),
          @moonjs.JsValue::Bool(true),
          @moonjs.JsValue::Number(30.0),
          @moonjs.JsValue::String("ok"),
        ]),
      )
    other => fail("expected Completed imm, got \{fmt_res(other)}")
  }
  s_imm2.dispose()
}
