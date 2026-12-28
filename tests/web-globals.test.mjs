#!/usr/bin/env node
// Comprehensive tests for ALL 14+ pure-data WinterCG Web Globals under `webGlobals: true`,
// `webGlobals: false` opt-out, resource-limit containment, MJSN v1 snapshot survival,
// deterministic vs unseeded crypto PRNG, and zero ambient authority.

import assert from "node:assert/strict";
import { Engine, Sandbox, SandboxError } from "../dist/index.js";

let passed = 0;
let failed = 0;

async function test(name, fn) {
  try {
    await fn();
    console.log(`  PASS  ${name}`);
    passed++;
  } catch (err) {
    console.error(`  FAIL  ${name}`);
    console.error("       ", err?.stack || err);
    failed++;
  }
}

console.log("=== MoonJS Pure-Data WinterCG Web Globals & Zero Ambient Authority Tests ===");

await test("1. URL & URLSearchParams full spec behavior (live sync, relative resolution, IPv6, iterators, sort)", async () => {
  const res = await Sandbox.run(`
    const u = new URL("https://alice:pw@Example.ORG:443/x/y/../z?a=1&b=hello+world&a=2#top");
    const initHref = u.href;
    const initOrigin = u.origin;
    u.searchParams.append("c", "100%");
    u.searchParams.delete("a", "1");
    const afterDel = u.search;
    const hasA2 = u.searchParams.has("a", "2");
    const hasA1 = u.searchParams.has("a", "1");
    u.searchParams.sort();
    const entries = [...u.searchParams];
    const forEachOut = [];
    u.searchParams.forEach((v, k) => forEachOut.push(k + "=" + v));
    u.search = "?fresh=yes";
    const synced = u.searchParams.get("fresh") + ":" + u.searchParams.size;

    const v6 = new URL("http://[::1]:8080/api");
    const rel = new URL("../v2/items", "https://api.test/v1/list");
    const spFromObj = new URLSearchParams({ k1: "v1", k2: "a b" }).toString();
    const spFromIter = new URLSearchParams([["x", "1"], ["x", "2"]]).getAll("x");
    const canParse = [URL.canParse("https://ok.test"), URL.canParse("not a url"), URL.parse("bad") === null];
    return {
      initHref, initOrigin, afterDel, hasA2, hasA1, entries, forEachOut,
      synced, v6Host: v6.host, v6Port: v6.port, relHref: rel.href,
      spFromObj, spFromIter, canParse,
    };
  `);
  assert.equal(res.ok, true, res.error);
  assert.equal(res.value.initHref, "https://alice:pw@example.org/x/z?a=1&b=hello+world&a=2#top");
  assert.equal(res.value.initOrigin, "https://example.org");
  assert.equal(res.value.afterDel, "?b=hello+world&a=2&c=100%25");
  assert.equal(res.value.hasA2, true);
  assert.equal(res.value.hasA1, false);
  assert.deepEqual(res.value.entries, [["a", "2"], ["b", "hello world"], ["c", "100%"]]);
  assert.deepEqual(res.value.forEachOut, ["a=2", "b=hello world", "c=100%"]);
  assert.equal(res.value.synced, "yes:1");
  assert.equal(res.value.v6Host, "[::1]:8080");
  assert.equal(res.value.v6Port, "8080");
  assert.equal(res.value.relHref, "https://api.test/v2/items");
  assert.equal(res.value.spFromObj, "k1=v1&k2=a+b");
  assert.deepEqual(res.value.spFromIter, ["1", "2"]);
  assert.deepEqual(res.value.canParse, [true, false, true]);
});

await test("2. TextEncoder & TextDecoder (encode, encodeInto, decode, fatal, ignoreBOM, DataView)", async () => {
  const res = await Sandbox.run(`
    const te = new TextEncoder();
    const encoded = te.encode("café 🚀");
    const td = new TextDecoder();
    const decoded = td.decode(encoded);
    const dvDecoded = td.decode(new DataView(encoded.buffer, 0, 5));

    const buf = new Uint8Array(5);
    const r1 = te.encodeInto("héllo", buf);
    const bufEmoji = new Uint8Array(3);
    const r2 = te.encodeInto("🚀a", bufEmoji);

    const bomBytes = new Uint8Array([0xef, 0xbb, 0xbf, 0x6f, 0x6b]);
    const stripped = new TextDecoder("utf-8", { ignoreBOM: false }).decode(bomBytes);
    const kept = new TextDecoder("utf-8", { ignoreBOM: true }).decode(bomBytes);

    let fatalErr = "";
    try { new TextDecoder("utf-8", { fatal: true }).decode(new Uint8Array([0xc0, 0xaf])); }
    catch (e) { fatalErr = e.name; }
    const replaced = new TextDecoder().decode(new Uint8Array([0xe1, 0x80, 0x41]));

    let badLabel = "";
    try { new TextDecoder("invalid-charset"); } catch (e) { badLabel = e.name; }

    return {
      encoding: te.encoding,
      decEncoding: td.encoding,
      decoded,
      dvDecoded,
      r1,
      buf: Array.from(buf),
      r2,
      stripped,
      keptFirst: kept.charCodeAt(0),
      fatalErr,
      replacedOk: replaced === "\\uFFFDA",
      badLabel,
    };
  `);
  assert.equal(res.ok, true, res.error);
  assert.equal(res.value.encoding, "utf-8");
  assert.equal(res.value.decEncoding, "utf-8");
  assert.equal(res.value.decoded, "café 🚀");
  assert.equal(res.value.dvDecoded, "café");
  assert.deepEqual(res.value.r1, { read: 4, written: 5 });
  assert.deepEqual(res.value.buf, [104, 195, 169, 108, 108]);
  assert.deepEqual(res.value.r2, { read: 0, written: 0 });
  assert.equal(res.value.stripped, "ok");
  assert.equal(res.value.keptFirst, 0xfeff);
  assert.equal(res.value.fatalErr, "TypeError");
  assert.equal(res.value.replacedOk, true);
  assert.equal(res.value.badLabel, "RangeError");
});

await test("3. DOMException (real Error subclass, WebIDL codes/constants, wired into atob/btoa, structuredClone, AbortSignal)", async () => {
  const res = await Sandbox.run(`
    const d1 = new DOMException("bad input", "InvalidCharacterError");
    const d2 = new DOMException("timed out", "TimeoutError");
    const dDef = new DOMException();
    const dCustom = new DOMException("custom", "CustomName");

    let btoaErr = null, atobErr = null, cloneErr = null;
    try { btoa("🚀"); } catch (e) { btoaErr = e; }
    try { atob("@@@@"); } catch (e) { atobErr = e; }
    try { structuredClone(() => {}); } catch (e) { cloneErr = e; }
    const pre = AbortSignal.abort();
    const clonedDom = structuredClone(d2);

    return {
      isErr: d1 instanceof Error && d1 instanceof DOMException && Error.isError(d1),
      d1Fields: [d1.name, d1.message, d1.code, DOMException.INVALID_CHARACTER_ERR, DOMException.prototype.ABORT_ERR],
      d2Code: [d2.code, DOMException.TIMEOUT_ERR, clonedDom instanceof DOMException, clonedDom.name, clonedDom.message],
      dDef: [dDef.name, dDef.message, dDef.code],
      dCustom: [dCustom.name, dCustom.code],
      btoaDom: [btoaErr instanceof DOMException, btoaErr instanceof Error, btoaErr.name, btoaErr.code],
      atobDom: [atobErr instanceof DOMException, atobErr.name, atobErr.code],
      cloneDom: [cloneErr instanceof DOMException, cloneErr.name, cloneErr.code],
      abortDom: [pre.reason instanceof DOMException, pre.reason.name, pre.reason.code],
      b64Roundtrip: atob(" \\t" + btoa("\\x00Hello\\xff") + "\\r\\n ") === "\\x00Hello\\xff",
    };
  `);
  assert.equal(res.ok, true, res.error);
  assert.equal(res.value.isErr, true);
  assert.deepEqual(res.value.d1Fields, ["InvalidCharacterError", "bad input", 5, 5, 20]);
  assert.deepEqual(res.value.d2Code, [23, 23, true, "TimeoutError", "timed out"]);
  assert.deepEqual(res.value.dDef, ["Error", "", 0]);
  assert.deepEqual(res.value.dCustom, ["CustomName", 0]);
  assert.deepEqual(res.value.btoaDom, [true, true, "InvalidCharacterError", 5]);
  assert.deepEqual(res.value.atobDom, [true, "InvalidCharacterError", 5]);
  assert.deepEqual(res.value.cloneDom, [true, "DataCloneError", 25]);
  assert.deepEqual(res.value.abortDom, [true, "AbortError", 20]);
  assert.equal(res.value.b64Roundtrip, true);
});

await test("4. Event, CustomEvent, EventTarget + AbortSignal extends EventTarget ({ once, signal, handleEvent })", async () => {
  const res = await Sandbox.run(`
    const et = new EventTarget();
    const ac = new AbortController();
    const trace = [];

    const fnOnce = (e) => {
      trace.push("once:" + e.type + ":" + e.detail + ":" + (e.target === et) + ":" + (e.currentTarget === et));
      e.preventDefault();
    };
    const objListener = {
      handleEvent(e) {
        trace.push("obj:" + e.defaultPrevented + ":" + e.composed);
      },
    };
    const removed = () => trace.push("should-not-run");

    et.addEventListener("ping", removed);
    et.removeEventListener("ping", removed);
    et.addEventListener("ping", fnOnce, { once: true });
    et.addEventListener("ping", objListener, { signal: ac.signal });

    const ev1 = new CustomEvent("ping", { detail: { n: 7 }, cancelable: true, composed: true });
    const ret1 = et.dispatchEvent(ev1);
    const ev2 = new CustomEvent("ping", { detail: "second", cancelable: true });
    const ret2 = et.dispatchEvent(ev2);

    // Aborting signal unregisters objListener cleanly
    ac.abort("done");
    const ev3 = new CustomEvent("ping", { detail: "third", cancelable: true });
    const ret3 = et.dispatchEvent(ev3);

    // Already-aborted signal immediately ignores addEventListener
    let neverCalled = true;
    et.addEventListener("ping", () => { neverCalled = false; }, { signal: ac.signal });
    et.dispatchEvent(new Event("ping"));

    // stopImmediatePropagation halts subsequent listeners on the same target
    let immed = 0;
    et.addEventListener("halt", (e) => { immed += 1; e.stopImmediatePropagation(); });
    et.addEventListener("halt", () => { immed += 10; });
    et.dispatchEvent(new Event("halt"));

    // AbortSignal inherits from EventTarget and dispatches real Event instances
    const ac2 = new AbortController();
    const combined = AbortSignal.any([ac2.signal]);
    let abortEvOk = false;
    combined.addEventListener("abort", (e) => {
      abortEvOk = e instanceof Event && e.type === "abort" && e.target === combined;
    }, { once: true });
    ac2.abort("bye");

    return {
      customInherits: ev1 instanceof Event && ev1 instanceof CustomEvent,
      defaultDetailNull: new CustomEvent("x").detail === null,
      signalIsEventTarget: ac.signal instanceof EventTarget && ac.signal instanceof AbortSignal,
      ret1, ret2, ret3,
      ev1Prevented: ev1.defaultPrevented,
      ev1CurrentTargetCleared: ev1.currentTarget === null,
      ev1TargetKept: ev1.target === et,
      neverCalled,
      immed,
      abortEvOk,
      trace,
    };
  `);
  assert.equal(res.ok, true, res.error);
  assert.equal(res.value.customInherits, true);
  assert.equal(res.value.defaultDetailNull, true);
  assert.equal(res.value.signalIsEventTarget, true);
  assert.equal(res.value.ret1, false);
  assert.equal(res.value.ret2, true);
  assert.equal(res.value.ret3, true);
  assert.equal(res.value.ev1Prevented, true);
  assert.equal(res.value.ev1CurrentTargetCleared, true);
  assert.equal(res.value.ev1TargetKept, true);
  assert.equal(res.value.neverCalled, true);
  assert.equal(res.value.immed, 1);
  assert.equal(res.value.abortEvOk, true);
  assert.deepEqual(res.value.trace, [
    "once:ping:[object Object]:true:true",
    "obj:true:true",
    "obj:false:false",
  ]);
});

await test("5. crypto.getRandomValues & randomUUID (deterministic when seeded, host-seeded entropy when unseeded, QuotaExceededError, no subtle)", async () => {
  const probe = `
    const u8 = crypto.getRandomValues(new Uint8Array(16));
    const i16 = crypto.getRandomValues(new Int16Array(4));
    const u32 = crypto.getRandomValues(new Uint32Array(2));
    const bi64 = crypto.getRandomValues(new BigInt64Array(1));
    const uuid = crypto.randomUUID();
    let f32Err = "", f64Err = "", dvErr = "", quotaErr = "";
    try { crypto.getRandomValues(new Float32Array(2)); } catch (e) { f32Err = e.name; }
    try { crypto.getRandomValues(new Float64Array(2)); } catch (e) { f64Err = e.name; }
    try { crypto.getRandomValues(new DataView(new ArrayBuffer(8))); } catch (e) { dvErr = e.name; }
    try { crypto.getRandomValues(new Uint8Array(65537)); } catch (e) { quotaErr = e instanceof DOMException ? e.name + ":" + e.code : "bad"; }
    return {
      u8: Array.from(u8),
      i16: Array.from(i16),
      u32: Array.from(u32),
      bi64: bi64[0],
      uuid,
      uuidValid: /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/.test(uuid),
      noSubtle: typeof crypto.subtle === "undefined",
      f32Err, f64Err, dvErr, quotaErr,
    };
  `;

  // 5a. Explicit determinism.seed produces 100% identical bytes & UUIDs across sandboxes
  const seeded1 = await Sandbox.run(probe, { determinism: { seed: "deterministic-seed-42" } });
  const seeded2 = await Sandbox.run(probe, { determinism: { seed: "deterministic-seed-42" } });
  assert.equal(seeded1.ok, true, seeded1.error);
  assert.deepEqual(seeded1.value, seeded2.value);
  assert.equal(seeded1.value.uuidValid, true);
  assert.equal(seeded1.value.noSubtle, true);
  assert.equal(seeded1.value.f32Err, "TypeError");
  assert.equal(seeded1.value.f64Err, "TypeError");
  assert.equal(seeded1.value.dvErr, "TypeError");
  assert.equal(seeded1.value.quotaErr, "QuotaExceededError:22");

  // 5b. Unseeded sandboxes MUST NOT return hardcoded identical constants (host crypto entropy!)
  const unseeded1 = await Sandbox.run(`return [crypto.randomUUID(), Array.from(crypto.getRandomValues(new Uint8Array(16)))];`);
  const unseeded2 = await Sandbox.run(`return [crypto.randomUUID(), Array.from(crypto.getRandomValues(new Uint8Array(16)))];`);
  assert.equal(unseeded1.ok, true);
  assert.equal(unseeded2.ok, true);
  assert.notEqual(unseeded1.value[0], unseeded2.value[0], "Unseeded randomUUID must not be constant");
  assert.notDeepEqual(unseeded1.value[1], unseeded2.value[1], "Unseeded getRandomValues must not be constant");

  // 5c. Sandbox.create also seeds with host entropy when unseeded, and is deterministic when seeded
  const sbA = await Sandbox.create();
  const sbB = await Sandbox.create();
  try {
    assert.notEqual(sbA.eval("crypto.randomUUID()").value, sbB.eval("crypto.randomUUID()").value);
  } finally {
    sbA.destroy();
    sbB.destroy();
  }
  const sbS1 = await Sandbox.create({ determinism: { seed: 123456n } });
  const sbS2 = await Sandbox.create({ determinism: { seed: 123456n } });
  try {
    assert.equal(sbS1.eval("crypto.randomUUID()").value, sbS2.eval("crypto.randomUUID()").value);
  } finally {
    sbS1.destroy();
    sbS2.destroy();
  }
});

await test("6. Headers (case-insensitive, multi-value combine, Set-Cookie, sorted iteration, validation, limits)", async () => {
  const res = await Sandbox.run(`
    const h = new Headers([
      ["X-Foo", "bar"],
      ["x-foo", "baz"],
      ["Set-Cookie", "sid=1; HttpOnly"],
      ["set-cookie", "theme=dark"],
    ]);
    h.set("Content-Type", "  application/json  ");
    const copy = new Headers(h);
    copy.append("X-Extra", "42");
    copy.delete("x-extra");

    const objInit = new Headers({ Accept: "text/html", "X-Num": "1" });
    const forEachSeen = [];
    h.forEach((v, k) => forEachSeen.push(k + "=" + v));

    const errs = [];
    for (const fn of [
      () => h.set("bad header", "1"),
      () => h.set("", "1"),
      () => h.set("x-ok", "a\\nb"),
      () => h.set("x-ok", "a\\u0100b"),
    ]) {
      try { fn(); errs.push("NO_ERR"); } catch (e) { errs.push(e.name); }
    }

    return {
      foo: h.get("X-FOO"),
      ct: h.get("content-type"),
      hasFoo: h.has("x-foo"),
      missing: h.get("x-none"),
      setCookies: h.getSetCookie(),
      setCookieJoined: h.get("set-cookie"),
      keys: [...h.keys()],
      values: [...h.values()],
      entries: [...h.entries()],
      iter: [...h],
      forEachSeen,
      copyCookies: copy.getSetCookie(),
      objAccept: objInit.get("accept"),
      errs,
    };
  `);
  assert.equal(res.ok, true, res.error);
  assert.equal(res.value.foo, "bar, baz");
  assert.equal(res.value.ct, "application/json");
  assert.equal(res.value.hasFoo, true);
  assert.equal(res.value.missing, null);
  assert.deepEqual(res.value.setCookies, ["sid=1; HttpOnly", "theme=dark"]);
  assert.equal(res.value.setCookieJoined, "sid=1; HttpOnly, theme=dark");
  assert.deepEqual(res.value.keys, ["content-type", "set-cookie", "set-cookie", "x-foo"]);
  assert.deepEqual(res.value.entries, res.value.iter);
  assert.deepEqual(res.value.forEachSeen, [
    "content-type=application/json",
    "set-cookie=sid=1; HttpOnly",
    "set-cookie=theme=dark",
    "x-foo=bar, baz",
  ]);
  assert.deepEqual(res.value.copyCookies, ["sid=1; HttpOnly", "theme=dark"]);
  assert.equal(res.value.objAccept, "text/html");
  assert.deepEqual(res.value.errs, ["TypeError", "TypeError", "TypeError", "TypeError"]);
});

await test("7. Blob (parts, slice, bytes, arrayBuffer, text, BOM, native endings, structuredClone, limits)", async () => {
  const res = await Sandbox.run(`
    const b1 = new Blob(["Hello, ", new Uint8Array([0xf0, 0x9f, 0x9a, 0x80])], { type: "TEXT/PLAIN; charset=utf-8" });
    const b2 = new Blob([b1, new ArrayBuffer(0), new DataView(new Uint8Array([33, 63]).buffer, 0, 1)]);
    const sl = b2.slice(-5, -1, "APPLICATION/OCTET-STREAM");
    const cloned = structuredClone(b1);
    const nativeEnd = new Blob(["a\\r\\nb\\rc"], { endings: "native" });
    const bomBlob = new Blob([new Uint8Array([0xef, 0xbb, 0xbf, 0x6f, 0x6b])]);
    const invalidType = new Blob(["x"], { type: "text/plain\\n" });

    let badPartsErr = "";
    try { new Blob("not-iterable-obj"); } catch (e) { badPartsErr = e.name; }

    return {
      size1: b1.size,
      type1: b1.type,
      text2: await b2.text(),
      bytes2: Array.from(await b2.bytes()),
      ab2Len: (await b2.arrayBuffer()).byteLength,
      slSize: sl.size,
      slType: sl.type,
      slText: await sl.text(),
      clonedOk: cloned instanceof Blob && await cloned.text() === "Hello, 🚀" && cloned.type === b1.type,
      nativeText: await nativeEnd.text(),
      bomText: await bomBlob.text(),
      invalidType: invalidType.type,
      badPartsErr,
    };
  `);
  assert.equal(res.ok, true, res.error);
  assert.equal(res.value.size1, 11);
  assert.equal(res.value.type1, "text/plain; charset=utf-8");
  assert.equal(res.value.text2, "Hello, 🚀!");
  assert.equal(res.value.bytes2.length, 12);
  assert.equal(res.value.ab2Len, 12);
  assert.equal(res.value.slSize, 4);
  assert.equal(res.value.slType, "application/octet-stream");
  assert.equal(res.value.slText, "🚀");
  assert.equal(res.value.clonedOk, true);
  assert.equal(res.value.nativeText, "a\nb\nc");
  assert.equal(res.value.bomText, "ok");
  assert.equal(res.value.invalidType, "");
  assert.equal(res.value.badPartsErr, "TypeError");
});

await test("8. performance.now() & performance.timeOrigin (deterministic monotonic, zero host wall-clock leak)", async () => {
  const sb = await Sandbox.create({ determinism: { nowMs: 1_700_000_000_000 } });
  try {
    assert.deepEqual(sb.eval("[performance.timeOrigin, performance.now()]").value, [1_700_000_000_000, 0]);
    await new Promise((r) => setTimeout(r, 25));
    // Must stay 0 — zero wall-clock leak!
    assert.equal(sb.eval("performance.now()").value, 0);
    sb.setNowMs(1_700_000_000_125.5);
    assert.deepEqual(sb.eval("[performance.timeOrigin, performance.now()]").value, [1_700_000_000_000, 125.5]);
    // Backwards setNowMs stays monotonic!
    sb.setNowMs(1_700_000_000_050);
    assert.equal(sb.eval("performance.now()").value, 125.5);
  } finally {
    sb.destroy();
  }
});

await test("9. queueMicrotask + console capture (zero stdout leakage)", async () => {
  const origWrite = process.stdout.write;
  let leakedStdout = "";
  process.stdout.write = (chunk, ...rest) => {
    leakedStdout += String(chunk);
    return origWrite.call(process.stdout, chunk, ...rest);
  };
  try {
    const engine = await Engine.create();
    const sb = engine.create();
    try {
      const r1 = sb.eval(`
        globalThis.order = [];
        queueMicrotask(() => order.push("qm1"));
        Promise.resolve().then(() => order.push("p1"));
        queueMicrotask(() => order.push("qm2"));
        console.log("line1", 123);
        console.info("line2");
        console.warn("line3");
        console.error("line4");
        console.debug("line5");
        "ok";
      `);
      assert.equal(r1.value, "ok");
      assert.deepEqual(r1.logs, ["line1 123", "line2", "line3", "line4", "line5"]);
      assert.deepEqual(sb.logs, ["line1 123", "line2", "line3", "line4", "line5"]);
      assert.deepEqual(sb.eval("order").value, ["qm1", "p1", "qm2"]);
      sb.clearLogs();
      assert.deepEqual(sb.logs, []);
    } finally {
      sb.destroy();
    }

    const r2 = await Sandbox.run(`
      const out = [];
      queueMicrotask(() => out.push("a"));
      await Promise.resolve();
      console.log("captured-in-run");
      return out;
    `);
    assert.equal(r2.ok, true);
    assert.deepEqual(r2.value, ["a"]);
    assert.deepEqual(r2.logs, ["captured-in-run"]);
  } finally {
    process.stdout.write = origWrite;
  }
  assert.equal(leakedStdout, "", "console.* inside VM must NEVER leak to host stdout");
});

await test("10. Zero ambient authority + sandbox limits enforced inside Web Globals", async () => {
  const engine = await Engine.create();
  const sb = engine.create({
    limits: { maxSteps: 50_000, maxStringLen: 4096, maxArrayLen: 4096, maxPendingPromises: 16 },
  });
  try {
    const ambient = sb.eval(`({
      fetch: typeof fetch,
      setTimeout: typeof setTimeout,
      setInterval: typeof setInterval,
      clearTimeout: typeof clearTimeout,
      process: typeof process,
      require: typeof require,
      Buffer: typeof Buffer,
      caches: typeof caches,
      WebAssembly: typeof WebAssembly,
      cryptoSubtle: typeof crypto.subtle,
      readableStream: typeof ReadableStream,
      writableStream: typeof WritableStream,
    })`).value;
    for (const [k, v] of Object.entries(ambient)) {
      assert.equal(v, "undefined", `Ambient/out-of-scope global '${k}' must not be exposed`);
    }

    assert.throws(
      () => sb.eval(`new TextEncoder().encode("é".repeat(3000))`),
      (e) => e instanceof SandboxError && /length/i.test(e.message),
    );
    sb.resetBudget();
    assert.throws(
      () => sb.eval(`btoa("a".repeat(3500))`),
      (e) => e instanceof SandboxError && /length/i.test(e.message),
    );
    sb.resetBudget();
    assert.throws(
      () => sb.eval(`new Blob([new Uint8Array(3000), new Uint8Array(3000)])`),
      (e) => e instanceof SandboxError && /length/i.test(e.message),
    );
    sb.resetBudget();
    assert.throws(
      () => sb.eval(`const h = new Headers(); const chunk = "a".repeat(600); for (let i = 0; i < 10; i++) h.append("x-a", chunk);`),
      (e) => e instanceof SandboxError && /length/i.test(e.message),
    );
    sb.resetBudget();
    assert.throws(
      () => sb.eval(`for (let i = 0; i < 100; i++) queueMicrotask(() => {});`),
      (e) => e instanceof SandboxError && /Pending promise limit/i.test(e.message),
    );
  } finally {
    sb.destroy();
  }
});

await test("11. webGlobals: false opts out to bare ES2026 across all surfaces (including all 6 new Web APIs)", async () => {
  const checkExpr = `[
    typeof URL, typeof URLSearchParams,
    typeof TextEncoder, typeof TextDecoder,
    typeof atob, typeof btoa,
    typeof structuredClone,
    typeof AbortController, typeof AbortSignal,
    typeof DOMException,
    typeof Event, typeof CustomEvent, typeof EventTarget,
    typeof crypto, typeof Headers, typeof Blob, typeof performance,
    typeof queueMicrotask, typeof console,
  ]`;
  const allUndef = Array(19).fill("undefined");

  const engine = await Engine.create();
  const sb = engine.create({ webGlobals: false });
  try {
    assert.deepEqual(sb.eval(checkExpr).value, allUndef);
  } finally {
    sb.destroy();
  }

  const r = await Sandbox.run(`return ${checkExpr};`, { webGlobals: false });
  assert.equal(r.ok, true);
  assert.deepEqual(r.value, allUndef);

  const s1 = await Sandbox.start(
    `const a = ${checkExpr}; await tools.go(); return { a, b: ${checkExpr} };`,
    { capabilities: { tools: ["go"] }, webGlobals: false },
  );
  const id = s1.pendingCalls[0].id;
  const snap = s1.toBytes();
  s1.destroy();

  await assert.rejects(
    () => Sandbox.fromBytes(snap, { webGlobals: true }),
    (e) => e instanceof SandboxError && /webGlobals/i.test(e.message),
  );

  const s2 = await Sandbox.fromBytes(snap);
  s2.step([{ id, ok: true, value: 1 }]);
  assert.equal(s2.status, "completed");
  assert.deepEqual(s2.value.a, allUndef);
  assert.deepEqual(s2.value.b, allUndef);
  s2.destroy();
});

await test("12. TextDecoder streaming UTF-8 + ALL 6 new Web APIs survive MJSN v1 pause/resume + tiny paused snapshot", async () => {
  // 12a. Simple approval snapshot stays tiny (~325-400 B) with ALL 14+ Web Globals enabled!
  const sTiny = await Sandbox.start(
    `const ok = await tools.approve("deploy"); return ok ? "shipped" : "cancelled";`,
    { capabilities: { tools: ["approve"] }, webGlobals: true },
  );
  const tinySnap = sTiny.toBytes();
  sTiny.destroy();
  assert.ok(
    tinySnap.byteLength <= 420,
    `Expected tiny <= 420 B snapshot with all 14+ Web Globals ON, got ${tinySnap.byteLength} B`,
  );

  // 12b. Live DOMException, EventTarget/CustomEvent, AbortSignal, Headers, Blob, crypto, TextDecoder survive cross-isolate restore!
  const s1 = await Sandbox.start(
    `const td = new TextDecoder("utf-8", { fatal: true });
     const p1 = td.decode(new Uint8Array([0xe2, 0x82]), { stream: true });
     const domEx = new DOMException("paused", "AbortError");
     const et = new EventTarget();
     const ac = new AbortController();
     const events = [];
     et.addEventListener("ev", (e) => events.push(e.detail), { signal: ac.signal });
     const hdr = new Headers([["X-Stage", "pre"], ["Set-Cookie", "a=1"]]);
     const blob = new Blob(["moon", "js"], { type: "text/plain" });
     const preUuid = crypto.randomUUID();

     const nextByte = await tools.nextByte();

     const p2 = td.decode(new Uint8Array([nextByte]));
     et.dispatchEvent(new CustomEvent("ev", { detail: "after-restore" }));
     ac.abort();
     et.dispatchEvent(new CustomEvent("ev", { detail: "blocked-by-abort" }));
     hdr.append("X-Stage", "post");
     hdr.append("Set-Cookie", "b=2");
     return {
       euro: p1 + p2,
       domOk: domEx instanceof DOMException && domEx.code === 20 && domEx.message === "paused",
       events,
       stage: hdr.get("x-stage"),
       cookies: hdr.getSetCookie(),
       blobText: await blob.text(),
       uuidChanged: crypto.randomUUID() !== preUuid,
       perfNow: performance.now(),
     };`,
    {
      capabilities: { tools: ["nextByte"] },
      determinism: { nowMs: 1_700_000_000_000, seed: 999n },
    },
  );
  const id = s1.pendingCalls[0].id;
  const snap = s1.toBytes();
  s1.destroy();

  const s2 = await Sandbox.fromBytes(snap);
  s2.step([{ id, ok: true, value: 0xac }]);
  assert.equal(s2.status, "completed");
  assert.deepEqual(s2.value, {
    euro: "€",
    domOk: true,
    events: ["after-restore"],
    stage: "pre, post",
    cookies: ["a=1", "b=2"],
    blobText: "moonjs",
    uuidChanged: true,
    perfNow: 0,
  });
  s2.destroy();
  console.log(`        [metrics] simple-approval snapshot with all 14+ Web Globals ON: ${tinySnap.byteLength} B`);
});

await test("13. URL constructor and setters enforce sandbox maxStringLen cap", async () => {
  const engine = await Engine.create();
  const sb = engine.create({ limits: { maxStringLen: 64 } });
  try {
    assert.throws(
      () => sb.eval(`new URL("https://example.com/a").pathname = "/x" + " ".repeat(25) + "y"`),
      (e) => e instanceof SandboxError && /string length/i.test(e.message),
    );
    assert.throws(
      () => sb.eval(`new URL("https://example.com/x" + " ".repeat(25) + "y")`),
      (e) => e instanceof SandboxError && /string length/i.test(e.message),
    );
  } finally {
    sb.destroy();
  }
});

await test("14. Cross-model review regressions: ChaCha20 stream isolation, deep AbortSignal.any (100 levels), passive/isTrusted, listener error reporting, O(N) cleanup_targets, URLSearchParams UTF-8", async () => {
  // H3: Math.random() and crypto.* use independent streams (ChaCha20 vs xorshift64*)
  {
    const rA = await Sandbox.run(
      `return { u1: crypto.randomUUID(), u2: crypto.randomUUID() };`,
      { determinism: { seed: "stream-iso" } },
    );
    const rB = await Sandbox.run(
      `for (let i = 0; i < 50; i++) Math.random();
       const u1 = crypto.randomUUID();
       for (let i = 0; i < 50; i++) Math.random();
       const u2 = crypto.randomUUID();
       return { u1, u2 };`,
      { determinism: { seed: "stream-iso" } },
    );
    assert.equal(rA.ok, true);
    assert.equal(rB.ok, true);
    assert.deepEqual(rA.value, rB.value);
  }

  // H7 + Low: 100 nested AbortSignal.any() levels all abort; dependents aborted before source listener runs; isTrusted + passive
  {
    const r = await Sandbox.run(`
      const ac = new AbortController();
      let cur = ac.signal;
      const chain = [cur];
      for (let i = 0; i < 100; i++) {
        cur = AbortSignal.any([cur]);
        chain.push(cur);
      }
      let depAlreadyAbortedInSourceListener = false;
      let abortTrusted = false;
      ac.signal.addEventListener("abort", (e) => {
        abortTrusted = e.isTrusted;
        depAlreadyAbortedInSourceListener = chain[100].aborted;
      });
      ac.abort("deep-stop");

      // passive listener cannot preventDefault
      const et = new EventTarget();
      const ev = new Event("scroll", { cancelable: true });
      et.addEventListener("scroll", (e) => e.preventDefault(), { passive: true });
      const notPrevented = et.dispatchEvent(ev);

      // M3: throwing listener does NOT rethrow from dispatchEvent; second listener still runs
      const log = [];
      et.addEventListener("boom", () => { log.push("before"); throw new Error("listener-err"); });
      et.addEventListener("boom", () => { log.push("after"); });
      const okDispatch = et.dispatchEvent(new Event("boom"));

      // M6: truncated UTF-8 sequence decodes to single U+FFFD
      const trunc = new URLSearchParams("a=%E2%82").get("a");

      return {
        allAborted: chain.every((s) => s.aborted && s.reason === "deep-stop"),
        depAlreadyAbortedInSourceListener,
        abortTrusted,
        notPrevented,
        defaultPrevented: ev.defaultPrevented,
        okDispatch,
        log,
        truncLen: trunc.length,
        truncCp: trunc.charCodeAt(0),
      };
    `);
    assert.equal(r.ok, true, r.error);
    assert.deepEqual(r.value, {
      allAborted: true,
      depAlreadyAbortedInSourceListener: true,
      abortTrusted: true,
      notPrevented: true,
      defaultPrevented: false,
      okDispatch: true,
      log: ["before", "after"],
      truncLen: 1,
      truncCp: 0xfffd,
    });
    assert.ok(
      r.unhandledRejections.some((u) => /listener-err/.test(u)),
      `Expected listener-err in unhandledRejections, got ${JSON.stringify(r.unhandledRejections)}`,
    );
  }

  // H6: 5,000 EventTargets registered on one AbortSignal completes fast (O(N), no O(N^2) blowup)
  {
    const t0 = performance.now();
    const r = await Sandbox.run(`
      const ac = new AbortController();
      let fired = 0;
      const targets = [];
      for (let i = 0; i < 5000; i++) {
        const et = new EventTarget();
        et.addEventListener("x", () => { fired++; }, { signal: ac.signal });
        targets.push(et);
      }
      ac.abort();
      for (let i = 0; i < 100; i++) targets[i].dispatchEvent(new Event("x"));
      return fired;
    `);
    const elapsed = performance.now() - t0;
    assert.equal(r.ok, true, r.error);
    assert.equal(r.value, 0);
    assert.ok(elapsed < 2000, `Expected O(N) fast signal registration, took ${elapsed.toFixed(1)} ms`);
  }
});

console.log(`\nResults: ${passed} passed, ${failed} failed`);
if (failed > 0) process.exit(1);
