#!/usr/bin/env node
// Long-lived isolate soak & memory/handle leak test for `@jmorrell/moonjs`.
// Reuses ONE long-lived `MoonEngine` across `MOONJS_SOAK_CYCLES` (default 10,000)
// mixed cycles (sync/async classic sandboxes, Code Mode Runtime.make, MJSN v1
// pause/resume snapshots, and error/budget-exceeded/aborted/corrupt-snapshot paths).
// Run with `node --expose-gc tests/soak.test.mjs`.

import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { MoonEngine, Runtime, Sandbox, SandboxError } from "../dist/index.js";

const __dirname = dirname(fileURLToPath(import.meta.url));
const WASM_PATH = resolve(__dirname, "../dist/moonjs.wasm");
const wasmBytes = readFileSync(WASM_PATH);

const TOTAL_CYCLES = Math.max(
  100,
  Number.parseInt(process.env.MOONJS_SOAK_CYCLES || "10000", 10),
);
const BATCH_SIZE = 250;

if (typeof globalThis.gc !== "function") {
  console.error("ERROR: tests/soak.test.mjs must be run with `node --expose-gc`");
  process.exit(1);
}

function forceGc() {
  globalThis.gc();
  globalThis.gc();
}

function mb(bytes) {
  return (bytes / (1024 * 1024)).toFixed(2);
}

function checkpointSet(total) {
  if (total === 10_000) {
    return new Set([1000, 2000, 4000, 6000, 8000, 10000]);
  }
  const s = new Set();
  for (const frac of [0.1, 0.2, 0.4, 0.6, 0.8, 1.0]) {
    s.add(Math.max(1, Math.round(total * frac)));
  }
  return s;
}

console.log(`=== MoonJS Long-Lived Isolate Soak Test (${TOTAL_CYCLES} cycles) ===`);

const engine = await MoonEngine.fromBytes(wasmBytes);
const runtime = Runtime.make({
  engine,
  maxSteps: 100_000,
  maxMemoryBytes: 4 * 1024 * 1024,
  globals: {
    svc: {
      double: async (n) => Number(n) * 2,
      fail: async () => {
        throw new Error("host-boom");
      },
    },
  },
});

const checkpoints = checkpointSet(TOTAL_CYCLES);
const samples = [];
const counts = {
  classicSync: 0,
  classicAsync: 0,
  codeMode: 0,
  resumable: 0,
  errorPaths: 0,
};

const t0 = performance.now();

for (let i = 1; i <= TOTAL_CYCLES; i++) {
  const kind = i % 5;

  if (kind === 1) {
    // 1) Classic createSandbox -> sync eval (URL, TextEncoder, Intl) -> destroy
    const sb = engine.createSandbox({
      limits: { maxSteps: 50_000, heapLimit: 4 * 1024 * 1024 },
      nowMs: 1700000000000 + i,
    });
    try {
      const res = sb.eval(`
        const u = new URL("https://soak.example/item?id=${i}");
        const b = new TextEncoder().encode(u.pathname);
        const f = new Intl.NumberFormat("en-US").format(${i});
        ({ id: u.searchParams.get("id"), len: b.length, f });
      `);
      assert.equal(res.value.id, String(i));
      assert.equal(res.value.len, 5);
    } finally {
      sb.destroy();
    }
    counts.classicSync++;
  } else if (kind === 2) {
    // 2) Classic createSandbox -> evalAsync with async host fn + Intl + TextDecoder -> destroy
    const sb = engine.createSandbox({
      limits: { maxSteps: 50_000, heapLimit: 4 * 1024 * 1024 },
      host: {
        fetchTag: async (n) => `tag-${n}`,
      },
    });
    try {
      const res = await sb.evalAsync(`
        (async () => {
          const t = await fetchTag(${i});
          const dec = new TextDecoder().decode(new TextEncoder().encode(t));
          const dt = new Intl.DateTimeFormat("en-US", { timeZone: "UTC", year: "numeric" }).format(new Date(1700000000000));
          return dec + ":" + dt;
        })()
      `);
      assert.equal(res.value, `tag-${i}:2023`);
    } finally {
      sb.destroy();
    }
    counts.classicAsync++;
  } else if (kind === 3) {
    // 3) Code Mode Runtime.make().execute(...) with async host call + URL + Intl
    const res = await runtime.execute(`
      const doubled = await svc.double(${i});
      const u = new URL("https://cm.example/v1");
      u.searchParams.set("v", String(doubled));
      const cur = new Intl.NumberFormat("de-DE", { style: "currency", currency: "EUR" }).format(doubled / 100);
      return { href: u.href, doubled, cur };
    `);
    assert.equal(res.ok, true, `CodeMode cycle ${i} failed: ${res.error}`);
    assert.equal(res.value.doubled, i * 2);
    counts.codeMode++;
  } else if (kind === 4) {
    // 4) Resumable Sandbox.start -> toBytes() -> destroy -> fromBytes() -> step() -> destroy
    const s1 = await Sandbox.start(
      `const v = await tools.inc(${i}); const u = new URL("https://snap.example/?v=" + v); return u.href;`,
      {
        engine,
        maxSteps: 50_000,
        maxMemoryBytes: 4 * 1024 * 1024,
        namespaces: { tools: [["inc", 1]] },
      },
    );
    let snap;
    let pid;
    try {
      assert.equal(s1.status, "suspended");
      pid = s1.pendingCalls[0].promiseId;
      snap = s1.toBytes();
    } finally {
      s1.destroy();
    }
    const s2 = await Sandbox.fromBytes(snap, {
      engine,
      maxSteps: 50_000,
      maxMemoryBytes: 4 * 1024 * 1024,
    });
    try {
      s2.step([{ promiseId: pid, ok: true, value: i + 1 }]);
      assert.equal(s2.status, "completed");
      assert.equal(s2.value, `https://snap.example/?v=${i + 1}`);
    } finally {
      s2.destroy();
    }
    counts.resumable++;
  } else {
    // 5) Error / budget-exceeded / aborted / corrupt-snapshot paths (leak hotspots!)
    const sub = Math.floor(i / 5) % 5;
    if (sub === 0) {
      // Step-limit exceeded inside try/catch
      const sb = engine.createSandbox({
        limits: { maxSteps: 2_000, heapLimit: 1024 * 1024 },
      });
      try {
        assert.throws(
          () => sb.eval("try { while (true) {} } catch { 'escaped' }"),
          (e) => e instanceof SandboxError && e.terminated === true,
        );
      } finally {
        sb.destroy();
      }
    } else if (sub === 1) {
      // Heap-limit exceeded
      const sb = engine.createSandbox({
        limits: { maxSteps: 50_000, heapLimit: 128 * 1024 },
      });
      try {
        assert.throws(
          () => sb.eval("const a = []; for (let k = 0; k < 50000; k++) a.push({ k, s: 'xxxxxxxx' });"),
          (e) => e instanceof SandboxError,
        );
      } finally {
        sb.destroy();
      }
    } else if (sub === 2) {
      // Aborted evalAsync via AbortController
      const ac = new AbortController();
      const sb = engine.createSandbox({
        limits: { maxSteps: 20_000, heapLimit: 2 * 1024 * 1024 },
        signal: ac.signal,
        host: {
          hang: () => new Promise(() => {}),
        },
      });
      try {
        const p = sb.evalAsync("hang()");
        ac.abort("timeout");
        await assert.rejects(
          () => p,
          (e) => e instanceof SandboxError && e.terminated === true,
        );
      } finally {
        sb.destroy();
      }
    } else if (sub === 3) {
      // Corrupt MJSN snapshot restore failure (must not leak handle or HostContext!)
      await assert.rejects(
        () => Sandbox.fromBytes(new Uint8Array([0x4d, 0x4a, 0x53, 0x4e, 1, 0, 0, 0, 1, 2, 3, 4, 0xff]), { engine }),
        (e) => e instanceof SandboxError,
      );
    } else {
      // Throwing host callback inside Code Mode Runtime.make
      const res = await runtime.execute(`return await svc.fail();`);
      assert.equal(res.ok, false);
      assert.match(res.error || "", /host-boom/);
    }
    counts.errorPaths++;
  }

  if (i % BATCH_SIZE === 0 || i === TOTAL_CYCLES) {
    assert.equal(
      engine.liveCount,
      0,
      `Classic sandbox leak at cycle ${i}: liveCount=${engine.liveCount}`,
    );
    assert.equal(
      engine.sessionLiveCount,
      0,
      `Session sandbox leak at cycle ${i}: sessionLiveCount=${engine.sessionLiveCount}`,
    );
  }

  if (checkpoints.has(i)) {
    forceGc();
    const mem = process.memoryUsage();
    const elapsedSec = ((performance.now() - t0) / 1000).toFixed(2);
    samples.push({
      cycle: i,
      heapUsed: mem.heapUsed,
      rss: mem.rss,
      elapsedSec,
    });
    console.log(
      `  [checkpoint ${String(i).padStart(5)}/${TOTAL_CYCLES}] heapUsed=${mb(mem.heapUsed)} MiB | rss=${mb(mem.rss)} MiB | live=${engine.liveCount}/${engine.sessionLiveCount} | t=${elapsedSec}s`,
    );
  }
}

assert.equal(engine.liveCount, 0);
assert.equal(engine.sessionLiveCount, 0);

// Assert flat steady-state memory after the first warmup checkpoint.
// Use checkpoint #1 (10% / 1k) as warmup baseline and check growth to final checkpoint.
const baseline = samples[0];
const finalSample = samples[samples.length - 1];
const heapDeltaMiB = (finalSample.heapUsed - baseline.heapUsed) / (1024 * 1024);
const rssDeltaMiB = (finalSample.rss - baseline.rss) / (1024 * 1024);

// Also check steady-state slope over the second half of checkpoints (no monotonic leak).
const midSample = samples[Math.floor(samples.length / 2)];
const tailHeapDeltaMiB = (finalSample.heapUsed - midSample.heapUsed) / (1024 * 1024);

console.log(
  `\n  [summary] cycles=${TOTAL_CYCLES} (sync=${counts.classicSync}, async=${counts.classicAsync}, codeMode=${counts.codeMode}, resumable=${counts.resumable}, errors=${counts.errorPaths})`,
);
console.log(
  `  [memory]  warmup(${baseline.cycle}) -> end(${finalSample.cycle}): heapDelta=${heapDeltaMiB.toFixed(2)} MiB, tailHeapDelta=${tailHeapDeltaMiB.toFixed(2)} MiB, rssDelta=${rssDeltaMiB.toFixed(2)} MiB`,
);

assert.ok(
  heapDeltaMiB < 25,
  `Excessive JS heap growth across soak (${heapDeltaMiB.toFixed(2)} MiB >= 25 MiB)`,
);
assert.ok(
  tailHeapDeltaMiB < 15,
  `Monotonic tail JS heap growth detected (${tailHeapDeltaMiB.toFixed(2)} MiB >= 15 MiB)`,
);
assert.ok(
  rssDeltaMiB < 128,
  `Excessive RSS growth across soak (${rssDeltaMiB.toFixed(2)} MiB >= 128 MiB)`,
);

console.log("ALL LONG-LIVED ISOLATE SOAK ASSERTIONS PASSED!");
