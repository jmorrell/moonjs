# MoonJS (`@jmorrell/moonjs`)

A hardened, zero-ambient-authority **ES2026 JavaScript engine** written in [MoonBit](https://www.moonbitlang.com/) and compiled strictly to **WasmGC**, with **~325-byte live VM pause/resume snapshots (`MJSN` v1)**.

Built for running untrusted LLM-generated code, user plugins, and multi-step durable agent workflows ("Code Mode") safely inside Node.js, Bun, Deno, Browsers, and Cloudflare Workers / Durable Objects — with zero runtime dependencies.

## Highlights

- **100.00% shipped ES2026 single-agent Test262** (`93,799 / 93,799` passing across `language`, `built-ins`, and `annexB` on pinned `tc39/test262@3bdf15a6e`).
- **Tiny WasmGC binary:** `~431 KiB` gzipped (`~1,250 KiB` `-Oz` raw) — compiled **exclusively to WasmGC** (never `--target js`) to preserve a hard WasmGC memory & prototype isolation boundary.
- **~325-byte live VM pause/resume snapshots (`MJSN` v1):** suspend arbitrary guest `async`/`await` execution (including concurrent `Promise.all`, closures, `Map`/`Set`, `try`/`catch`/`finally`, cyclic graphs, `URL`, `TextEncoder`, `AbortController`), serialize to a CRC32-verified `Uint8Array`, destroy the isolate, and resume in a completely different isolate or Cloudflare Durable Object.
- **Zero ambient authority:** guest code has **no** `fetch`, real wall-clock `setTimeout`/`setInterval`, `process`, filesystem, or host globals unless explicitly injected as capabilities.
- **Fuzz-hardened:** 108,000+ grammar, bytecode (`MSBC` v1), snapshot (`MJSN` v1), RegExp, and differential V8 fuzzing cases plus 21+ security regression suites enforcing step, heap, string, array, promise, and nesting-depth caps.
- **Batteries included by default:** host-delegated `Intl.*` + `Temporal` timezones (defaulting to `"UTC"` so host local timezone never leaks) and pure-data WinterCG Web Globals (`URL`, `URLSearchParams`, `TextEncoder`, `TextDecoder`, `atob`, `btoa`, `structuredClone`, `AbortController`, `AbortSignal`, `queueMicrotask`, captured `console`).

## Install

```bash
npm install @jmorrell/moonjs
```

Requires a WasmGC + JS String Builtins runtime (Node.js 22+, modern Chromium/Firefox/Safari, Bun, Deno, or Cloudflare Workers with `wasm_esm_integration_builtins`).

## Quickstarts

### 1. Code Mode (`Runtime.make`) — Node.js / TypeScript

Run untrusted async scripts with capability-scoped host tools and automatic concurrent `Promise.all` batching:

```ts
import { Runtime } from "@jmorrell/moonjs";

const runtime = Runtime.make({
  maxSteps: 2_000_000,
  maxMemoryBytes: 16 * 1024 * 1024,
  globals: {
    github: {
      issues: async (label: string) => [
        { id: 1, title: `Fix ${label}` },
        { id: 2, title: `Harden ${label}` },
      ],
      comments: async (id: number) => [`comment-on-${id}`],
    },
  },
});

const result = await runtime.execute(`
  console.log("Fetching issues...");
  const issues = await github.issues("security");
  const allComments = await Promise.all(
    issues.map((i) => github.comments(i.id)),
  );
  const u = new URL("https://example.com/report");
  u.searchParams.set("count", String(issues.length));
  return { url: u.href, comments: allComments.flat() };
`);

console.log(result);
// { ok: true, value: { url: "https://example.com/report?count=2", comments: [...] }, logs: ["Fetching issues..."], unhandledRejections: [] }
```

### 2. Durable Pause & Resume (`Sandbox.start` / `toBytes` / `fromBytes`)

Pause a running VM across process restarts, human-in-the-loop approvals, or Cloudflare Durable Object hibernations:

```ts
import { Sandbox } from "@jmorrell/moonjs";

// Isolate #1: run until guest awaits a host capability
const s1 = await Sandbox.start(
  `const approved = await tools.approve("deploy-prod");
   return approved ? "shipped" : "cancelled";`,
  { namespaces: { tools: [["approve", 1]] } },
);

// s1.status === "suspended", s1.pendingCalls[0] === { promiseId: 1, namespace: "tools", name: "approve", args: ["deploy-prod"], ... }
const snapshot: Uint8Array = s1.toBytes(); // ~325 bytes (MJSN v1 + CRC32)
const promiseId = s1.pendingCalls[0]!.promiseId;
s1.destroy();

// Hours later, in Isolate #2 (or another Worker / Durable Object):
const s2 = await Sandbox.fromBytes(snapshot);
s2.step([{ promiseId, ok: true, value: true }]);
// s2.status === "completed", s2.value === "shipped"
s2.destroy();
```

### 3. Cloudflare Workers & Durable Objects

`package.json` exposes a `"workerd"` export condition on `"@jmorrell/moonjs"`, so Wrangler and `@cloudflare/vite-plugin` automatically resolve `import { Runtime, Sandbox } from "@jmorrell/moonjs"` to the static-Wasm Workers entrypoint (`dist/workers.js`, zero `fs`, zero `fetch`, ~10 ms cold start). `"@jmorrell/moonjs/workers"` remains available as an explicit fallback for custom bundlers that do not enable the `workerd` condition:

```jsonc
// wrangler.jsonc
{
  "compatibility_date": "2026-12-01",
  "compatibility_flags": ["wasm_esm_integration_builtins"]
}
```

```ts
import { Runtime, Sandbox } from "@jmorrell/moonjs";

export default {
  async fetch(request: Request): Promise<Response> {
    const runtime = Runtime.make({ maxSteps: 500_000, maxMemoryBytes: 8 * 1024 * 1024 });
    const res = await runtime.execute(`
      const u = new URL("https://edge.example/hello?who=workers");
      return {
        who: u.searchParams.get("who"),
        eur: new Intl.NumberFormat("de-DE", { style: "currency", currency: "EUR" }).format(9.99),
      };
    `);
    return Response.json(res);
  },
};
```

### 4. Low-Level Multi-Turn `MoonEngine` / `MoonSandbox`

Reuse a single WasmGC `MoonEngine` across many fast, isolated sandboxes with synchronous or async host functions, ES modules, `AbortSignal` cancellation, and deterministic clocks:

```ts
import { createEngine } from "@jmorrell/moonjs";

const engine = await createEngine();
using sb = engine.createSandbox({
  limits: { maxSteps: 1_000_000, heapLimit: 16 * 1024 * 1024 },
  nowMs: 1700000000000,
  host: {
    add: (a, b) => Number(a) + Number(b),
  },
});

const { value, steps, heap, logs } = sb.eval(`
  console.log("sum");
  add(19, 23);
`);
// value === 42, logs === ["sum"]
```

## Defaults & Configuration

All three API surfaces (`Runtime.make`, `Sandbox.start`/`fromBytes`, `engine.createSandbox`) share consistent, secure defaults:

| Option | Default | Notes |
| --- | --- | --- |
| `intl` | `true` | Delegates `Intl.*` and `Temporal` timezone canonicalization to the host runtime's ICU engine. Set `intl: false` for pure-MoonBit fallback. |
| `timeZone` | `"UTC"` | Explicit default time zone when `intl: true` so the host machine's local timezone is never leaked. |
| `intlProvider` | `undefined` | Optional custom `(op, locale, optionsJson, value) => string` callback overriding default host `Intl`. |
| `webGlobals` | `true` | Pure-data WinterCG globals inside the WasmGC VM: `URL`, `URLSearchParams`, `TextEncoder`, `TextDecoder`, `atob`, `btoa`, `structuredClone`, `AbortController`, `AbortSignal`, `queueMicrotask`, and captured `console`. Set `webGlobals: false` for bare ES2026. |
| `limits.maxSteps` | `10_000_000` | Deterministic bytecode & native-loop fuel budget (uncatchable termination). |
| `limits.heapLimit` | `64 MiB` | Managed VM heap + backing buffer cap (uncatchable termination). |
| `limits.maxStringLen` | `16 MiB` | Pre-allocation cap on string length (in UTF-16 code units). |
| `limits.maxArrayLen` | `16 MiB` | Pre-allocation cap on array, typed array, and `Segmenter` lengths. |
| `limits.maxPendingPromises` | `10_000` | Cap on live unsettled Promises, reactions, and `queueMicrotask` jobs. |
| `limits.maxValueDepth` | `512` | Cap on JSON, `structuredClone`, and host wire-marshaling nesting depth. |

## Honest Tradeoffs

- **WasmGC-only:** requires runtimes with WebAssembly GC + JS String Builtins (Node 22+, modern browsers, Cloudflare Workers with `wasm_esm_integration_builtins`). MoonJS intentionally does not ship a JS-compiled fallback so host prototype/memory isolation is never weakened.
- **Single-agent ES2026:** multi-agent `Atomics.wait`/`SharedArrayBuffer` cross-thread workers and unshipped Stage-3 proposals (such as decorators) are intentionally excluded.
- **Pure-data globals only:** `fetch`, `setTimeout`/`setInterval`, `crypto.subtle`, streams, and filesystem APIs are intentionally omitted; inject only the capabilities each guest needs via `globals` / `host` / `namespaces`.
- **Snapshot scope (`MJSN` v1):** snapshots capture single-realm suspended sessions (between host turns, not mid-synchronous native call stack). `MJSN` v1 snapshots diff against the immutable built-in realm baseline, keeping paused approval snapshots at ~325 bytes even with `webGlobals: true` and `intl: true`. Restoring with `Sandbox.fromBytes(bytes, options)` resets the step fuel budget for the resumed turn and applies the restore call's `intl`/`timeZone`/`limits` options.

## Reproducing Builds, Tests, Fuzzing & Test262

```bash
# MoonBit unit tests (WasmGC + native)
npm run test:moon

# Build unified WasmGC (-Oz) binary + TypeScript SDK
npm run build
npm run typecheck

# Node.js security, resumable snapshot, Intl, and Web Globals suites
npm test

# Native 5-target fuzzing gauntlet (VM, MSBC v1, MJSN v1, RegExp, differential vs V8)
./fuzz/run.sh 20261228 3000

# Pinned Test262 suite (requires cloning tc39/test262 at commit 3bdf15a6e)
git clone https://github.com/tc39/test262.git .test262
git -C .test262 checkout 3bdf15a6e251c469fea90cc613486b84272785a7
python3 test262/run.py --exclude-intl
```

## License

MIT © 2026 Jeremy Morrell
