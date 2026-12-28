#!/usr/bin/env node
// Dedicated tests for default `webGlobals: true`, `webGlobals: false` opt-out,
// resource-limit containment inside Web Globals, and zero ambient authority
// across ALL 3 surfaces (MoonSandbox, Sandbox, Runtime).

import assert from "node:assert/strict";
import { createEngine, Runtime, Sandbox, SandboxError } from "../dist/index.js";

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
  const rt = Runtime.make();
  const res = await rt.execute(`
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
  const rt = Runtime.make();
  const res = await rt.execute(`
    const te = new TextEncoder();
    const encoded = te.encode("café 🚀");
    const td = new TextDecoder();
    const decoded = td.decode(encoded);
    const dvDecoded = td.decode(new DataView(encoded.buffer, 0, 5));

    // encodeInto stops cleanly on multi-byte boundary
    const buf = new Uint8Array(5);
    const r1 = te.encodeInto("héllo", buf);
    const bufEmoji = new Uint8Array(3);
    const r2 = te.encodeInto("🚀a", bufEmoji);

    // BOM handling
    const bomBytes = new Uint8Array([0xef, 0xbb, 0xbf, 0x6f, 0x6b]);
    const stripped = new TextDecoder("utf-8", { ignoreBOM: false }).decode(bomBytes);
    const kept = new TextDecoder("utf-8", { ignoreBOM: true }).decode(bomBytes);

    // fatal vs non-fatal invalid UTF-8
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

await test("3. atob & btoa strict Latin-1 & Base64 validation", async () => {
  const rt = Runtime.make();
  const res = await rt.execute(`
    const raw = "\\x00Hello, Latin-1 \\xff!";
    const b64 = btoa(raw);
    const back = atob(" \\t" + b64 + "\\r\\n ");
    const errs = [];
    for (const fn of [
      () => btoa("π"),
      () => btoa("🚀"),
      () => atob("A"),
      () => atob("AB="),
      () => atob("@@@@"),
    ]) {
      try { fn(); errs.push("NO_ERR"); } catch (e) { errs.push(e.name); }
    }
    return { b64, roundtrip: back === raw, errs };
  `);
  assert.equal(res.ok, true, res.error);
  assert.equal(res.value.b64, "AEhlbGxvLCBMYXRpbi0xIP8h");
  assert.equal(res.value.roundtrip, true);
  assert.deepEqual(res.value.errs, [
    "InvalidCharacterError",
    "InvalidCharacterError",
    "InvalidCharacterError",
    "InvalidCharacterError",
    "InvalidCharacterError",
  ]);
});

await test("4. structuredClone (Date, RegExp, Map, Set, ArrayBuffer, TypedArrays, DataView, cycles, DataCloneError)", async () => {
  const rt = Runtime.make();
  const res = await rt.execute(`
    const src = {
      prim: [1, "a", true, null, undefined, 9n],
      date: new Date("2026-05-01T00:00:00Z"),
      re: /abc\\d+/gi,
      map: new Map([["k", new Uint8Array([1, 2, 3])]]),
      set: new Set(["x", "y"]),
      dv: new DataView(new Uint8Array([10, 20, 30, 40]).buffer, 1, 2),
    };
    src.self = src;
    const c = structuredClone(src);

    let fnErr = "", symErr = "";
    try { structuredClone(() => {}); } catch (e) { fnErr = e.name; }
    try { structuredClone(Symbol("s")); } catch (e) { symErr = e.name; }

    return {
      cycleOk: c.self === c && c !== src,
      dateOk: c.date instanceof Date && c.date.getTime() === src.date.getTime() && c.date !== src.date,
      reOk: c.re instanceof RegExp && c.re.source === src.re.source && c.re.flags === "gi",
      mapOk: c.map instanceof Map && Array.from(c.map.get("k")).join(",") === "1,2,3",
      setOk: c.set instanceof Set && c.set.has("x") && c.set.size === 2,
      dvOk: c.dv instanceof DataView && c.dv.getUint8(0) === 20 && c.dv.getUint8(1) === 30,
      bigOk: c.prim[5] === 9n,
      fnErr,
      symErr,
    };
  `);
  assert.equal(res.ok, true, res.error);
  assert.deepEqual(res.value, {
    cycleOk: true,
    dateOk: true,
    reOk: true,
    mapOk: true,
    setOk: true,
    dvOk: true,
    bigOk: true,
    fnErr: "DataCloneError",
    symErr: "DataCloneError",
  });
});

await test("5. AbortController & AbortSignal (abort, reason, throwIfAborted, abort(), any(), listeners)", async () => {
  const rt = Runtime.make();
  const res = await rt.execute(`
    const ac1 = new AbortController();
    const ac2 = new AbortController();
    const combined = AbortSignal.any([ac1.signal, ac2.signal]);
    const trace = [];
    const fnRemove = () => trace.push("removed");
    combined.addEventListener("abort", fnRemove);
    combined.removeEventListener("abort", fnRemove);
    combined.addEventListener("abort", (e) => trace.push("once:" + e.type), { once: true });
    ac1.signal.onabort = () => trace.push("onabort");
    ac1.abort("timeout");
    ac1.abort("second-ignored");
    let threw = "";
    try { combined.throwIfAborted(); } catch (r) { threw = String(r); }

    const pre = AbortSignal.abort();
    const preAny = AbortSignal.any([ac2.signal, AbortSignal.abort("already")]);
    let illegal = "";
    try { new AbortSignal(); } catch (e) { illegal = e.name; }

    return {
      aborted1: ac1.signal.aborted,
      aborted2: ac2.signal.aborted,
      combinedAborted: combined.aborted,
      combinedReason: combined.reason,
      threw,
      trace,
      preName: pre.reason.name,
      preAnyAborted: preAny.aborted,
      preAnyReason: preAny.reason,
      illegal,
    };
  `);
  assert.equal(res.ok, true, res.error);
  assert.deepEqual(res.value, {
    aborted1: true,
    aborted2: false,
    combinedAborted: true,
    combinedReason: "timeout",
    threw: "timeout",
    trace: ["onabort", "once:abort"],
    preName: "AbortError",
    preAnyAborted: true,
    preAnyReason: "already",
    illegal: "TypeError",
  });
});

await test("6. queueMicrotask + console capture (zero stdout leakage) across MoonSandbox & Runtime", async () => {
  const origWrite = process.stdout.write;
  let leakedStdout = "";
  process.stdout.write = (chunk, ...rest) => {
    leakedStdout += String(chunk);
    return origWrite.call(process.stdout, chunk, ...rest);
  };
  try {
    // Classic MoonSandbox
    const engine = await createEngine();
    const sb = engine.createSandbox();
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

    // Code Mode Runtime
    const rt = Runtime.make();
    const r2 = await rt.execute(`
      const out = [];
      queueMicrotask(() => out.push("a"));
      await Promise.resolve();
      console.log("captured-in-runtime");
      return out;
    `);
    assert.equal(r2.ok, true);
    assert.deepEqual(r2.value, ["a"]);
    assert.deepEqual(r2.logs, ["captured-in-runtime"]);
  } finally {
    process.stdout.write = origWrite;
  }
  assert.equal(leakedStdout, "", "console.* inside VM must NEVER leak to host stdout");
});

await test("7. Zero ambient authority + sandbox limits enforced inside Web Globals", async () => {
  const engine = await createEngine();
  const sb = engine.createSandbox({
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
      crypto: typeof crypto,
    })`).value;
    for (const [k, v] of Object.entries(ambient)) {
      assert.equal(v, "undefined", `Ambient global '${k}' must not be exposed`);
    }

    // TextEncoder & btoa enforce sandbox array/string limits
    assert.throws(
      () => sb.eval(`new TextEncoder().encode("é".repeat(3000))`),
      (e) => e instanceof SandboxError,
    );
    assert.throws(
      () => sb.eval(`btoa("a".repeat(3500))`),
      (e) => e instanceof SandboxError,
    );
    // queueMicrotask enforces maxPendingPromises
    assert.throws(
      () => sb.eval(`for (let i = 0; i < 100; i++) queueMicrotask(() => {});`),
      (e) => e instanceof SandboxError && /Pending promise limit/i.test(e.message),
    );
  } finally {
    sb.destroy();
  }
});

await test("8. webGlobals: false opts out to bare ES2026 across all 3 surfaces", async () => {
  const checkExpr = `[
    typeof URL, typeof URLSearchParams,
    typeof TextEncoder, typeof TextDecoder,
    typeof atob, typeof btoa,
    typeof structuredClone,
    typeof AbortController, typeof AbortSignal,
    typeof queueMicrotask, typeof console,
  ]`;
  const allUndef = Array(11).fill("undefined");

  // MoonSandbox
  const engine = await createEngine();
  const sb = engine.createSandbox({ webGlobals: false });
  try {
    assert.deepEqual(sb.eval(checkExpr).value, allUndef);
  } finally {
    sb.destroy();
  }

  // Code Mode Runtime
  const rt = Runtime.make({ webGlobals: false });
  const r = await rt.execute(`return ${checkExpr};`);
  assert.equal(r.ok, true);
  assert.deepEqual(r.value, allUndef);

  // Resumable Sandbox (pause -> restore preserves webGlobals: false, and rejects mismatch!)
  const s1 = await Sandbox.start(
    `const a = ${checkExpr}; await tools.go(); return { a, b: ${checkExpr} };`,
    { namespaces: { tools: ["go"] }, webGlobals: false },
  );
  const pid = s1.pendingCalls[0].promiseId;
  const snap = s1.toBytes();
  s1.destroy();

  await assert.rejects(
    () => Sandbox.fromBytes(snap, { webGlobals: true }),
    (e) => e instanceof SandboxError && /webGlobals/i.test(e.message),
  );

  const s2 = await Sandbox.fromBytes(snap);
  s2.step([{ promiseId: pid, ok: true, value: 1 }]);
  assert.equal(s2.status, "completed");
  assert.deepEqual(s2.value.a, allUndef);
  assert.deepEqual(s2.value.b, allUndef);
  s2.destroy();
});

await test("9. TextDecoder streaming UTF-8 splits multi-byte chars & BOM across chunks and across MJSN v1 pause/resume", async () => {
  // Split UTF-8 BOM (EF BB BF) + "€" (E2 82 AC) + "🚀" (F0 9F 9A 80) across chunks
  const rt = Runtime.make();
  const r = await rt.execute(`
    const td = new TextDecoder("utf-8", { fatal: true });
    const a = td.decode(new Uint8Array([0xef, 0xbb]), { stream: true });
    const b = td.decode(new Uint8Array([0xbf, 0xe2, 0x82]), { stream: true });
    const c = td.decode(new Uint8Array([0xac, 0xf0, 0x9f]), { stream: true });
    const d = td.decode(new Uint8Array([0x9a, 0x80]));
    return [a, b, c, d].join("");
  `);
  assert.equal(r.ok, true, r.error);
  assert.equal(r.value, "€🚀");

  // Pause mid-character ("€" = E2 82 | AC) across cross-isolate MJSN v1 snapshot!
  const s1 = await Sandbox.start(
    `const td = new TextDecoder("utf-8", { fatal: true });
     const p1 = td.decode(new Uint8Array([0xe2, 0x82]), { stream: true });
     const lastByte = await tools.nextByte();
     const p2 = td.decode(new Uint8Array([lastByte]));
     return p1 + p2;`,
    { namespaces: { tools: ["nextByte"] } },
  );
  assert.equal(s1.status, "suspended");
  const pid = s1.pendingCalls[0].promiseId;
  const snap = s1.toBytes();
  s1.destroy();

  const s2 = await Sandbox.fromBytes(snap);
  s2.step([{ promiseId: pid, ok: true, value: 0xac }]);
  assert.equal(s2.status, "completed");
  assert.equal(s2.value, "€");
  s2.destroy();
});

await test("10. URL constructor and setters enforce sandbox maxStringLen cap", async () => {
  const engine = await createEngine();
  const sb = engine.createSandbox({ limits: { maxStringLen: 64 } });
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

console.log(`\nResults: ${passed} passed, ${failed} failed`);
if (failed > 0) process.exit(1);
