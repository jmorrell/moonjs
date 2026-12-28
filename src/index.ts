// Universal entrypoint (`@jmorrell/moonjs`) for Node.js 22+, Bun, Deno, and Browsers.
// Lazily loads & caches the bundled `moonjs.wasm` WasmGC module automatically,
// while supporting custom `wasmModule` / `wasmBytes` / `engine`.

import {
  compileMoonJsWasm,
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

const WASM_URL = new URL("./moonjs.wasm", import.meta.url);

let cachedModulePromise: Promise<WebAssembly.Module> | null = null;

async function loadDefaultWasmModule(): Promise<WebAssembly.Module> {
  if (WASM_URL.protocol === "file:") {
    const fsModuleName = "node:fs/promises";
    const { readFile } = (await import(fsModuleName)) as {
      readFile: (path: URL) => Promise<Uint8Array>;
    };
    const bytes = await readFile(WASM_URL);
    return compileMoonJsWasm(bytes);
  }
  const response = await fetch(WASM_URL);
  if (!response.ok) {
    throw new SandboxError(
      `Failed to fetch moonjs.wasm (${response.status} ${response.statusText})`,
    );
  }
  const bytes = await response.arrayBuffer();
  return compileMoonJsWasm(bytes);
}

function getDefaultModule(): Promise<WebAssembly.Module> {
  if (!cachedModulePromise) {
    cachedModulePromise = loadDefaultWasmModule().catch((err) => {
      cachedModulePromise = null;
      throw err;
    });
  }
  return cachedModulePromise;
}

const bound = createBoundEntrypoint(getDefaultModule);

export const createEngine = bound.createEngine;
export const Sandbox = bound.Sandbox;
export const Runtime = bound.Runtime;
export type Runtime = RuntimeInstance;
