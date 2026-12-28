// Symmetric, unforgeable structured wire value codec + binary/WasmGC helpers.
// Shared across `Sandbox.run`, `Sandbox.create`, and `Sandbox.start`/`fromBytes`/`step`.

import {
  DEFAULT_LIMITS,
  SandboxError,
  type BinaryInput,
  type EncodeBudgetLimits,
} from "./types.js";

const TO_STRING = Object.prototype.toString;
const HAS_OWN = Object.prototype.hasOwnProperty;

type WasmCompileFn = (
  bytes: BufferSource,
  options?: { builtins: string[]; importedStringConstants: string },
) => Promise<WebAssembly.Module>;

export function compileMoonJsWasm(bytes: BinaryInput): Promise<WebAssembly.Module> {
  const u8 = toUint8Array(bytes);
  const src: BufferSource =
    u8.buffer instanceof ArrayBuffer ? (u8 as Uint8Array<ArrayBuffer>) : new Uint8Array(u8);
  return (WebAssembly.compile as WasmCompileFn)(src, {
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

export function toUint8Array(input: BinaryInput): Uint8Array {
  if (input instanceof Uint8Array) return input;
  if (input instanceof ArrayBuffer) return new Uint8Array(input);
  if (ArrayBuffer.isView(input)) {
    return new Uint8Array(input.buffer, input.byteOffset, input.byteLength);
  }
  if (typeof SharedArrayBuffer !== "undefined" && input instanceof SharedArrayBuffer) {
    return new Uint8Array(input);
  }
  throw new TypeError("Binary input must be a Uint8Array, ArrayBuffer, or ArrayBufferView");
}

export function bytesToBase64(bytes: Uint8Array): string {
  const Buf = getNodeBuffer();
  if (Buf) return Buf.from(bytes.buffer, bytes.byteOffset, bytes.byteLength).toString("base64");
  let bin = "";
  for (let i = 0; i < bytes.length; i += 0x8000) {
    bin += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  }
  return btoa(bin);
}

function b64Val(c: number): number {
  if (c >= 65 && c <= 90) return c - 65;
  if (c >= 97 && c <= 122) return c - 71;
  if (c >= 48 && c <= 57) return c + 4;
  return c === 43 ? 62 : c === 47 ? 63 : -1;
}

function isStrictBase64(b64: string): boolean {
  if (typeof b64 !== "string" || (b64.length & 3) !== 0) return false;
  const len = b64.length;
  if (len === 0) return true;
  const pad = b64.charCodeAt(len - 1) === 61 ? (b64.charCodeAt(len - 2) === 61 ? 2 : 1) : 0;
  for (let i = 0; i < len - pad; i++) if (b64Val(b64.charCodeAt(i)) < 0) return false;
  if (pad === 1 && (b64Val(b64.charCodeAt(len - 2)) & 3) !== 0) return false;
  if (pad === 2 && (b64Val(b64.charCodeAt(len - 3)) & 15) !== 0) return false;
  return true;
}

export function base64ToBytes(b64: string): Uint8Array<ArrayBuffer> {
  if (!isStrictBase64(b64)) throw new SandboxError("Malformed base64 bytes wire tag");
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

type TypedArrayCtor = {
  new (buffer: ArrayBuffer, byteOffset?: number, length?: number): ArrayBufferView;
  readonly BYTES_PER_ELEMENT: number;
};

const FLOAT16_CTOR = (globalThis as { Float16Array?: TypedArrayCtor }).Float16Array;

const TYPED_ARRAY_KINDS: ReadonlyArray<readonly [string, TypedArrayCtor]> = [
  ["Uint8Array", Uint8Array],
  ["Int8Array", Int8Array],
  ["Uint8ClampedArray", Uint8ClampedArray],
  ["Int16Array", Int16Array],
  ["Uint16Array", Uint16Array],
  ["Int32Array", Int32Array],
  ["Uint32Array", Uint32Array],
  ["BigInt64Array", BigInt64Array],
  ["BigUint64Array", BigUint64Array],
  ...(FLOAT16_CTOR ? ([["Float16Array", FLOAT16_CTOR]] as const) : []),
  ["Float32Array", Float32Array],
  ["Float64Array", Float64Array],
];

const TYPED_ARRAY_CTORS: Readonly<Record<string, TypedArrayCtor | undefined>> = Object.freeze(
  TYPED_ARRAY_KINDS.reduce<Record<string, TypedArrayCtor>>(
    (acc, [name, ctor]) => ((acc[name] = ctor), acc),
    Object.create(null),
  ),
);

const ERROR_CTORS: Readonly<Record<string, new (msg?: string) => Error>> = Object.freeze(
  Object.assign(Object.create(null), {
    Error,
    TypeError,
    RangeError,
    SyntaxError,
    ReferenceError,
    EvalError,
    URIError,
  }),
);

function decodeErrorTag(name: string, message: string, isDom: boolean): Error {
  if (isDom) {
    if (typeof DOMException === "function") {
      return name === "DOMException" ? new DOMException(message) : new DOMException(message, name);
    }
    const err = new Error(message);
    err.name = name;
    return err;
  }
  const Ctor = ERROR_CTORS[name];
  if (Ctor) return new Ctor(message);
  const err = new Error(message);
  err.name = name;
  return err;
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
 * Decode the symmetric, unforgeable wire format produced by `packages/js/wire.mbt`.
 * Plain objects are wrapped as `{"$t":"obj","v":{...}}` and defined via `Object.defineProperty`
 * so guest keys named `"__proto__"` or `"$t"` can never forge wire tags or pollute prototypes.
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
      if (typeof rec.v !== "string") throw new SandboxError("Malformed bigint wire tag");
      return BigInt(rec.v);
    case "symbol":
      return Symbol(typeof rec.v === "string" ? rec.v : "");
    case "ab":
      if (typeof rec.v !== "string") throw new SandboxError("Malformed ab wire tag");
      return base64ToBytes(rec.v).buffer;
    case "ta": {
      if (typeof rec.k !== "string" || typeof rec.v !== "string") {
        throw new SandboxError("Malformed ta wire tag");
      }
      const u8 = base64ToBytes(rec.v);
      const Ctor = TYPED_ARRAY_CTORS[rec.k];
      if (!Ctor) {
        if (rec.k === "Float16Array") {
          throw new SandboxError("Float16Array is not supported in this host runtime");
        }
        throw new SandboxError(`Unknown TypedArray wire tag: ${rec.k}`);
      }
      if (u8.byteLength % Ctor.BYTES_PER_ELEMENT !== 0) {
        throw new SandboxError("Misaligned TypedArray wire payload");
      }
      return new Ctor(u8.buffer, 0, u8.byteLength / Ctor.BYTES_PER_ELEMENT);
    }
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
    case "date":
      if (rec.v === "NaN") return new Date(NaN);
      if (typeof rec.v === "number") return new Date(rec.v);
      throw new SandboxError("Malformed date wire tag");
    case "regexp":
      if (typeof rec.s !== "string" || typeof rec.f !== "string") {
        throw new SandboxError("Malformed regexp wire tag");
      }
      return new RegExp(rec.s, rec.f);
    case "map": {
      if (!Array.isArray(rec.v)) throw new SandboxError("Malformed map wire tag");
      const m = new Map<unknown, unknown>();
      for (const pair of rec.v) {
        if (!Array.isArray(pair) || pair.length !== 2) {
          throw new SandboxError("Malformed map entry wire tag");
        }
        m.set(decodeWireValue(pair[0]), decodeWireValue(pair[1]));
      }
      return m;
    }
    case "set": {
      if (!Array.isArray(rec.v)) throw new SandboxError("Malformed set wire tag");
      const s = new Set<unknown>();
      for (const item of rec.v) s.add(decodeWireValue(item));
      return s;
    }
    case "err":
      if (typeof rec.n !== "string" || typeof rec.m !== "string") {
        throw new SandboxError("Malformed err wire tag");
      }
      return decodeErrorTag(rec.n, rec.m, rec.d === 1 || rec.d === true);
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

function makeEncodeBudget(opt?: number | EncodeBudgetLimits): EncodeBudget {
  const lim = opt && typeof opt === "object" ? opt : undefined;
  const maxBytes = Math.max(65536, lim?.maxMemoryBytes ?? DEFAULT_LIMITS.maxMemoryBytes);
  return {
    maxDepth: lim ? (lim.maxValueDepth ?? 512) : typeof opt === "number" ? opt : 512,
    maxStringLen: lim?.maxStringLen ?? DEFAULT_LIMITS.maxStringLen,
    maxArrayLen: lim?.maxArrayLen ?? DEFAULT_LIMITS.maxArrayLen,
    maxNodes: Math.min(262_144, Math.floor(maxBytes / 16)),
    maxBytes,
    nodes: 0,
    bytes: 0,
  };
}

function chargeEncode(b: EncodeBudget, extra = 0): void {
  b.nodes += 1;
  b.bytes += 16 + extra;
  if (b.nodes > b.maxNodes || b.bytes > b.maxBytes) {
    throw new RangeError("Marshaled value exceeds sandbox limit");
  }
}

function checkStr(s: string, b: EncodeBudget): void {
  if (s.length > b.maxStringLen) throw new RangeError("Invalid string length");
  chargeEncode(b, s.length * 2);
}

function encodeWireInner(val: unknown, depth: number, b: EncodeBudget): unknown {
  if (depth > b.maxDepth) throw new RangeError("Maximum value depth exceeded");
  if (val === undefined) return (chargeEncode(b), { $t: "undef" });
  if (val === null || typeof val === "boolean") return (chargeEncode(b), val);
  if (typeof val === "string") return (checkStr(val, b), val);
  if (typeof val === "number") {
    chargeEncode(b);
    if (Number.isNaN(val)) return { $t: "num", v: "NaN" };
    if (val === Infinity) return { $t: "num", v: "Infinity" };
    if (val === -Infinity) return { $t: "num", v: "-Infinity" };
    return Object.is(val, -0) ? { $t: "num", v: "-0" } : val;
  }
  if (typeof val === "bigint") {
    const s = val.toString();
    return (checkStr(s, b), { $t: "bigint", v: s });
  }
  if (typeof val === "symbol") {
    const desc = val.description ?? "";
    return (checkStr(desc, b), { $t: "symbol", v: desc });
  }
  const tag = typeof val === "object" ? TO_STRING.call(val) : "";
  if (val instanceof Date || tag === "[object Date]") {
    chargeEncode(b);
    const ms = Date.prototype.getTime.call(val);
    return { $t: "date", v: Number.isFinite(ms) ? ms : "NaN" };
  }
  if (val instanceof RegExp || tag === "[object RegExp]") {
    const re = val as RegExp;
    const s = re.source;
    const f = re.flags;
    if (s.length > b.maxStringLen || f.length > b.maxStringLen) {
      throw new RangeError("Invalid string length");
    }
    chargeEncode(b, (s.length + f.length) * 2);
    return { $t: "regexp", s, f };
  }
  const isDomEx =
    (typeof DOMException === "function" && val instanceof DOMException) ||
    tag === "[object DOMException]";
  if (isDomEx || val instanceof Error || tag === "[object Error]") {
    const e = val as Error;
    const n = typeof e.name === "string" ? e.name : isDomEx ? "DOMException" : "Error";
    const m = typeof e.message === "string" ? e.message : "";
    if (n.length > b.maxStringLen || m.length > b.maxStringLen) {
      throw new RangeError("Invalid string length");
    }
    chargeEncode(b, (n.length + m.length) * 2);
    return isDomEx ? { $t: "err", n, m, d: 1 } : { $t: "err", n, m };
  }
  if (val instanceof ArrayBuffer || tag === "[object ArrayBuffer]") {
    const ab = val as ArrayBuffer;
    if (ab.byteLength > b.maxArrayLen) throw new RangeError("Array length exceeds sandbox limit");
    chargeEncode(b, ab.byteLength * 2);
    return { $t: "ab", v: bytesToBase64(new Uint8Array(ab)) };
  }
  if (ArrayBuffer.isView(val)) {
    if (val.byteLength > b.maxArrayLen) throw new RangeError("Array length exceeds sandbox limit");
    const raw = new Uint8Array(val.buffer, val.byteOffset, val.byteLength);
    chargeEncode(b, raw.byteLength * 2);
    const kind = tag.startsWith("[object ") && tag.endsWith("]") ? tag.slice(8, -1) : "";
    if (kind && (TYPED_ARRAY_CTORS[kind] || kind === "Float16Array")) {
      return { $t: "ta", k: kind, v: bytesToBase64(raw) };
    }
    return { $t: "ab", v: bytesToBase64(raw) };
  }
  if (val instanceof Map || tag === "[object Map]") {
    const m = val as Map<unknown, unknown>;
    if (m.size > b.maxArrayLen) throw new RangeError("Array length exceeds sandbox limit");
    chargeEncode(b);
    const entries: Array<[unknown, unknown]> = [];
    for (const [k, v] of m.entries()) {
      entries.push([encodeWireInner(k, depth + 1, b), encodeWireInner(v, depth + 1, b)]);
    }
    return { $t: "map", v: entries };
  }
  if (val instanceof Set || tag === "[object Set]") {
    const s = val as Set<unknown>;
    if (s.size > b.maxArrayLen) throw new RangeError("Array length exceeds sandbox limit");
    chargeEncode(b);
    const items: unknown[] = [];
    for (const v of s.values()) items.push(encodeWireInner(v, depth + 1, b));
    return { $t: "set", v: items };
  }
  if (Array.isArray(val)) {
    if (val.length > b.maxArrayLen) throw new RangeError("Array length exceeds sandbox limit");
    chargeEncode(b);
    const out = new Array<unknown>(val.length);
    for (let i = 0; i < val.length; i++) {
      out[i] = HAS_OWN.call(val, i)
        ? encodeWireInner(val[i], depth + 1, b)
        : (chargeEncode(b), { $t: "undef" });
    }
    return out;
  }
  if (typeof val === "object") {
    chargeEncode(b);
    const rec = val as Record<string, unknown>;
    const inner: Record<string, unknown> = Object.create(null);
    for (const k of Object.keys(rec)) {
      if (k.length > b.maxStringLen) throw new RangeError("Invalid string length");
      b.bytes += k.length * 2;
      if (b.bytes > b.maxBytes) throw new RangeError("Marshaled value exceeds sandbox limit");
      inner[k] = encodeWireInner(rec[k], depth + 1, b);
    }
    return { $t: "obj", v: inner };
  }
  return (chargeEncode(b), { $t: "undef" });
}

/**
 * Encode any host JS value into the symmetric structured wire format understood by
 * `packages/js/wire.mbt`, enforcing depth, string/array length, and aggregate budgets.
 */
export function encodeWireValue(
  val: unknown,
  depth = 0,
  maxDepthOrLimits: number | EncodeBudgetLimits = 512,
): unknown {
  return encodeWireInner(val, depth, makeEncodeBudget(maxDepthOrLimits));
}
