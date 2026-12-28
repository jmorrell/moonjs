#!/usr/bin/env node
// Real Headless Chromium E2E test for `@jmorrell/moonjs`.
// Serves `dist/` over 127.0.0.1 HTTP, loads an ES module page importing `./dist/index.js`
// directly in real headless Chromium so it exercises the true browser
// `fetch(new URL('./moonjs.wasm', import.meta.url))` + WasmGC instantiation path!

import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { dirname, extname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = dirname(fileURLToPath(import.meta.url));
const ROOT = resolve(__dirname, "..");
const DIST = join(ROOT, "dist");

function findChromeBinary() {
  const candidates = [
    process.env.CHROME_BIN,
    process.env.CHROMIUM_BIN,
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
    "/Applications/Chromium.app/Contents/MacOS/Chromium",
    "/usr/bin/google-chrome",
    "/usr/bin/google-chrome-stable",
    "/usr/bin/chromium",
    "/usr/bin/chromium-browser",
  ].filter(Boolean);

  for (const p of candidates) {
    if (existsSync(p)) return p;
  }
  for (const cmd of ["google-chrome", "google-chrome-stable", "chromium", "chromium-browser"]) {
    try {
      const found = execFileSync("which", [cmd], { encoding: "utf8" }).trim();
      if (found) return found;
    } catch {}
  }
  throw new Error(
    "Could not locate Chrome/Chromium binary. Set CHROME_BIN to the executable path.",
  );
}

const MIME = {
  ".html": "text/html; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".mjs": "text/javascript; charset=utf-8",
  ".wasm": "application/wasm",
  ".json": "application/json; charset=utf-8",
};

const TEST_HTML = `<!doctype html>
<html>
<head><meta charset="utf-8"><title>MoonJS Browser E2E</title></head>
<body>
<script type="module">
async function postReport(payload) {
  await fetch("/__report", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify(payload),
  });
}

window.addEventListener("error", (ev) => {
  postReport({ ok: false, fatal: String(ev.message || ev.error || "window error") });
});
window.addEventListener("unhandledrejection", (ev) => {
  postReport({ ok: false, fatal: String(ev.reason?.stack || ev.reason || "unhandled rejection") });
});

try {
  const { Engine, Sandbox, SandboxError } = await import("./dist/index.js");
  const results = [];

  async function runTest(name, fn) {
    const t0 = performance.now();
    await fn();
    results.push({ name, ms: +(performance.now() - t0).toFixed(2) });
  }

  await runTest("1. Sandbox.run async host callbacks, rich wire values, logs, and zero ambient authority", async () => {
    const res = await Sandbox.run(\`
      console.log("browser-log-1");
      const [msg, total, bytes] = await Promise.all([
        browserHost.greet("moonjs"),
        browserHost.sum(19, 23),
        browserHost.echo(new Uint8Array([4, 5, 6])),
      ]);
      return {
        msg,
        total,
        bytesOk: bytes instanceof Uint8Array && bytes[2] === 6,
        noWindow: typeof window === "undefined",
        noDocument: typeof document === "undefined",
        noFetch: typeof fetch === "undefined",
        noSetTimeout: typeof setTimeout === "undefined",
        noSubtle: typeof crypto.subtle === "undefined",
      };
    \`, {
      limits: { maxSteps: 500_000, maxMemoryBytes: 8 * 1024 * 1024 },
      globals: {
        browserHost: {
          greet: async (who) => "hello-browser:" + who,
          sum: async (a, b) => a + b,
          echo: async (u8) => u8,
        },
      },
    });
    if (!res.ok) throw new Error("Sandbox.run failed: " + res.error);
    if (res.value.msg !== "hello-browser:moonjs") throw new Error("bad msg: " + res.value.msg);
    if (res.value.total !== 42) throw new Error("bad total: " + res.value.total);
    if (!res.value.bytesOk) throw new Error("bad Uint8Array wire roundtrip");
    if (!res.value.noWindow || !res.value.noDocument || !res.value.noFetch || !res.value.noSetTimeout || !res.value.noSubtle) {
      throw new Error("ambient authority leaked: " + JSON.stringify(res.value));
    }
    if (JSON.stringify(res.logs) !== JSON.stringify(["browser-log-1"])) {
      throw new Error("bad logs: " + JSON.stringify(res.logs));
    }
  });

  await runTest("2. Intl.NumberFormat & Intl.DateTimeFormat (default UTC + custom timeZone)", async () => {
    const r = await Sandbox.run(\`
      const eur = new Intl.NumberFormat("de-DE", { style: "currency", currency: "EUR" }).format(1234.5);
      const utcTz = new Intl.DateTimeFormat("en-US").resolvedOptions().timeZone;
      const nyHour = new Intl.DateTimeFormat("en-US", {
        timeZone: "America/New_York",
        hour: "2-digit",
        hour12: false,
      }).format(new Date("2026-01-15T12:00:00Z"));
      return { eur, utcTz, nyHour };
    \`, { limits: { maxSteps: 500_000 } });
    if (!r.ok) throw new Error("Intl failed: " + r.error);
    if (!/1\\.234,50/.test(r.value.eur)) throw new Error("bad eur: " + r.value.eur);
    if (r.value.utcTz !== "UTC") throw new Error("expected default UTC tz, got " + r.value.utcTz);
    if (r.value.nyHour !== "07") throw new Error("expected NY hour 07, got " + r.value.nyHour);
  });

  await runTest("3. Web Globals: URL, TextEncoder, Headers, Blob, EventTarget, DOMException, crypto, performance, structuredClone", async () => {
    const r = await Sandbox.run(\`
      const u = new URL("https://browser.example/v1/items?b=2&a=1");
      u.searchParams.sort();
      u.searchParams.append("ok", "true");
      const bytes = new TextEncoder().encode("MoonJS 🚀 " + u.href);
      const decoded = new TextDecoder("utf-8", { fatal: true }).decode(bytes);
      const h = new Headers({ "X-App": "MoonJS" });
      const b = new Blob(["Hello ", h.get("x-app")], { type: "text/plain" });
      const et = new EventTarget();
      let gotEv = "";
      et.addEventListener("hi", (e) => { gotEv = e.detail; });
      et.dispatchEvent(new CustomEvent("hi", { detail: "browser" }));
      const domEx = new DOMException("ok", "AbortError");
      const obj = { arr: [1, 2], date: new Date(1700000000000) };
      obj.self = obj;
      const cloned = structuredClone(obj);
      return {
        href: u.href,
        decoded,
        blobText: await b.text(),
        gotEv,
        domOk: domEx instanceof Error && domEx instanceof DOMException && domEx.code === 20,
        uuidOk: /^[0-9a-f-]{36}$/.test(crypto.randomUUID()),
        perfNow: performance.now(),
        cyclic: cloned.self === cloned && cloned !== obj,
        ts: cloned.date.getTime(),
      };
    \`, { limits: { maxSteps: 500_000 } });
    if (!r.ok) throw new Error("Web Globals failed: " + r.error);
    if (r.value.href !== "https://browser.example/v1/items?a=1&b=2&ok=true") {
      throw new Error("bad href: " + r.value.href);
    }
    if (!r.value.decoded.startsWith("MoonJS 🚀 https://browser.example/")) {
      throw new Error("bad decoded: " + r.value.decoded);
    }
    if (r.value.blobText !== "Hello MoonJS" || r.value.gotEv !== "browser" || !r.value.domOk || !r.value.uuidOk || r.value.perfNow !== 0) {
      throw new Error("bad new Web Globals: " + JSON.stringify(r.value));
    }
    if (!r.value.cyclic || r.value.ts !== 1700000000000) {
      throw new Error("bad structuredClone: " + JSON.stringify(r.value));
    }
  });

  await runTest("4. Resumable Sandbox.start -> toBytes() -> fromBytes() -> step() with rich wire values in browser", async () => {
    const code = \`
      const u = new URL("https://resume.example/task");
      const res = await tools.approve(new Map([["action", "release"]]));
      u.searchParams.set("state", res.ok ? "released" : "blocked");
      return { href: u.href, when: res.when };
    \`;
    const s1 = await Sandbox.start(code, { capabilities: { tools: [["approve", 1]] } });
    if (s1.status !== "suspended" || s1.pendingCalls.length !== 1) {
      throw new Error("expected suspended s1");
    }
    const snap = s1.toBytes();
    const id = s1.pendingCalls[0].id;
    s1.destroy();

    const s2 = await Sandbox.fromBytes(snap);
    try {
      const m = s2.pendingCalls[0].args[0];
      if (!(m instanceof Map) || m.get("action") !== "release") {
        throw new Error("rich Map arg did not survive snapshot");
      }
      s2.step([{ id, ok: true, value: { ok: true, when: new Date(1700000000000) } }]);
      if (
        s2.status !== "completed" ||
        s2.value.href !== "https://resume.example/task?state=released" ||
        !(s2.value.when instanceof Date) ||
        s2.value.when.getTime() !== 1700000000000
      ) {
        throw new Error("bad resumed result: " + JSON.stringify({ status: s2.status, error: s2.error }));
      }
      if (snap.byteLength <= 0 || snap.byteLength > 2048) {
        throw new Error("unexpected snap size: " + snap.byteLength);
      }
    } finally {
      s2.destroy();
    }
  });

  await runTest("5. Step-limit infinite-loop containment via Engine.create()", async () => {
    const engine = await Engine.create();
    const sb = engine.create({ limits: { maxSteps: 20_000 } });
    let blocked = false;
    let msg = "";
    try {
      sb.eval("try { while (true) {} } catch { 'escaped' }");
    } catch (e) {
      blocked = e instanceof SandboxError && e.terminated === true;
      msg = String(e.message || "");
    } finally {
      sb.destroy();
    }
    if (!blocked || !/step limit/i.test(msg)) {
      throw new Error("loop not contained: blocked=" + blocked + " msg=" + msg);
    }
    if (engine.liveCount !== 0) {
      throw new Error("leaked sandbox: " + engine.liveCount);
    }
  });

  await postReport({ ok: true, userAgent: navigator.userAgent, results });
} catch (err) {
  await postReport({ ok: false, fatal: String(err?.stack || err) });
}
</script>
</body>
</html>
`;

const chromeBin = findChromeBinary();
const userDataDir = mkdtempSync(join(tmpdir(), "moonjs-chrome-"));
let wasmFetched = false;
let resolveReport;
const reportPromise = new Promise((r) => {
  resolveReport = r;
});

const server = createServer((req, res) => {
  const urlPath = (req.url || "/").split("?")[0];
  if (req.method === "POST" && urlPath === "/__report") {
    let body = "";
    req.on("data", (chunk) => {
      body += chunk;
    });
    req.on("end", () => {
      res.writeHead(204);
      res.end();
      try {
        resolveReport(JSON.parse(body));
      } catch (e) {
        resolveReport({ ok: false, fatal: `Invalid report JSON: ${e}` });
      }
    });
    return;
  }
  if (urlPath === "/" || urlPath === "/index.html") {
    res.writeHead(200, { "content-type": MIME[".html"] });
    res.end(TEST_HTML);
    return;
  }
  if (urlPath.startsWith("/dist/")) {
    const rel = urlPath.slice("/dist/".length);
    if (rel.includes("..") || rel.includes("\\")) {
      res.writeHead(403);
      res.end("forbidden");
      return;
    }
    const filePath = join(DIST, rel);
    if (!existsSync(filePath)) {
      res.writeHead(404);
      res.end("not found");
      return;
    }
    if (rel === "moonjs.wasm") wasmFetched = true;
    const ext = extname(filePath);
    res.writeHead(200, {
      "content-type": MIME[ext] || "application/octet-stream",
      "cache-control": "no-store",
    });
    res.end(readFileSync(filePath));
    return;
  }
  res.writeHead(404);
  res.end("not found");
});

let child = null;
try {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const { port } = server.address();
  const url = `http://127.0.0.1:${port}/index.html`;

  console.log("=== MoonJS Headless Chromium Browser E2E Tests ===");
  console.log(`  [browser] ${chromeBin}`);

  let stderrBuf = "";
  child = spawn(
    chromeBin,
    [
      "--headless=new",
      "--no-sandbox",
      "--disable-gpu",
      "--disable-dev-shm-usage",
      "--disable-extensions",
      "--disable-background-networking",
      "--no-first-run",
      "--no-default-browser-check",
      `--user-data-dir=${userDataDir}`,
      url,
    ],
    { stdio: ["ignore", "ignore", "pipe"] },
  );
  child.stderr.on("data", (d) => {
    stderrBuf += d.toString();
  });

  const timeoutMs = 30_000;
  let timeoutId;
  let exitTimerId;
  const report = await Promise.race([
    reportPromise,
    new Promise((_, rej) => {
      timeoutId = setTimeout(
        () => rej(new Error(`Browser test timed out after ${timeoutMs}ms\n${stderrBuf.slice(-1000)}`)),
        timeoutMs,
      );
      timeoutId.unref();
    }),
    new Promise((_, rej) => {
      child.on("exit", (code, sig) => {
        exitTimerId = setTimeout(() => {
          rej(new Error(`Chrome exited before reporting (code=${code}, sig=${sig})\n${stderrBuf.slice(-1000)}`));
        }, 500);
        exitTimerId.unref();
      });
    }),
  ]);
  clearTimeout(timeoutId);
  clearTimeout(exitTimerId);

  assert.equal(report.ok, true, `Browser E2E failed: ${report.fatal || JSON.stringify(report)}`);
  assert.equal(wasmFetched, true, "Expected browser to fetch /dist/moonjs.wasm over HTTP");
  assert.match(report.userAgent, /Chrome|Chromium/i);

  for (const t of report.results) {
    console.log(`  PASS  ${t.name} (${t.ms} ms)`);
  }
  console.log(`  [ua]  ${report.userAgent}`);
  console.log(`\nALL ${report.results.length} HEADLESS BROWSER E2E TESTS PASSED!`);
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
  server.close();
  try {
    rmSync(userDataDir, { recursive: true, force: true, maxRetries: 5, retryDelay: 50 });
  } catch {}
}
