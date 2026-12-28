// MoonJS Core WasmGC Embedder SDK (strict TypeScript, zero runtime dependencies).
// Unified `Sandbox` + `Engine` surface with rich structured wire values everywhere,
// MJSN v1 live VM snapshots, default host Intl.* delegation (UTC), and 14+ pure-data Web Globals.

import { hostV8IntlCall, safeErrorMessage, type IntlProvider } from "./intl.js";
import {
  DEFAULT_LIMITS,
  SandboxError,
  type AddModuleOptions,
  type BinaryInput,
  type CapabilitiesSpec,
  type DeterminismOptions,
  type EncodeBudgetLimits,
  type Engine,
  type EngineConstructor,
  type EvalOptions,
  type EvalResult,
  type GlobalsMap,
  type HostCallResolution,
  type HostFn,
  type IntlOption,
  type LiveSandbox,
  type PendingHostCall,
  type ResumableSandbox,
  type RunResult,
  type SandboxAPI,
  type SandboxCreateOptions,
  type SandboxOptions,
  type SandboxRestoreOptions,
  type SandboxRunOptions,
  type SandboxStartOptions,
} from "./types.js";
import {
  base64ToBytes,
  bytesToBase64,
  compileMoonJsWasm,
  decodeWireValue,
  encodeWireValue,
  toUint8Array,
} from "./wire.js";

const MAX_INT32 = 0x7fff_ffff;
const MAX_DEPTH = 1024;
const MAX_UINT64 = 0xffff_ffff_ffff_ffffn;
const ABORTED_SENTINEL = Symbol("moonjs.aborted");

// ============================================================================
// Unified Option Normalization & Host Entropy Seeding
// ============================================================================

interface NormalizedLimits {
  maxSteps: bigint;
  maxMemoryBytes: number;
  maxStringLen: number;
  maxArrayLen: number;
  maxPendingPromises: number;
  maxValueDepth: number;
  encode: Readonly<Required<EncodeBudgetLimits>>;
}

interface NormalizedOptions {
  limits: NormalizedLimits;
  enableHostIntl: boolean;
  defaultTimeZone: string;
  intlProvider: IntlProvider | null;
  webGlobals: boolean | undefined;
  stripTypes: boolean | undefined;
  signal: AbortSignal | null;
  checkCancelled: (() => boolean) | null;
  nowMs: number | undefined;
  seed: bigint | undefined;
  cryptoKeyB64: string | undefined;
}

function validateIntLimit(name: string, value: unknown, max = MAX_INT32): number {
  if (typeof value !== "number" || !Number.isFinite(value) || value < 0) {
    throw new RangeError(`Sandbox limit '${name}' must be a finite non-negative number`);
  }
  return Math.min(Math.trunc(value), max);
}

function validateStepsLimit(value: unknown): bigint {
  const big =
    typeof value === "bigint" && value >= 0n
      ? value
      : typeof value === "number" && Number.isFinite(value) && value >= 0
        ? BigInt(Math.trunc(value))
        : null;
  if (big === null) {
    throw new RangeError("Sandbox limit 'maxSteps' must be a finite non-negative integer");
  }
  return big > MAX_UINT64 ? MAX_UINT64 : big;
}

function normalizeSeed(seed: DeterminismOptions["seed"]): bigint {
  if (typeof seed === "bigint") {
    if (seed < 0n || seed > MAX_UINT64) {
      throw new RangeError("Determinism seed must be an unsigned 64-bit integer");
    }
    return seed;
  }
  if (typeof seed === "string") {
    if (/^\d+$/.test(seed)) {
      const parsed = BigInt(seed);
      if (parsed > MAX_UINT64) {
        throw new RangeError("Determinism seed must be an unsigned 64-bit integer");
      }
      return parsed;
    }
    let h = 0xcbf29ce484222325n;
    for (let i = 0; i < seed.length; i++) {
      h = ((h ^ BigInt(seed.charCodeAt(i))) * 0x100000001b3n) & MAX_UINT64;
    }
    return h === 0n ? 0x9e3779b97f4a7c15n : h;
  }
  if (typeof seed === "number" && Number.isFinite(seed) && seed >= 0) {
    const big = BigInt(Math.trunc(seed));
    return big > MAX_UINT64 ? MAX_UINT64 : big;
  }
  throw new RangeError("Determinism seed must be a non-negative integer or string");
}

/** Generate fresh 64-bit Math.random seed + 256-bit ChaCha20 key from host Web Crypto. */
function generateHostEntropy(): { seed: bigint; cryptoKeyB64: string } {
  const c = (globalThis as { crypto?: { getRandomValues?: (a: Uint8Array) => Uint8Array } }).crypto;
  if (!c || typeof c.getRandomValues !== "function") {
    throw new SandboxError(
      "Host Web Crypto API (crypto.getRandomValues) is required to seed unseeded sandboxes; pass determinism.seed explicitly when running without Web Crypto",
    );
  }
  const raw = new Uint8Array(40);
  c.getRandomValues(raw);
  const dv = new DataView(raw.buffer, raw.byteOffset, 8);
  const v = (BigInt(dv.getUint32(4, true)) << 32n) | BigInt(dv.getUint32(0, true));
  return {
    seed: v === 0n ? 0x9e3779b97f4a7c15n : v,
    cryptoKeyB64: bytesToBase64(raw.subarray(8, 40)),
  };
}

function truncateHostError(msg: string, maxStringLen: number): string {
  const cap = Math.max(256, Math.min(maxStringLen, 4096));
  return msg.length > cap ? msg.slice(0, cap) : msg;
}

function normalizeIntlOption(intl: IntlOption | undefined): {
  enableHostIntl: boolean;
  defaultTimeZone: string;
  intlProvider: IntlProvider | null;
} {
  if (intl === undefined || intl === true) {
    return { enableHostIntl: true, defaultTimeZone: "UTC", intlProvider: null };
  }
  if (intl === false) {
    return { enableHostIntl: false, defaultTimeZone: "UTC", intlProvider: null };
  }
  if (typeof intl === "object" && intl !== null) {
    if (intl.provider !== undefined && typeof intl.provider !== "function") {
      throw new TypeError("Sandbox option 'intl.provider' must be a function");
    }
    return {
      enableHostIntl: true,
      defaultTimeZone: intl.timeZone !== undefined ? String(intl.timeZone) : "UTC",
      intlProvider: intl.provider ?? null,
    };
  }
  throw new TypeError("Sandbox option 'intl' must be a boolean or { timeZone?, provider? } object");
}

function normalizeOptions(options: SandboxOptions, isRestore: boolean): NormalizedOptions {
  const raw = { ...DEFAULT_LIMITS, ...(options.limits || {}) };
  const maxSteps = validateStepsLimit(raw.maxSteps);
  const maxMemoryBytes = validateIntLimit("maxMemoryBytes", raw.maxMemoryBytes);
  const maxStringLen = validateIntLimit("maxStringLen", raw.maxStringLen);
  const maxArrayLen = validateIntLimit("maxArrayLen", raw.maxArrayLen);
  const maxPendingPromises = validateIntLimit("maxPendingPromises", raw.maxPendingPromises);
  const maxValueDepth = validateIntLimit("maxValueDepth", raw.maxValueDepth, MAX_DEPTH);

  let signal: AbortSignal | null = null;
  if (options.signal !== undefined && options.signal !== null) {
    const s = options.signal as Partial<AbortSignal>;
    if (
      typeof s !== "object" ||
      typeof s.aborted !== "boolean" ||
      typeof s.addEventListener !== "function" ||
      typeof s.removeEventListener !== "function"
    ) {
      throw new TypeError("Sandbox option 'signal' must be an AbortSignal");
    }
    signal = options.signal;
  }

  let checkCancelled: (() => boolean) | null = null;
  if (options.checkCancelled !== undefined && options.checkCancelled !== null) {
    if (typeof options.checkCancelled !== "function") {
      throw new TypeError("Sandbox option 'checkCancelled' must be a function");
    }
    checkCancelled = options.checkCancelled;
  }

  const { enableHostIntl, defaultTimeZone, intlProvider } = normalizeIntlOption(options.intl);
  const webGlobals =
    options.webGlobals !== undefined ? Boolean(options.webGlobals) : isRestore ? undefined : true;
  const stripTypes =
    options.stripTypes !== undefined ? Boolean(options.stripTypes) : undefined;

  let nowMs: number | undefined;
  let seed: bigint | undefined;
  let cryptoKeyB64: string | undefined;
  if (options.determinism !== undefined && options.determinism !== null) {
    if (options.determinism.nowMs !== undefined) {
      const n = Number(options.determinism.nowMs);
      if (!Number.isFinite(n)) throw new RangeError("Determinism nowMs must be a finite number");
      nowMs = n;
    }
    if (options.determinism.seed !== undefined) seed = normalizeSeed(options.determinism.seed);
  }
  if (!isRestore && seed === undefined) {
    const entropy = generateHostEntropy();
    seed = entropy.seed;
    cryptoKeyB64 = entropy.cryptoKeyB64;
  }

  return {
    limits: {
      maxSteps,
      maxMemoryBytes,
      maxStringLen,
      maxArrayLen,
      maxPendingPromises,
      maxValueDepth,
      encode: Object.freeze({
        maxValueDepth,
        maxStringLen,
        maxArrayLen,
        maxMemoryBytes,
      }),
    },
    enableHostIntl,
    defaultTimeZone,
    intlProvider,
    webGlobals,
    stripTypes,
    signal,
    checkCancelled,
    nowMs,
    seed,
    cryptoKeyB64,
  };
}

function normalizeCapabilities(
  capabilities: CapabilitiesSpec | undefined,
): Record<string, Array<[string, number]>> | undefined {
  if (!capabilities) return undefined;
  const out: Record<string, Array<[string, number]>> = Object.create(null);
  for (const [nsName, entry] of Object.entries(capabilities)) {
    if (Array.isArray(entry)) {
      out[nsName] = entry.map((item) => {
        if (typeof item === "string") return [item, 1] as [string, number];
        if (Array.isArray(item) && typeof item[0] === "string") {
          return [item[0], typeof item[1] === "number" ? item[1] | 0 : 1] as [string, number];
        }
        throw new TypeError(`Invalid capability method descriptor in '${nsName}'`);
      });
    } else if (entry && typeof entry === "object") {
      out[nsName] = Object.entries(entry).map(([fnName, arity]) => [
        fnName,
        typeof arity === "number" ? arity | 0 : 1,
      ]);
    } else {
      throw new TypeError(`Capability '${nsName}' must be an array or object`);
    }
  }
  return out;
}

function parseGlobalsMap(globals: GlobalsMap | undefined): {
  capabilities: CapabilitiesSpec;
  handlers: Map<string, Map<string, HostFn>>;
  entries: Array<{ ns: string; name: string; fn: HostFn }>;
} {
  const capabilities: CapabilitiesSpec = Object.create(null);
  const handlers = new Map<string, Map<string, HostFn>>();
  const entries: Array<{ ns: string; name: string; fn: HostFn }> = [];
  if (!globals) return { capabilities, handlers, entries };

  const add = (ns: string, name: string, fn: HostFn) => {
    let nsMap = handlers.get(ns);
    if (!nsMap) handlers.set(ns, (nsMap = new Map()));
    nsMap.set(name, fn);
    entries.push({ ns, name, fn });
  };

  for (const [k, v] of Object.entries(globals)) {
    if (typeof v === "function") {
      const list = (capabilities[""] as Array<[string, number]> | undefined) ?? [];
      list.push([k, v.length | 0]);
      capabilities[""] = list;
      add("", k, v);
    } else if (v && typeof v === "object") {
      const methods: Array<[string, number]> = [];
      for (const [m, fn] of Object.entries(v)) {
        if (typeof fn !== "function") {
          throw new TypeError(`Host capability '${k}.${m}' must be a function`);
        }
        methods.push([m, fn.length | 0]);
        add(k, m, fn);
      }
      capabilities[k] = methods;
    } else {
      throw new TypeError(`Host global '${k}' must be a function or namespace object`);
    }
  }
  return { capabilities, handlers, entries };
}

function buildSessionWireConfig(
  norm: NormalizedOptions,
  capabilities: CapabilitiesSpec | undefined,
  name: string | undefined,
): string {
  const lim = norm.limits;
  const cfg: Record<string, unknown> = {
    maxSteps:
      lim.maxSteps <= BigInt(Number.MAX_SAFE_INTEGER)
        ? Number(lim.maxSteps)
        : lim.maxSteps.toString(),
    maxMemoryBytes: lim.maxMemoryBytes,
    maxStringLen: lim.maxStringLen,
    maxArrayLen: lim.maxArrayLen,
    maxPendingPromises: lim.maxPendingPromises,
    maxValueDepth: lim.maxValueDepth,
  };
  if (name !== undefined) cfg.name = String(name);
  if (norm.webGlobals !== undefined) cfg.webGlobals = norm.webGlobals;
  if (norm.stripTypes !== undefined) cfg.stripTypes = norm.stripTypes;
  if (norm.nowMs !== undefined || norm.seed !== undefined || norm.cryptoKeyB64 !== undefined) {
    const det: Record<string, unknown> = {};
    if (norm.nowMs !== undefined) det.nowMs = norm.nowMs;
    if (norm.seed !== undefined) det.seed = norm.seed.toString();
    if (norm.cryptoKeyB64 !== undefined) det.cryptoKey = norm.cryptoKeyB64;
    cfg.determinism = det;
  }
  const caps = normalizeCapabilities(capabilities);
  if (caps !== undefined) cfg.capabilities = caps;
  return JSON.stringify(cfg);
}

// ============================================================================
// WasmGC ABI & Host Contexts
// ============================================================================

interface WasmExports {
  sandbox_create(
    ctxId: number,
    maxStepsLo: number,
    maxStepsHi: number,
    maxMemoryBytes: number,
    maxStringLen: number,
    maxArrayLen: number,
    maxPendingPromises: number,
    maxValueDepth: number,
    webGlobals: number,
    stripTypes: number,
  ): number;
  sandbox_destroy(handle: number): void;
  sandbox_live_count(): number;
  sandbox_define_host_fn(handle: number, globalName: string, hostName: string, arity: number): void;
  sandbox_define_host_ns_fn(
    handle: number,
    nsName: string,
    fnName: string,
    hostName: string,
    arity: number,
  ): void;
  sandbox_set_global_json(handle: number, name: string, valueJson: string): string;
  sandbox_add_module(handle: number, url: string, source: string, stripTypesMode: number): void;
  sandbox_init_now_ms(handle: number, ms: number): void;
  sandbox_set_now_ms(handle: number, ms: number): void;
  sandbox_set_random_seed(handle: number, lo: number, hi: number): void;
  sandbox_set_crypto_key_b64(handle: number, b64: string): void;
  sandbox_reset_budget(handle: number): void;
  sandbox_collect(handle: number): void;
  sandbox_logs(handle: number): string;
  sandbox_clear_logs(handle: number): void;
  sandbox_eval(handle: number, source: string, name: string, stripTypesMode: number): string;
  sandbox_eval_async_start(
    handle: number,
    source: string,
    name: string,
    stripTypesMode: number,
  ): string;
  sandbox_eval_async_finish(handle: number): string;
  sandbox_resolve_pending(handle: number, token: number, valueJson: string): string;
  sandbox_reject_pending(handle: number, token: number, message: string): string;
  sandbox_cancel_all_pending(handle: number, message: string): string;
  sandbox_take_unhandled(handle: number): string;
  session_start(ctxId: number, source: string, configJson: string): string;
  session_step(handle: number, resolutionsJson: string): string;
  session_to_bytes_b64(handle: number): string;
  session_from_bytes_b64(ctxId: number, b64: string, configJson: string): string;
  session_destroy(handle: number): void;
  session_live_count(): number;
}

type AsyncEvent =
  | { terminal: true; error: SandboxError }
  | { terminal?: false; token: number; gen: number; ok: true; value: unknown }
  | { terminal?: false; token: number; gen: number; ok: false; error: string };

interface HostContextCommon {
  norm: NormalizedOptions;
  disposed: boolean;
}

interface SessionHostContext extends HostContextCommon {
  readonly kind: "session";
}

interface LiveHostContext extends HostContextCommon {
  readonly kind: "live";
  hostFns: Map<string, HostFn>;
  turnGen: number;
  nextToken: number;
  queue: AsyncEvent[];
  waiter: ((ev: AsyncEvent) => void) | null;
  waitForEvent(): Promise<AsyncEvent>;
  pushEvent(item: AsyncEvent): void;
  clearQueue(): void;
}

type HostContext = SessionHostContext | LiveHostContext;

function makeLiveHostContext(norm: NormalizedOptions, hostFns: Map<string, HostFn>): LiveHostContext {
  const ctx: LiveHostContext = {
    norm,
    disposed: false,
    kind: "live",
    hostFns,
    turnGen: 0,
    nextToken: 1,
    queue: [],
    waiter: null,
    waitForEvent() {
      if (ctx.queue.length > 0) return Promise.resolve(ctx.queue.shift()!);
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

// ============================================================================
// LiveSandbox Implementation
// ============================================================================

function isTsModuleUrl(url: string): boolean {
  const q = url.search(/[?#]/);
  const base = q >= 0 ? url.slice(0, q) : url;
  return base.endsWith(".ts") || base.endsWith(".mts");
}

function normalizeEvalArgs(nameOrOptions?: string | EvalOptions): {
  name: string;
  stripTypesMode: number;
} {
  if (typeof nameOrOptions === "string") {
    return { name: nameOrOptions, stripTypesMode: -1 };
  }
  if (nameOrOptions && typeof nameOrOptions === "object") {
    const name = nameOrOptions.name !== undefined ? String(nameOrOptions.name) : "<sandbox>";
    const stripTypesMode =
      nameOrOptions.stripTypes === undefined ? -1 : nameOrOptions.stripTypes ? 1 : 0;
    return { name, stripTypesMode };
  }
  return { name: "<sandbox>", stripTypesMode: -1 };
}

interface ParsedLiveEnvelope {
  pendingResult: boolean;
  pending: number;
  value: unknown;
  steps: number;
  heap: number;
  logs: string[];
}

class LiveSandboxImpl implements LiveSandbox {
  #exports: WasmExports;
  #contexts: Map<number, HostContext>;
  #handle: number;
  #ctxId: number;
  #ctx: LiveHostContext;
  #state: "idle" | "evaluating" | "disposed" = "idle";

  constructor(
    exports: WasmExports,
    contexts: Map<number, HostContext>,
    handle: number,
    ctxId: number,
    ctx: LiveHostContext,
  ) {
    this.#exports = exports;
    this.#contexts = contexts;
    this.#handle = handle;
    this.#ctxId = ctxId;
    this.#ctx = ctx;
  }

  defineHostFunction(globalName: string, fn: HostFn, arity: number = fn.length): void {
    if (typeof fn !== "function") {
      throw new TypeError(`Host capability '${globalName}' must be a function`);
    }
    this.#withBusy(() => {
      const hostKey = JSON.stringify(["", globalName]);
      this.#ctx.hostFns.set(hostKey, fn);
      this.#callWasm(() =>
        this.#exports.sandbox_define_host_fn(this.#handle, globalName, hostKey, arity | 0),
      );
    });
  }

  setGlobal(name: string, value: unknown): void {
    this.#ensureIdle();
    const wire = JSON.stringify(encodeWireValue(value, 0, this.#ctx.norm.limits.encode));
    this.#withBusy(() => {
      this.#parseEnvelope(
        this.#callWasm(() => this.#exports.sandbox_set_global_json(this.#handle, name, wire)),
      );
    });
  }

  addModule(url: string, source: string, options?: AddModuleOptions): void {
    const stripTypesMode =
      options?.stripTypes !== undefined
        ? options.stripTypes
          ? 1
          : 0
        : this.#ctx.norm.stripTypes === undefined && isTsModuleUrl(url)
          ? 1
          : -1;
    this.#withBusy(() => {
      this.#callWasm(() =>
        this.#exports.sandbox_add_module(this.#handle, url, source, stripTypesMode),
      );
    });
  }

  setNowMs(ms: number): void {
    this.#withBusy(() => {
      this.#callWasm(() => this.#exports.sandbox_set_now_ms(this.#handle, Number(ms)));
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

  get logs(): string[] {
    this.#ensureAlive();
    return JSON.parse(this.#callWasm(() => this.#exports.sandbox_logs(this.#handle))) as string[];
  }

  clearLogs(): void {
    this.#withBusy(() => {
      this.#callWasm(() => this.#exports.sandbox_clear_logs(this.#handle));
    });
  }

  eval(source: string, nameOrOptions?: string | EvalOptions): EvalResult {
    const { name, stripTypesMode } = normalizeEvalArgs(nameOrOptions);
    return this.#withBusy(() => {
      this.#ctx.turnGen++;
      try {
        const raw = this.#callWasm(() =>
          this.#exports.sandbox_eval(this.#handle, source, name, stripTypesMode),
        );
        this.#ensureAlive();
        const res = this.#parseEnvelope(raw);
        return { value: res.value, steps: res.steps, heap: res.heap, logs: res.logs };
      } finally {
        this.#ctx.turnGen++;
        this.#ctx.clearQueue();
      }
    });
  }

  async evalAsync(source: string, nameOrOptions?: string | EvalOptions): Promise<EvalResult> {
    const { name, stripTypesMode } = normalizeEvalArgs(nameOrOptions);
    this.#ensureIdle();
    const signal = this.#ctx.norm.signal;
    if (signal?.aborted) throw new SandboxError("Execution cancelled", { terminated: true });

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
            error: new SandboxError("Execution cancelled", { terminated: true }),
          });
        signal.addEventListener("abort", onAbort, { once: true });
      }

      const startRaw = this.#callWasm(() =>
        this.#exports.sandbox_eval_async_start(this.#handle, source, name, stripTypesMode),
      );
      this.#ensureAlive();
      let result = this.#parseEnvelope(startRaw, true);
      let pendingResult = result.pendingResult;
      let pendingCount = result.pending;

      while (true) {
        while (pendingCount > 0) {
          this.#ensureAlive();
          if (signal?.aborted) throw new SandboxError("Execution cancelled", { terminated: true });
          const item = await this.#ctx.waitForEvent();
          if (item.terminal) throw item.error;
          if (item.gen !== turnGen) continue;
          this.#ensureAlive();
          if (signal?.aborted) throw new SandboxError("Execution cancelled", { terminated: true });

          let wire: string | null = null;
          let encodeErr: string | null = null;
          if (item.ok) {
            try {
              wire = JSON.stringify(encodeWireValue(item.value, 0, this.#ctx.norm.limits.encode));
            } catch (e) {
              encodeErr = safeErrorMessage(e);
            }
          }
          const raw = this.#callWasm(() =>
            item.ok && encodeErr === null
              ? this.#exports.sandbox_resolve_pending(this.#handle, item.token, wire!)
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
          if (pendingCount > 0) continue;
        }
        break;
      }

      const unhandledRaw = this.#callWasm(() => this.#exports.sandbox_take_unhandled(this.#handle));
      if (unhandledRaw) this.#parseEnvelope(unhandledRaw);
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
          this.#callWasm(() => this.#exports.sandbox_cancel_all_pending(this.#handle, reason));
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
      if (this.#state === "evaluating") this.#state = "idle";
    }
  }

  destroy(): void {
    if (this.#isDisposed()) return;
    this.#state = "disposed";
    this.#ctx.disposed = true;
    this.#ctx.clearQueue();
    this.#ctx.pushEvent({
      terminal: true,
      error: new SandboxError("Sandbox has been destroyed", { terminated: true }),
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
      throw new SandboxError("Sandbox has been destroyed", { terminated: true });
    }
  }

  #ensureIdle(): void {
    this.#ensureAlive();
    if (this.#state === "evaluating") {
      throw new SandboxError("Sandbox is busy with an active evaluation", { terminated: false });
    }
  }

  #withBusy<T>(fn: () => T): T {
    this.#ensureIdle();
    this.#state = "evaluating";
    try {
      const out = fn();
      this.#ensureAlive();
      return out;
    } finally {
      if (this.#state === "evaluating") this.#state = "idle";
    }
  }

  #callWasm<T>(fn: () => T): T {
    try {
      return fn();
    } catch (e) {
      this.destroy();
      throw new SandboxError(`Sandbox trapped: ${safeErrorMessage(e)}`, { terminated: true });
    }
  }

  #parseEnvelope(raw: string, allowPending = false): ParsedLiveEnvelope {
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
    let value: unknown;
    try {
      value = decodeWireValue(parsed.ok);
    } catch (e) {
      throw e instanceof SandboxError
        ? e
        : new SandboxError(`Malformed wire value: ${safeErrorMessage(e)}`);
    }
    return {
      pendingResult: false,
      pending: parsed.pending || 0,
      value,
      steps: parsed.steps || 0,
      heap: parsed.heap || 0,
      logs: Array.isArray(parsed.logs) ? parsed.logs : [],
    };
  }
}

// ============================================================================
// ResumableSandbox Implementation
// ============================================================================

interface RawSessionEnvelope {
  err?: string;
  handle: number;
  status: "completed" | "suspended" | "failed";
  value?: unknown;
  error?: string;
  pendingCalls?: Array<{ id: number; namespace: string; name: string; args: unknown[] }>;
  logs?: string[];
  unhandledRejections?: string[];
  steps?: number;
  heap?: number;
}

class ResumableSandboxImpl implements ResumableSandbox {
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

  constructor(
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
    // Decode all wire values before mutating any state so decode errors leave state consistent.
    let decodedValue: unknown = undefined;
    let decodedCalls: PendingHostCall[] = [];
    try {
      if (env.status === "completed") decodedValue = decodeWireValue(env.value);
      if (Array.isArray(env.pendingCalls)) {
        decodedCalls = env.pendingCalls.map((c) => {
          if (!Array.isArray(c.args)) throw new SandboxError("Malformed pending call arguments");
          return {
            id: c.id,
            namespace: c.namespace,
            name: c.name,
            path: c.namespace ? `${c.namespace}.${c.name}` : c.name,
            args: c.args.map(decodeWireValue),
          };
        });
      }
    } catch (e) {
      throw e instanceof SandboxError
        ? e
        : new SandboxError(`Malformed wire payload: ${safeErrorMessage(e)}`);
    }
    this.status = env.status;
    this.value = decodedValue;
    this.error = env.status === "failed" ? env.error : undefined;
    this.pendingCalls = decodedCalls;
    this.logs = Array.isArray(env.logs) ? env.logs : [];
    this.unhandledRejections = Array.isArray(env.unhandledRejections)
      ? env.unhandledRejections
      : [];
    this.steps = env.steps || 0;
    this.heap = env.heap || 0;
  }

  #withBusy<T>(fn: () => T): T {
    if (this.#disposed) {
      throw new SandboxError("ResumableSandbox has been destroyed", { terminated: true });
    }
    if (this.#busy) {
      throw new SandboxError("ResumableSandbox is busy with an active turn", { terminated: false });
    }
    this.#busy = true;
    try {
      const out = fn();
      if (this.#disposed) {
        throw new SandboxError("ResumableSandbox has been destroyed", { terminated: true });
      }
      return out;
    } catch (e) {
      if (e instanceof SandboxError) throw e;
      this.destroy();
      throw new SandboxError(`Sandbox trapped: ${safeErrorMessage(e)}`, { terminated: true });
    } finally {
      this.#busy = false;
    }
  }

  toBytes(): Uint8Array<ArrayBuffer> {
    const raw = this.#withBusy(() => this.#exports.session_to_bytes_b64(this.#handle));
    const parsed = JSON.parse(raw) as { ok?: string; err?: string };
    if (parsed.err !== undefined) throw new SandboxError(parsed.err);
    return base64ToBytes(parsed.ok ?? "");
  }

  /** Internal single-pass step accepting already wire-encoded resolutions JSON. */
  stepWireJson(wireJson: string): this {
    const raw = this.#withBusy(() => this.#exports.session_step(this.#handle, wireJson));
    const parsed = JSON.parse(raw) as RawSessionEnvelope;
    if (parsed.err !== undefined) throw new SandboxError(parsed.err);
    this.#applyEnvelope(parsed);
    return this;
  }

  step(resolutions: HostCallResolution[] = []): this {
    if (this.#disposed) {
      throw new SandboxError("ResumableSandbox has been destroyed", { terminated: true });
    }
    if (this.#busy) {
      throw new SandboxError("ResumableSandbox is busy with an active turn", { terminated: false });
    }
    if (!Array.isArray(resolutions)) {
      throw new TypeError("step(resolutions) expects an array of resolutions");
    }
    const wire = resolutions.map((r) => {
      if (!r || typeof r.id !== "number") {
        throw new TypeError("Each resolution requires numeric 'id'");
      }
      if (typeof r.ok !== "boolean") {
        throw new TypeError("Each resolution requires boolean 'ok'");
      }
      return r.ok
        ? { id: r.id, ok: true, value: encodeWireValue(r.value, 0, this.#ctx.norm.limits.encode) }
        : {
            id: r.id,
            ok: false,
            error: truncateHostError(
              safeErrorMessage(r.error ?? "Host call failed"),
              this.#ctx.norm.limits.maxStringLen,
            ),
          };
    });
    return this.stepWireJson(JSON.stringify(wire));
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

// ============================================================================
// Engine Implementation
// ============================================================================

async function instantiateWasmEngine(
  wasmModule: WebAssembly.Module,
): Promise<{ exports: WasmExports; contexts: Map<number, HostContext> }> {
  const contexts = new Map<number, HostContext>();
  const imports: WebAssembly.Imports = {
    moonjs_host: {
      // Bulletproof non-throwing imports: host JS exceptions NEVER unwind through WasmGC.
      call_host(ctxId: number, name: string, argsJson: string): string {
        try {
          const ctx = contexts.get(ctxId);
          if (!ctx || ctx.disposed || ctx.kind !== "live") return "E:Sandbox disposed";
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
            if (isThenable) Promise.resolve(res).then(() => {}, () => {});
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
                  ctx.pushEvent({ token, gen: turnGen, ok: false, error: safeErrorMessage(e) });
                }
              },
            );
            return `P:${token}`;
          }
          return "O:" + JSON.stringify(encodeWireValue(res, 0, ctx.norm.limits.encode));
        } catch (e) {
          return "E:" + safeErrorMessage(e);
        }
      },
      check_cancelled(ctxId: number): number {
        try {
          const ctx = contexts.get(ctxId);
          if (!ctx || ctx.disposed || ctx.norm.signal?.aborted) return 1;
          return ctx.norm.checkCancelled && ctx.norm.checkCancelled() ? 1 : 0;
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
          if (!ctx || ctx.disposed || !ctx.norm.enableHostIntl) return "";
          if (ctx.norm.intlProvider) {
            return String(ctx.norm.intlProvider(op, locale, optionsJson, value));
          }
          return hostV8IntlCall(
            op,
            locale,
            optionsJson,
            value,
            ctx.norm.defaultTimeZone,
            ctx.norm.limits.maxArrayLen,
          );
        } catch (e) {
          return "E:" + (e instanceof TypeError ? "TypeError:" : "") + safeErrorMessage(e);
        }
      },
    },
  };

  // Node.js 22 compatibility: supply imported string constants if not folded at compile time.
  const stringConstants: Record<string, string> = Object.create(null);
  let hasStringConstants = false;
  for (const imp of WebAssembly.Module.imports(wasmModule)) {
    if (imp.module === "wasm:js/string-constants") {
      stringConstants[imp.name] = imp.name;
      hasStringConstants = true;
    }
  }
  if (hasStringConstants) {
    imports["wasm:js/string-constants"] = stringConstants as unknown as WebAssembly.ModuleImports;
  }

  const instance = await WebAssembly.instantiate(wasmModule, imports);
  return { exports: instance.exports as unknown as WasmExports, contexts };
}

class EngineImpl implements Engine {
  #exports: WasmExports;
  #contexts: Map<number, HostContext>;
  #nextCtxId = 1;

  protected constructor(exports: WasmExports, contexts: Map<number, HostContext>) {
    this.#exports = exports;
    this.#contexts = contexts;
  }

  get liveCount(): number {
    return this.#exports.sandbox_live_count();
  }

  get sessionLiveCount(): number {
    return this.#exports.session_live_count();
  }

  #allocCtxId(): number {
    let id = this.#nextCtxId;
    while (this.#contexts.has(id)) id = id === MAX_INT32 ? 1 : id + 1;
    this.#nextCtxId = id === MAX_INT32 ? 1 : id + 1;
    return id;
  }

  create(options: SandboxCreateOptions = {}): LiveSandbox {
    const norm = normalizeOptions(options, false);
    const { entries } = parseGlobalsMap(options.globals);
    const hostFns = new Map<string, HostFn>();
    const defs = entries.map(({ ns, name, fn }) => {
      const hostKey = JSON.stringify([ns, name]);
      hostFns.set(hostKey, fn);
      return { ns, name, hostKey, arity: fn.length | 0 };
    });

    const ctxId = this.#allocCtxId();
    const ctx = makeLiveHostContext(norm, hostFns);
    this.#contexts.set(ctxId, ctx);

    const lim = norm.limits;
    let handle: number;
    try {
      handle = this.#exports.sandbox_create(
        ctxId,
        Number(lim.maxSteps & 0xffff_ffffn) | 0,
        Number((lim.maxSteps >> 32n) & 0xffff_ffffn) | 0,
        lim.maxMemoryBytes,
        lim.maxStringLen,
        lim.maxArrayLen,
        lim.maxPendingPromises,
        lim.maxValueDepth,
        norm.webGlobals ? 1 : 0,
        norm.stripTypes ? 1 : 0,
      );
    } catch (err) {
      ctx.disposed = true;
      this.#contexts.delete(ctxId);
      throw err;
    }

    const sb = new LiveSandboxImpl(this.#exports, this.#contexts, handle, ctxId, ctx);
    try {
      if (norm.nowMs !== undefined) this.#exports.sandbox_init_now_ms(handle, norm.nowMs);
      if (norm.seed !== undefined) {
        this.#exports.sandbox_set_random_seed(
          handle,
          Number(norm.seed & 0xffff_ffffn) | 0,
          Number((norm.seed >> 32n) & 0xffff_ffffn) | 0,
        );
      }
      if (norm.cryptoKeyB64 !== undefined) {
        this.#exports.sandbox_set_crypto_key_b64(handle, norm.cryptoKeyB64);
      }
      for (const d of defs) {
        if (d.ns === "") {
          this.#exports.sandbox_define_host_fn(handle, d.name, d.hostKey, d.arity);
        } else {
          this.#exports.sandbox_define_host_ns_fn(handle, d.ns, d.name, d.hostKey, d.arity);
        }
      }
      return sb;
    } catch (err) {
      sb.destroy();
      throw err;
    }
  }

  #runSessionOp(norm: NormalizedOptions, op: (ctxId: number) => string): ResumableSandboxImpl {
    const ctx: SessionHostContext = { norm, disposed: false, kind: "session" };
    const ctxId = this.#allocCtxId();
    this.#contexts.set(ctxId, ctx);
    let raw: string;
    try {
      raw = op(ctxId);
    } catch (e) {
      ctx.disposed = true;
      this.#contexts.delete(ctxId);
      throw new SandboxError(`Sandbox trapped: ${safeErrorMessage(e)}`, { terminated: true });
    }
    let handle: number | undefined;
    try {
      const parsed = JSON.parse(raw) as RawSessionEnvelope;
      if (parsed.err !== undefined) throw new SandboxError(parsed.err);
      handle = parsed.handle;
      return new ResumableSandboxImpl(this.#exports, this.#contexts, ctxId, ctx, parsed);
    } catch (err) {
      ctx.disposed = true;
      this.#contexts.delete(ctxId);
      if (typeof handle === "number") {
        try {
          this.#exports.session_destroy(handle);
        } catch {}
      }
      throw err;
    }
  }

  #startNormalized(
    code: string,
    norm: NormalizedOptions,
    capabilities: CapabilitiesSpec | undefined,
    name: string | undefined,
  ): ResumableSandboxImpl {
    const cfgJson = buildSessionWireConfig(norm, capabilities, name);
    return this.#runSessionOp(norm, (ctxId) =>
      this.#exports.session_start(ctxId, String(code), cfgJson),
    );
  }

  start(code: string, options: SandboxStartOptions = {}): ResumableSandbox {
    const norm = normalizeOptions(options, false);
    return this.#startNormalized(code, norm, options.capabilities, options.name);
  }

  fromBytes(bytes: BinaryInput, options: SandboxRestoreOptions = {}): ResumableSandbox {
    const u8 = toUint8Array(bytes);
    const norm = normalizeOptions(options, true);
    const maxSnapshotBytes = Math.min(
      256 * 1024 * 1024,
      Math.max(1024 * 1024, norm.limits.maxMemoryBytes * 2),
    );
    if (u8.byteLength > maxSnapshotBytes) {
      throw new SandboxError(
        `Snapshot size (${u8.byteLength} bytes) exceeds limit (${maxSnapshotBytes} bytes)`,
      );
    }
    const cfgJson = buildSessionWireConfig(norm, options.capabilities, undefined);
    const b64 = bytesToBase64(u8);
    return this.#runSessionOp(norm, (ctxId) =>
      this.#exports.session_from_bytes_b64(ctxId, b64, cfgJson),
    );
  }

  async run(code: string, options: SandboxRunOptions = {}): Promise<RunResult> {
    const norm = normalizeOptions(options, false);
    const { capabilities, handlers } = parseGlobalsMap(options.globals);
    const signal = norm.signal;
    const cancelled = (sb?: ResumableSandboxImpl): RunResult => ({
      ok: false,
      error: "Execution cancelled",
      logs: sb?.logs ?? [],
      steps: sb?.steps ?? 0,
      heap: sb?.heap ?? 0,
      unhandledRejections: sb?.unhandledRejections ?? [],
    });
    if (signal?.aborted) return cancelled();

    const sb = this.#startNormalized(code, norm, capabilities, options.name);
    let onAbort: (() => void) | null = null;
    let finished = false;
    try {
      // Incremental settlement queue: steps as soon as any pending host call settles
      // (preventing deadlocks on interdependent host calls and Promise.race) while still
      // draining all already-settled calls together in one batch.
      const launched = new Set<number>();
      const ready: Array<Record<string, unknown>> = [];
      let waiter: ((v: true | typeof ABORTED_SENTINEL) => void) | null = null;
      const wake = (v: true | typeof ABORTED_SENTINEL) => {
        if (waiter) {
          const resolve = waiter;
          waiter = null;
          resolve(v);
        }
      };
      if (signal) {
        onAbort = () => wake(ABORTED_SENTINEL);
        signal.addEventListener("abort", onAbort, { once: true });
      }

      while (sb.status === "suspended") {
        if (signal?.aborted) return cancelled(sb);
        for (const call of sb.pendingCalls) {
          if (launched.has(call.id)) continue;
          launched.add(call.id);
          const fn = handlers.get(call.namespace)?.get(call.name);
          if (!fn) {
            ready.push({
              id: call.id,
              ok: false,
              error: `Host function '${call.path}' is not available`,
            });
            continue;
          }
          Promise.resolve()
            .then(() => fn(...(call.args as never[])))
            .then(
              (value) => {
                if (finished) return;
                try {
                  ready.push({
                    id: call.id,
                    ok: true,
                    value: encodeWireValue(value, 0, norm.limits.encode),
                  });
                } catch (e) {
                  ready.push({
                    id: call.id,
                    ok: false,
                    error: truncateHostError(safeErrorMessage(e), norm.limits.maxStringLen),
                  });
                }
                wake(true);
              },
              (e: unknown) => {
                if (finished) return;
                ready.push({
                  id: call.id,
                  ok: false,
                  error: truncateHostError(safeErrorMessage(e), norm.limits.maxStringLen),
                });
                wake(true);
              },
            );
        }

        if (ready.length === 0) {
          if (sb.pendingCalls.length === 0) break;
          const sig = await new Promise<true | typeof ABORTED_SENTINEL>((resolve) => {
            if (signal?.aborted) return resolve(ABORTED_SENTINEL);
            if (ready.length > 0) return resolve(true);
            waiter = resolve;
          });
          if (sig === ABORTED_SENTINEL || signal?.aborted) return cancelled(sb);
        } else {
          // Yield one microtask so concurrently-resolving Promise.all siblings batch into one step.
          await Promise.resolve();
          if (signal?.aborted) return cancelled(sb);
        }

        const batch = ready.splice(0, ready.length);
        sb.stepWireJson(JSON.stringify(batch));
      }

      return sb.status === "completed"
        ? {
            ok: true,
            value: sb.value,
            logs: sb.logs,
            steps: sb.steps,
            heap: sb.heap,
            unhandledRejections: sb.unhandledRejections,
          }
        : {
            ok: false,
            error: sb.error ?? "Execution failed",
            logs: sb.logs,
            steps: sb.steps,
            heap: sb.heap,
            unhandledRejections: sb.unhandledRejections,
          };
    } finally {
      finished = true;
      if (signal && onAbort) {
        try {
          signal.removeEventListener("abort", onAbort);
        } catch {}
      }
      sb.destroy();
    }
  }
}

// ============================================================================
// Environment-Bound Entrypoint Factory (100% pure / tree-shake-safe)
// ============================================================================

export function createBoundEntrypoint(
  getDefaultModule: () => Promise<WebAssembly.Module>,
): {
  Engine: EngineConstructor;
  Sandbox: Readonly<SandboxAPI>;
} {
  class BoundEngine extends EngineImpl {
    static async create(): Promise<Engine> {
      return BoundEngine.fromModule(await getDefaultModule());
    }

    static async fromModule(wasmModule: WebAssembly.Module): Promise<Engine> {
      const { exports, contexts } = await instantiateWasmEngine(wasmModule);
      return new BoundEngine(exports, contexts);
    }

    static async fromBytes(bytes: BinaryInput): Promise<Engine> {
      return BoundEngine.fromModule(await compileMoonJsWasm(bytes));
    }
  }

  let defaultEnginePromise: Promise<Engine> | null = null;
  const getDefaultEngine = (): Promise<Engine> => {
    if (!defaultEnginePromise) {
      defaultEnginePromise = BoundEngine.create().catch((err) => {
        defaultEnginePromise = null;
        throw err;
      });
    }
    return defaultEnginePromise;
  };

  const Sandbox: Readonly<SandboxAPI> = Object.freeze({
    async run(code: string, options?: SandboxRunOptions): Promise<RunResult> {
      return (await getDefaultEngine()).run(code, options);
    },
    async create(options?: SandboxCreateOptions): Promise<LiveSandbox> {
      return (await getDefaultEngine()).create(options);
    },
    async start(code: string, options?: SandboxStartOptions): Promise<ResumableSandbox> {
      return (await getDefaultEngine()).start(code, options);
    },
    async fromBytes(bytes: BinaryInput, options?: SandboxRestoreOptions): Promise<ResumableSandbox> {
      return (await getDefaultEngine()).fromBytes(bytes, options);
    },
  });

  return { Engine: BoundEngine as unknown as EngineConstructor, Sandbox };
}
