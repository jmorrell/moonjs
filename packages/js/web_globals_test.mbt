// Unit & MJSN v1 round-trip tests for pure-data WinterCG Web Globals.

///|
test "web_globals: URL, URLSearchParams, TextEncoder, TextDecoder, atob, btoa, AbortController, AbortSignal, queueMicrotask, console" {
  let rt = @moonjs.Runtime::new(web_globals=true)

  // URL + live searchParams sync
  let url_src =
    #|const u = new URL("https://user:pass@Example.COM:443/a/b/../c?x=1&y=2#frag");
    #|const before = `${u.href}|${u.origin}|${u.host}|${u.port}|${u.pathname}|${u.search}|${u.hash}`;
    #|u.searchParams.append("z", "a b");
    #|u.searchParams.set("x", "9");
    #|const afterSp = `${u.search}|${u.searchParams.get("z")}|${u.searchParams.size}`;
    #|u.search = "?k=1&k=2&a=3";
    #|u.searchParams.sort();
    #|const afterSort = `${u.search}|${[...u.searchParams.keys()].join(",")}|${u.searchParams.getAll("k").join("/")}`;
    #|const rel = new URL("../d?q=1", "https://ex.test/p/q/r");
    #|const cp = `${URL.canParse("https://ok.test")}|${URL.canParse("bad")}|${URL.parse("bad") === null}`;
    #|`${before}##${afterSp}##${afterSort}##${rel.href}##${cp}`
  assert_eq(
    rt.eval_to_string(url_src),
    "https://user:pass@example.com/a/c?x=1&y=2#frag|https://example.com|example.com||/a/c|?x=1&y=2|#frag##?x=9&y=2&z=a+b|a b|3##?a=3&k=1&k=2|a,k,k|1/2##https://ex.test/p/d?q=1##true|false|true",
  )

  // TextEncoder + TextDecoder
  let enc_src =
    #|const te = new TextEncoder();
    #|const bytes = te.encode("héllo 🚀");
    #|const td = new TextDecoder();
    #|const decoded = td.decode(bytes);
    #|const dst = new Uint8Array(5);
    #|const into = te.encodeInto("héllo", dst);
    #|const tdBom = new TextDecoder("utf-8", { ignoreBOM: false });
    #|const stripped = tdBom.decode(new Uint8Array([0xef, 0xbb, 0xbf, 0x61]));
    #|const tdKeep = new TextDecoder("utf-8", { ignoreBOM: true });
    #|const kept = tdKeep.decode(new Uint8Array([0xef, 0xbb, 0xbf, 0x61])).charCodeAt(0);
    #|const tdFatal = new TextDecoder("utf-8", { fatal: true });
    #|let fatalName = "";
    #|try { tdFatal.decode(new Uint8Array([0xff])); } catch (e) { fatalName = e.name; }
    #|const tdLoose = new TextDecoder("utf-8", { fatal: false });
    #|const loose = tdLoose.decode(new Uint8Array([0xe1, 0x80, 0x41]));
    #|`${te.encoding}|${decoded}|${into.read}:${into.written}:${Array.from(dst).join(",")}|${stripped}|${kept}|${fatalName}|${loose === "\uFFFDA"}`
  assert_eq(
    rt.eval_to_string(enc_src),
    "utf-8|héllo 🚀|4:5:104,195,169,108,108|a|65279|TypeError|true",
  )

  // btoa / atob
  let b64_src =
    #|const e = btoa("hello\x00\xff");
    #|const d = atob(" \n" + e + "\t ");
    #|let badBtoa = "", badAtob = "";
    #|try { btoa("🚀"); } catch (err) { badBtoa = err.name; }
    #|try { atob("A"); } catch (err) { badAtob = err.name; }
    #|`${e}|${d.length}|${d.charCodeAt(5)}|${d.charCodeAt(6)}|${badBtoa}|${badAtob}`
  assert_eq(
    rt.eval_to_string(b64_src),
    "aGVsbG8A/w==|7|0|255|InvalidCharacterError|InvalidCharacterError",
  )

  // AbortController / AbortSignal / AbortSignal.abort / AbortSignal.any
  let ab_src =
    #|const ac1 = new AbortController();
    #|const ac2 = new AbortController();
    #|const any = AbortSignal.any([ac1.signal, ac2.signal]);
    #|const events = [];
    #|const removed = () => events.push("should-not-run");
    #|any.addEventListener("abort", removed);
    #|any.removeEventListener("abort", removed);
    #|any.addEventListener("abort", (e) => events.push(`ev:${e.type}:${e.target === any}`), { once: true });
    #|ac2.signal.onabort = () => events.push("onabort");
    #|ac2.abort("stop-now");
    #|let thrown = "";
    #|try { any.throwIfAborted(); } catch (r) { thrown = String(r); }
    #|const pre = AbortSignal.abort();
    #|`${ac1.signal.aborted}|${ac2.signal.aborted}|${any.aborted}|${any.reason}|${thrown}|${events.join(",")}|${pre.aborted}|${pre.reason.name}`
  assert_eq(
    rt.eval_to_string(ab_src),
    "false|true|true|stop-now|stop-now|onabort,ev:abort:true|true|AbortError",
  )

  // queueMicrotask + console capture + zero ambient authority
  let qm_src =
    #|const order = [];
    #|queueMicrotask(() => order.push("qm1"));
    #|Promise.resolve().then(() => order.push("p1"));
    #|queueMicrotask(() => order.push("qm2"));
    #|console.log("hello", 42, { a: 1 });
    #|console.warn("careful");
    #|globalThis.__order = order;
    #|[typeof fetch, typeof setTimeout, typeof setInterval, typeof process].join(",")
  assert_eq(rt.eval_to_string(qm_src), "undefined,undefined,undefined,undefined")
  assert_eq(rt.eval_to_string("__order.join(',')"), "qm1,p1,qm2")
  assert_eq(rt.logs(), ["hello 42 {\"a\":1}", "careful"])
  rt.clear_logs()
  assert_eq(rt.logs(), [])
}

///|
test "web_globals: opt-out (web_globals=false) exposes bare ES2026 only" {
  let rt = @moonjs.Runtime::new(web_globals=false)
  let check_src =
    #|[
    #|  typeof URL,
    #|  typeof URLSearchParams,
    #|  typeof TextEncoder,
    #|  typeof TextDecoder,
    #|  typeof atob,
    #|  typeof btoa,
    #|  typeof structuredClone,
    #|  typeof AbortController,
    #|  typeof AbortSignal,
    #|  typeof DOMException,
    #|  typeof Event,
    #|  typeof CustomEvent,
    #|  typeof EventTarget,
    #|  typeof crypto,
    #|  typeof Headers,
    #|  typeof Blob,
    #|  typeof performance,
    #|  typeof queueMicrotask,
    #|  typeof console,
    #|].join(",")
  assert_eq(
    rt.eval_to_string(check_src),
    "undefined,undefined,undefined,undefined,undefined,undefined,undefined,undefined,undefined,undefined,undefined,undefined,undefined,undefined,undefined,undefined,undefined,undefined,undefined",
  )
}

///|
test "web_globals: DOMException, Event/CustomEvent/EventTarget, crypto, Headers, Blob, performance" {
  let rt = @moonjs.Runtime::new(web_globals=true)
  rt.init_now_ms(1700000000000.0)
  rt.set_random_seed(42UL)

  // 1. DOMException + wired built-ins (AbortSignal, structuredClone, atob/btoa)
  let dom_src =
    #|const d1 = new DOMException("bad char", "InvalidCharacterError");
    #|const d2 = new DOMException();
    #|let cloneErr = null, atobErr = null;
    #|try { structuredClone(() => {}); } catch (e) { cloneErr = e; }
    #|try { atob("!"); } catch (e) { atobErr = e; }
    #|const pre = AbortSignal.abort();
    #|[
    #|  d1 instanceof Error, d1 instanceof DOMException, Error.isError(d1),
    #|  d1.name, d1.message, d1.code, DOMException.INVALID_CHARACTER_ERR,
    #|  d2.name, d2.message, d2.code,
    #|  cloneErr instanceof DOMException, cloneErr.name, cloneErr.code,
    #|  atobErr instanceof DOMException, atobErr.name, atobErr.code,
    #|  pre.reason instanceof DOMException, pre.reason.name, pre.reason.code,
    #|].join("|")
  assert_eq(
    rt.eval_to_string(dom_src),
    "true|true|true|InvalidCharacterError|bad char|5|5|Error||0|true|DataCloneError|25|true|InvalidCharacterError|5|true|AbortError|20",
  )

  // 2. Event, CustomEvent, EventTarget + AbortSignal instanceof EventTarget + { once, signal, handleEvent }
  let ev_src =
    #|const et = new EventTarget();
    #|const log = [];
    #|const ac = new AbortController();
    #|et.addEventListener("ping", (e) => { log.push("fn1:" + e.detail + ":" + (e.target === et) + ":" + (e.currentTarget === et)); e.preventDefault(); }, { once: true });
    #|et.addEventListener("ping", { handleEvent(e) { log.push("obj:" + e.defaultPrevented); } }, { signal: ac.signal });
    #|const ce1 = new CustomEvent("ping", { detail: "hi", cancelable: true });
    #|const r1 = et.dispatchEvent(ce1);
    #|ac.abort();
    #|const r2 = et.dispatchEvent(new CustomEvent("ping", { detail: "again", cancelable: true }));
    #|let immedCount = 0;
    #|et.addEventListener("stop", (e) => { immedCount++; e.stopImmediatePropagation(); });
    #|et.addEventListener("stop", () => { immedCount += 10; });
    #|et.dispatchEvent(new Event("stop"));
    #|[
    #|  ce1 instanceof Event, ce1 instanceof CustomEvent,
    #|  ac.signal instanceof EventTarget, ac.signal instanceof AbortSignal,
    #|  r1, ce1.defaultPrevented, ce1.currentTarget === null,
    #|  r2, immedCount, log.join(",")
    #|].join("|")
  assert_eq(
    rt.eval_to_string(ev_src),
    "true|true|true|true|false|true|true|true|1|fn1:hi:true:true,obj:true",
  )

  // 3. crypto (deterministic when seeded, rejects floats/DataView/>65536, no subtle)
  let c_src =
    #|const u8 = new Uint8Array(8);
    #|const ret = crypto.getRandomValues(u8);
    #|const uuid = crypto.randomUUID();
    #|let floatErr = "", dvErr = "", quotaErr = "";
    #|try { crypto.getRandomValues(new Float32Array(2)); } catch (e) { floatErr = e.name; }
    #|try { crypto.getRandomValues(new DataView(new ArrayBuffer(4))); } catch (e) { dvErr = e.name; }
    #|try { crypto.getRandomValues(new Uint8Array(65537)); } catch (e) { quotaErr = `${e instanceof DOMException}:${e.name}:${e.code}`; }
    #|[
    #|  ret === u8,
    #|  typeof crypto.subtle,
    #|  /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/.test(uuid),
    #|  floatErr, dvErr, quotaErr,
    #|  Array.from(u8).join(","), uuid,
    #|].join("|")
  let c_out1 = rt.eval_to_string(c_src)
  assert_true(c_out1.has_prefix("true|undefined|true|TypeError|TypeError|true:QuotaExceededError:22|"))
  // Same seed produces byte-identical output!
  let rt2 = @moonjs.Runtime::new(web_globals=true)
  rt2.set_random_seed(42UL)
  assert_eq(rt2.eval_to_string(c_src), c_out1)

  // 4. Headers
  let h_src =
    #|const h = new Headers([["X-Foo", "bar"], ["x-foo", "baz"], ["Set-Cookie", "a=1"], ["Set-Cookie", "b=2"]]);
    #|h.set("Content-Type", "  application/json  ");
    #|const keys = [...h.keys()].join(",");
    #|const sc = h.getSetCookie().join(";");
    #|const entries = [...h].map(([k, v]) => `${k}=${v}`).join("|");
    #|let badName = "", badVal = "";
    #|try { h.set("bad header", "1"); } catch (e) { badName = e.name; }
    #|try { h.set("x-ok", "a\nb"); } catch (e) { badVal = e.name; }
    #|[h.get("X-FOO"), h.get("content-type"), h.has("x-foo"), sc, keys, entries, badName, badVal].join("#")
  assert_eq(
    rt.eval_to_string(h_src),
    "bar, baz#application/json#true#a=1;b=2#content-type,set-cookie,set-cookie,x-foo#content-type=application/json|set-cookie=a=1|set-cookie=b=2|x-foo=bar, baz#TypeError#TypeError",
  )

  // 5. Blob
  let blob_src =
    #|const b = new Blob(["Hello, ", new Uint8Array([0xF0, 0x9F, 0x9A, 0x80]), "!"], { type: "TEXT/PLAIN; charset=utf-8" });
    #|const sl = b.slice(0, 5, "text/plain");
    #|globalThis.__blobRes = null;
    #|Promise.all([b.text(), b.bytes(), b.arrayBuffer(), sl.text()]).then(([t, u, ab, st]) => {
    #|  globalThis.__blobRes = `${b.size}|${b.type}|${t}|${u instanceof Uint8Array}|${u.length}|${ab instanceof ArrayBuffer}|${ab.byteLength}|${sl.size}|${sl.type}|${st}`;
    #|});
    #|"queued"
  assert_eq(rt.eval_to_string(blob_src), "queued")
  assert_eq(
    rt.eval_to_string("__blobRes"),
    "12|text/plain; charset=utf-8|Hello, 🚀!|true|12|true|12|5|text/plain|Hello",
  )

  // 6. performance.now() & performance.timeOrigin (deterministic monotonic)
  assert_eq(rt.eval_to_string("`${performance.timeOrigin}|${performance.now()}`"), "1700000000000|0")
  rt.set_now_ms(1700000000250.5)
  assert_eq(rt.eval_to_string("`${performance.timeOrigin}|${performance.now()}`"), "1700000000000|250.5")
  // Backwards set_now_ms stays monotonic
  rt.set_now_ms(1700000000100.0)
  assert_eq(rt.eval_to_string("`${performance.now()}`"), "250.5")
}

///|
test "web_globals: MJSN v1 pause/resume stays tiny (~325-400 B) and preserves all 14+ web globals" {
  // 1. Simple approval with web_globals=true MUST stay tiny (not re-serializing URL/Headers/Blob/etc.)
  let ns : Map[String, Array[(String, Int)]] = Map([("tools", [("approve", 1)])])
  let s1 = @moonjs.SandboxSession::new(namespaces=ns, web_globals=true)
  let r1 = s1.start(
    "const ok = await tools.approve('deploy'); return ok ? 'shipped' : 'cancelled';",
  )
  let pid = match r1 {
    @moonjs.SandboxStepResult::Suspended(calls, _, _) => calls[0].promise_id
    _ => fail("expected Suspended")
  }
  let snap = s1.to_bytes()
  assert_true(snap.length() <= 450)
  let s2 = @moonjs.SandboxSession::from_bytes(snap)
  match s2.step([@moonjs.HostCallResolution::ok(pid, @moonjs.JsValue::Bool(true))]) {
    @moonjs.SandboxStepResult::Completed(v, _, _) =>
      assert_eq(v, @moonjs.JsValue::String("shipped"))
    _ => fail("expected Completed")
  }

  // 2. Live URL, TextEncoder/Decoder, AbortController, DOMException, EventTarget, CustomEvent, Headers, Blob, crypto survive pause/resume!
  let s3 = @moonjs.SandboxSession::new(
    namespaces=ns,
    determinism=Some({ now_ms: 1700000000000.0, seed: 777UL }),
    web_globals=true,
  )
  let src =
    #|const u = new URL("https://api.example.com/v1/items?page=1");
    #|const te = new TextEncoder();
    #|const td = new TextDecoder("utf-8", { fatal: true });
    #|const ac = new AbortController();
    #|const any = AbortSignal.any([ac.signal]);
    #|let abortHit = false;
    #|any.addEventListener("abort", () => { abortHit = true; });
    #|const et = new EventTarget();
    #|let evVal = "";
    #|et.addEventListener("msg", (e) => { evVal = e.detail; }, { signal: ac.signal });
    #|const h = new Headers([["X-Mode", "pause"], ["Set-Cookie", "s=1"]]);
    #|const blob = new Blob(["hello ", "snapshot"], { type: "text/plain" });
    #|const domEx = new DOMException("saved", "TimeoutError");
    #|const preUuid = crypto.randomUUID();
    #|const ok = await tools.approve("go");
    #|u.searchParams.set("ok", String(ok));
    #|et.dispatchEvent(new CustomEvent("msg", { detail: "after-resume" }));
    #|ac.abort("done");
    #|et.dispatchEvent(new CustomEvent("msg", { detail: "ignored-after-abort" }));
    #|h.append("X-Mode", "resumed");
    #|const round = td.decode(te.encode(u.href));
    #|const blobText = await blob.text();
    #|return {
    #|  round,
    #|  abortHit,
    #|  reason: any.reason,
    #|  b64: atob(btoa("hi")),
    #|  evVal,
    #|  hdr: h.get("x-mode"),
    #|  cookies: h.getSetCookie(),
    #|  blobText,
    #|  domOk: domEx instanceof DOMException && domEx.code === 23,
    #|  uuidDiff: crypto.randomUUID() !== preUuid,
    #|  perfNow: performance.now(),
    #|};
  let pid3 = match s3.start(src) {
    @moonjs.SandboxStepResult::Suspended(calls, _, _) => calls[0].promise_id
    _ => fail("expected Suspended")
  }
  let snap3 = s3.to_bytes()
  assert_true(snap3.length() < 8192)
  let s4 = @moonjs.SandboxSession::from_bytes(snap3)
  match s4.step([@moonjs.HostCallResolution::ok(pid3, @moonjs.JsValue::Bool(true))]) {
    @moonjs.SandboxStepResult::Completed(@moonjs.JsValue::Object(m), _, _) => {
      assert_eq(
        m.get("round"),
        Some(@moonjs.JsValue::String("https://api.example.com/v1/items?page=1&ok=true")),
      )
      assert_eq(m.get("abortHit"), Some(@moonjs.JsValue::Bool(true)))
      assert_eq(m.get("reason"), Some(@moonjs.JsValue::String("done")))
      assert_eq(m.get("b64"), Some(@moonjs.JsValue::String("hi")))
      assert_eq(m.get("evVal"), Some(@moonjs.JsValue::String("after-resume")))
      assert_eq(m.get("hdr"), Some(@moonjs.JsValue::String("pause, resumed")))
      assert_eq(m.get("blobText"), Some(@moonjs.JsValue::String("hello snapshot")))
      assert_eq(m.get("domOk"), Some(@moonjs.JsValue::Bool(true)))
      assert_eq(m.get("uuidDiff"), Some(@moonjs.JsValue::Bool(true)))
      assert_eq(m.get("perfNow"), Some(@moonjs.JsValue::Number(0.0)))
    }
    @moonjs.SandboxStepResult::Failed(err, _, _) => fail("failed: \{err}")
    _ => fail("expected Completed")
  }
}
