#!/usr/bin/env node
// Cross-Isolate WasmGC E2E test suite for MoonJS Resumable Live VM Snapshots (MJSN v1)
// + First-Class "Code Mode" Concurrent Async Host-Call Batching, Web Globals & Intl.

import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { MoonEngine, Runtime, Sandbox, SandboxError } from "../dist/index.js";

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

console.log("=== MoonJS Cross-Isolate WasmGC Resumable Sandbox E2E Tests ===");

// ----------------------------------------------------------------------------
// Test 1: Simple approval — true cross-isolate pause -> serialize -> destroy #1
//         -> restore in brand-new WasmGC isolate #2 -> complete
//         Explicitly asserts paused snapshot byte size stays tiny (<= 500 B)
//         even with default webGlobals: true AND intl: true!
// ----------------------------------------------------------------------------
await test("1. Cross-isolate simple approval + tiny MJSN v1 snapshot with webGlobals:true & intl:true", async () => {
  const code = `const ok = await tools.approve("deploy"); return ok ? "shipped" : "cancelled";`;

  // Isolate #1 (independent WebAssembly.Instance)
  const isolate1 = await MoonEngine.fromBytes(wasmBytes);
  const s1 = await Sandbox.start(code, {
    engine: isolate1,
    namespaces: { tools: [["approve", 1]] },
    webGlobals: true,
    intl: true,
  });
  assert.equal(s1.status, "suspended");
  assert.equal(s1.pendingCalls.length, 1);
  assert.equal(s1.pendingCalls[0].namespace, "tools");
  assert.equal(s1.pendingCalls[0].name, "approve");
  assert.deepEqual(s1.pendingCalls[0].args, ["deploy"]);
  assert.equal(s1.unhandledRejections.length, 0);

  const tSer0 = performance.now();
  const snap = s1.toBytes();
  const serMs = performance.now() - tSer0;
  assert.ok(snap instanceof Uint8Array);
  assert.equal(String.fromCharCode(snap[0], snap[1], snap[2], snap[3]), "MJSN");
  assert.equal(snap[4], 1);
  assert.ok(
    snap.byteLength <= 500,
    `Expected tiny <= 500 B snapshot with webGlobals:true & intl:true, got ${snap.byteLength} B`,
  );

  // Completely destroy isolate #1's session
  const pid = s1.pendingCalls[0].promiseId;
  s1.destroy();
  assert.equal(isolate1.sessionLiveCount, 0);

  // Brand-new WasmGC Isolate #2 (ZERO shared memory/globals with Isolate #1!)
  const isolate2 = await MoonEngine.fromBytes(wasmBytes);
  const tRes0 = performance.now();
  const s2 = await Sandbox.fromBytes(snap, { engine: isolate2 });
  const resMs = performance.now() - tRes0;
  assert.equal(s2.status, "suspended");
  assert.equal(s2.pendingCalls.length, 1);

  s2.step([{ promiseId: pid, ok: true, value: true }]);
  assert.equal(s2.status, "completed");
  assert.equal(s2.value, "shipped");
  assert.deepEqual(s2.unhandledRejections, []);
  s2.destroy();
  assert.equal(isolate2.sessionLiveCount, 0);

  // Branch the exact same snapshot into Isolate #3 with ok=false -> "cancelled"
  const isolate3 = await MoonEngine.fromBytes(wasmBytes);
  const s3 = await Sandbox.fromBytes(snap, { engine: isolate3 });
  s3.step([{ promiseId: pid, ok: true, value: false }]);
  assert.equal(s3.status, "completed");
  assert.equal(s3.value, "cancelled");
  s3.destroy();

  console.log(
    `        [metrics] simple-approval MJSN v1 snapshot (webGlobals:true, intl:true): ${snap.byteLength} B | WasmGC serialize: ${serMs.toFixed(2)} ms | restore: ${resMs.toFixed(2)} ms`,
  );
});

// ----------------------------------------------------------------------------
// Test 2: Concurrent Promise.all pausing TWICE across TWO separate isolate restarts
//         with closures, Map/Set, try/catch/finally, and cyclic objects intact
// ----------------------------------------------------------------------------
await test("2. Concurrent Promise.all across 2 isolate restarts (closures, Map/Set, try/catch/finally, cyclic objects)", async () => {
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

  const iso1 = await MoonEngine.fromBytes(wasmBytes);
  const s1 = await Sandbox.start(code, {
    engine: iso1,
    namespaces: {
      github: [["issues", 1], ["comments", 1]],
      tools: [["approve", 1]],
    },
  });
  assert.equal(s1.status, "suspended");
  assert.equal(s1.pendingCalls.length, 2);
  assert.deepEqual(s1.logs, ["step-1"]);
  const callIssues = s1.pendingCalls.find((c) => c.namespace === "github" && c.name === "issues");
  const callApprove = s1.pendingCalls.find((c) => c.namespace === "tools" && c.name === "approve");
  assert.ok(callIssues && callApprove);
  assert.deepEqual(callIssues.args, ["bug"]);
  assert.deepEqual(callApprove.args, ["sync-bugs"]);

  const snap1 = s1.toBytes();
  s1.destroy();

  const iso2 = await MoonEngine.fromBytes(wasmBytes);
  const s2 = await Sandbox.fromBytes(snap1, { engine: iso2 });
  s2.step([
    {
      promiseId: callIssues.promiseId,
      ok: true,
      value: [
        { id: 10, title: "crash" },
        { id: 20, title: "race" },
        { id: 30, title: "leak" },
      ],
    },
    { promiseId: callApprove.promiseId, ok: true, value: true },
  ]);
  assert.equal(s2.status, "suspended");
  assert.equal(s2.pendingCalls.length, 3);
  assert.deepEqual(s2.logs, ["step-1", "step-2 3"]);
  assert.deepEqual(
    s2.pendingCalls.map((c) => c.args[0]),
    [10, 20, 30],
  );
  const commentCalls = s2.pendingCalls;
  const snap2 = s2.toBytes();
  s2.destroy();

  const iso3 = await MoonEngine.fromBytes(wasmBytes);
  const s3 = await Sandbox.fromBytes(snap2, { engine: iso3 });
  s3.step([
    { promiseId: commentCalls[0].promiseId, ok: true, value: ["c1", "c2"] },
    { promiseId: commentCalls[1].promiseId, ok: false, error: "rate-limited" },
    { promiseId: commentCalls[2].promiseId, ok: true, value: ["c3"] },
  ]);
  assert.equal(s3.status, "completed");
  assert.deepEqual(s3.logs, ["step-1", "step-2 3"]);
  assert.deepEqual(s3.unhandledRejections, []);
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

  console.log(
    `        [metrics] 2-hop Promise.all snapshots: snap1=${snap1.byteLength} B, snap2=${snap2.byteLength} B`,
  );
});

// ----------------------------------------------------------------------------
// Test 3: Rejected host call caught by guest try/catch across snapshot boundary
// ----------------------------------------------------------------------------
await test("3. Rejected host call caught by guest try/catch across snapshot boundary", async () => {
  const code = `try { await tools.fail(); return "bad"; } catch (e) { return "recovered:" + e.message; }`;

  const iso1 = await MoonEngine.fromBytes(wasmBytes);
  const s1 = await Sandbox.start(code, {
    engine: iso1,
    namespaces: { tools: [["fail", 0]] },
  });
  assert.equal(s1.status, "suspended");
  const pid = s1.pendingCalls[0].promiseId;
  const snap = s1.toBytes();
  s1.destroy();

  const iso2 = await MoonEngine.fromBytes(wasmBytes);
  const s2 = await Sandbox.fromBytes(snap, { engine: iso2 });
  s2.step([{ promiseId: pid, ok: false, error: "permission denied" }]);
  assert.equal(s2.status, "completed");
  assert.equal(s2.value, "recovered:permission denied");
  assert.deepEqual(s2.unhandledRejections, []);
  s2.destroy();
});

// ----------------------------------------------------------------------------
// Test 4: unhandledRejections reported without flipping ok:true, AND preserved across pause/resume
// ----------------------------------------------------------------------------
await test("4. unhandledRejections preserved across pause/resume without flipping ok:true", async () => {
  const code = `
    Promise.reject(new TypeError("pre-pause-boom"));
    const handled = Promise.reject(new Error("silenced"));
    handled.catch(() => {});
    const ok = await tools.approve("ship");
    Promise.reject(new RangeError("post-resume-boom"));
    return ok ? "shipped" : "no";
  `;

  const iso1 = await MoonEngine.fromBytes(wasmBytes);
  const s1 = await Sandbox.start(code, {
    engine: iso1,
    namespaces: { tools: [["approve", 1]] },
  });
  assert.equal(s1.status, "suspended");
  assert.equal(s1.unhandledRejections.length, 1);
  assert.match(s1.unhandledRejections[0], /TypeError: pre-pause-boom/);
  const pid = s1.pendingCalls[0].promiseId;
  const snap = s1.toBytes();
  s1.destroy();

  const iso2 = await MoonEngine.fromBytes(wasmBytes);
  const s2 = await Sandbox.fromBytes(snap, { engine: iso2 });
  s2.step([{ promiseId: pid, ok: true, value: true }]);
  assert.equal(s2.status, "completed");
  assert.equal(s2.value, "shipped");
  assert.equal(s2.unhandledRejections.length, 2);
  assert.match(s2.unhandledRejections[0], /TypeError: pre-pause-boom/);
  assert.match(s2.unhandledRejections[1], /RangeError: post-resume-boom/);
  s2.destroy();
});

// ----------------------------------------------------------------------------
// Test 5: Deterministic replay (determinism: { nowMs, seed }) identical across pause/resume
// ----------------------------------------------------------------------------
await test("5. Deterministic replay (Date.now & Math.random) identical across pause/resume", async () => {
  const determinism = { nowMs: 1700555123456, seed: 987654321012345n };
  const code = `
    const a = [Date.now(), Math.random(), Math.random()];
    await tools.approve("checkpoint");
    const b = [Date.now(), Math.random(), Math.random()];
    return { a, b };
  `;

  const sBase = await Sandbox.start(code, {
    namespaces: { tools: ["approve"] },
    determinism,
  });
  sBase.step([{ promiseId: sBase.pendingCalls[0].promiseId, ok: true, value: true }]);
  assert.equal(sBase.status, "completed");
  const expected = sBase.value;
  sBase.destroy();

  const s1 = await Sandbox.start(code, {
    namespaces: { tools: ["approve"] },
    determinism,
  });
  const pid = s1.pendingCalls[0].promiseId;
  const snap = s1.toBytes();
  s1.destroy();

  const s2 = await Sandbox.fromBytes(snap);
  s2.step([{ promiseId: pid, ok: true, value: true }]);
  assert.equal(s2.status, "completed");
  assert.deepEqual(s2.value, expected);
  assert.equal(s2.value.a[0], 1700555123456);
  assert.equal(s2.value.b[0], 1700555123456);
  s2.destroy();
});

// ----------------------------------------------------------------------------
// Test 6: Corrupted/truncated/bit-flipped snapshot cleanly rejected (zero trap)
//         + while(true){} after resume cleanly stopped by maxSteps
// ----------------------------------------------------------------------------
await test("6. Corrupted/truncated/bit-flipped snapshots cleanly rejected + post-resume maxSteps enforced", async () => {
  const code = `const spin = await tools.approve("go"); if (spin) { while (true) {} } return "safe";`;
  const s1 = await Sandbox.start(code, { namespaces: { tools: ["approve"] } });
  const pid = s1.pendingCalls[0].promiseId;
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

  const s2 = await Sandbox.fromBytes(snap, { maxSteps: 10_000 });
  s2.step([{ promiseId: pid, ok: true, value: true }]);
  assert.equal(s2.status, "failed");
  assert.match(s2.error, /step limit/i);
  s2.destroy();
});

// ----------------------------------------------------------------------------
// Test 7: Ergonomic Runtime.make({ globals: { github: ... } }).execute(...) "Code Mode" flow
// ----------------------------------------------------------------------------
await test("7. Runtime.make({ globals: { github: { issues, comments } } }).execute(...) concurrent Code Mode flow", async () => {
  const active = [];
  let maxConcurrency = 0;

  const runtime = Runtime.make({
    maxSteps: 1_000_000,
    maxMemoryBytes: 16 * 1024 * 1024,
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
  });

  const res = await runtime.execute(`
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
  `);

  assert.equal(res.ok, true);
  assert.equal(res.value.totalIssues, 3);
  assert.equal(res.value.totalComments, 6);
  assert.equal(res.value.now, 1700999000000);
  assert.equal(typeof res.value.firstRand, "number");
  assert.deepEqual(res.logs, ["starting code mode 1700999000000"]);
  assert.equal(res.unhandledRejections.length, 1);
  assert.match(res.unhandledRejections[0], /TypeError: non-fatal-warning/);
  assert.equal(maxConcurrency, 3, `Expected 3 concurrent host calls, saw ${maxConcurrency}`);
});

// ----------------------------------------------------------------------------
// Test 8: Live Web Globals (URL, URLSearchParams, TextEncoder, TextDecoder,
//         AbortController, AbortSignal.any, Intl) survive cross-isolate pause/resume!
// ----------------------------------------------------------------------------
await test("8. Live Web Globals + default Intl survive cross-isolate MJSN v1 pause/resume", async () => {
  const code = `
    const u = new URL("https://api.example.com/v1/orders?status=pending");
    const te = new TextEncoder();
    const td = new TextDecoder("utf-8", { fatal: true });
    const ac = new AbortController();
    const any = AbortSignal.any([ac.signal]);
    const events = [];
    any.addEventListener("abort", (e) => events.push(e.type + ":" + any.reason));
    const preEur = new Intl.NumberFormat("de-DE", { style: "currency", currency: "EUR" }).format(42.5);

    const decision = await tools.approve(u.pathname);

    u.searchParams.set("decision", decision);
    ac.abort("completed");
    const postEur = new Intl.NumberFormat("de-DE", { style: "currency", currency: "EUR" }).format(99.9);
    const decoded = td.decode(te.encode(u.href));
    return { decoded, events, preEur, postEur, b64: atob(btoa("moonjs")) };
  `;

  const s1 = await Sandbox.start(code, { namespaces: { tools: ["approve"] } });
  assert.equal(s1.status, "suspended");
  assert.deepEqual(s1.pendingCalls[0].args, ["/v1/orders"]);
  const pid = s1.pendingCalls[0].promiseId;
  const snap = s1.toBytes();
  s1.destroy();

  // Restore into a completely fresh WasmGC isolate via zero-config Sandbox.fromBytes
  const s2 = await Sandbox.fromBytes(snap);
  s2.step([{ promiseId: pid, ok: true, value: "approved" }]);
  assert.equal(s2.status, "completed");
  assert.equal(s2.value.decoded, "https://api.example.com/v1/orders?status=pending&decision=approved");
  assert.deepEqual(s2.value.events, ["abort:completed"]);
  assert.match(s2.value.preEur, /42,50/);
  assert.match(s2.value.postEur, /99,90/);
  assert.equal(s2.value.b64, "moonjs");
  s2.destroy();
});

// ----------------------------------------------------------------------------
// Test 9: Review hardening regressions (nested limits, namespace colons,
//         AbortSignal during host wait, Array.prototype.toJSON immunity,
//         tiny maxArrayLen restore, re-entrancy guard, budgeted Code Mode parse)
// ----------------------------------------------------------------------------
await test("9. Hardening regressions: nested limits, colon namespaces, AbortSignal, toJSON, tiny maxArrayLen, re-entrancy, budgeted parse", async () => {
  // 9a. Runtime.execute merges nested limits without dropping configured maxSteps
  const rtLimits = Runtime.make({ maxSteps: 5_000, limits: { maxStringLen: 128 } });
  const rLoop = await rtLimits.execute(`while (true) {}`, { limits: { maxArrayLen: 32 } });
  assert.equal(rLoop.ok, false);
  assert.match(rLoop.error, /step limit/i);

  // 9b. Namespace + method names containing ':' do not collide
  const rtColon = Runtime.make({
    globals: {
      "a:b": { c: () => "first" },
      a: { "b:c": () => "second" },
    },
  });
  const rColon = await rtColon.execute(`return [await globalThis["a:b"]["c"](), await a["b:c"]()];`);
  assert.equal(rColon.ok, true, rColon.error);
  assert.deepEqual(rColon.value, ["first", "second"]);

  // 9c. AbortSignal cancels hanging host await promptly and destroys session
  const ac = new AbortController();
  const rtAbort = Runtime.make({
    globals: {
      slow: () => new Promise(() => {}), // never resolves
    },
  });
  setTimeout(() => ac.abort(), 30);
  const tAbort0 = performance.now();
  const rAbort = await rtAbort.execute(`await slow(); return "never";`, { signal: ac.signal });
  const abortMs = performance.now() - tAbort0;
  assert.equal(rAbort.ok, false);
  assert.match(rAbort.error, /cancelled/i);
  assert.ok(abortMs < 2000, `Expected prompt abort, took ${abortMs.toFixed(1)} ms`);

  // 9d. Guest Array.prototype.toJSON cannot corrupt pending host call arguments
  const sJson = await Sandbox.start(
    `Array.prototype.toJSON = () => "hijacked";
     return await tools.echo("ok", 42);`,
    { namespaces: { tools: ["echo"] } },
  );
  assert.equal(sJson.status, "suspended");
  assert.deepEqual(sJson.pendingCalls[0].args, ["ok", 42]);
  sJson.destroy();

  // 9e. Sandbox.fromBytes succeeds with tiny maxArrayLen (internal NODE_LIST not blocked)
  const sTiny1 = await Sandbox.start(
    `const x = await tools.go("hi"); return x + "!";`,
    { namespaces: { tools: ["go"] }, limits: { maxArrayLen: 2 } },
  );
  const tinyPid = sTiny1.pendingCalls[0].promiseId;
  const tinySnap = sTiny1.toBytes();
  sTiny1.destroy();
  const sTiny2 = await Sandbox.fromBytes(tinySnap, { limits: { maxArrayLen: 2 } });
  sTiny2.step([{ promiseId: tinyPid, ok: true, value: "ok" }]);
  assert.equal(sTiny2.status, "completed");
  assert.equal(sTiny2.value, "ok!");
  sTiny2.destroy();

  // 9f. Re-entrant toBytes() inside checkCancelled is cleanly rejected
  let activeSb = null;
  let reentrantErr = null;
  const sRe = await Sandbox.start(
    `const v = await tools.go(); let s = 0; for (let i = 0; i < 2000; i++) s += i; return v + s;`,
    {
      namespaces: { tools: ["go"] },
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
  sRe.step([{ promiseId: sRe.pendingCalls[0].promiseId, ok: true, value: 1 }]);
  activeSb = null;
  assert.ok(reentrantErr instanceof SandboxError, "Expected SandboxError on re-entrant toBytes()");
  assert.match(reentrantErr.message, /busy/i);
  assert.equal(sRe.status, "completed");
  sRe.destroy();

  // 9g. Code Mode parser charges maxSteps on huge comments
  const rtParse = Runtime.make({ maxSteps: 50 });
  const rParse = await rtParse.execute("/*" + "a".repeat(200_000) + "*/ 1 + 1");
  assert.equal(rParse.ok, false);
  assert.match(rParse.error, /step limit/i);
});

console.log(`\nResults: ${passed} passed, ${failed} failed`);
if (failed > 0) process.exit(1);
