#!/usr/bin/env node
// Real Cloudflare Workers (`workerd`) E2E test for `@jmorrell/moonjs` ("workerd" condition) & `@jmorrell/moonjs/workers`.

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
import { Engine, Sandbox, SandboxError } from "./moonjs_pkg/workers.js";

export default {
  async fetch(request) {
    const url = new URL(request.url);
    if (url.pathname === "/run") {
      const res = await Sandbox.run(\`
        console.log("in-workerd");
        const bytes = await edge.echo(new Uint8Array([1, 2, 3]));
        const u = new URL("https://workers.example/v1/test?k=1");
        u.searchParams.append("ok", "yes");
        const h = new Headers({ "X-Edge": "workerd" });
        const b = new Blob(["hi ", h.get("x-edge")]);
        const dec = new TextDecoder().decode(new TextEncoder().encode(u.href));
        const eur = new Intl.NumberFormat("de-DE", { style: "currency", currency: "EUR" }).format(19.95);
        const ny = new Intl.DateTimeFormat("en-US", { timeZone: "America/New_York", hour: "2-digit", hour12: false }).format(new Date("2026-01-15T12:00:00Z"));
        return {
          bytesLen: bytes instanceof Uint8Array ? bytes.length : -1,
          dec,
          blobText: await b.text(),
          uuidOk: /^[0-9a-f-]{36}$/.test(crypto.randomUUID()),
          eur,
          ny,
          noFetch: typeof fetch === "undefined",
          noCaches: typeof caches === "undefined",
          noSetTimeout: typeof setTimeout === "undefined",
          noSubtle: typeof crypto.subtle === "undefined",
        };
      \`, {
        limits: { maxSteps: 500_000, maxMemoryBytes: 8 * 1024 * 1024 },
        globals: {
          edge: { echo: async (u8) => u8 },
        },
      });
      return Response.json(res);
    }
    if (url.pathname === "/resumable") {
      const code = \`
        const u = new URL("https://durable.example/job");
        const ok = await tools.approve(new Uint8Array([7, 8]));
        u.searchParams.set("status", ok ? "shipped" : "cancelled");
        return u.href;
      \`;
      const s1 = await Sandbox.start(code, { capabilities: { tools: ["approve"] } });
      const snap = s1.toBytes();
      const id = s1.pendingCalls[0].id;
      s1.destroy();
      const s2 = await Sandbox.fromBytes(snap);
      const argIsU8 = s2.pendingCalls[0].args[0] instanceof Uint8Array && s2.pendingCalls[0].args[0][1] === 8;
      s2.step([{ id, ok: true, value: true }]);
      const out = { status: s2.status, value: s2.value, argIsU8, snapBytes: snap.byteLength };
      s2.destroy();
      return Response.json(out);
    }
    if (url.pathname === "/containment") {
      const engine = await Engine.create();
      const sb = engine.create({ limits: { maxSteps: 20_000 } });
      try {
        sb.eval("try { while (true) {} } catch { 'escaped' }");
        return Response.json({ blocked: false });
      } catch (e) {
        return Response.json({ blocked: e instanceof SandboxError && e.terminated === true, message: e.message });
      } finally {
        sb.destroy();
      }
    }
    return new Response("not found", { status: 404 });
  },
};
`;
  writeFileSync(join(workDir, "worker.mjs"), workerSrc);

  // Verify the package.json `"workerd"` export condition via esbuild!
  const pkgRoot = join(workDir, "cond_test", "node_modules", "@jmorrell", "moonjs");
  mkdirSync(pkgRoot, { recursive: true });
  cpSync(join(ROOT, "package.json"), join(pkgRoot, "package.json"));
  cpSync(join(ROOT, "dist"), join(pkgRoot, "dist"), { recursive: true });
  writeFileSync(
    join(workDir, "cond_test", "entry.mjs"),
    `import { Engine, Sandbox, wasmModule } from "@jmorrell/moonjs";
export default {
  async fetch() {
    const res = await Sandbox.run("return 40 + 2;", { limits: { maxSteps: 200_000 } });
    const eng = await Engine.create();
    return Response.json({
      ok: res.ok,
      value: res.value,
      isEngine: eng instanceof Engine,
      isWasmModule: wasmModule instanceof WebAssembly.Module,
    });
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
    (name = "moonjs_pkg/types.js", esModule = embed "moonjs_pkg/types.js"),
    (name = "moonjs_pkg/wire.js", esModule = embed "moonjs_pkg/wire.js"),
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

  const r1 = await (await fetch(`${base}/run`)).json();
  assert.equal(r1.ok, true, JSON.stringify(r1));
  assert.equal(r1.value.bytesLen, 3);
  assert.equal(r1.value.dec, "https://workers.example/v1/test?k=1&ok=yes");
  assert.equal(r1.value.blobText, "hi workerd");
  assert.equal(r1.value.uuidOk, true);
  assert.match(r1.value.eur, /19,95/);
  assert.equal(r1.value.ny, "07");
  assert.equal(r1.value.noFetch, true);
  assert.equal(r1.value.noCaches, true);
  assert.equal(r1.value.noSetTimeout, true);
  assert.equal(r1.value.noSubtle, true);
  assert.deepEqual(r1.logs, ["in-workerd"]);
  console.log("  PASS  1. workerd Sandbox.run + rich Uint8Array wire + default Intl + Web Globals (Headers/Blob/crypto/URL) + zero ambient authority");

  const r2 = await (await fetch(`${base}/resumable`)).json();
  assert.equal(r2.status, "completed");
  assert.equal(r2.value, "https://durable.example/job?status=shipped");
  assert.equal(r2.argIsU8, true);
  assert.ok(r2.snapBytes > 0 && r2.snapBytes < 2048, `Unexpected snapBytes: ${r2.snapBytes}`);
  console.log(`  PASS  2. workerd Sandbox.start -> toBytes (${r2.snapBytes} B) -> fromBytes (rich Uint8Array arg!) -> step`);

  const r3 = await (await fetch(`${base}/containment`)).json();
  assert.equal(r3.blocked, true, JSON.stringify(r3));
  assert.match(r3.message, /step limit/i);
  console.log("  PASS  3. workerd Engine.create() infinite-loop containment");

  const r4 = await (await fetch(condBase)).json();
  assert.equal(r4.ok, true, JSON.stringify(r4));
  assert.equal(r4.value, 42);
  assert.equal(r4.isEngine, true);
  assert.equal(r4.isWasmModule, true);
  console.log(`  PASS  4. package.json "workerd" export condition resolves "@jmorrell/moonjs" -> dist/workers.js`);

  console.log("\nALL 4 CLOUDFLARE WORKERS (workerd) E2E TESTS PASSED!");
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
