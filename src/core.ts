/// <reference lib="esnext.disposable" preserve="true" />
// MoonJS Core WasmGC Embedder SDK (strict TypeScript, zero runtime dependencies).
// Runs in Node.js 22+, Bun, Deno, Browsers, and Cloudflare Workers (workerd).
// Zero ambient authority; capability-clean host callbacks, MJSN v1 live VM snapshots,
// default host Intl.* delegation (UTC default), and default pure-data WinterCG webGlobals.

import {
  hostV8IntlCall,
  safeErrorMessage,
  type IntlProvider,
} from "./intl.js";

export { hostV8IntlCall, type IntlProvider };

/** Binary byte input accepted by Wasm and snapshot APIs (compatible with TS 5.7+ Uint8Array & Node Buffer). */
export type BinaryInput = ArrayBufferLike | ArrayBufferView;

export interface SandboxLimits {
  maxSteps?: number | bigint;
  heapLimit?: number;
  maxStringLen?: number;
  maxArrayLen?: number;
  maxPendingPromises?: number;
  maxValueDepth?: number;
}

export type HostFn = (...args: never[]) => unknown | Promise<unknown>;

export interface SandboxOptions {
  limits?: SandboxLimits;
  host?: Record<string, HostFn>;
  signal?: AbortSignal;
  checkCancelled?: () => boolean;
  /** Host-delegated `Intl.*` + Temporal timezone canonicalization. Default: `true`. */
  intl?: boolean;
  /** Default IANA time zone when `intl` is enabled. Default: `"UTC"`. */
  timeZone?: string;
  /** Optional custom host `Intl` provider callback (used when `intl !== false`). */
  intlProvider?: IntlProvider;
  /** Pure-data WinterCG Web Globals (`URL`, `TextEncoder`, `AbortController`, etc.). Default: `true`. */
  webGlobals?: boolean;
  /** Deterministic `Date.now()` epoch timestamp in milliseconds. */
  nowMs?: number;
}

export interface EvalResult {
  value: unknown;
  steps: number;
  heap: number;
  logs: string[];
}

export interface DeterminismOptions {
  nowMs?: number;
  seed?: number | bigint | string;
}

export type NamespaceSpec = Record<
  string,
  Array<string | [string, number]> | Record<string, number>
>;

export interface ResumableRestoreOptions {
  maxSteps?: number | bigint;
  maxMemoryBytes?: number;
  limits?: SandboxLimits;
  namespaces?: NamespaceSpec;
  /** Host-delegated `Intl.*` + Temporal timezone canonicalization. Default: `true`. */
  intl?: boolean;
  /** Default IANA time zone when `intl` is enabled. Default: `"UTC"`. */
  timeZone?: string;
  /** Optional custom host `Intl` provider callback (used when `intl !== false`). */
  intlProvider?: IntlProvider;
  /**
   * For `Sandbox.start`: enable pure-data WinterCG Web Globals (default: `true`).
   * For `Sandbox.fromBytes`: if specified, strictly verifies the snapshot matches this mode.
   */
  webGlobals?: boolean;
  signal?: AbortSignal;
  checkCancelled?: () => boolean;
  engine?: MoonEngine;
  wasmBytes?: BinaryInput;
  wasmModule?: WebAssembly.Module;
}

export interface ResumableSandboxOptions extends ResumableRestoreOptions {
  determinism?: DeterminismOptions;
  name?: string;
}

export interface PendingHostCall {
  promiseId: number;
  namespace: string;
  name: string;
  args: unknown[];
  argsJson: string;
}

export interface HostCallResolution {
  promiseId: number;
  ok: boolean;
  value?: unknown;
  valueJson?: string;
  error?: string;
}

export interface CodeModeRuntimeOptions {
  maxSteps?: number | bigint;
  maxMemoryBytes?: number;
  limits?: SandboxLimits;
  determinism?: DeterminismOptions;
  globals?: Record<string, HostFn | Record<string, HostFn>>;
  /** Host-delegated `Intl.*` + Temporal timezone canonicalization. Default: `true`. */
  intl?: boolean;
  /** Default IANA time zone when `intl` is enabled. Default: `"UTC"`. */
  timeZone?: string;
  /** Optional custom host `Intl` provider callback (used when `intl !== false`). */
  intlProvider?: IntlProvider;
  /** Pure-data WinterCG Web Globals (`URL`, `TextEncoder`, `AbortController`, etc.). Default: `true`. */
  webGlobals?: boolean;
  signal?: AbortSignal;
  checkCancelled?: () => boolean;
  engine?: MoonEngine;
  wasmBytes?: BinaryInput;
  wasmModule?: WebAssembly.Module;
}

export interface CodeModeExecuteResult {
  ok: boolean;
  value?: unknown;
  error?: string;
  logs: string[];
  unhandledRejections: string[];
}

export interface EncodeBudgetLimits {
  maxDepth?: number;
  maxValueDepth?: number;
  maxStringLen?: number;
  maxArrayLen?: number;
  heapLimit?: number;
}

export interface SandboxAPI {
  start(
    code: string,
    options?: ResumableSandboxOptions,
  ): Promise<ResumableSandbox>;
  fromBytes(
    bytes: BinaryInput,
    options?: ResumableRestoreOptions,
  ): Promise<ResumableSandbox>;
}

export const DEFAULT_LIMITS: Readonly<Required<SandboxLimits>> = Object.freeze({
  maxSteps: 10_000_000,
  heapLimit: 64 * 1024 * 1024,
  maxStringLen: 16 * 1024 * 1024,
  maxArrayLen: 16 * 1024 * 1024,
  maxPendingPromises: 10_000,
  maxValueDepth: 512,
});

const MAX_INT32 = 0x7fff_ffff;
const MAX_DEPTH = 1024;
const MAX_UINT64 = 0xffff_ffff_ffff_ffffn;
const HAS_OWN = Object.prototype.hasOwnProperty;

interface WasmJsStringCompileOptions {
  builtins: string[];
  importedStringConstants: string;
}

type WasmCompileFn = (
  bytes: BufferSource,
  options?: WasmJsStringCompileOptions,
) => Promise<WebAssembly.Module>;

export function compileMoonJsWasm(
  bytes: BinaryInput,
): Promise<WebAssembly.Module> {
  const compile = WebAssembly.compile as WasmCompileFn;
  const u8 = toUint8Array(bytes);
  // Copy into a fresh ArrayBuffer-backed view only if backed by SharedArrayBuffer.
  const src: BufferSource =
    u8.buffer instanceof ArrayBuffer
      ? (u8 as Uint8Array<ArrayBuffer>)
      : new Uint8Array(u8);
  return compile(src, {
    builtins: ["js-string"],
    importedStringConstants: "wasm:js/string-constants",
  });
}

interface NodeBufferLike {
  from(
    input: ArrayBufferLike | string,
    byteOffsetOrEncoding?: number | string,
    byteLength?: number,
  ): Uint8Array & { toString(encoding: string): string };
}

function getNodeBuffer(): NodeBufferLike | null {
  const maybe = (globalThis as { Buffer?: NodeBufferLike }).Buffer;
  return maybe && typeof maybe.from === "function" ? maybe : null;
}

function validateIntLimit(name: string, value: unknown, max = MAX_INT32): number {
  if (typeof value !== "number" || !Number.isFinite(value) || value < 0) {
    throw new RangeError(
      `Sandbox limit '${name}' must be a finite non-negative number`,
    );
  }
  return Math.min(Math.trunc(value), max);
}

function validateStepsLimit(value: unknown): bigint {
  let big: bigint;
  if (typeof value === "bigint" && value >= 0n) {
    big = value;
  } else if (typeof value === "number" && Number.isFinite(value) && value >= 0) {
    big = BigInt(Math.trunc(value));
  } else {
    throw new RangeError(
      "Sandbox limit 'maxSteps' must be a finite non-negative integer",
    );
  }
  return big > MAX_UINT64 ? MAX_UINT64 : big;
}

function bytesToBase64(bytes: Uint8Array): string {
  const Buf = getNodeBuffer();
  if (Buf) {
    return Buf.from(bytes.buffer, bytes.byteOffset, bytes.byteLength).toString(
      "base64",
    );
  }
  let bin = "";
  const chunk = 0x8000;
  for (let i = 0; i < bytes.length; i += chunk) {
    bin += String.fromCharCode(...bytes.subarray(i, i + chunk));
  }
  return btoa(bin);
}

function b64CharVal(c: number): number {
  if (c >= 65 && c <= 90) return c - 65;
  if (c >= 97 && c <= 122) return c - 71;
  if (c >= 48 && c <= 57) return c + 4;
  if (c === 43) return 62;
  if (c === 47) return 63;
  return -1;
}

function validateStrictBase64(b64: string): boolean {
  if (typeof b64 !== "string" || (b64.length & 3) !== 0) return false;
  const len = b64.length;
  if (len === 0) return true;
  let pad = 0;
  if (b64.charCodeAt(len - 1) === 61) {
    pad = 1;
    if (b64.charCodeAt(len - 2) === 61) pad = 2;
  }
  const dataEnd = len - pad;
  for (let i = 0; i < dataEnd; i++) {
    if (b64CharVal(b64.charCodeAt(i)) < 0) return false;
  }
  if (pad === 1) {
    const v = b64CharVal(b64.charCodeAt(len - 2));
    if ((v & 3) !== 0) return false;
  } else if (pad === 2) {
    const v = b64CharVal(b64.charCodeAt(len - 3));
    if ((v & 15) !== 0) return false;
  }
  return true;
}

function base64ToBytes(b64: string): Uint8Array<ArrayBuffer> {
  if (!validateStrictBase64(b64)) {
    throw new SandboxError("Malformed base64 bytes wire tag");
  }
  if (b64.length === 0) return new Uint8Array(0);
  const Buf = getNodeBuffer();
  if (Buf) {
    const buf = Buf.from(b64, "base64");
    const out = new Uint8Array(buf.byteLength);
    out.set(buf);
    return out;
  }
  const bin = atob(b64);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

function toUint8Array(input: BinaryInput): Uint8Array {
  if (input instanceof Uint8Array) return input;
  if (input instanceof ArrayBuffer) return new Uint8Array(input);
  if (ArrayBuffer.isView(input)) {
    return new Uint8Array(input.buffer, input.byteOffset, input.byteLength);
  }
  if (
    typeof SharedArrayBuffer !== "undefined" &&
    input instanceof SharedArrayBuffer
  ) {
    return new Uint8Array(input);
  }
  throw new TypeError(
    "Binary input must be a Uint8Array, ArrayBuffer, or ArrayBufferView",
  );
}

function definePlainProps(src: Record<string, unknown>): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  for (const k of Object.keys(src)) {
    Object.defineProperty(out, k, {
      value: decodeWireValue(src[k]),
      enumerable: true,
      writable: true,
      configurable: true,
    });
  }
  return out;
}

/**
 * Decode the symmetric, unforgeable wire format produced by `packages/wasm/lib.mbt`.
 * Plain objects are always wrapped as `{"$t":"obj","v":{...}}` and populated with
 * `Object.defineProperty` so guest keys named `"__proto__"` or `"$t"` can never
 * forge wire tags or pollute prototypes.
 */
export function decodeWireValue(val: unknown): unknown {
  if (val === null || typeof val !== "object") return val;
  if (Array.isArray(val)) return val.map(decodeWireValue);
  const rec = val as Record<string, unknown>;
  switch (rec.$t) {
    case "undef":
      return undefined;
    case "num":
      if (rec.v === "NaN") return NaN;
      if (rec.v === "Infinity") return Infinity;
      if (rec.v === "-Infinity") return -Infinity;
      if (rec.v === "-0") return -0;
      return Number(rec.v);
    case "bigint":
      if (typeof rec.v !== "string") {
        throw new SandboxError("Malformed bigint wire tag");
      }
      return BigInt(rec.v);
    case "symbol":
      return Symbol(typeof rec.v === "string" ? rec.v : "");
    case "bytes":
      if (typeof rec.v === "string") return base64ToBytes(rec.v);
      if (Array.isArray(rec.v)) {
        const out = new Uint8Array(rec.v.length);
        for (let i = 0; i < rec.v.length; i++) {
          const b = rec.v[i];
          if (typeof b !== "number" || !Number.isInteger(b) || b < 0 || b > 255) {
            throw new SandboxError("Malformed byte element in wire tag");
          }
          out[i] = b;
        }
        return out;
      }
      throw new SandboxError("Malformed bytes wire tag");
    case "obj":
      if (!rec.v || typeof rec.v !== "object" || Array.isArray(rec.v)) {
        throw new SandboxError("Malformed obj wire tag");
      }
      return definePlainProps(rec.v as Record<string, unknown>);
    default:
      return definePlainProps(rec);
  }
}

interface EncodeBudget {
  maxDepth: number;
  maxStringLen: number;
  maxArrayLen: number;
  maxNodes: number;
  maxBytes: number;
  nodes: number;
  bytes: number;
}

function makeEncodeBudget(
  maxDepthOrLimits?: number | EncodeBudgetLimits,
): EncodeBudget {
  if (maxDepthOrLimits && typeof maxDepthOrLimits === "object") {
    const maxBytes = Math.max(
      65536,
      maxDepthOrLimits.heapLimit ?? DEFAULT_LIMITS.heapLimit,
    );
    return {
      maxDepth:
        maxDepthOrLimits.maxDepth ?? maxDepthOrLimits.maxValueDepth ?? 512,
      maxStringLen:
        maxDepthOrLimits.maxStringLen ?? DEFAULT_LIMITS.maxStringLen,
      maxArrayLen: maxDepthOrLimits.maxArrayLen ?? DEFAULT_LIMITS.maxArrayLen,
      maxNodes: Math.min(262_144, Math.floor(maxBytes / 16)),
      maxBytes,
      nodes: 0,
      bytes: 0,
    };
  }
  return {
    maxDepth: typeof maxDepthOrLimits === "number" ? maxDepthOrLimits : 512,
    maxStringLen: DEFAULT_LIMITS.maxStringLen,
    maxArrayLen: DEFAULT_LIMITS.maxArrayLen,
    maxNodes: 262_144,
    maxBytes: DEFAULT_LIMITS.heapLimit,
    nodes: 0,
    bytes: 0,
  };
}

function chargeEncode(budget: EncodeBudget, extraBytes = 0): void {
  budget.nodes += 1;
  budget.bytes += 16 + extraBytes;
  if (budget.nodes > budget.maxNodes || budget.bytes > budget.maxBytes) {
    throw new RangeError("Marshaled value exceeds sandbox limit");
  }
}

function encodeWireInner(
  val: unknown,
  depth: number,
  budget: EncodeBudget,
): unknown {
  if (depth > budget.maxDepth) {
    throw new RangeError("Maximum value depth exceeded");
  }
  if (val === undefined) {
    chargeEncode(budget);
    return { $t: "undef" };
  }
  if (val === null || typeof val === "boolean") {
    chargeEncode(budget);
    return val;
  }
  if (typeof val === "string") {
    if (val.length > budget.maxStringLen) {
      throw new RangeError("Invalid string length");
    }
    chargeEncode(budget, val.length * 2);
    return val;
  }
  if (typeof val === "number") {
    chargeEncode(budget);
    if (Number.isNaN(val)) return { $t: "num", v: "NaN" };
    if (val === Infinity) return { $t: "num", v: "Infinity" };
    if (val === -Infinity) return { $t: "num", v: "-Infinity" };
    if (Object.is(val, -0)) return { $t: "num", v: "-0" };
    return val;
  }
  if (typeof val === "bigint") {
    const s = val.toString();
    if (s.length > budget.maxStringLen) {
      throw new RangeError("Invalid string length");
    }
    chargeEncode(budget, s.length * 2);
    return { $t: "bigint", v: s };
  }
  if (typeof val === "symbol") {
    const desc = val.description ?? "";
    if (desc.length > budget.maxStringLen) {
      throw new RangeError("Invalid string length");
    }
    chargeEncode(budget, desc.length * 2);
    return { $t: "symbol", v: desc };
  }
  if (val instanceof Uint8Array || val instanceof ArrayBuffer) {
    const bytes = val instanceof Uint8Array ? val : new Uint8Array(val);
    if (bytes.byteLength > budget.maxArrayLen) {
      throw new RangeError("Array length exceeds sandbox limit");
    }
    chargeEncode(budget, bytes.byteLength * 2);
    return { $t: "bytes", v: bytesToBase64(bytes) };
  }
  if (Array.isArray(val)) {
    if (val.length > budget.maxArrayLen) {
      throw new RangeError("Array length exceeds sandbox limit");
    }
    chargeEncode(budget);
    const out = new Array<unknown>(val.length);
    for (let i = 0; i < val.length; i++) {
      if (HAS_OWN.call(val, i)) {
        out[i] = encodeWireInner(val[i], depth + 1, budget);
      } else {
        chargeEncode(budget);
        out[i] = { $t: "undef" };
      }
    }
    return out;
  }
  if (typeof val === "object") {
    chargeEncode(budget);
    const rec = val as Record<string, unknown>;
    const inner: Record<string, unknown> = Object.create(null);
    for (const k of Object.keys(rec)) {
      if (k.length > budget.maxStringLen) {
        throw new RangeError("Invalid string length");
      }
      budget.bytes += k.length * 2;
      if (budget.bytes > budget.maxBytes) {
        throw new RangeError("Marshaled value exceeds sandbox limit");
      }
      inner[k] = encodeWireInner(rec[k], depth + 1, budget);
    }
    return { $t: "obj", v: inner };
  }
  chargeEncode(budget);
  return { $t: "undef" };
}

/**
 * Encode any host JS value into the symmetric wire format understood by `packages/wasm/lib.mbt`.
 * Enforces depth, string length, array length, and aggregate node/byte budgets before serialization.
 */
export function encodeWireValue(
  val: unknown,
  depth = 0,
  maxDepthOrLimits: number | EncodeBudgetLimits = 512,
): unknown {
  return encodeWireInner(val, depth, makeEncodeBudget(maxDepthOrLimits));
}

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

interface WasmExports {
  sandbox_create(
    ctxId: number,
    maxStepsLo: number,
    maxStepsHi: number,
    heapLimit: number,
    maxStringLen: number,
    maxArrayLen: number,
    maxPendingPromises: number,
    maxValueDepth: number,
    webGlobals: number,
  ): number;
  sandbox_destroy(handle: number): void;
  sandbox_live_count(): number;
  sandbox_define_host_fn(
    handle: number,
    globalName: string,
    hostName: string,
    arity: number,
  ): void;
  sandbox_set_global_json(
    handle: number,
    name: string,
    valueJson: string,
  ): string;
  sandbox_add_module(handle: number, url: string, source: string): void;
  sandbox_set_now_ms(handle: number, ms: number): void;
  sandbox_reset_budget(handle: number): void;
  sandbox_collect(handle: number): void;
  sandbox_logs(handle: number): string;
  sandbox_clear_logs(handle: number): void;
  sandbox_eval(handle: number, source: string, name: string): string;
  sandbox_eval_async_start(handle: number, source: string, name: string): string;
  sandbox_eval_async_finish(handle: number): string;
  sandbox_resolve_pending(
    handle: number,
    token: number,
    valueJson: string,
  ): string;
  sandbox_reject_pending(
    handle: number,
    token: number,
    message: string,
  ): string;
  sandbox_cancel_all_pending(handle: number, message: string): string;
  sandbox_take_unhandled(handle: number): string;
  session_start(ctxId: number, source: string, configJson: string): string;
  session_step(handle: number, resolutionsJson: string): string;
  session_to_bytes_b64(handle: number): string;
  session_from_bytes_b64(
    ctxId: number,
    b64: string,
    configJson: string,
  ): string;
  session_destroy(handle: number): void;
  session_live_count(): number;
}

type AsyncEvent =
  | { terminal: true; error: SandboxError }
  | { terminal?: false; token: number; gen: number; ok: true; value: unknown }
  | { terminal?: false; token: number; gen: number; ok: false; error: string };

interface HostContextCommon {
  signal: AbortSignal | null;
  checkCancelled: (() => boolean) | null;
  enableHostIntl: boolean;
  defaultTimeZone: string;
  intlProvider: IntlProvider | null;
  maxArrayLen: number;
  disposed: boolean;
}

interface SessionHostContext extends HostContextCommon {
  readonly kind: "session";
}

interface ClassicHostContext extends HostContextCommon {
  readonly kind: "classic";
  hostFns: Map<string, HostFn>;
  encodeLimits: Readonly<{
    maxDepth: number;
    maxStringLen: number;
    maxArrayLen: number;
    heapLimit: number;
  }>;
  turnGen: number;
  nextToken: number;
  queue: AsyncEvent[];
  waiter: ((ev: AsyncEvent) => void) | null;
  waitForEvent(): Promise<AsyncEvent>;
  pushEvent(item: AsyncEvent): void;
  clearQueue(): void;
}

type HostContext = SessionHostContext | ClassicHostContext;

function validateSignalOption(signal: unknown): AbortSignal | null {
  if (signal === undefined || signal === null) return null;
  const s = signal as Partial<AbortSignal>;
  if (
    typeof s !== "object" ||
    typeof s.aborted !== "boolean" ||
    typeof s.addEventListener !== "function" ||
    typeof s.removeEventListener !== "function"
  ) {
    throw new TypeError("Sandbox option 'signal' must be an AbortSignal");
  }
  return signal as AbortSignal;
}

function validateCheckCancelledOption(
  fn: unknown,
): (() => boolean) | null {
  if (fn === undefined || fn === null) return null;
  if (typeof fn !== "function") {
    throw new TypeError("Sandbox option 'checkCancelled' must be a function");
  }
  return fn as () => boolean;
}

function validateIntlProviderOption(fn: unknown): IntlProvider | null {
  if (fn === undefined || fn === null) return null;
  if (typeof fn !== "function") {
    throw new TypeError("Sandbox option 'intlProvider' must be a function");
  }
  return fn as IntlProvider;
}

function makeClassicHostContext(opts: {
  hostFns: Map<string, HostFn>;
  signal: AbortSignal | null;
  checkCancelled: (() => boolean) | null;
  enableHostIntl: boolean;
  defaultTimeZone: string;
  intlProvider: IntlProvider | null;
  encodeLimits: ClassicHostContext["encodeLimits"];
}): ClassicHostContext {
  const ctx: ClassicHostContext = {
    kind: "classic",
    ...opts,
    maxArrayLen: opts.encodeLimits.maxArrayLen,
    disposed: false,
    turnGen: 0,
    nextToken: 1,
    queue: [],
    waiter: null,
    waitForEvent() {
      if (ctx.queue.length > 0) {
        return Promise.resolve(ctx.queue.shift()!);
      }
      return new Promise<AsyncEvent>((resolve) => {
        ctx.waiter = resolve;
      });
    },
    pushEvent(item: AsyncEvent) {
      if (ctx.disposed && !item.terminal) return;
      if (ctx.waiter) {
        const resolve = ctx.waiter;
        ctx.waiter = null;
        resolve(item);
      } else {
        ctx.queue.push(item);
      }
    },
    clearQueue() {
      ctx.queue.length = 0;
    },
  };
  return ctx;
}

function normalizeNamespacesOption(
  namespaces: NamespaceSpec | undefined,
): Record<string, Array<[string, number]>> | undefined {
  if (!namespaces || typeof namespaces !== "object") return undefined;
  const out: Record<string, Array<[string, number]>> = Object.create(null);
  for (const [nsName, entry] of Object.entries(namespaces)) {
    if (Array.isArray(entry)) {
      out[nsName] = entry.map((item) => {
        if (typeof item === "string") return [item, 1] as [string, number];
        if (Array.isArray(item) && typeof item[0] === "string") {
          return [
            item[0],
            typeof item[1] === "number" ? item[1] | 0 : 1,
          ] as [string, number];
        }
        throw new TypeError(`Invalid namespace method descriptor in '${nsName}'`);
      });
    } else if (entry && typeof entry === "object") {
      out[nsName] = Object.entries(entry).map(([fnName, arity]) => [
        fnName,
        typeof arity === "number" ? arity | 0 : 1,
      ]);
    } else {
      throw new TypeError(`Namespace '${nsName}' must be an array or object`);
    }
  }
  return out;
}

interface WireSessionConfig {
  maxSteps?: number | string;
  maxMemoryBytes?: number;
  maxStringLen?: number;
  maxArrayLen?: number;
  maxPendingPromises?: number;
  maxValueDepth?: number;
  name?: string;
  webGlobals?: boolean;
  determinism?: { nowMs?: number; seed?: number | string };
  namespaces?: Record<string, Array<[string, number]>>;
}

function buildSessionConfig(
  options: ResumableSandboxOptions,
  isRestore: boolean,
): { cfg: WireSessionConfig; maxArrayLen: number } {
  const cfg: WireSessionConfig = {};
  const lim = options.limits || {};
  const maxSteps = options.maxSteps ?? lim.maxSteps;
  if (maxSteps !== undefined) {
    const big = validateStepsLimit(maxSteps);
    cfg.maxSteps =
      big <= BigInt(Number.MAX_SAFE_INTEGER) ? Number(big) : big.toString();
  }
  const maxMem = options.maxMemoryBytes ?? lim.heapLimit;
  if (maxMem !== undefined) {
    cfg.maxMemoryBytes = validateIntLimit("maxMemoryBytes", maxMem);
  }
  if (lim.maxStringLen !== undefined) {
    cfg.maxStringLen = validateIntLimit("maxStringLen", lim.maxStringLen);
  }
  let maxArrayLen = DEFAULT_LIMITS.maxArrayLen;
  if (lim.maxArrayLen !== undefined) {
    maxArrayLen = validateIntLimit("maxArrayLen", lim.maxArrayLen);
    cfg.maxArrayLen = maxArrayLen;
  }
  if (lim.maxPendingPromises !== undefined) {
    cfg.maxPendingPromises = validateIntLimit(
      "maxPendingPromises",
      lim.maxPendingPromises,
    );
  }
  if (lim.maxValueDepth !== undefined) {
    cfg.maxValueDepth = validateIntLimit(
      "maxValueDepth",
      lim.maxValueDepth,
      MAX_DEPTH,
    );
  }
  if (options.name !== undefined) {
    cfg.name = String(options.name);
  }
  if (options.webGlobals !== undefined) {
    cfg.webGlobals = Boolean(options.webGlobals);
  } else if (!isRestore) {
    cfg.webGlobals = true;
  }
  if (options.determinism !== undefined && options.determinism !== null) {
    const d = options.determinism;
    const det: { nowMs?: number; seed?: number | string } = {};
    if (d.nowMs !== undefined) {
      const n = Number(d.nowMs);
      if (!Number.isFinite(n)) {
        throw new RangeError("Determinism nowMs must be a finite number");
      }
      det.nowMs = n;
    }
    if (d.seed !== undefined) {
      if (typeof d.seed === "bigint") {
        if (d.seed < 0n || d.seed > MAX_UINT64) {
          throw new RangeError(
            "Determinism seed must be an unsigned 64-bit integer",
          );
        }
        det.seed = d.seed.toString();
      } else if (typeof d.seed === "string") {
        det.seed = d.seed;
      } else if (
        typeof d.seed === "number" &&
        Number.isFinite(d.seed) &&
        d.seed >= 0
      ) {
        det.seed = Math.trunc(d.seed);
      } else {
        throw new RangeError("Determinism seed must be a non-negative integer");
      }
    }
    cfg.determinism = det;
  }
  if (options.namespaces !== undefined) {
    cfg.namespaces = normalizeNamespacesOption(options.namespaces);
  }
  return { cfg, maxArrayLen };
}

interface RawSessionEnvelope {
  err?: string;
  handle: number;
  status: "completed" | "suspended" | "failed";
  valueJson?: string;
  error?: string;
  pendingCalls?: Array<{
    promiseId: number;
    namespace: string;
    name: string;
    argsJson: string;
  }>;
  logs?: string[];
  unhandledRejections?: string[];
  steps?: number;
  heap?: number;
}

function parseSessionValueJson(valueJson: string | undefined): unknown {
  if (valueJson === undefined || valueJson === "") return undefined;
  return JSON.parse(valueJson);
}

function parsePendingCalls(
  rawCalls: RawSessionEnvelope["pendingCalls"],
): PendingHostCall[] {
  if (!Array.isArray(rawCalls)) return [];
  return rawCalls.map((c) => {
    const parsed: unknown = c.argsJson ? JSON.parse(c.argsJson) : [];
    if (!Array.isArray(parsed)) {
      throw new SandboxError("Malformed pending call arguments");
    }
    return {
      promiseId: c.promiseId,
      namespace: c.namespace,
      name: c.name,
      argsJson: c.argsJson,
      args: parsed,
    };
  });
}

let createMoonSandboxInternal!: (
  exports: WasmExports,
  contexts: Map<number, HostContext>,
  handle: number,
  ctxId: number,
  ctx: ClassicHostContext,
) => MoonSandbox;

let createResumableSandboxInternal!: (
  exports: WasmExports,
  contexts: Map<number, HostContext>,
  ctxId: number,
  ctx: SessionHostContext,
  env: RawSessionEnvelope,
) => ResumableSandbox;

let createRuntimeInternal!: (
  options: CodeModeRuntimeOptions,
  sandbox: SandboxAPI,
) => Runtime;

function createResumableSandboxFromEnvelope(
  exports: WasmExports,
  contexts: Map<number, HostContext>,
  ctxId: number,
  ctx: SessionHostContext,
  raw: string,
): ResumableSandbox {
  let handle: number | undefined;
  try {
    const parsed = JSON.parse(raw) as RawSessionEnvelope;
    if (parsed.err !== undefined) {
      throw new SandboxError(parsed.err);
    }
    handle = parsed.handle;
    return createResumableSandboxInternal(exports, contexts, ctxId, ctx, parsed);
  } catch (err) {
    ctx.disposed = true;
    contexts.delete(ctxId);
    if (typeof handle === "number") {
      try {
        exports.session_destroy(handle);
      } catch {}
    }
    throw err;
  }
}

export class MoonEngine {
  #exports: WasmExports;
  #contexts: Map<number, HostContext>;
  #nextCtxId = 1;

  private constructor(exports: WasmExports, contexts: Map<number, HostContext>) {
    this.#exports = exports;
    this.#contexts = contexts;
  }

  /**
   * Instantiate a MoonJS WasmGC engine from raw `.wasm` bytes.
   */
  static async fromBytes(bytes: BinaryInput): Promise<MoonEngine> {
    const mod = await compileMoonJsWasm(bytes);
    return MoonEngine.fromModule(mod);
  }

  /**
   * Instantiate a MoonJS WasmGC engine from a pre-compiled `WebAssembly.Module`
   * (e.g. Cloudflare Workers static `.wasm` import).
   */
  static async fromModule(wasmModule: WebAssembly.Module): Promise<MoonEngine> {
    const contexts = new Map<number, HostContext>();
    const imports: WebAssembly.Imports = {
      moonjs_host: {
        // Bulletproof non-throwing imports: host JS exceptions NEVER unwind through WasmGC.
        call_host(ctxId: number, name: string, argsJson: string): string {
          try {
            const ctx = contexts.get(ctxId);
            if (!ctx || ctx.disposed || ctx.kind !== "classic") {
              return "E:Sandbox disposed";
            }
            const fn = ctx.hostFns.get(name);
            if (!fn) return `E:Host function '${name}' is not available`;
            const args = decodeWireValue(JSON.parse(argsJson)) as unknown[];
            const turnGen = ctx.turnGen;
            const res = fn(...(args as never[]));
            const isThenable =
              res !== null &&
              (typeof res === "object" || typeof res === "function") &&
              typeof (res as PromiseLike<unknown>).then === "function";
            if (ctx.disposed) {
              if (isThenable) {
                Promise.resolve(res).then(
                  () => {},
                  () => {},
                );
              }
              return "E:Sandbox disposed";
            }
            if (isThenable) {
              const token = ctx.nextToken++;
              Promise.resolve(res).then(
                (v) => {
                  if (!ctx.disposed && ctx.turnGen === turnGen) {
                    ctx.pushEvent({ token, gen: turnGen, ok: true, value: v });
                  }
                },
                (e: unknown) => {
                  if (!ctx.disposed && ctx.turnGen === turnGen) {
                    ctx.pushEvent({
                      token,
                      gen: turnGen,
                      ok: false,
                      error: safeErrorMessage(e),
                    });
                  }
                },
              );
              return `P:${token}`;
            }
            return (
              "O:" + JSON.stringify(encodeWireValue(res, 0, ctx.encodeLimits))
            );
          } catch (e) {
            return "E:" + safeErrorMessage(e);
          }
        },
        check_cancelled(ctxId: number): number {
          try {
            const ctx = contexts.get(ctxId);
            if (!ctx || ctx.disposed) return 1;
            if (ctx.signal && ctx.signal.aborted) return 1;
            if (ctx.checkCancelled && ctx.checkCancelled()) return 1;
            return 0;
          } catch {
            return 1;
          }
        },
        intl_call(
          ctxId: number,
          op: string,
          locale: string,
          optionsJson: string,
          value: string,
        ): string {
          try {
            const ctx = contexts.get(ctxId);
            if (!ctx || ctx.disposed || !ctx.enableHostIntl) return "";
            if (ctx.intlProvider) {
              return String(ctx.intlProvider(op, locale, optionsJson, value));
            }
            return hostV8IntlCall(
              op,
              locale,
              optionsJson,
              value,
              ctx.defaultTimeZone,
              ctx.maxArrayLen,
            );
          } catch (e) {
            const prefix = e instanceof TypeError ? "TypeError:" : "";
            return "E:" + prefix + safeErrorMessage(e);
          }
        },
      },
    };
    // Node.js 22 compatibility: if the runtime did not fold imported string constants
    // at compile time, supply them via an import namespace so instantiation succeeds.
    const stringConstants: Record<string, string> = Object.create(null);
    let hasStringConstants = false;
    for (const imp of WebAssembly.Module.imports(wasmModule)) {
      if (imp.module === "wasm:js/string-constants") {
        stringConstants[imp.name] = imp.name;
        hasStringConstants = true;
      }
    }
    if (hasStringConstants) {
      imports["wasm:js/string-constants"] =
        stringConstants as unknown as WebAssembly.ModuleImports;
    }
    const instance = await WebAssembly.instantiate(wasmModule, imports);
    return new MoonEngine(instance.exports as unknown as WasmExports, contexts);
  }

  get liveCount(): number {
    return this.#exports.sandbox_live_count();
  }

  get sessionLiveCount(): number {
    return this.#exports.session_live_count();
  }

  #allocCtxId(): number {
    let id = this.#nextCtxId;
    while (this.#contexts.has(id)) {
      id = id === MAX_INT32 ? 1 : id + 1;
    }
    this.#nextCtxId = id === MAX_INT32 ? 1 : id + 1;
    return id;
  }

  #registerSessionContext(
    options: ResumableRestoreOptions,
    maxArrayLen: number,
  ): { ctxId: number; ctx: SessionHostContext } {
    const signal = validateSignalOption(options.signal);
    const checkCancelled = validateCheckCancelledOption(options.checkCancelled);
    const enableHostIntl = options.intl ?? true;
    const defaultTimeZone =
      options.timeZone !== undefined ? String(options.timeZone) : "UTC";
    const intlProvider = validateIntlProviderOption(options.intlProvider);
    const ctx: SessionHostContext = {
      kind: "session",
      signal,
      checkCancelled,
      enableHostIntl,
      defaultTimeZone,
      intlProvider,
      maxArrayLen,
      disposed: false,
    };
    const ctxId = this.#allocCtxId();
    this.#contexts.set(ctxId, ctx);
    return { ctxId, ctx };
  }

  /**
   * Start a resumable sandbox session inside this WasmGC engine instance.
   */
  startSandbox(
    code: string,
    options: ResumableSandboxOptions = {},
  ): ResumableSandbox {
    const { cfg, maxArrayLen } = buildSessionConfig(options, false);
    const { ctxId, ctx } = this.#registerSessionContext(options, maxArrayLen);
    let raw: string;
    try {
      raw = this.#exports.session_start(ctxId, String(code), JSON.stringify(cfg));
    } catch (e) {
      ctx.disposed = true;
      this.#contexts.delete(ctxId);
      throw new SandboxError(`Sandbox trapped: ${safeErrorMessage(e)}`, {
        terminated: true,
      });
    }
    return createResumableSandboxFromEnvelope(
      this.#exports,
      this.#contexts,
      ctxId,
      ctx,
      raw,
    );
  }

  /**
   * Restore a paused `MJSN` v1 snapshot inside this WasmGC engine instance.
   */
  restoreSandbox(
    bytes: BinaryInput,
    options: ResumableRestoreOptions = {},
  ): ResumableSandbox {
    const u8 = toUint8Array(bytes);
    const { cfg, maxArrayLen } = buildSessionConfig(options, true);
    const effectiveHeapLimit = cfg.maxMemoryBytes ?? DEFAULT_LIMITS.heapLimit;
    const maxSnapshotBytes = Math.min(
      256 * 1024 * 1024,
      Math.max(1024 * 1024, effectiveHeapLimit * 2),
    );
    if (u8.byteLength > maxSnapshotBytes) {
      throw new SandboxError(
        `Snapshot size (${u8.byteLength} bytes) exceeds limit (${maxSnapshotBytes} bytes)`,
      );
    }
    const b64 = bytesToBase64(u8);
    const { ctxId, ctx } = this.#registerSessionContext(options, maxArrayLen);
    let raw: string;
    try {
      raw = this.#exports.session_from_bytes_b64(
        ctxId,
        b64,
        JSON.stringify(cfg),
      );
    } catch (e) {
      ctx.disposed = true;
      this.#contexts.delete(ctxId);
      throw new SandboxError(`Sandbox trapped: ${safeErrorMessage(e)}`, {
        terminated: true,
      });
    }
    return createResumableSandboxFromEnvelope(
      this.#exports,
      this.#contexts,
      ctxId,
      ctx,
      raw,
    );
  }

  /**
   * Create a classic multi-turn `MoonSandbox` inside this WasmGC engine instance.
   * Defaults to `intl: true` (UTC), `webGlobals: true`, and `DEFAULT_LIMITS`.
   */
  createSandbox(options: SandboxOptions = {}): MoonSandbox {
    const raw = { ...DEFAULT_LIMITS, ...(options.limits || {}) };
    const maxStepsBig = validateStepsLimit(raw.maxSteps);
    const heapLimit = validateIntLimit("heapLimit", raw.heapLimit);
    const maxStringLen = validateIntLimit("maxStringLen", raw.maxStringLen);
    const maxArrayLen = validateIntLimit("maxArrayLen", raw.maxArrayLen);
    const maxPendingPromises = validateIntLimit(
      "maxPendingPromises",
      raw.maxPendingPromises,
    );
    const maxValueDepth = validateIntLimit(
      "maxValueDepth",
      raw.maxValueDepth,
      MAX_DEPTH,
    );

    const signal = validateSignalOption(options.signal);
    const checkCancelled = validateCheckCancelledOption(options.checkCancelled);
    const enableHostIntl = options.intl ?? true;
    const defaultTimeZone =
      options.timeZone !== undefined ? String(options.timeZone) : "UTC";
    const intlProvider = validateIntlProviderOption(options.intlProvider);
    const webGlobals = options.webGlobals ?? true;
    const nowMs = options.nowMs !== undefined ? Number(options.nowMs) : undefined;
    const hostEntries = options.host ? Object.entries(options.host) : [];
    const hostFns = new Map<string, HostFn>();
    const hostDefs: Array<[string, number]> = [];
    for (const [name, fn] of hostEntries) {
      if (typeof fn !== "function") {
        throw new TypeError(`Host capability '${name}' must be a function`);
      }
      hostFns.set(name, fn);
      hostDefs.push([name, fn.length | 0]);
    }

    const ctxId = this.#allocCtxId();
    const ctx = makeClassicHostContext({
      hostFns,
      signal,
      checkCancelled,
      enableHostIntl,
      defaultTimeZone,
      intlProvider,
      encodeLimits: Object.freeze({
        maxDepth: maxValueDepth,
        maxStringLen,
        maxArrayLen,
        heapLimit,
      }),
    });
    this.#contexts.set(ctxId, ctx);

    const maxStepsLo = Number(maxStepsBig & 0xffff_ffffn) | 0;
    const maxStepsHi = Number((maxStepsBig >> 32n) & 0xffff_ffffn) | 0;
    let handle: number;
    try {
      handle = this.#exports.sandbox_create(
        ctxId,
        maxStepsLo,
        maxStepsHi,
        heapLimit,
        maxStringLen,
        maxArrayLen,
        maxPendingPromises,
        maxValueDepth,
        webGlobals ? 1 : 0,
      );
    } catch (err) {
      ctx.disposed = true;
      this.#contexts.delete(ctxId);
      throw err;
    }

    const sb = createMoonSandboxInternal(
      this.#exports,
      this.#contexts,
      handle,
      ctxId,
      ctx,
    );
    try {
      if (nowMs !== undefined) {
        this.#exports.sandbox_set_now_ms(handle, nowMs);
      }
      for (const [name, arity] of hostDefs) {
        this.#exports.sandbox_define_host_fn(handle, name, name, arity);
      }
      return sb;
    } catch (err) {
      sb.destroy();
      throw err;
    }
  }
}

interface ParsedClassicEnvelope {
  pendingResult: boolean;
  pending: number;
  value: unknown;
  steps: number;
  heap: number;
  logs: string[];
}

export class MoonSandbox {
  #exports: WasmExports;
  #contexts: Map<number, HostContext>;
  #handle: number;
  #ctxId: number;
  #ctx: ClassicHostContext;
  #state: "idle" | "evaluating" | "disposed" = "idle";

  static {
    createMoonSandboxInternal = (exports, contexts, handle, ctxId, ctx) =>
      new MoonSandbox(exports, contexts, handle, ctxId, ctx);
  }

  private constructor(
    exports: WasmExports,
    contexts: Map<number, HostContext>,
    handle: number,
    ctxId: number,
    ctx: ClassicHostContext,
  ) {
    this.#exports = exports;
    this.#contexts = contexts;
    this.#handle = handle;
    this.#ctxId = ctxId;
    this.#ctx = ctx;
  }

  defineHostFunction(
    globalName: string,
    fn: HostFn,
    arity: number = fn.length,
  ): void {
    if (typeof fn !== "function") {
      throw new TypeError(`Host capability '${globalName}' must be a function`);
    }
    this.#withBusy(() => {
      this.#ctx.hostFns.set(globalName, fn);
      this.#callWasm(() =>
        this.#exports.sandbox_define_host_fn(
          this.#handle,
          globalName,
          globalName,
          arity | 0,
        ),
      );
    });
  }

  setGlobal(name: string, value: unknown): void {
    this.#ensureIdle();
    const wire = JSON.stringify(encodeWireValue(value, 0, this.#ctx.encodeLimits));
    this.#withBusy(() => {
      const raw = this.#callWasm(() =>
        this.#exports.sandbox_set_global_json(this.#handle, name, wire),
      );
      this.#parseEnvelope(raw);
    });
  }

  addModule(url: string, source: string): void {
    this.#withBusy(() => {
      this.#callWasm(() =>
        this.#exports.sandbox_add_module(this.#handle, url, source),
      );
    });
  }

  setNowMs(ms: number): void {
    this.#withBusy(() => {
      this.#callWasm(() =>
        this.#exports.sandbox_set_now_ms(this.#handle, Number(ms)),
      );
    });
  }

  resetBudget(): void {
    this.#withBusy(() => {
      this.#callWasm(() => this.#exports.sandbox_reset_budget(this.#handle));
    });
  }

  collect(): void {
    this.#withBusy(() => {
      this.#callWasm(() => this.#exports.sandbox_collect(this.#handle));
    });
  }

  /**
   * Snapshot of all `console` output lines captured by this sandbox so far.
   */
  get logs(): string[] {
    this.#ensureAlive();
    const raw = this.#callWasm(() => this.#exports.sandbox_logs(this.#handle));
    return JSON.parse(raw) as string[];
  }

  /**
   * Clear all captured `console` output lines on this sandbox.
   */
  clearLogs(): void {
    this.#withBusy(() => {
      this.#callWasm(() => this.#exports.sandbox_clear_logs(this.#handle));
    });
  }

  eval(source: string, name = "<sandbox>"): EvalResult {
    return this.#withBusy(() => {
      this.#ctx.turnGen++;
      try {
        const raw = this.#callWasm(() =>
          this.#exports.sandbox_eval(this.#handle, source, name),
        );
        if (this.#isDisposed()) {
          throw new SandboxError("Sandbox has been destroyed", {
            terminated: true,
          });
        }
        const res = this.#parseEnvelope(raw);
        return {
          value: res.value,
          steps: res.steps,
          heap: res.heap,
          logs: res.logs,
        };
      } finally {
        this.#ctx.turnGen++;
        this.#ctx.clearQueue();
      }
    });
  }

  /**
   * Evaluate JS and settle any async host Promises incrementally via a single FIFO queue,
   * racing cleanly against `signal` and `destroy()`. Unwraps top-level returned Promises
   * and reports unhandled rejections.
   */
  async evalAsync(source: string, name = "<sandbox>"): Promise<EvalResult> {
    this.#ensureIdle();
    const signal = this.#ctx.signal;
    if (signal && signal.aborted) {
      throw new SandboxError("Execution cancelled", { terminated: true });
    }

    const logStart = this.logs.length;
    this.#state = "evaluating";
    const turnGen = ++this.#ctx.turnGen;
    this.#ctx.clearQueue();
    let onAbort: (() => void) | null = null;
    try {
      if (signal) {
        onAbort = () =>
          this.#ctx.pushEvent({
            terminal: true,
            error: new SandboxError("Execution cancelled", {
              terminated: true,
            }),
          });
        signal.addEventListener("abort", onAbort, { once: true });
      }

      const startRaw = this.#callWasm(() =>
        this.#exports.sandbox_eval_async_start(this.#handle, source, name),
      );
      this.#ensureAlive();
      let result = this.#parseEnvelope(startRaw, true);
      let pendingResult = result.pendingResult;
      let pendingCount = result.pending;

      while (true) {
        while (pendingCount > 0) {
          this.#ensureAlive();
          if (signal && signal.aborted) {
            throw new SandboxError("Execution cancelled", { terminated: true });
          }
          const item = await this.#ctx.waitForEvent();
          if (item.terminal) throw item.error;
          if (item.gen !== turnGen) continue;
          this.#ensureAlive();
          if (signal && signal.aborted) {
            throw new SandboxError("Execution cancelled", { terminated: true });
          }

          let wire: string | null = null;
          let encodeErr: string | null = null;
          if (item.ok) {
            try {
              wire = JSON.stringify(
                encodeWireValue(item.value, 0, this.#ctx.encodeLimits),
              );
            } catch (e) {
              encodeErr = safeErrorMessage(e);
            }
          }
          const raw = this.#callWasm(() =>
            item.ok && encodeErr === null
              ? this.#exports.sandbox_resolve_pending(
                  this.#handle,
                  item.token,
                  wire!,
                )
              : this.#exports.sandbox_reject_pending(
                  this.#handle,
                  item.token,
                  encodeErr ?? (item.ok ? "Encode error" : item.error),
                ),
          );
          this.#ensureAlive();
          const settled = this.#parseEnvelope(raw);
          pendingCount = settled.pending;
          result = { ...result, steps: settled.steps, heap: settled.heap };
        }

        if (pendingResult) {
          pendingResult = false;
          const finRaw = this.#callWasm(() =>
            this.#exports.sandbox_eval_async_finish(this.#handle),
          );
          this.#ensureAlive();
          result = this.#parseEnvelope(finRaw);
          pendingCount = result.pending;
          if (pendingCount > 0) {
            continue;
          }
        }
        break;
      }

      const unhandledRaw = this.#callWasm(() =>
        this.#exports.sandbox_take_unhandled(this.#handle),
      );
      if (unhandledRaw) {
        this.#parseEnvelope(unhandledRaw);
      }
      const allLogs = JSON.parse(
        this.#callWasm(() => this.#exports.sandbox_logs(this.#handle)),
      ) as string[];
      this.#ctx.clearQueue();
      return {
        value: result.value,
        steps: result.steps,
        heap: result.heap,
        logs: allLogs.slice(logStart),
      };
    } catch (err) {
      this.#ctx.clearQueue();
      if (!this.#isDisposed()) {
        const reason = safeErrorMessage(err);
        try {
          this.#callWasm(() =>
            this.#exports.sandbox_cancel_all_pending(this.#handle, reason),
          );
        } catch {}
      }
      throw err;
    } finally {
      if (signal && onAbort) {
        try {
          signal.removeEventListener("abort", onAbort);
        } catch {}
      }
      this.#ctx.turnGen++;
      this.#ctx.clearQueue();
      if (this.#state === "evaluating") {
        this.#state = "idle";
      }
    }
  }

  destroy(): void {
    if (this.#state === "disposed") return;
    this.#state = "disposed";
    this.#ctx.disposed = true;
    this.#ctx.clearQueue();
    this.#ctx.pushEvent({
      terminal: true,
      error: new SandboxError("Sandbox has been destroyed", {
        terminated: true,
      }),
    });
    this.#contexts.delete(this.#ctxId);
    try {
      this.#exports.sandbox_destroy(this.#handle);
    } catch {}
  }

  [Symbol.dispose](): void {
    this.destroy();
  }

  #isDisposed(): boolean {
    return this.#state === "disposed";
  }

  #ensureAlive(): void {
    if (this.#isDisposed()) {
      throw new SandboxError("Sandbox has been destroyed", {
        terminated: true,
      });
    }
  }

  #ensureIdle(): void {
    this.#ensureAlive();
    if (this.#state === "evaluating") {
      throw new SandboxError("Sandbox is busy with an active evaluation", {
        terminated: false,
      });
    }
  }

  #withBusy<T>(fn: () => T): T {
    this.#ensureIdle();
    this.#state = "evaluating";
    try {
      const out = fn();
      if (this.#isDisposed()) {
        throw new SandboxError("Sandbox has been destroyed", {
          terminated: true,
        });
      }
      return out;
    } finally {
      if (this.#state === "evaluating") {
        this.#state = "idle";
      }
    }
  }

  #callWasm<T>(fn: () => T): T {
    try {
      return fn();
    } catch (e) {
      this.destroy();
      throw new SandboxError(`Sandbox trapped: ${safeErrorMessage(e)}`, {
        terminated: true,
      });
    }
  }

  #parseEnvelope(raw: string, allowPending = false): ParsedClassicEnvelope {
    const parsed = JSON.parse(raw) as {
      err?: string;
      terminated?: boolean;
      pendingResult?: boolean;
      pending?: number;
      ok?: unknown;
      steps?: number;
      heap?: number;
      logs?: string[];
    };
    if (parsed.err !== undefined) {
      throw new SandboxError(parsed.err, {
        terminated: !!parsed.terminated,
        steps: parsed.steps || 0,
        heap: parsed.heap || 0,
      });
    }
    if (allowPending && parsed.pendingResult) {
      return {
        pendingResult: true,
        pending: parsed.pending || 0,
        value: undefined,
        steps: parsed.steps || 0,
        heap: parsed.heap || 0,
        logs: [],
      };
    }
    return {
      pendingResult: false,
      pending: parsed.pending || 0,
      value: decodeWireValue(parsed.ok),
      steps: parsed.steps || 0,
      heap: parsed.heap || 0,
      logs: Array.isArray(parsed.logs) ? parsed.logs : [],
    };
  }
}

export class ResumableSandbox {
  #exports: WasmExports;
  #contexts: Map<number, HostContext>;
  #handle: number;
  #ctxId: number;
  #ctx: SessionHostContext;
  #disposed = false;
  #busy = false;

  status: "completed" | "suspended" | "failed" = "suspended";
  value: unknown = undefined;
  error: string | undefined = undefined;
  pendingCalls: PendingHostCall[] = [];
  logs: string[] = [];
  unhandledRejections: string[] = [];
  steps = 0;
  heap = 0;

  static {
    createResumableSandboxInternal = (exports, contexts, ctxId, ctx, env) =>
      new ResumableSandbox(exports, contexts, ctxId, ctx, env);
  }

  private constructor(
    exports: WasmExports,
    contexts: Map<number, HostContext>,
    ctxId: number,
    ctx: SessionHostContext,
    env: RawSessionEnvelope,
  ) {
    this.#exports = exports;
    this.#contexts = contexts;
    this.#ctxId = ctxId;
    this.#ctx = ctx;
    this.#handle = env.handle;
    this.#applyEnvelope(env);
  }

  #applyEnvelope(env: RawSessionEnvelope): void {
    this.status = env.status;
    this.value =
      env.status === "completed"
        ? parseSessionValueJson(env.valueJson)
        : undefined;
    this.error = env.status === "failed" ? env.error : undefined;
    this.pendingCalls = parsePendingCalls(env.pendingCalls);
    this.logs = Array.isArray(env.logs) ? env.logs : [];
    this.unhandledRejections = Array.isArray(env.unhandledRejections)
      ? env.unhandledRejections
      : [];
    this.steps = env.steps || 0;
    this.heap = env.heap || 0;
  }

  #ensureAlive(): void {
    if (this.#disposed) {
      throw new SandboxError("ResumableSandbox has been destroyed", {
        terminated: true,
      });
    }
  }

  #ensureIdle(): void {
    this.#ensureAlive();
    if (this.#busy) {
      throw new SandboxError("ResumableSandbox is busy with an active turn", {
        terminated: false,
      });
    }
  }

  #callWasm<T>(fn: () => T): T {
    try {
      return fn();
    } catch (e) {
      this.destroy();
      throw new SandboxError(`Sandbox trapped: ${safeErrorMessage(e)}`, {
        terminated: true,
      });
    }
  }

  /**
   * Serialize the live VM state to an `MJSN` v1 binary snapshot (`Uint8Array`).
   */
  toBytes(): Uint8Array<ArrayBuffer> {
    this.#ensureIdle();
    this.#busy = true;
    let raw: string;
    try {
      raw = this.#callWasm(() =>
        this.#exports.session_to_bytes_b64(this.#handle),
      );
    } finally {
      this.#busy = false;
    }
    this.#ensureAlive();
    const parsed = JSON.parse(raw) as { ok?: string; err?: string };
    if (parsed.err !== undefined) {
      throw new SandboxError(parsed.err);
    }
    return base64ToBytes(parsed.ok ?? "");
  }

  /**
   * Apply host-call resolutions and advance guest execution until the next suspension,
   * completion, or failure.
   */
  step(resolutions: HostCallResolution[] = []): this {
    this.#ensureIdle();
    if (!Array.isArray(resolutions)) {
      throw new TypeError("step(resolutions) expects an array of resolutions");
    }
    const wire = resolutions.map((r) => {
      if (!r || typeof r.promiseId !== "number") {
        throw new TypeError("Each resolution requires numeric promiseId");
      }
      const ok = r.ok !== false;
      if (ok) {
        let valueJson: string;
        if (r.valueJson !== undefined) {
          valueJson = String(r.valueJson);
        } else if (r.value === undefined) {
          valueJson = "";
        } else {
          valueJson = JSON.stringify(r.value) ?? "";
        }
        return { promiseId: r.promiseId, ok: true, valueJson, error: "" };
      }
      return {
        promiseId: r.promiseId,
        ok: false,
        valueJson: "",
        error: safeErrorMessage(r.error ?? "Host call failed"),
      };
    });
    const wireJson = JSON.stringify(wire);
    this.#busy = true;
    let raw: string;
    try {
      raw = this.#callWasm(() =>
        this.#exports.session_step(this.#handle, wireJson),
      );
    } finally {
      this.#busy = false;
    }
    this.#ensureAlive();
    const parsed = JSON.parse(raw) as RawSessionEnvelope;
    if (parsed.err !== undefined) {
      throw new SandboxError(parsed.err);
    }
    this.#applyEnvelope(parsed);
    return this;
  }

  destroy(): void {
    if (this.#disposed) return;
    this.#disposed = true;
    this.#ctx.disposed = true;
    this.#contexts.delete(this.#ctxId);
    try {
      this.#exports.session_destroy(this.#handle);
    } catch {}
  }

  [Symbol.dispose](): void {
    this.destroy();
  }
}

const ABORTED_SENTINEL = Symbol("moonjs.aborted");

export class Runtime {
  #options: CodeModeRuntimeOptions;
  #namespaces: NamespaceSpec;
  #handlers: Map<string, Map<string, HostFn>>;
  #sandbox: SandboxAPI;

  static {
    createRuntimeInternal = (options, sandbox) => new Runtime(options, sandbox);
  }

  private constructor(options: CodeModeRuntimeOptions, sandbox: SandboxAPI) {
    this.#options = options;
    this.#sandbox = sandbox;
    this.#namespaces = Object.create(null);
    this.#handlers = new Map();
    const setHandler = (ns: string, name: string, fn: HostFn) => {
      let nsMap = this.#handlers.get(ns);
      if (!nsMap) {
        nsMap = new Map();
        this.#handlers.set(ns, nsMap);
      }
      nsMap.set(name, fn);
    };
    const globals = options.globals || {};
    for (const [k, v] of Object.entries(globals)) {
      if (typeof v === "function") {
        const list =
          (this.#namespaces[""] as Array<[string, number]> | undefined) ?? [];
        list.push([k, v.length | 0]);
        this.#namespaces[""] = list;
        setHandler("", k, v);
      } else if (v && typeof v === "object") {
        const methods: Array<[string, number]> = [];
        for (const [m, fn] of Object.entries(v)) {
          if (typeof fn === "function") {
            methods.push([m, fn.length | 0]);
            setHandler(k, m, fn);
          }
        }
        this.#namespaces[k] = methods;
      }
    }
  }

  /**
   * Execute guest code, automatically batching and running concurrent async host calls
   * via `Promise.all`, returning `{ ok, value, error, logs, unhandledRejections }`.
   */
  async execute(
    code: string,
    execOptions: Partial<ResumableSandboxOptions> = {},
  ): Promise<CodeModeExecuteResult> {
    const mergedLimits: SandboxLimits | undefined =
      this.#options.limits || execOptions.limits
        ? { ...this.#options.limits, ...execOptions.limits }
        : undefined;
    const mergedDeterminism: DeterminismOptions | undefined =
      this.#options.determinism || execOptions.determinism
        ? { ...this.#options.determinism, ...execOptions.determinism }
        : undefined;
    const maxSteps =
      execOptions.maxSteps ??
      execOptions.limits?.maxSteps ??
      this.#options.maxSteps ??
      this.#options.limits?.maxSteps;
    const maxMemoryBytes =
      execOptions.maxMemoryBytes ??
      execOptions.limits?.heapLimit ??
      this.#options.maxMemoryBytes ??
      this.#options.limits?.heapLimit;
    const opts: ResumableSandboxOptions = {
      ...this.#options,
      ...execOptions,
      ...(mergedLimits ? { limits: mergedLimits } : {}),
      ...(mergedDeterminism ? { determinism: mergedDeterminism } : {}),
      ...(maxSteps !== undefined ? { maxSteps } : {}),
      ...(maxMemoryBytes !== undefined ? { maxMemoryBytes } : {}),
      namespaces: this.#namespaces,
    };
    const signal = validateSignalOption(opts.signal);
    if (signal?.aborted) {
      return {
        ok: false,
        error: "Execution cancelled",
        logs: [],
        unhandledRejections: [],
      };
    }
    const sb = await this.#sandbox.start(code, opts);
    try {
      while (sb.status === "suspended") {
        if (signal?.aborted) {
          return {
            ok: false,
            error: "Execution cancelled",
            logs: sb.logs,
            unhandledRejections: sb.unhandledRejections,
          };
        }
        const batch = sb.pendingCalls;
        const batchPromise = Promise.all(
          batch.map(async (call): Promise<HostCallResolution> => {
            const fn = this.#handlers.get(call.namespace)?.get(call.name);
            if (!fn) {
              return {
                promiseId: call.promiseId,
                ok: false,
                error: `Host function '${call.namespace ? `${call.namespace}.${call.name}` : call.name}' is not available`,
              };
            }
            try {
              const value = await fn(...(call.args as never[]));
              const valueJson =
                value === undefined ? "" : (JSON.stringify(value) ?? "");
              return { promiseId: call.promiseId, ok: true, valueJson };
            } catch (e) {
              return {
                promiseId: call.promiseId,
                ok: false,
                error: safeErrorMessage(e),
              };
            }
          }),
        );
        let resolutions: HostCallResolution[] | typeof ABORTED_SENTINEL;
        if (signal) {
          let onAbort: (() => void) | null = null;
          const abortPromise = new Promise<typeof ABORTED_SENTINEL>(
            (resolve) => {
              if (signal.aborted) {
                resolve(ABORTED_SENTINEL);
                return;
              }
              onAbort = () => resolve(ABORTED_SENTINEL);
              signal.addEventListener("abort", onAbort, { once: true });
            },
          );
          try {
            resolutions = await Promise.race([batchPromise, abortPromise]);
          } finally {
            if (onAbort) {
              try {
                signal.removeEventListener("abort", onAbort);
              } catch {}
            }
          }
        } else {
          resolutions = await batchPromise;
        }
        if (resolutions === ABORTED_SENTINEL || signal?.aborted) {
          return {
            ok: false,
            error: "Execution cancelled",
            logs: sb.logs,
            unhandledRejections: sb.unhandledRejections,
          };
        }
        sb.step(resolutions);
      }
      if (sb.status === "completed") {
        return {
          ok: true,
          value: sb.value,
          logs: sb.logs,
          unhandledRejections: sb.unhandledRejections,
        };
      }
      return {
        ok: false,
        error: sb.error,
        logs: sb.logs,
        unhandledRejections: sb.unhandledRejections,
      };
    } finally {
      sb.destroy();
    }
  }
}

export interface BoundRuntimeConstructor {
  make(options?: CodeModeRuntimeOptions): Runtime;
}

/**
 * Create environment-bound `createEngine`, `Sandbox`, and `Runtime` factories
 * backed by a default `WebAssembly.Module` loader (lazy fs/fetch for universal,
 * or static `.wasm` import for Cloudflare Workers).
 */
export function createBoundEntrypoint(
  getDefaultModule: () => Promise<WebAssembly.Module>,
): {
  createEngine: () => Promise<MoonEngine>;
  Sandbox: Readonly<SandboxAPI>;
  Runtime: Readonly<BoundRuntimeConstructor>;
} {
  async function resolveEngine(
    options: ResumableRestoreOptions = {},
  ): Promise<MoonEngine> {
    if (options.engine) return options.engine;
    if (options.wasmModule) {
      return MoonEngine.fromModule(options.wasmModule);
    }
    if (options.wasmBytes) {
      return MoonEngine.fromBytes(options.wasmBytes);
    }
    const mod = await getDefaultModule();
    // Always instantiate a fresh WebAssembly.Instance (isolated WasmGC heap!)
    return MoonEngine.fromModule(mod);
  }

  const Sandbox: Readonly<SandboxAPI> = Object.freeze({
    async start(
      code: string,
      options: ResumableSandboxOptions = {},
    ): Promise<ResumableSandbox> {
      const engine = await resolveEngine(options);
      return engine.startSandbox(code, options);
    },
    async fromBytes(
      bytes: BinaryInput,
      options: ResumableRestoreOptions = {},
    ): Promise<ResumableSandbox> {
      const engine = await resolveEngine(options);
      return engine.restoreSandbox(bytes, options);
    },
  });

  const BoundRuntime: Readonly<BoundRuntimeConstructor> = Object.freeze({
    make(options: CodeModeRuntimeOptions = {}): Runtime {
      return createRuntimeInternal(options, Sandbox);
    },
  });

  async function createEngine(): Promise<MoonEngine> {
    const mod = await getDefaultModule();
    return MoonEngine.fromModule(mod);
  }

  return { createEngine, Sandbox, Runtime: BoundRuntime };
}
