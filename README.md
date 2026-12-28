# MoonJS (`@jmorrell/moonjs`)

A hardened, zero-ambient-authority **ES2026 JavaScript engine** written in [MoonBit](https://www.moonbitlang.com/) and compiled strictly to **WasmGC**, with **~358-byte live VM pause/resume snapshots (`MJSN` v1)**.

Built for running untrusted LLM-generated code, user plugins, and multi-step durable agent workflows ("Code Mode") safely inside Node.js, Bun, Deno, Browsers, and Cloudflare Workers / Durable Objects — with zero runtime dependencies.

## Highlights

- **100.00% shipped ES2026 single-agent Test262** (`93,799 / 93,799` passing across `language`, `built-ins`, and `annexB` on pinned `tc39/test262@3bdf15a6e`).
- **One coherent API (`Sandbox` + optional `Engine`):** one-shot `Sandbox.run()`, multi-turn `Sandbox.create()`, and durable `Sandbox.start()` / `Sandbox.fromBytes()` all share unified options (`limits`, `determinism`, `intl`, `webGlobals`) and **rich structured wire values** (`Uint8Array` & all TypedArrays, `ArrayBuffer`, `Date`, `Map`, `Set`, `BigInt`, `RegExp`, `Error`, `undefined`, `NaN`/`Infinity`/`-0`, plain objects, arrays).
- **Tiny WasmGC binary:** `~443 KiB` gzipped (`~1,292 KiB` `-Oz` raw) — compiled **exclusively to WasmGC** (never `--target js`) to preserve a hard WasmGC memory & prototype isolation boundary.
- **~358-byte live VM pause/resume snapshots (`MJSN` v1):** suspend arbitrary guest `async`/`await` execution (including concurrent `Promise.all`, closures, `Map`/`Set`, `try`/`catch`/`finally`, cyclic graphs, `URL`, `Headers`, `Blob`, `EventTarget`, `AbortController`, independent 256-bit ChaCha20 CSPRNG state, and pending host calls with rich structured arguments), serialize to a CRC32-verified `Uint8Array`, destroy the isolate, and resume in a completely different isolate or Cloudflare Durable Object.
- **Zero ambient authority:** guest code has **no** `fetch`, real wall-clock `setTimeout`/`setInterval`, `crypto.subtle`, `process`, filesystem, or host globals unless explicitly injected as capabilities.
- **Fuzz-hardened:** 108,000+ grammar, bytecode (`MSBC` v1), snapshot (`MJSN` v1), RegExp, and differential V8 fuzzing cases plus 22+ security regression suites enforcing step, memory, string, array, promise, and nesting-depth caps.
- **Opt-in erasable TypeScript (`stripTypes: true`):** strip TypeScript type annotations, interfaces, type aliases, generics, `as` / `satisfies` / `!`, `abstract` classes, overloads, `declare` blocks, and `import type` / `export type` directly inside the parser (zero extra pass, exact original line/column numbers preserved in stack traces; plain JS remains default `stripTypes: false`).
- **14+ pure-data Web Globals + Host `Intl` by default:** host-delegated `Intl.*` + `Temporal` timezones (defaulting to `"UTC"` so host local timezone never leaks) and pure-data WinterCG Web Globals (`URL`, `URLSearchParams`, `TextEncoder`, `TextDecoder`, `atob`, `btoa`, `structuredClone`, `AbortController`, `AbortSignal`, `DOMException`, `Event`, `CustomEvent`, `EventTarget`, `crypto.getRandomValues` / `crypto.randomUUID`, `Headers`, `Blob`, `performance.now` / `performance.timeOrigin`, `queueMicrotask`, captured `console`).

## Install

```bash
npm install @jmorrell/moonjs
```

Requires a WasmGC + JS String Builtins runtime (Node.js 22+, modern Chromium/Firefox/Safari, Bun, Deno, or Cloudflare Workers with `wasm_esm_integration_builtins`).

## Quickstarts

### 1. One-Shot Code Mode (`Sandbox.run`)

Run untrusted async scripts with capability-scoped sync or async host tools, automatic concurrent `Promise.all` batching, and rich structured values (`Uint8Array`, `Date`, `Map`, `Set`, `BigInt`, `RegExp`, etc.):

```ts
import { Sandbox } from "@jmorrell/moonjs";

const result = await Sandbox.run(
  `
  console.log("Fetching issues...");
  const issues = await github.issues("security");
  const allComments = await Promise.all(
    issues.map((i) => github.comments(i.id)),
  );
  const headers = new Headers({ "x-request-id": crypto.randomUUID() });
  const blob = new Blob([JSON.stringify(allComments)], { type: "application/json" });
  return {
    requestId: headers.get("X-Request-Id"),
    payload: await blob.bytes(),
    generatedAt: new Date(),
  };
  `,
  {
    limits: { maxSteps: 2_000_000, maxMemoryBytes: 16 * 1024 * 1024 },
    determinism: { nowMs: 1700000000000, seed: "run-123" },
    globals: {
      github: {
        issues: async (label: string) => [
          { id: 1, title: `Fix ${label}` },
          { id: 2, title: `Harden ${label}` },
        ],
        comments: async (id: number) => [`comment-on-${id}`],
      },
    },
  },
);

console.log(result);
// { ok: true, value: { requestId: "...", payload: Uint8Array(...), generatedAt: Date }, logs: ["Fetching issues..."], steps: ..., heap: ..., unhandledRejections: [] }
```

### 2. Multi-Turn Reusable Sandbox (`Sandbox.create`)

Keep a live sandbox across multiple `eval` / `evalAsync` turns with ES modules, sync or async nested host functions, deterministic clocks/PRNG, and `AbortSignal` cancellation:

```ts
import { Sandbox } from "@jmorrell/moonjs";

using sb = await Sandbox.create({
  limits: { maxSteps: 1_000_000, maxMemoryBytes: 16 * 1024 * 1024 },
  determinism: { nowMs: 1700000000000, seed: 42 },
  globals: {
    add: (a: number, b: number) => a + b,
    store: {
      get: async (key: string) => new Uint8Array([1, 2, 3]),
    },
  },
});

sb.addModule("mod:math", "export const answer = 42;");
const { value, steps, heap, logs } = await sb.evalAsync(`
  const { answer } = await import("mod:math");
  const bytes = await store.get("k");
  console.log("loaded", bytes.byteLength);
  add(answer, bytes.byteLength);
`);
// value === 45, logs === ["loaded 3"]
```

### 3. Durable Pause & Resume (`Sandbox.start` / `toBytes` / `Sandbox.fromBytes`)

Pause a running VM across process restarts, human-in-the-loop approvals, or Cloudflare Durable Object hibernations — preserving rich structured values in pending host calls and resolutions:

```ts
import { Sandbox } from "@jmorrell/moonjs";

// Isolate #1: run until guest awaits a host capability
const s1 = await Sandbox.start(
  `const receipt = await tools.approve("deploy-prod", new Uint8Array([1, 2, 3]));
   return { approved: receipt.get("ok"), at: receipt.get("at") };`,
  { capabilities: { tools: [["approve", 2]] } },
);

// s1.status === "suspended"
// s1.pendingCalls[0] === { id: 1, namespace: "tools", name: "approve", path: "tools.approve", args: ["deploy-prod", Uint8Array(3)] }
const snapshot: Uint8Array = s1.toBytes(); // ~358 bytes for typical approval pauses (MJSN v1 + CRC32)
const callId = s1.pendingCalls[0]!.id;
s1.destroy();

// Hours later, in Isolate #2 (or another Worker / Durable Object):
const s2 = await Sandbox.fromBytes(snapshot);
s2.step([
  {
    id: callId,
    ok: true,
    value: new Map<string, unknown>([
      ["ok", true],
      ["at", new Date("2026-01-01T00:00:00Z")],
    ]),
  },
]);
// s2.status === "completed", s2.value === { approved: true, at: Date(2026-01-01T00:00:00Z) }
s2.destroy();
```

### 4. Per-Tenant Isolation (`Engine`)

Use `Engine` directly when you want separate WasmGC linear-instance tables per tenant or need to load a custom `WebAssembly.Module` / bytes:

```ts
import { Engine } from "@jmorrell/moonjs";

const engine = await Engine.create(); // or Engine.fromModule(mod) / Engine.fromBytes(bytes)
const res = await engine.run("return new Headers({ 'X-Env': 'tenant-a' }).get('x-env')");
// res.value === "tenant-a", engine.liveCount === 0, engine.sessionLiveCount === 0
```

### 5. Cloudflare Workers & Durable Objects

`package.json` exposes a `"workerd"` export condition on `"@jmorrell/moonjs"`, so Wrangler and `@cloudflare/vite-plugin` automatically resolve `import { Sandbox, Engine } from "@jmorrell/moonjs"` to the static-Wasm Workers entrypoint (`dist/workers.js`, zero `fs`, zero `fetch`, ~10 ms cold start). `"@jmorrell/moonjs/workers"` remains available as an explicit fallback for custom bundlers that do not enable the `workerd` condition:

```jsonc
// wrangler.jsonc
{
  "compatibility_date": "2026-12-01",
  "compatibility_flags": ["wasm_esm_integration_builtins"]
}
```

```ts
import { Sandbox } from "@jmorrell/moonjs";

export default {
  async fetch(request: Request): Promise<Response> {
    const res = await Sandbox.run(
      `
      const u = new URL("https://edge.example/hello?who=workers");
      return {
        who: u.searchParams.get("who"),
        id: crypto.randomUUID(),
        eur: new Intl.NumberFormat("de-DE", { style: "currency", currency: "EUR" }).format(9.99),
      };
      `,
      { limits: { maxSteps: 500_000, maxMemoryBytes: 8 * 1024 * 1024 } },
    );
    return Response.json(res);
  },
};
```

### 6. Opt-In Erasable TypeScript (`stripTypes: true`)

Run TypeScript directly without a separate transpiler — types are erased on the fly inside MoonJS's parser, preserving exact original line & column numbers in stack traces (matching Node's `--strip-types` / TS `erasableSyntaxOnly`):

```ts
import { Sandbox } from "@jmorrell/moonjs";

interface Issue {
  id: number;
  title: string;
}

const result = await Sandbox.run(
  `
  interface Summary { count: number; titles: readonly string[]; }
  const pick = <T, K extends keyof T>(items: readonly T[], key: K): T[K][] =>
    items.map((item) => item[key]);

  const issues: Issue[] = await github.issues("security");
  return { count: issues.length, titles: pick(issues, "title") } satisfies Summary;
  `,
  {
    stripTypes: true,
    globals: {
      github: {
        issues: async (label: string): Promise<Issue[]> => [
          { id: 1, title: `Fix ${label}` },
        ],
      },
    },
  },
);
```

In `Sandbox.create()`, modules registered via `sb.addModule("mod:util.ts", src)` with `.ts` / `.mts` suffixes automatically strip types (or pass `{ stripTypes: true | false }` per `eval` / `evalAsync` / `addModule` call). Non-erasable constructs that require runtime codegen (`enum`, runtime `namespace`, constructor parameter properties, JSX) raise a clear `SyntaxError`.

## Defaults & Configuration

Every API surface (`Sandbox.run`, `Sandbox.create`, `Sandbox.start`, `Sandbox.fromBytes`, and `Engine.*`) accepts the exact same unified `SandboxOptions`:

| Option | Default | Notes |
| --- | --- | --- |
| `limits.maxSteps` | `10_000_000` | Deterministic bytecode & native-loop fuel budget (uncatchable termination). |
| `limits.maxMemoryBytes` | `64 MiB` | Managed VM heap + backing buffer cap (uncatchable termination). |
| `limits.maxStringLen` | `16 MiB` | Pre-allocation cap on string length (in UTF-16 code units). |
| `limits.maxArrayLen` | `16 MiB` | Pre-allocation cap on array, typed array, `Headers`, `Blob`, and `Segmenter` lengths. |
| `limits.maxPendingPromises` | `10_000` | Cap on live unsettled Promises, reactions, and `queueMicrotask` jobs. |
| `limits.maxValueDepth` | `512` | Cap on JSON, `structuredClone`, and host wire-marshaling nesting depth. |
| `determinism.nowMs` | `1700000000000` | Initial deterministic guest clock for `Date.now()`, `new Date()`, `Temporal.Now`, and `performance.timeOrigin` (zero host wall-clock leak; pass `Date.now()` explicitly if desired). |
| `determinism.seed` | Host 256-bit `crypto` entropy | Deterministic seed (`number \| bigint \| string`) driving `Math.random()` and an independent 256-bit ChaCha20 CSPRNG for `crypto.getRandomValues()` and `crypto.randomUUID()`. When omitted, seeded directly from host `globalThis.crypto.getRandomValues` entropy on startup. |
| `intl` | `true` (`"UTC"`) | `boolean \| { timeZone?: string; provider?: IntlProvider }`. Delegates `Intl.*` and `Temporal` timezone canonicalization to the host runtime's ICU engine with default `"UTC"` (zero host TZ leak). Set `intl: false` for pure-MoonBit fallback. |
| `webGlobals` | `true` | Pure-data WinterCG globals inside the WasmGC VM: `URL`, `URLSearchParams`, `TextEncoder`, `TextDecoder`, `atob`, `btoa`, `structuredClone`, `AbortController`, `AbortSignal`, `DOMException`, `Event`, `CustomEvent`, `EventTarget`, `crypto` (`getRandomValues`/`randomUUID`), `Headers`, `Blob`, `performance` (`now`/`timeOrigin`), `queueMicrotask`, and captured `console`. Set `webGlobals: false` for bare ES2026. |
| `stripTypes` | `false` | Opt-in erasable TypeScript syntax stripping directly inside the parser (matching Node `--strip-types` / TS `erasableSyntaxOnly`). Preserves exact source line/column numbers and snapshot mode in `MJSN` v1 flags. Rejects runtime-transform TS syntax (`enum`, `namespace`, constructor parameter properties) with a clear `SyntaxError`. |
| `signal` | `undefined` | Host `AbortSignal` to cancel guest execution or pending async host turns immediately. |
| `checkCancelled` | `undefined` | Cooperative cancellation callback checked during execution. |

## Honest Tradeoffs

- **WasmGC-only:** requires runtimes with WebAssembly GC + JS String Builtins (Node 22+, modern browsers, Cloudflare Workers with `wasm_esm_integration_builtins`). MoonJS intentionally does not ship a JS-compiled fallback so host prototype/memory isolation is never weakened.
- **Single-agent ES2026:** multi-agent `Atomics.wait`/`SharedArrayBuffer` cross-thread workers and unshipped Stage-3 proposals (such as decorators) are intentionally excluded.
- **Pure-data globals only:** `fetch`, `setTimeout`/`setInterval`, `crypto.subtle`, `ReadableStream`/`WritableStream`, and filesystem APIs are intentionally omitted; inject only the capabilities each guest needs via `globals` or `capabilities`.
- **Snapshot scope (`MJSN` v1):** snapshots capture single-realm suspended sessions (between host turns, not mid-synchronous native call stack). `MJSN` v1 snapshots diff against the immutable built-in realm baseline, keeping paused approval snapshots at ~358 bytes even with all 14+ Web Globals, 256-bit ChaCha20 state, and `intl: true`. Restoring with `Sandbox.fromBytes(bytes, options)` resets the step fuel budget for the resumed turn and applies the restore call's `limits`/`intl`/`determinism` options.

## Reproducing Builds, Tests, Fuzzing & Test262

```bash
# MoonBit unit tests (WasmGC + native)
npm run test:moon

# Build unified WasmGC (-Oz) binary + TypeScript SDK
npm run build
npm run typecheck

# Node.js security, resumable snapshot, Intl, and Web Globals suites
npm test

# Cloudflare Workers (workerd) and Chromium browser suites
npm run test:workers
npm run test:browser

# Native 5-target fuzzing gauntlet (VM, MSBC v1, MJSN v1, RegExp, differential vs V8)
./fuzz/run.sh 20261228 3000

# Pinned Test262 suite (requires cloning tc39/test262 at commit 3bdf15a6e)
git clone https://github.com/tc39/test262.git .test262
git -C .test262 checkout 3bdf15a6e251c469fea90cc613486b84272785a7
python3 test262/run.py --exclude-intl
```

## License

MIT © 2026 Jeremy Morrell
