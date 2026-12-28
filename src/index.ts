// Universal entrypoint (`@jmorrell/moonjs`) for Node.js 22+, Bun, Deno, and Browsers.
// Lazily loads & caches the bundled `moonjs.wasm` WasmGC module automatically.

import { createBoundEntrypoint } from "./core.js";
import { SandboxError, type Engine as EngineInstance, type EngineConstructor, type SandboxAPI } from "./types.js";
import { compileMoonJsWasm } from "./wire.js";

export { hostV8IntlCall, type IntlProvider } from "./intl.js";
export { decodeWireValue, encodeWireValue } from "./wire.js";
export * from "./types.js";

const WASM_URL = new URL("./moonjs.wasm", import.meta.url);
let cachedModulePromise: Promise<WebAssembly.Module> | null = null;

async function loadDefaultWasmModule(): Promise<WebAssembly.Module> {
  if (WASM_URL.protocol === "file:") {
    const fsModuleName = "node:fs/promises";
    const { readFile } = (await import(fsModuleName)) as {
      readFile: (path: URL) => Promise<Uint8Array>;
    };
    return compileMoonJsWasm(await readFile(WASM_URL));
  }
  const response = await fetch(WASM_URL);
  if (!response.ok) {
    throw new SandboxError(
      `Failed to fetch moonjs.wasm (${response.status} ${response.statusText})`,
    );
  }
  return compileMoonJsWasm(await response.arrayBuffer());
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

export const Sandbox: Readonly<SandboxAPI> = bound.Sandbox;
export const Engine: EngineConstructor = bound.Engine;
export type Engine = EngineInstance;
