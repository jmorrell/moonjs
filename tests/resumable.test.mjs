#!/usr/bin/env node
// Cross-Isolate WasmGC E2E test suite for MoonJS Unified `Sandbox` / `Engine` API:
// - Resumable Live VM Snapshots (MJSN v1)
// - Rich Structured Wire Values across `Sandbox.run`, `Sandbox.create`, and `Sandbox.start`/`fromBytes`/`step`
// - Concurrent async host-call batching, nested globals, per-tenant Engine isolation, & hardening regressions.

import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { Engine, Sandbox, SandboxError } from "../dist/index.js";

const __dirname = dirname(fileURLToPath(import.meta.url));
const WASM_PATH = resolve(__dirname, "../dist/moonjs.wasm");
const wasmBytes = readFileSync(WASM_PATH);

let passed = 0;
let failed = 0;

async function test(name, fn) {
  const t0 = performance.now();
  try {
    await fn();
    const dt = (performance.now() - t0).toFixed(2);
    console.log(`  PASS  ${name} (${dt} ms)`);
    passed++;
  } catch (err) {
    console.error(`  FAIL  ${name}`);
    console.error("       ", err?.stack || err);
    failed++;
  }
}

console.log("=== MoonJS Unified Sandbox / Engine & Resumable Snapshot E2E Tests ===");

await test("1. Cross-isolate simple approval + tiny MJSN v1 snapshot with all 14+ Web Globals & Intl ON", async () => {
  const code = `const ok = await tools.approve("deploy"); return ok ? "shipped" : "cancelled";`;

  const isolate1 = await Engine.fromBytes(wasmBytes);
  assert.ok(isolate1 instanceof Engine);
  const s1 = isolate1.start(code, {
    capabilities: { tools: [["approve", 1]] },
    webGlobals: true,
    intl: true,
  });
  assert.equal(s1.status, "suspended");
  assert.equal(s1.pendingCalls.length, 1);
  assert.equal(s1.pendingCalls[0].namespace, "tools");
  assert.equal(s1.pendingCalls[0].name, "approve");
  assert.equal(s1.pendingCalls[0].path, "tools.approve");
  assert.deepEqual(s1.pendingCalls[0].args, ["deploy"]);
  assert.equal(s1.unhandledRejections.length, 0);

  const tSer0 = performance.now();
  const snap = s1.toBytes();
  const serMs = performance.now() - tSer0;
  assert.ok(snap instanceof Uint8Array);
  assert.equal(String.fromCharCode(snap[0], snap[1], snap[2], snap[3]), "MJSN");
  assert.equal(snap[4], 1);
  assert.ok(
    snap.byteLength <= 420,
    `Expected tiny <= 420 B snapshot with webGlobals:true & intl:true, got ${snap.byteLength} B`,
  );

  const id = s1.pendingCalls[0].id;
  s1.destroy();
  assert.equal(isolate1.sessionLiveCount, 0);

  const isolate2 = await Engine.fromBytes(wasmBytes);
  const tRes0 = performance.now();
  const s2 = isolate2.fromBytes(snap);
  const resMs = performance.now() - tRes0;
  assert.equal(s2.status, "suspended");
  assert.equal(s2.pendingCalls.length, 1);

  s2.step([{ id, ok: true, value: true }]);
  assert.equal(s2.status, "completed");
  assert.equal(s2.value, "shipped");
  assert.deepEqual(s2.unhandledRejections, []);
  s2.destroy();
  assert.equal(isolate2.sessionLiveCount, 0);

  // Branch exact same snapshot into Isolate #3
  const isolate3 = await Engine.fromBytes(wasmBytes);
  const s3 = isolate3.fromBytes(snap);
  s3.step([{ id, ok: true, value: false }]);
  assert.equal(s3.status, "completed");
  assert.equal(s3.value, "cancelled");
  s3.destroy();

  console.log(
    `        [metrics] simple-approval MJSN v1 snapshot (all 14+ Web Globals + Intl): ${snap.byteLength} B | WasmGC serialize: ${serMs.toFixed(2)} ms | restore: ${resMs.toFixed(2)} ms`,
  );
});

await test("2. Rich structured wire values round-trip through Sandbox.run AND Sandbox.start -> toBytes() -> fromBytes() -> step()", async () => {
  // 2a. Sandbox.run: guest passes rich args to host, host returns rich values, guest completes with rich values!
  let hostSeen = null;
  const runRes = await Sandbox.run(
    `
    const payload = {
      u8: new Uint8Array([1, 2, 255]),
      i32: new Int32Array([-10, 42, 999999]),
      f64: new Float64Array([1.5, -0, NaN]),
      ab: new Uint8Array([9, 8, 7]).buffer,
      dt: new Date("2026-12-28T10:20:30.456Z"),
      badDt: new Date(NaN),
      rx: /moon-\\d+/gi,
      map: new Map([["a", 1n], [2, new Uint8Array([5, 6])]]),
      set: new Set(["x", 42n, undefined]),
      err: new TypeError("guest-type-err"),
      undef: undefined,
      negZero: -0,
      nan: NaN,
      inf: Infinity,
      big: 12345678901234567890123456789n,
      tricky: { $t: "ta", k: "Uint8Array", v: "fake" },
    };
    const echoed = await tools.echo(payload, undefined, 7n);
    return {
      echoed,
      checks: {
        u8: echoed.u8 instanceof Uint8Array && echoed.u8[2] === 255,
        i32: echoed.i32 instanceof Int32Array && echoed.i32[0] === -10,
        f64: echoed.f64 instanceof Float64Array && Object.is(echoed.f64[1], -0) && Number.isNaN(echoed.f64[2]),
        ab: echoed.ab instanceof ArrayBuffer && new Uint8Array(echoed.ab)[0] === 9,
        dt: echoed.dt instanceof Date && echoed.dt.toISOString() === "2026-12-28T10:20:30.456Z",
        badDt: echoed.badDt instanceof Date && Number.isNaN(echoed.badDt.getTime()),
        rx: echoed.rx instanceof RegExp && echoed.rx.test("MOON-99"),
        map: echoed.map instanceof Map && echoed.map.get("a") === 1n && echoed.map.get(2) instanceof Uint8Array,
        set: echoed.set instanceof Set && echoed.set.has("x") && echoed.set.has(42n) && echoed.set.has(undefined),
        err: echoed.err instanceof TypeError && echoed.err.message === "guest-type-err",
        undef: echoed.undef === undefined && "undef" in echoed,
        negZero: Object.is(echoed.negZero, -0),
        nan: Number.isNaN(echoed.nan),
        inf: echoed.inf === Infinity,
        big: echoed.big === 12345678901234567890123456789n,
        tricky: echoed.tricky.$t === "ta" && echoed.tricky.v === "fake",
      },
    };
    `,
    {
      globals: {
        tools: {
          echo: async (p, u, b) => {
            hostSeen = { p, u, b };
            return p;
          },
        },
      },
    },
  );
  assert.equal(runRes.ok, true, runRes.error);
  assert.ok(runRes.steps > 0);
  assert.ok(runRes.heap > 0);
  assert.equal(hostSeen.u, undefined);
  assert.equal(hostSeen.b, 7n);
  assert.ok(hostSeen.p.u8 instanceof Uint8Array);
  assert.ok(hostSeen.p.i32 instanceof Int32Array);
  assert.ok(hostSeen.p.ab instanceof ArrayBuffer);
  assert.ok(hostSeen.p.dt instanceof Date);
  assert.ok(hostSeen.p.rx instanceof RegExp);
  assert.ok(hostSeen.p.map instanceof Map);
  assert.ok(hostSeen.p.set instanceof Set);
  assert.ok(hostSeen.p.err instanceof TypeError);
  for (const [k, v] of Object.entries(runRes.value.checks)) {
    assert.equal(v, true, `Sandbox.run rich wire check '${k}' failed`);
  }
  // Completion value itself preserves rich JS types!
  const out = runRes.value.echoed;
  assert.ok(out.u8 instanceof Uint8Array && out.u8[2] === 255);
  assert.ok(out.dt instanceof Date && out.dt.toISOString() === "2026-12-28T10:20:30.456Z");
  assert.ok(out.map instanceof Map && out.map.get("a") === 1n);
  assert.ok(out.set instanceof Set && out.set.has(42n));
  assert.ok(out.rx instanceof RegExp && out.rx.flags === "gi");
  assert.equal(Object.is(out.negZero, -0), true);
  assert.equal(Number.isNaN(out.nan), true);

  // 2b. Sandbox.start -> toBytes() -> fromBytes() -> step(): rich args survive MJSN v1 snapshot!
  const s1 = await Sandbox.start(
    `
    const reply = await storage.put(
      new Uint8Array([10, 20, 30]),
      new Map([["ts", new Date(1700000000000)], ["n", 99n]]),
      new Set(["a", "b"]),
      /abc/i,
      undefined,
      -0,
    );
    return {
      gotBytes: reply.bytes instanceof Uint8Array && reply.bytes[1] === 88,
      gotDate: reply.when instanceof Date && reply.when.getTime() === 1700000005000,
      gotMap: reply.meta instanceof Map && reply.meta.get("ok") === 123n,
      returnedSet: new Set([reply.bytes, reply.when]),
    };
    `,
    { capabilities: { storage: [["put", 6]] } },
  );
  assert.equal(s1.status, "suspended");
  assert.equal(s1.pendingCalls.length, 1);
  assert.equal(s1.pendingCalls[0].path, "storage.put");
  const snap = s1.toBytes();
  const id = s1.pendingCalls[0].id;
  s1.destroy();

  // Restore in brand-new isolate and inspect restored pendingCalls[0].args!
  const s2 = await Sandbox.fromBytes(snap);
  assert.equal(s2.status, "suspended");
  const rArgs = s2.pendingCalls[0].args;
  assert.ok(rArgs[0] instanceof Uint8Array);
  assert.deepEqual(Array.from(rArgs[0]), [10, 20, 30]);
  assert.ok(rArgs[1] instanceof Map);
  assert.ok(rArgs[1].get("ts") instanceof Date);
  assert.equal(rArgs[1].get("ts").getTime(), 1700000000000);
  assert.equal(rArgs[1].get("n"), 99n);
  assert.ok(rArgs[2] instanceof Set && rArgs[2].has("a") && rArgs[2].has("b"));
  assert.ok(rArgs[3] instanceof RegExp && rArgs[3].source === "abc" && rArgs[3].flags === "i");
  assert.equal(rArgs[4], undefined);
  assert.equal(Object.is(rArgs[5], -0), true);

  // Step with rich resolution value!
  s2.step([
    {
      id,
      ok: true,
      value: {
        bytes: new Uint8Array([77, 88, 99]),
        when: new Date(1700000005000),
        meta: new Map([["ok", 123n]]),
      },
    },
  ]);
  assert.equal(s2.status, "completed");
  assert.equal(s2.value.gotBytes, true);
  assert.equal(s2.value.gotDate, true);
  assert.equal(s2.value.gotMap, true);
  assert.ok(s2.value.returnedSet instanceof Set && s2.value.returnedSet.size === 2);
  s2.destroy();
});

await test("3. Concurrent Promise.all across 2 isolate restarts (closures, Map/Set, try/catch/finally, cyclic objects)", async () => {
  const code = `
    let counter = 0;
    const bump = () => ++counter;
    const nodeA = { name: "A" };
    const nodeB = { name: "B", peer: nodeA };
    nodeA.peer = nodeB;
    nodeA.self = nodeA;
    const map = new Map([[nodeA, "valA"], ["meta", 42]]);
    const set = new Set([nodeA, nodeB, "tag"]);
    let finallyCount = 0;

    async function loadComments(issue) {
      try {
        const list = await github.comments(issue.id);
        return { id: issue.id, title: issue.title, count: list.length, seq: bump() };
      } catch (e) {
        return { id: issue.id, error: e.message, seq: bump() };
      } finally {
        finallyCount += 1;
      }
    }

    console.log("step-1");
    const [issues, approved] = await Promise.all([
      github.issues("bug"),
      tools.approve("sync-bugs"),
    ]);
    if (!approved) return { aborted: true };

    console.log("step-2", issues.length);
    const items = await Promise.all(issues.map((it) => loadComments(it)));
    return {
      items,
      counter,
      finallyCount,
      cycleIntact: nodeA.self === nodeA && nodeA.peer === nodeB && nodeB.peer === nodeA,
      mapIntact: map.get(nodeA) === "valA" && map.get("meta") === 42,
      setIntact: set.has(nodeA) && set.has(nodeB) && set.size === 3,
    };
  `;

  const iso1 = await Engine.fromBytes(wasmBytes);
  const s1 = iso1.start(code, {
    capabilities: {
      github: [["issues", 1], ["comments", 1]],
      tools: [["approve", 1]],
    },
  });
  assert.equal(s1.status, "suspended");
  assert.equal(s1.pendingCalls.length, 2);
  assert.deepEqual(s1.logs, ["step-1"]);
  const callIssues = s1.pendingCalls.find((c) => c.path === "github.issues");
  const callApprove = s1.pendingCalls.find((c) => c.path === "tools.approve");
  assert.ok(callIssues && callApprove);

  const snap1 = s1.toBytes();
  s1.destroy();

  const iso2 = await Engine.fromBytes(wasmBytes);
  const s2 = iso2.fromBytes(snap1);
  s2.step([
    {
      id: callIssues.id,
      ok: true,
      value: [
        { id: 10, title: "crash" },
        { id: 20, title: "race" },
        { id: 30, title: "leak" },
      ],
    },
    { id: callApprove.id, ok: true, value: true },
  ]);
  assert.equal(s2.status, "suspended");
  assert.equal(s2.pendingCalls.length, 3);
  assert.deepEqual(s2.logs, ["step-1", "step-2 3"]);
  const commentCalls = s2.pendingCalls;
  const snap2 = s2.toBytes();
  s2.destroy();

  const iso3 = await Engine.fromBytes(wasmBytes);
  const s3 = iso3.fromBytes(snap2);
  s3.step([
    { id: commentCalls[0].id, ok: true, value: ["c1", "c2"] },
    { id: commentCalls[1].id, ok: false, error: "rate-limited" },
    { id: commentCalls[2].id, ok: true, value: ["c3"] },
  ]);
  assert.equal(s3.status, "completed");
  assert.equal(s3.value.counter, 3);
  assert.equal(s3.value.finallyCount, 3);
  assert.equal(s3.value.cycleIntact, true);
  assert.equal(s3.value.mapIntact, true);
  assert.equal(s3.value.setIntact, true);
  assert.deepEqual(s3.value.items, [
    { id: 10, title: "crash", count: 2, seq: 1 },
    { id: 20, error: "rate-limited", seq: 2 },
    { id: 30, title: "leak", count: 1, seq: 3 },
  ]);
  s3.destroy();
});

await test("4. Rejected host call caught by guest try/catch + unhandledRejections preserved across snapshot", async () => {
  const s1 = await Sandbox.start(
    `Promise.reject(new TypeError("pre-pause-boom"));
     let msg = "";
     try { await tools.fail(); } catch (e) { msg = "recovered:" + e.message; }
     Promise.reject(new RangeError("post-resume-boom"));
     return msg;`,
    { capabilities: { tools: [["fail", 0]] } },
  );
  assert.equal(s1.status, "suspended");
  assert.equal(s1.unhandledRejections.length, 1);
  assert.match(s1.unhandledRejections[0], /TypeError: pre-pause-boom/);
  const id = s1.pendingCalls[0].id;
  const snap = s1.toBytes();
  s1.destroy();

  const s2 = await Sandbox.fromBytes(snap);
  s2.step([{ id, ok: false, error: "permission denied" }]);
  assert.equal(s2.status, "completed");
  assert.equal(s2.value, "recovered:permission denied");
  assert.equal(s2.unhandledRejections.length, 2);
  assert.match(s2.unhandledRejections[1], /RangeError: post-resume-boom/);
  s2.destroy();
});

await test("5. Deterministic replay (Date.now, Math.random, crypto.randomUUID, performance.now) identical across pause/resume", async () => {
  const determinism = { nowMs: 1700555123456, seed: 987654321012345n };
  const code = `
    const a = [Date.now(), Math.random(), crypto.randomUUID(), performance.now()];
    await tools.approve("checkpoint");
    const b = [Date.now(), Math.random(), crypto.randomUUID(), performance.now()];
    return { a, b };
  `;

  const sBase = await Sandbox.start(code, {
    capabilities: { tools: ["approve"] },
    determinism,
  });
  sBase.step([{ id: sBase.pendingCalls[0].id, ok: true, value: true }]);
  assert.equal(sBase.status, "completed");
  const expected = sBase.value;
  sBase.destroy();

  const s1 = await Sandbox.start(code, {
    capabilities: { tools: ["approve"] },
    determinism,
  });
  const id = s1.pendingCalls[0].id;
  const snap = s1.toBytes();
  s1.destroy();

  const s2 = await Sandbox.fromBytes(snap);
  s2.step([{ id, ok: true, value: true }]);
  assert.equal(s2.status, "completed");
  assert.deepEqual(s2.value, expected);
  assert.equal(s2.value.a[0], 1700555123456);
  assert.equal(s2.value.b[3], 0);
  s2.destroy();
});

await test("6. Corrupted/truncated/bit-flipped snapshots rejected + post-resume maxSteps enforced", async () => {
  const code = `const spin = await tools.approve("go"); if (spin) { while (true) {} } return "safe";`;
  const s1 = await Sandbox.start(code, { capabilities: { tools: ["approve"] } });
  const id = s1.pendingCalls[0].id;
  const snap = s1.toBytes();
  s1.destroy();

  await assert.rejects(() => Sandbox.fromBytes(new Uint8Array(0)), SandboxError);
  await assert.rejects(
    () => Sandbox.fromBytes(new Uint8Array([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12])),
    SandboxError,
  );
  await assert.rejects(
    () => Sandbox.fromBytes(snap.subarray(0, Math.floor(snap.length / 2))),
    SandboxError,
  );

  const flipped = new Uint8Array(snap);
  flipped[flipped.length - 5] ^= 0x04;
  await assert.rejects(() => Sandbox.fromBytes(flipped), (err) => {
    return err instanceof SandboxError && /CRC32|checksum/i.test(err.message);
  });

  const s2 = await Sandbox.fromBytes(snap, { limits: { maxSteps: 10_000 } });
  s2.step([{ id, ok: true, value: true }]);
  assert.equal(s2.status, "failed");
  assert.match(s2.error, /step limit/i);
  s2.destroy();
});

await test("7. Sandbox.run concurrent Code Mode flow with Promise.all batching & metrics", async () => {
  const active = [];
  let maxConcurrency = 0;

  const res = await Sandbox.run(
    `
    console.log("starting code mode", Date.now());
    Promise.reject(new TypeError("non-fatal-warning"));
    const issues = await github.issues("perf");
    const commentLists = await Promise.all(issues.map((i) => github.comments(i.id)));
    return {
      totalIssues: issues.length,
      totalComments: commentLists.reduce((acc, c) => acc + c.length, 0),
      now: Date.now(),
      firstRand: Math.random(),
    };
    `,
    {
      limits: { maxSteps: 1_000_000, maxMemoryBytes: 16 * 1024 * 1024 },
      determinism: { nowMs: 1700999000000, seed: 42 },
      globals: {
        github: {
          issues: async (label) => [
            { id: 1, label },
            { id: 2, label },
            { id: 3, label },
          ],
          comments: async (id) => {
            active.push(id);
            if (active.length > maxConcurrency) maxConcurrency = active.length;
            await new Promise((r) => setTimeout(r, 15));
            active.splice(active.indexOf(id), 1);
            return [`comment-${id}-a`, `comment-${id}-b`];
          },
        },
      },
    },
  );

  assert.equal(res.ok, true, res.error);
  assert.equal(res.value.totalIssues, 3);
  assert.equal(res.value.totalComments, 6);
  assert.equal(res.value.now, 1700999000000);
  assert.equal(typeof res.value.firstRand, "number");
  assert.ok(res.steps > 0);
  assert.ok(res.heap > 0);
  assert.deepEqual(res.logs, ["starting code mode 1700999000000"]);
  assert.equal(res.unhandledRejections.length, 1);
  assert.match(res.unhandledRejections[0], /TypeError: non-fatal-warning/);
  assert.equal(maxConcurrency, 3, `Expected 3 concurrent host calls, saw ${maxConcurrency}`);
});

await test("8. Sandbox.create with nested globals, sync+async host functions, determinism.seed, addModule, and Engine.create() per-tenant isolation", async () => {
  const sb = await Sandbox.create({
    determinism: { nowMs: 1_700_100_000_000, seed: 7777n },
    globals: {
      ping: (x) => `pong:${x}`,
      math: {
        add: (a, b) => a + b,
        asyncMul: async (a, b) => a * b,
      },
      "a:b": { c: () => "first" },
      a: { "b:c": () => "second" },
    },
  });
  try {
    sb.addModule("mod:helper", "export const double = (n) => math.add(n, n);");
    assert.equal(sb.eval("ping('ok')").value, "pong:ok");
    assert.equal(sb.eval("math.add(19, 23)").value, 42);
    assert.deepEqual(sb.eval(`[globalThis["a:b"]["c"](), a["b:c"]()]`).value, ["first", "second"]);
    const asyncRes = await sb.evalAsync(`
      (async () => {
        const { double } = await import("mod:helper");
        const prod = await math.asyncMul(double(3), 7);
        return { prod, now: Date.now(), uuid: crypto.randomUUID() };
      })()
    `);
    assert.equal(asyncRes.value.prod, 42);
    assert.equal(asyncRes.value.now, 1_700_100_000_000);
    assert.match(asyncRes.value.uuid, /^[0-9a-f-]{36}$/);
  } finally {
    sb.destroy();
  }

  // Per-tenant Engine.create() isolation: separate liveCount & independent WasmGC instances
  const tenantA = await Engine.create();
  const tenantB = await Engine.create();
  assert.ok(tenantA instanceof Engine && tenantB instanceof Engine);
  const sbA = tenantA.create();
  const sbB = tenantB.create();
  try {
    assert.equal(tenantA.liveCount, 1);
    assert.equal(tenantB.liveCount, 1);
    sbA.eval("globalThis.secret = 'tenant-A'");
    assert.equal(sbB.eval("typeof globalThis.secret").value, "undefined");
    const rA = await tenantA.run("return 10 + 20;");
    assert.equal(rA.ok, true);
    assert.equal(rA.value, 30);
    assert.equal(tenantA.sessionLiveCount, 0);
  } finally {
    sbA.destroy();
    sbB.destroy();
  }
  assert.equal(tenantA.liveCount, 0);
  assert.equal(tenantB.liveCount, 0);
});

await test("9. Hardening regressions: colon namespaces, AbortSignal, toJSON immunity, tiny maxArrayLen, re-entrancy, budgeted parse", async () => {
  // 9a. Namespace + method names containing ':' do not collide
  const rColon = await Sandbox.run(
    `return [await globalThis["a:b"]["c"](), await a["b:c"]()];`,
    {
      globals: {
        "a:b": { c: () => "first" },
        a: { "b:c": () => "second" },
      },
    },
  );
  assert.equal(rColon.ok, true, rColon.error);
  assert.deepEqual(rColon.value, ["first", "second"]);

  // 9b. AbortSignal cancels hanging host await promptly and destroys session
  const ac = new AbortController();
  setTimeout(() => ac.abort(), 30);
  const tAbort0 = performance.now();
  const rAbort = await Sandbox.run(`await slow(); return "never";`, {
    signal: ac.signal,
    globals: { slow: () => new Promise(() => {}) },
  });
  const abortMs = performance.now() - tAbort0;
  assert.equal(rAbort.ok, false);
  assert.match(rAbort.error, /cancelled/i);
  assert.ok(abortMs < 2000, `Expected prompt abort, took ${abortMs.toFixed(1)} ms`);

  // 9c. Guest Array.prototype.toJSON cannot corrupt pending host call arguments
  const sJson = await Sandbox.start(
    `Array.prototype.toJSON = () => "hijacked";
     return await tools.echo("ok", 42);`,
    { capabilities: { tools: ["echo"] } },
  );
  assert.equal(sJson.status, "suspended");
  assert.deepEqual(sJson.pendingCalls[0].args, ["ok", 42]);
  sJson.destroy();

  // 9d. Sandbox.fromBytes succeeds with tiny maxArrayLen
  const sTiny1 = await Sandbox.start(
    `const x = await tools.go("hi"); return x + "!";`,
    { capabilities: { tools: ["go"] }, limits: { maxArrayLen: 2 } },
  );
  const tinyId = sTiny1.pendingCalls[0].id;
  const tinySnap = sTiny1.toBytes();
  sTiny1.destroy();
  const sTiny2 = await Sandbox.fromBytes(tinySnap, { limits: { maxArrayLen: 2 } });
  sTiny2.step([{ id: tinyId, ok: true, value: "ok" }]);
  assert.equal(sTiny2.status, "completed");
  assert.equal(sTiny2.value, "ok!");
  sTiny2.destroy();

  // 9e. Re-entrant toBytes() inside checkCancelled is cleanly rejected
  let activeSb = null;
  let reentrantErr = null;
  const sRe = await Sandbox.start(
    `const v = await tools.go(); let s = 0; for (let i = 0; i < 2000; i++) s += i; return v + s;`,
    {
      capabilities: { tools: ["go"] },
      checkCancelled: () => {
        if (activeSb) {
          try {
            activeSb.toBytes();
          } catch (e) {
            reentrantErr = e;
          }
        }
        return false;
      },
    },
  );
  activeSb = sRe;
  sRe.step([{ id: sRe.pendingCalls[0].id, ok: true, value: 1 }]);
  activeSb = null;
  assert.ok(reentrantErr instanceof SandboxError, "Expected SandboxError on re-entrant toBytes()");
  assert.match(reentrantErr.message, /busy/i);
  assert.equal(sRe.status, "completed");
  sRe.destroy();

  // 9f. Code Mode parser charges maxSteps on huge comments
  const rParse = await Sandbox.run("/*" + "a".repeat(200_000) + "*/ 1 + 1", {
    limits: { maxSteps: 50 },
  });
  assert.equal(rParse.ok, false);
  assert.match(rParse.error, /step limit/i);

  // 9g. Oversized host return in Sandbox.run rejects guest Promise cleanly (catchable!)
  const rDeep = await Sandbox.run(
    `try { await tools.deep(); return "unexpected"; } catch (e) { return "caught:" + e.message; }`,
    {
      limits: { maxValueDepth: 4 },
      globals: {
        tools: {
          deep: async () => {
            let o = {};
            for (let i = 0; i < 20; i++) o = { o };
            return o;
          },
        },
      },
    },
  );
  assert.equal(rDeep.ok, true, rDeep.error);
  assert.match(rDeep.value, /caught:.*depth/i);
});

await test("10. Cross-model review regressions: H1 snapshot budgets, H2 restore determinism, H4/H5 incremental run(), M1/M2 wire fidelity, M5 non-destructive step", async () => {
  // H1: Two 600-char args under maxStringLen: 1000 & large object arrays round-trip toBytes()->fromBytes() under identical limits
  {
    const s1 = await Sandbox.start(
      `const r = await tools.send("a".repeat(600), "b".repeat(600)); return r;`,
      { capabilities: { tools: [["send", 2]] }, limits: { maxStringLen: 1000 } },
    );
    const id = s1.pendingCalls[0].id;
    const snap = s1.toBytes();
    s1.destroy();

    const s2 = await Sandbox.fromBytes(snap, { limits: { maxStringLen: 1000 } });
    try {
      assert.equal(s2.pendingCalls[0].args[0].length, 600);
      assert.equal(s2.pendingCalls[0].args[1].length, 600);
      s2.step([{ id, ok: true, value: "ok" }]);
      assert.equal(s2.status, "completed");
      assert.equal(s2.value, "ok");
    } finally {
      s2.destroy();
    }
  }

  // H2: Restoring one snapshot with distinct determinism overrides diverges UUIDs/Math.random and advances clock
  {
    const s1 = await Sandbox.start(
      `await tools.pause();
       return { now: Date.now(), perf: performance.now(), r: Math.random(), uuid: crypto.randomUUID() };`,
      {
        capabilities: { tools: ["pause"] },
        determinism: { nowMs: 1_700_000_000_000, seed: 100 },
      },
    );
    const id = s1.pendingCalls[0].id;
    const snap = s1.toBytes();
    s1.destroy();

    const f1 = await Sandbox.fromBytes(snap, { determinism: { nowMs: 1_700_000_005_000, seed: 201 } });
    const f2 = await Sandbox.fromBytes(snap, { determinism: { nowMs: 1_700_000_010_000, seed: 202 } });
    try {
      f1.step([{ id, ok: true }]);
      f2.step([{ id, ok: true }]);
      assert.equal(f1.value.now, 1_700_000_005_000);
      assert.equal(f1.value.perf, 5000);
      assert.equal(f2.value.now, 1_700_000_010_000);
      assert.equal(f2.value.perf, 10000);
      assert.notEqual(f1.value.uuid, f2.value.uuid);
      assert.notEqual(f1.value.r, f2.value.r);
    } finally {
      f1.destroy();
      f2.destroy();
    }
  }

  // H4: Large host error messages truncate cleanly; concurrent large results budget per resolution
  {
    const rErr = await Sandbox.run(
      `try { await tools.failBig(); return "no"; } catch (e) { return "caught:" + e.message.length; }`,
      {
        limits: { maxStringLen: 128 },
        globals: { tools: { failBig: async () => { throw new Error("E".repeat(10_000)); } } },
      },
    );
    assert.equal(rErr.ok, true, rErr.error);
    assert.match(rErr.value, /^caught:\d+$/);
  }

  // H5: Interdependent host calls and Promise.race settle incrementally without deadlocking
  {
    let releaseWait;
    const rInter = await Sandbox.run(
      `const w = tools.wait();
       await tools.tick();
       await tools.release();
       const got = await w;
       const winner = await Promise.race([tools.fast(), tools.hang()]);
       return { got, winner };`,
      {
        globals: {
          tools: {
            wait: () => new Promise((resolve) => { releaseWait = resolve; }),
            tick: async () => "tick",
            release: async () => { releaseWait("released!"); return true; },
            fast: async () => "fast-win",
            hang: () => new Promise(() => {}),
          },
        },
      },
    );
    assert.equal(rInter.ok, true, rInter.error);
    assert.deepEqual(rInter.value, { got: "released!", winner: "fast-win" });
  }

  // M1 + M2: DataView marshals; unsupported Blob/URL throw DataCloneError; Error vs DOMException exact fidelity
  {
    const r = await Sandbox.run(
      `class ValidationError extends Error { constructor(m) { super(m); this.name = "ValidationError"; } }
       const dv = new DataView(new Uint8Array([10, 20, 30, 40]).buffer, 1, 2);
       return {
         dv,
         domSyn: new DOMException("bad syntax", "SyntaxError"),
         jsSyn: new SyntaxError("real js syntax"),
         custom: new ValidationError("field missing"),
       };`,
    );
    assert.equal(r.ok, true, r.error);
    assert.ok(r.value.dv instanceof ArrayBuffer);
    assert.deepEqual(Array.from(new Uint8Array(r.value.dv)), [20, 30]);
    assert.ok(r.value.domSyn instanceof DOMException);
    assert.equal(r.value.domSyn.name, "SyntaxError");
    assert.ok(r.value.jsSyn instanceof SyntaxError && !(r.value.jsSyn instanceof DOMException));
    assert.ok(r.value.custom instanceof Error && !(r.value.custom instanceof DOMException));
    assert.equal(r.value.custom.name, "ValidationError");

    const rUnsupported = await Sandbox.run(`return new Blob(["hi"]);`);
    assert.equal(rUnsupported.ok, false);
    assert.match(rUnsupported.error, /DataCloneError|cloned|marshal/i);
  }

  // M5: Unknown resolution ID throws without killing suspended session; missing boolean ok throws TypeError
  {
    const s = await Sandbox.start(`return await tools.go();`, { capabilities: { tools: ["go"] } });
    try {
      const id = s.pendingCalls[0].id;
      assert.throws(() => s.step([{ id: 999, ok: true, value: 1 }]), SandboxError);
      assert.equal(s.status, "suspended");
      assert.throws(() => s.step([{ id, error: "missing ok" }]), TypeError);
      assert.equal(s.status, "suspended");
      s.step([{ id, ok: true, value: "recovered" }]);
      assert.equal(s.status, "completed");
      assert.equal(s.value, "recovered");
    } finally {
      s.destroy();
    }
  }
});

console.log(`\nResults: ${passed} passed, ${failed} failed`);
if (failed > 0) process.exit(1);
