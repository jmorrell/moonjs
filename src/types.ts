/// <reference lib="esnext.disposable" preserve="true" />
// Public TypeScript types, defaults, and error class for MoonJS (`@jmorrell/moonjs`).

import type { IntlProvider } from "./intl.js";

/** Binary byte input accepted by Wasm and snapshot APIs (compatible with TS 5.7+ Uint8Array & Node Buffer). */
export type BinaryInput = ArrayBufferLike | ArrayBufferView;

export interface SandboxLimits {
  maxSteps?: number | bigint;
  maxMemoryBytes?: number;
  maxStringLen?: number;
  maxArrayLen?: number;
  maxPendingPromises?: number;
  maxValueDepth?: number;
}

export interface DeterminismOptions {
  nowMs?: number;
  seed?: number | bigint | string;
}

export type IntlOption =
  | boolean
  | {
      timeZone?: string;
      provider?: IntlProvider;
    };

export interface SandboxOptions {
  limits?: SandboxLimits;
  determinism?: DeterminismOptions;
  /** Host-delegated `Intl.*` + Temporal timezones. Default: `true` (`"UTC"`). */
  intl?: IntlOption;
  /** Pure-data WinterCG Web Globals. Default: `true`. */
  webGlobals?: boolean;
  /** Strip erasable TypeScript syntax directly in the parser. Default: `false`. */
  stripTypes?: boolean;
  signal?: AbortSignal;
  checkCancelled?: () => boolean;
}

export type HostFn = (...args: never[]) => unknown;
export type GlobalsMap = Record<string, HostFn | Record<string, HostFn>>;
export type CapabilitiesSpec = Record<
  string,
  Array<string | [string, number]> | Record<string, number>
>;

/** Options for one-shot Code Mode execution (`Sandbox.run` / `engine.run`). */
export interface SandboxRunOptions extends SandboxOptions {
  globals?: GlobalsMap;
  name?: string;
}

export type RunResult =
  | {
      ok: true;
      value: unknown;
      error?: undefined;
      logs: string[];
      steps: number;
      heap: number;
      unhandledRejections: string[];
    }
  | {
      ok: false;
      value?: undefined;
      error: string;
      logs: string[];
      steps: number;
      heap: number;
      unhandledRejections: string[];
    };

/** Options for reusable multi-turn sandboxes (`Sandbox.create` / `engine.create`). */
export interface SandboxCreateOptions extends SandboxOptions {
  globals?: GlobalsMap;
}

export interface EvalOptions {
  name?: string;
  stripTypes?: boolean;
}

export interface AddModuleOptions {
  stripTypes?: boolean;
}

export interface EvalResult {
  value: unknown;
  steps: number;
  heap: number;
  logs: string[];
}

export interface LiveSandbox extends Disposable {
  eval(source: string, nameOrOptions?: string | EvalOptions): EvalResult;
  evalAsync(source: string, nameOrOptions?: string | EvalOptions): Promise<EvalResult>;
  addModule(url: string, source: string, options?: AddModuleOptions): void;
  setGlobal(name: string, value: unknown): void;
  defineHostFunction(name: string, fn: HostFn, arity?: number): void;
  setNowMs(ms: number): void;
  resetBudget(): void;
  collect(): void;
  readonly logs: string[];
  clearLogs(): void;
  destroy(): void;
  [Symbol.dispose](): void;
}

/** Options for durable pause/resume execution (`Sandbox.start` / `engine.start`). */
export interface SandboxStartOptions extends SandboxOptions {
  capabilities?: CapabilitiesSpec;
  name?: string;
}

/** Options for restoring a paused `MJSN` v1 snapshot (`Sandbox.fromBytes` / `engine.fromBytes`). */
export interface SandboxRestoreOptions extends SandboxOptions {
  capabilities?: CapabilitiesSpec;
}

export interface PendingHostCall {
  id: number;
  namespace: string;
  name: string;
  path: string;
  args: unknown[];
}

export type HostCallResolution =
  | { id: number; ok: true; value?: unknown }
  | { id: number; ok: false; error?: string };

export interface ResumableSandbox extends Disposable {
  readonly status: "completed" | "suspended" | "failed";
  readonly value: unknown;
  readonly error: string | undefined;
  readonly pendingCalls: PendingHostCall[];
  readonly logs: string[];
  readonly unhandledRejections: string[];
  readonly steps: number;
  readonly heap: number;
  toBytes(): Uint8Array<ArrayBuffer>;
  step(resolutions?: HostCallResolution[]): this;
  destroy(): void;
  [Symbol.dispose](): void;
}

export interface SandboxAPI {
  run(code: string, options?: SandboxRunOptions): Promise<RunResult>;
  create(options?: SandboxCreateOptions): Promise<LiveSandbox>;
  start(
    code: string,
    options?: SandboxStartOptions,
  ): Promise<ResumableSandbox>;
  fromBytes(
    bytes: BinaryInput,
    options?: SandboxRestoreOptions,
  ): Promise<ResumableSandbox>;
}

export interface Engine {
  readonly liveCount: number;
  readonly sessionLiveCount: number;
  run(code: string, options?: SandboxRunOptions): Promise<RunResult>;
  create(options?: SandboxCreateOptions): LiveSandbox;
  start(code: string, options?: SandboxStartOptions): ResumableSandbox;
  fromBytes(
    bytes: BinaryInput,
    options?: SandboxRestoreOptions,
  ): ResumableSandbox;
}

export type EngineConstructor = (abstract new (...args: never[]) => Engine) & {
  create(): Promise<Engine>;
  fromModule(wasmModule: WebAssembly.Module): Promise<Engine>;
  fromBytes(bytes: BinaryInput): Promise<Engine>;
};

export interface EncodeBudgetLimits {
  maxValueDepth?: number;
  maxStringLen?: number;
  maxArrayLen?: number;
  maxMemoryBytes?: number;
}

export const DEFAULT_LIMITS: Readonly<Required<SandboxLimits>> = Object.freeze({
  maxSteps: 10_000_000,
  maxMemoryBytes: 64 * 1024 * 1024,
  maxStringLen: 16 * 1024 * 1024,
  maxArrayLen: 16 * 1024 * 1024,
  maxPendingPromises: 10_000,
  maxValueDepth: 512,
});

export class SandboxError extends Error {
  readonly terminated: boolean;
  readonly steps: number;
  readonly heap: number;

  constructor(
    message: string,
    opts?: { terminated?: boolean; steps?: number; heap?: number },
  ) {
    super(message);
    this.name = "SandboxError";
    this.terminated = opts?.terminated ?? false;
    this.steps = opts?.steps ?? 0;
    this.heap = opts?.heap ?? 0;
  }
}
