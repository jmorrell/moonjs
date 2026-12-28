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
    #|  typeof queueMicrotask,
    #|  typeof console,
    #|].join(",")
  assert_eq(
    rt.eval_to_string(check_src),
    "undefined,undefined,undefined,undefined,undefined,undefined,undefined,undefined,undefined,undefined,undefined",
  )
}

///|
test "web_globals: MJSN v1 pause/resume stays tiny (~325-500 B) and preserves live web globals" {
  // 1. Simple approval with web_globals=true MUST stay tiny (not re-serializing URL/TextEncoder/etc.)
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
  assert_true(snap.length() <= 500)
  let s2 = @moonjs.SandboxSession::from_bytes(snap)
  match s2.step([@moonjs.HostCallResolution::ok(pid, "true")]) {
    @moonjs.SandboxStepResult::Completed(v, _, _) => assert_eq(v, "\"shipped\"")
    _ => fail("expected Completed")
  }

  // 2. Live URL, URLSearchParams, TextEncoder, TextDecoder, AbortController, AbortSignal.any survive pause/resume!
  let s3 = @moonjs.SandboxSession::new(namespaces=ns, web_globals=true)
  let src =
    #|const u = new URL("https://api.example.com/v1/items?page=1");
    #|const te = new TextEncoder();
    #|const td = new TextDecoder("utf-8", { fatal: true });
    #|const ac = new AbortController();
    #|const any = AbortSignal.any([ac.signal]);
    #|let abortHit = false;
    #|any.addEventListener("abort", () => { abortHit = true; });
    #|const ok = await tools.approve("go");
    #|u.searchParams.set("ok", String(ok));
    #|ac.abort("done");
    #|const round = td.decode(te.encode(u.href));
    #|return { round, abortHit, reason: any.reason, b64: atob(btoa("hi")) };
  let pid3 = match s3.start(src) {
    @moonjs.SandboxStepResult::Suspended(calls, _, _) => calls[0].promise_id
    _ => fail("expected Suspended")
  }
  let snap3 = s3.to_bytes()
  assert_true(snap3.length() < 4096)
  let s4 = @moonjs.SandboxSession::from_bytes(snap3)
  match s4.step([@moonjs.HostCallResolution::ok(pid3, "true")]) {
    @moonjs.SandboxStepResult::Completed(v, _, _) =>
      assert_eq(
        v,
        "{\"round\":\"https://api.example.com/v1/items?page=1&ok=true\",\"abortHit\":true,\"reason\":\"done\",\"b64\":\"hi\"}",
      )
    @moonjs.SandboxStepResult::Failed(err, _, _) => fail("failed: \{err}")
    _ => fail("expected Completed")
  }
}
