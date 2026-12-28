// Cloudflare Workers / Wrangler / Durable Objects entrypoint (`@jmorrell/moonjs/workers`).
// Statically imports `./moonjs.wasm` so Workers pre-compile the `WebAssembly.Module` once
// at isolate startup (~10 ms cold start, zero `fs` or `fetch`).
//
// wrangler.jsonc requires:
//   "compatibility_flags": ["wasm_esm_integration_builtins"]

import rawWasmModule from "./moonjs.wasm";
import { createBoundEntrypoint } from "./core.js";
import type { Engine as EngineInstance, EngineConstructor, SandboxAPI } from "./types.js";

export { hostV8IntlCall, type IntlProvider } from "./intl.js";
export { decodeWireValue, encodeWireValue } from "./wire.js";
export * from "./types.js";

/** Pre-compiled MoonJS WasmGC `WebAssembly.Module` bound at isolate startup. */
export const wasmModule: WebAssembly.Module = rawWasmModule;

const resolvedModule: Promise<WebAssembly.Module> = Promise.resolve(wasmModule);
const bound = createBoundEntrypoint(() => resolvedModule);

export const Sandbox: Readonly<SandboxAPI> = bound.Sandbox;
export const Engine: EngineConstructor = bound.Engine;
export type Engine = EngineInstance;
