#!/usr/bin/env node
// Real Cloudflare Workers (`workerd`) E2E test for `@jmorrell/moonjs/workers`.
// Uses `WORKERD_BIN` or `workerd` on PATH if present, otherwise installs `workerd`
// in an isolated temp directory and cleans up afterward.

import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import { cpSync, mkdirSync, mkdtempSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import * as esbuild from "esbuild";

const __dirname = dirname(fileURLToPath(import.meta.url));
const ROOT = resolve(__dirname, "..");

function findFreePort() {
  return new Promise((res, rej) => {
    const srv = createServer();
    srv.unref();
    srv.on("error", rej);
    srv.listen(0, "127.0.0.1", () => {
      const addr = srv.address();
      srv.close(() => res(addr.port));
    });
  });
}

function findWorkerdInDir(dir) {
  const cfDir = join(dir, "node_modules/@cloudflare");
  try {
    for (const entry of readdirSync(cfDir)) {
      if (entry.startsWith("workerd-")) {
        return join(cfDir, entry, "bin/workerd");
      }
    }
  } catch {}
  return null;
}

const workDir = mkdtempSync(join(tmpdir(), "moonjs-workerd-"));
let child = null;

try {
  let workerdBin = process.env.WORKERD_BIN || null;
  if (!workerdBin) {
    try {
      workerdBin = execFileSync("which", ["workerd"], { encoding: "utf8" }).trim() || null;
    } catch {}
  }
  if (!workerdBin) {
    writeFileSync(join(workDir, "package.json"), JSON.stringify({ name: "workerd-test", private: true, type: "module" }));
    execFileSync("npm", ["install", "--no-audit", "--no-fund", "workerd"], { cwd: workDir, stdio: "ignore" });
    workerdBin = findWorkerdInDir(workDir);
  }
  if (!workerdBin) {
    throw new Error("Could not locate workerd binary");
  }

  cpSync(join(ROOT, "dist"), join(workDir, "moonjs_pkg"), { recursive: true });

  const workerSrc = `
import { createEngine, Runtime, Sandbox, SandboxError } from "./moonjs_pkg/workers.js";

export default {
  async fetch(request) {
    const url = new URL(request.url);
    if (url.pathname === "/runtime") {
      const rt = Runtime.make({
        maxSteps: 500_000,
        maxMemoryBytes: 8 * 1024 * 1024,
        globals: {
          edge: { greet: async (name) => "hello-from-workerd:" + name },
        },
      });
      const res = await rt.execute(\`
        console.log("in-workerd");
        const msg = await edge.greet("moonjs");
        const u = new URL("https://workers.example/v1/test?k=1");
        u.searchParams.append("ok", "yes");
        const dec = new TextDecoder().decode(new TextEncoder().encode(u.href));
        const eur = new Intl.NumberFormat("de-DE", { style: "currency", currency: "EUR" }).format(19.95);
        const ny = new Intl.DateTimeFormat("en-US", { timeZone: "America/New_York", hour: "2-digit", hour12: false }).format(new Date("2026-01-15T12:00:00Z"));
        return { msg, dec, eur, ny, noFetch: typeof fetch === "undefined", noCaches: typeof caches === "undefined", noSetTimeout: typeof setTimeout === "undefined" };
      \`);
      return Response.json(res);
    }
    if (url.pathname === "/resumable") {
      const code = \`
        const u = new URL("https://durable.example/job");
        const ok = await tools.approve("ship");
        u.searchParams.set("status", ok ? "shipped" : "cancelled");
        return u.href;
      \`;
      const s1 = await Sandbox.start(code, { namespaces: { tools: ["approve"] } });
      const snap = s1.toBytes();
      const pid = s1.pendingCalls[0].promiseId;
      s1.destroy();
      const s2 = await Sandbox.fromBytes(snap);
      s2.step([{ promiseId: pid, ok: true, value: true }]);
      const out = { status: s2.status, value: s2.value, snapBytes: snap.byteLength };
      s2.destroy();
      return Response.json(out);
    }
    if (url.pathname === "/containment") {
      const engine = await createEngine();
      const sb = engine.createSandbox({ limits: { maxSteps: 20_000 } });
      try {
        sb.eval("try { while (true) {} } catch { 'escaped' }");
        return Response.json({ blocked: false });
      } catch (e) {
        return Response.json({ blocked: e instanceof SandboxError && e.terminated === true, message: e.message });
      } finally {
        sb.destroy();
      }
    }
    if (url.pathname === "/soak") {
      const cycles = Number(url.searchParams.get("cycles") || "300");
      const engine = await createEngine();
      const rt = Runtime.make({
        engine,
        maxSteps: 100_000,
        maxMemoryBytes: 4 * 1024 * 1024,
        globals: {
          edge: { mul: async (a, b) => Number(a) * Number(b) },
        },
      });
      let maxLive = 0;
      let maxSessionLive = 0;
      for (let i = 1; i <= cycles; i++) {
        const mode = i % 4;
        if (mode === 1) {
          const sb = engine.createSandbox({ limits: { maxSteps: 50_000, heapLimit: 4 * 1024 * 1024 } });
          try {
            const r = sb.eval(\`new URL("https://w.example/?i=" + \${i}).searchParams.get("i")\`);
            if (r.value !== String(i)) throw new Error("sync mismatch");
          } finally {
            sb.destroy();
          }
        } else if (mode === 2) {
          const res = await rt.execute(\`const p = await edge.mul(\${i}, 3); return p;\`);
          if (!res.ok || res.value !== i * 3) throw new Error("runtime mismatch: " + res.error);
        } else if (mode === 3) {
          const s1 = await Sandbox.start(\`const v = await tools.echo(\${i}); return v + 1;\`, {
            engine,
            maxSteps: 50_000,
            maxMemoryBytes: 4 * 1024 * 1024,
            namespaces: { tools: [["echo", 1]] },
          });
          let snap, pid;
          try {
            pid = s1.pendingCalls[0].promiseId;
            snap = s1.toBytes();
          } finally {
            s1.destroy();
          }
          const s2 = await Sandbox.fromBytes(snap, { engine, maxSteps: 50_000, maxMemoryBytes: 4 * 1024 * 1024 });
          try {
            s2.step([{ promiseId: pid, ok: true, value: i }]);
            if (s2.status !== "completed" || s2.value !== i + 1) throw new Error("resume mismatch");
          } finally {
            s2.destroy();
          }
        } else {
          const sb = engine.createSandbox({ limits: { maxSteps: 2_000, heapLimit: 1024 * 1024 } });
          try {
            sb.eval("while (true) {}");
            throw new Error("expected step limit");
          } catch (e) {
            if (!(e instanceof SandboxError) || !e.terminated) throw e;
          } finally {
            sb.destroy();
          }
        }
        if (i % 50 === 0 || i === cycles) {
          if (engine.liveCount > maxLive) maxLive = engine.liveCount;
          if (engine.sessionLiveCount > maxSessionLive) maxSessionLive = engine.sessionLiveCount;
          if (engine.liveCount !== 0 || engine.sessionLiveCount !== 0) {
            return Response.json({ ok: false, cycle: i, live: engine.liveCount, sessionLive: engine.sessionLiveCount });
          }
        }
      }
      return Response.json({
        ok: true,
        cycles,
        liveCount: engine.liveCount,
        sessionLiveCount: engine.sessionLiveCount,
        maxLive,
        maxSessionLive,
      });
    }
    return new Response("not found", { status: 404 });
  },
};
`;
  writeFileSync(join(workDir, "worker.mjs"), workerSrc);

  // Also test the package.json `"workerd"` export condition via esbuild!
  const pkgRoot = join(workDir, "cond_test", "node_modules", "@jmorrell", "moonjs");
  mkdirSync(pkgRoot, { recursive: true });
  cpSync(join(ROOT, "package.json"), join(pkgRoot, "package.json"));
  cpSync(join(ROOT, "dist"), join(pkgRoot, "dist"), { recursive: true });
  writeFileSync(
    join(workDir, "cond_test", "entry.mjs"),
    `import { Runtime, Sandbox, wasmModule } from "@jmorrell/moonjs";
export default {
  async fetch() {
    const rt = Runtime.make({ maxSteps: 200_000 });
    const res = await rt.execute("return 40 + 2;");
    return Response.json({ ok: res.ok, value: res.value, isWasmModule: wasmModule instanceof WebAssembly.Module });
  },
};
`,
  );
  const bundled = await esbuild.build({
    entryPoints: [join(workDir, "cond_test", "entry.mjs")],
    bundle: true,
    format: "esm",
    platform: "neutral",
    conditions: ["workerd", "worker", "browser", "import"],
    external: ["*.wasm"],
    metafile: true,
    outfile: join(workDir, "cond_worker.mjs"),
    plugins: [
      {
        name: "rewrite-wasm",
        setup(build) {
          build.onResolve({ filter: /\.wasm$/ }, () => ({
            path: "./moonjs_pkg/moonjs.wasm",
            external: true,
          }));
        },
      },
    ],
  });
  const resolvedInputs = Object.keys(bundled.metafile.inputs);
  assert.ok(
    resolvedInputs.some((p) => p.endsWith("dist/workers.js")),
    `Expected "workerd" condition to resolve "@jmorrell/moonjs" to dist/workers.js, got: ${JSON.stringify(resolvedInputs)}`,
  );
  assert.ok(
    !resolvedInputs.some((p) => p.endsWith("dist/index.js")),
    `Expected "workerd" condition NOT to resolve dist/index.js, got: ${JSON.stringify(resolvedInputs)}`,
  );

  const port = await findFreePort();
  const condPort = await findFreePort();
  const capnp = `using Workerd = import "/workerd/workerd.capnp";

const config :Workerd.Config = (
  services = [
    (name = "main", worker = .moonjsWorker),
    (name = "cond", worker = .condWorker),
  ],
  sockets = [
    ( name = "http", address = "127.0.0.1:${port}", http = (), service = "main" ),
    ( name = "cond_http", address = "127.0.0.1:${condPort}", http = (), service = "cond" ),
  ]
);

const moonjsWorker :Workerd.Worker = (
  modules = [
    (name = "worker.mjs", esModule = embed "worker.mjs"),
    (name = "moonjs_pkg/workers.js", esModule = embed "moonjs_pkg/workers.js"),
    (name = "moonjs_pkg/core.js", esModule = embed "moonjs_pkg/core.js"),
    (name = "moonjs_pkg/intl.js", esModule = embed "moonjs_pkg/intl.js"),
    (name = "moonjs_pkg/moonjs.wasm", wasm = embed "moonjs_pkg/moonjs.wasm"),
  ],
  compatibilityDate = "2026-12-01",
  compatibilityFlags = ["wasm_esm_integration_builtins"],
);

const condWorker :Workerd.Worker = (
  modules = [
    (name = "cond_worker.mjs", esModule = embed "cond_worker.mjs"),
    (name = "moonjs_pkg/moonjs.wasm", wasm = embed "moonjs_pkg/moonjs.wasm"),
  ],
  compatibilityDate = "2026-12-01",
  compatibilityFlags = ["wasm_esm_integration_builtins"],
);
`;
  writeFileSync(join(workDir, "workerd.capnp"), capnp);

  child = spawn(workerdBin, ["serve", join(workDir, "workerd.capnp")], {
    cwd: workDir,
    stdio: ["ignore", "pipe", "pipe"],
  });

  const base = `http://127.0.0.1:${port}`;
  const condBase = `http://127.0.0.1:${condPort}`;
  for (let i = 0; i < 50; i++) {
    try {
      const res = await fetch(`${base}/containment`);
      if (res.ok) break;
    } catch {}
    await new Promise((r) => setTimeout(r, 100));
  }

  console.log("=== MoonJS Cloudflare Workers (workerd) E2E Tests ===");

  const r1 = await (await fetch(`${base}/runtime`)).json();
  assert.equal(r1.ok, true, JSON.stringify(r1));
  assert.equal(r1.value.msg, "hello-from-workerd:moonjs");
  assert.equal(r1.value.dec, "https://workers.example/v1/test?k=1&ok=yes");
  assert.match(r1.value.eur, /19,95/);
  assert.equal(r1.value.ny, "07");
  assert.equal(r1.value.noFetch, true);
  assert.equal(r1.value.noCaches, true);
  assert.equal(r1.value.noSetTimeout, true);
  assert.deepEqual(r1.logs, ["in-workerd"]);
  console.log("  PASS  1. workerd Runtime.make + default Intl + default URL/TextEncoder + zero ambient authority");

  const r2 = await (await fetch(`${base}/resumable`)).json();
  assert.equal(r2.status, "completed");
  assert.equal(r2.value, "https://durable.example/job?status=shipped");
  assert.ok(r2.snapBytes > 0 && r2.snapBytes < 2048, `Unexpected snapBytes: ${r2.snapBytes}`);
  console.log(`  PASS  2. workerd Sandbox.start -> toBytes (${r2.snapBytes} B) -> fromBytes -> step`);

  const r3 = await (await fetch(`${base}/containment`)).json();
  assert.equal(r3.blocked, true, JSON.stringify(r3));
  assert.match(r3.message, /step limit/i);
  console.log("  PASS  3. workerd infinite-loop containment");

  const soakCycles = Number(process.env.MOONJS_WORKERD_SOAK_CYCLES || "300");
  const r4 = await (await fetch(`${base}/soak?cycles=${soakCycles}`)).json();
  assert.equal(r4.ok, true, JSON.stringify(r4));
  assert.equal(r4.cycles, soakCycles);
  assert.equal(r4.liveCount, 0);
  assert.equal(r4.sessionLiveCount, 0);
  console.log(`  PASS  4. workerd ${soakCycles}-cycle isolate soak (liveCount=0, sessionLiveCount=0)`);

  const r5 = await (await fetch(condBase)).json();
  assert.equal(r5.ok, true, JSON.stringify(r5));
  assert.equal(r5.value, 42);
  assert.equal(r5.isWasmModule, true);
  console.log(`  PASS  5. package.json "workerd" export condition resolves "@jmorrell/moonjs" -> dist/workers.js`);

  console.log("\nALL 5 CLOUDFLARE WORKERS (workerd) E2E TESTS PASSED!");
} finally {
  if (child && child.exitCode === null && child.signalCode === null) {
    const exited = new Promise((res) => child.once("exit", res));
    child.kill("SIGTERM");
    await Promise.race([
      exited,
      new Promise((res) => setTimeout(() => {
        try { child.kill("SIGKILL"); } catch {}
        res();
      }, 2000)),
    ]);
  }
  try {
    rmSync(workDir, { recursive: true, force: true, maxRetries: 5, retryDelay: 50 });
  } catch {}
}
