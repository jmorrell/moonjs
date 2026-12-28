// Cloudflare Workers / Wrangler / Durable Objects entrypoint (`@jmorrell/moonjs/workers`).
// Statically imports `./moonjs.wasm` so Workers pre-compile the `WebAssembly.Module` once
// at isolate startup (~10 ms cold start, zero `fs` or `fetch`).
//
// wrangler.jsonc requires:
//   "compatibility_flags": ["wasm_esm_integration_builtins"]

import rawWasmModule from "./moonjs.wasm";
import {
  createBoundEntrypoint,
  DEFAULT_LIMITS,
  decodeWireValue,
  encodeWireValue,
  hostV8IntlCall,
  MoonEngine,
  MoonSandbox,
  ResumableSandbox,
  Runtime as RuntimeInstance,
  SandboxError,
} from "./core.js";

export type {
  BinaryInput,
  CodeModeExecuteResult,
  CodeModeRuntimeOptions,
  DeterminismOptions,
  EncodeBudgetLimits,
  EvalResult,
  HostCallResolution,
  HostFn,
  IntlProvider,
  NamespaceSpec,
  PendingHostCall,
  ResumableRestoreOptions,
  ResumableSandboxOptions,
  SandboxAPI,
  SandboxLimits,
  SandboxOptions,
} from "./core.js";

export {
  DEFAULT_LIMITS,
  decodeWireValue,
  encodeWireValue,
  hostV8IntlCall,
  MoonEngine,
  MoonSandbox,
  ResumableSandbox,
  SandboxError,
};

/** Pre-compiled MoonJS WasmGC `WebAssembly.Module` bound at isolate startup. */
export const wasmModule: WebAssembly.Module = rawWasmModule;

const resolvedModule: Promise<WebAssembly.Module> = Promise.resolve(wasmModule);
const bound = createBoundEntrypoint(() => resolvedModule);

export const createEngine = bound.createEngine;
export const Sandbox = bound.Sandbox;
export const Runtime = bound.Runtime;
export type Runtime = RuntimeInstance;
