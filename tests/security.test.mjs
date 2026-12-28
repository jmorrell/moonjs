#!/usr/bin/env node
// End-to-end WasmGC + SDK security & correctness regression suite for MoonJS.
// Exercises every cross-model security hardening finding against dist/moonjs.wasm.

import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import {
  Engine,
  Sandbox,
  SandboxError,
  encodeWireValue,
  decodeWireValue,
} from "../dist/index.js";

const __dirname = dirname(fileURLToPath(import.meta.url));
const wasmBytes = await readFile(join(__dirname, "../dist/moonjs.wasm"));
const engine = await Engine.fromBytes(wasmBytes);

let passed = 0;
async function test(name, fn) {
  await fn();
  passed++;
  console.log(`  PASS  ${name}`);
}

console.log("=== MoonJS WasmGC Security & Hardening Regression Suite ===");

await test("1. GC survival of completion values across allocation-heavy microtasks", () => {
  const sb = engine.create({ limits: { maxMemoryBytes: 2 * 1024 * 1024 } });
  try {
    const r = sb.eval(`
      Promise.resolve().then(() => {
        for (let i = 0; i < 4000; i++) ({ junk: 'x'.repeat(256), n: i });
      });
      ({ a: 'hello' + 1, b: [10, 20] });
    `);
    assert.deepEqual(r.value, { a: "hello1", b: [10, 20] });
  } finally {
    sb.destroy();
  }
});

await test("2. Guest wire-tag forgery cannot spoof bytes/bigint/num/obj tags", () => {
  const sb = engine.create();
  try {
    const forged1 = sb.eval("({ $t: 'bytes', v: 1500000000 })").value;
    assert.equal(forged1 instanceof Uint8Array, false);
    assert.deepEqual(forged1, { $t: "bytes", v: 1500000000 });

    const forged2 = sb.eval("({ $t: 'bigint', v: 'not-a-bigint' })").value;
    assert.equal(typeof forged2, "object");
    assert.deepEqual(forged2, { $t: "bigint", v: "not-a-bigint" });

    const forged3 = sb.eval("({ $t: 'obj', v: { $t: 'num', v: 'NaN' } })").value;
    assert.deepEqual(forged3, { $t: "obj", v: { $t: "num", v: "NaN" } });
  } finally {
    sb.destroy();
  }
});

await test("3. Symmetric host<->guest wire roundtrip including -0, NaN, ±Inf, BigInt, Bytes, $t keys", () => {
  const received = [];
  const sb = engine.create({
    globals: {
      echo(v) {
        received.push(v);
        return v;
      },
    },
  });
  try {
    sb.setGlobal("hostPayload", {
      negZero: -0,
      nan: NaN,
      posInf: Infinity,
      negInf: -Infinity,
      big: 900719925474099312345n,
      buf: new Uint8Array([0, 127, 255]),
      trickyBytesTag: { $t: "bytes", v: [1, 2] },
      trickyObjTag: { $t: "obj", v: { x: 7 } },
    });
    const r = sb.eval(`
      const back = echo({
        negZero: hostPayload.negZero,
        nan: hostPayload.nan,
        posInf: hostPayload.posInf,
        negInf: hostPayload.negInf,
        big: hostPayload.big + 1n,
        bufLen: hostPayload.buf.byteLength,
        bufIsU8: hostPayload.buf instanceof Uint8Array,
        trickyBytes: hostPayload.trickyBytesTag.$t + ':' + hostPayload.trickyBytesTag.v.length,
        trickyObj: hostPayload.trickyObjTag.$t + ':' + hostPayload.trickyObjTag.v.x,
      });
      ({
        isNegZero: Object.is(back.negZero, -0),
        isNaN: Number.isNaN(back.nan),
        isPosInf: back.posInf === Infinity,
        isNegInf: back.negInf === -Infinity,
        bigStr: back.big.toString(),
        bufLen: back.bufLen,
        bufIsU8: back.bufIsU8,
        trickyBytes: back.trickyBytes,
        trickyObj: back.trickyObj,
      });
    `).value;
    assert.deepEqual(r, {
      isNegZero: true,
      isNaN: true,
      isPosInf: true,
      isNegInf: true,
      bigStr: "900719925474099312346",
      bufLen: 3,
      bufIsU8: true,
      trickyBytes: "bytes:2",
      trickyObj: "obj:7",
    });
    assert.equal(Object.is(received[0].negZero, -0), true);
    assert.equal(Number.isNaN(received[0].nan), true);
    assert.equal(received[0].big, 900719925474099312346n);
  } finally {
    sb.destroy();
  }
});

await test("4. __proto__ prototype pollution blocked in decodeWireValue", () => {
  const sb = engine.create();
  try {
    const obj = sb.eval(`JSON.parse('{"__proto__":{"polluted":true},"ok":1}')`).value;
    assert.equal(({}).polluted, undefined);
    assert.equal(Object.prototype.polluted, undefined);
    assert.equal(Object.getOwnPropertyDescriptor(obj, "__proto__")?.value?.polluted, true);
    assert.equal(obj.ok, 1);
  } finally {
    sb.destroy();
  }
});

await test("5. DAG and sparse-array marshaling bombs rejected within budget", () => {
  const sb = engine.create({ limits: { maxSteps: 100_000, maxMemoryBytes: 1024 * 1024 } });
  try {
    assert.throws(
      () => sb.eval("let a = [1]; for (let i = 0; i < 22; i++) a = [a, a]; a"),
      (err) => err instanceof SandboxError && /limit/i.test(err.message),
    );
  } finally {
    sb.destroy();
  }

  const sb2 = engine.create({ limits: { maxSteps: 100_000, maxMemoryBytes: 1024 * 1024 } });
  try {
    assert.throws(
      () => sb2.eval("const q = []; q.length = 4000000; q"),
      (err) => err instanceof SandboxError && /limit/i.test(err.message),
    );
  } finally {
    sb2.destroy();
  }
});

await test("6. Native array loops charge fuel (Array.fill & sparse indexOf)", () => {
  const sb = engine.create({ limits: { maxSteps: 50_000 } });
  try {
    assert.throws(
      () => sb.eval("const a = new Array(200000); for (let i = 0; i < 5; i++) a.fill(i);"),
      (err) => err instanceof SandboxError && err.terminated === true,
    );
  } finally {
    sb.destroy();
  }

  const sb2 = engine.create({ limits: { maxSteps: 50_000 } });
  try {
    assert.throws(
      () => sb2.eval("const a = []; a.length = 5000000; a.indexOf(1);"),
      (err) => err instanceof SandboxError && err.terminated === true,
    );
  } finally {
    sb2.destroy();
  }
});

await test("7. Throwing host imports never corrupt WasmGC state", () => {
  const sb = engine.create({
    globals: {
      throwNullProto() {
        throw Object.create(null);
      },
      throwEvilError() {
        const e = new Error("x");
        Object.defineProperty(e, "message", {
          get() {
            throw new Error("getter boom");
          },
        });
        throw e;
      },
    },
  });
  try {
    const r = sb.eval(`
      let msgs = [];
      try { throwNullProto(); } catch (e) { msgs.push(e.message); }
      try { throwEvilError(); } catch (e) { msgs.push(e.message); }
      msgs.join('|');
    `);
    assert.equal(r.value, "Host error|Host error");
    assert.equal(sb.eval("40 + 2").value, 42);
  } finally {
    sb.destroy();
  }

  let count = 0;
  const sbCancel = engine.create({
    checkCancelled() {
      if (++count >= 2) throw new Error("callback exploded");
      return false;
    },
  });
  try {
    assert.throws(
      () => sbCancel.eval("while (true) {}"),
      (err) => err instanceof SandboxError && err.terminated === true,
    );
  } finally {
    sbCancel.destroy();
  }
});

await test("8. Limit validation rejects negative, NaN, and Infinity values", () => {
  assert.throws(() => engine.create({ limits: { maxArrayLen: -1 } }), RangeError);
  assert.throws(() => engine.create({ limits: { maxPendingPromises: Infinity } }), RangeError);
  assert.throws(() => engine.create({ limits: { maxMemoryBytes: NaN } }), RangeError);
  assert.throws(() => engine.create({ limits: { maxSteps: -5 } }), RangeError);

  const sbZero = engine.create({ limits: { maxPendingPromises: 0 } });
  try {
    assert.throws(() => sbZero.eval("new Promise(() => {})"), SandboxError);
  } finally {
    sbZero.destroy();
  }
});

await test("9. evalAsync: incremental settlement, top-level Promise unwrapping, AbortSignal, unhandled rejection", async () => {
  // 9a. Incremental settlement: fast 5ms promise settles before slow 120ms sibling, and top-level Promise unwraps!
  const order = [];
  const sb = engine.create({
    globals: {
      slow: () => new Promise((r) => setTimeout(() => { order.push("slow"); r(10); }, 120)),
      fast: () => new Promise((r) => setTimeout(() => { order.push("fast"); r(32); }, 5)),
    },
  });
  try {
    const res = await sb.evalAsync(`
      (async () => {
        const pSlow = slow();
        const pFast = fast();
        const f = await pFast;
        const s = await pSlow;
        return f + s;
      })()
    `);
    assert.equal(res.value, 42);
    assert.deepEqual(order, ["fast", "slow"]);
  } finally {
    sb.destroy();
  }

  // 9b. AbortSignal cancels immediately while awaiting a never-settling host promise
  const ac = new AbortController();
  const sbAbort = engine.create({
    signal: ac.signal,
    globals: {
      hang: () => new Promise(() => {}),
    },
  });
  try {
    const t0 = performance.now();
    setTimeout(() => ac.abort(), 20);
    await assert.rejects(
      () => sbAbort.evalAsync("(async () => await hang())()"),
      (err) => err instanceof SandboxError && err.terminated === true && /cancelled/i.test(err.message),
    );
    const elapsed = performance.now() - t0;
    assert.ok(elapsed < 200, `Expected immediate abort (<200ms), got ${elapsed}ms`);
  } finally {
    sbAbort.destroy();
  }

  // 9c. Top-level async throw rejects evalAsync with SandboxError
  const sbRej = engine.create({
    globals: {
      failAsync: () => Promise.reject(new Error("remote 503")),
    },
  });
  try {
    await assert.rejects(
      () => sbRej.evalAsync("(async () => await failAsync())()"),
      (err) => err instanceof SandboxError && /remote 503/.test(err.message),
    );
  } finally {
    sbRej.destroy();
  }

  // 9d. Detached unhandled rejection reported by evalAsync
  const sbUnh = engine.create();
  try {
    await assert.rejects(
      () => sbUnh.evalAsync("Promise.reject(new Error('unhandled-oops')); 1"),
      (err) => err instanceof SandboxError && /unhandled-oops/.test(err.message),
    );
  } finally {
    sbUnh.destroy();
  }
});

await test("10. Host Intl: default on with UTC default TZ (zero TZ leak) + intl: false opt-out", () => {
  // Explicit opt-out: intl: false falls back to pure-MoonBit without host locale/TZ
  const sbOff = engine.create({ intl: false, determinism: { nowMs: 1700000000000 } });
  try {
    const offStr = sbOff.eval("new Date(1700000000000).toLocaleString('en-US')").value;
    assert.equal(typeof offStr, "string");
    const canon = sbOff.eval("Intl.getCanonicalLocales('en-us')[0]").value;
    assert.equal(canon, "en-US");
  } finally {
    sbOff.destroy();
  }

  // Default (intl: true): delegates to host V8 Intl with explicit UTC default TZ
  const sbOn = engine.create();
  try {
    const r = sbOn.eval(`({
      eur: new Intl.NumberFormat('de-DE', { style: 'currency', currency: 'EUR' }).format(1234.5),
      utcDate: new Intl.DateTimeFormat('en-US', { dateStyle: 'short', timeStyle: 'short' }).format(new Date(0)),
      nyDate: new Intl.DateTimeFormat('en-US', { timeZone: 'America/New_York', hour: '2-digit', hour12: false }).format(new Date('2026-01-15T12:00:00Z')),
      canon: Intl.getCanonicalLocales('iw')[0],
    })`).value;
    assert.match(r.eur, /1\.234,50/);
    assert.match(r.utcDate, /1\/1\/70.*12:00\s*AM/);
    assert.equal(r.nyDate, "07");
    assert.equal(r.canon, "he");
  } finally {
    sbOn.destroy();
  }
});

await test("11. Zero sandbox leaks after all tests", () => {
  assert.equal(engine.liveCount, 0);
});

// Sanity check exported codec helpers directly (including rich structured types)
await test("12. Exported encodeWireValue / decodeWireValue roundtrip", () => {
  const ab = new ArrayBuffer(4);
  new Uint8Array(ab).set([1, 2, 3, 4]);
  const input = {
    a: 1,
    b: -0,
    c: NaN,
    d: 42n,
    e: new Uint8Array([9, 8]),
    i32: new Int32Array([-7, 1024]),
    ab,
    dt: new Date(1700000000000),
    re: /foo\d+/gi,
    mp: new Map([["k", 123n], [1, "one"]]),
    st: new Set(["x", 2, undefined]),
    err: new TypeError("bad input"),
    f: { $t: "bytes", v: [1] },
  };
  const round = decodeWireValue(JSON.parse(JSON.stringify(encodeWireValue(input))));
  assert.equal(round.a, 1);
  assert.equal(Object.is(round.b, -0), true);
  assert.equal(Number.isNaN(round.c), true);
  assert.equal(round.d, 42n);
  assert.ok(round.e instanceof Uint8Array);
  assert.deepEqual(Array.from(round.e), [9, 8]);
  assert.ok(round.i32 instanceof Int32Array);
  assert.deepEqual(Array.from(round.i32), [-7, 1024]);
  assert.ok(round.ab instanceof ArrayBuffer);
  assert.deepEqual(Array.from(new Uint8Array(round.ab)), [1, 2, 3, 4]);
  assert.ok(round.dt instanceof Date);
  assert.equal(round.dt.getTime(), 1700000000000);
  assert.ok(round.re instanceof RegExp);
  assert.equal(round.re.source, "foo\\d+");
  assert.equal(round.re.flags, "gi");
  assert.ok(round.mp instanceof Map);
  assert.equal(round.mp.get("k"), 123n);
  assert.equal(round.mp.get(1), "one");
  assert.ok(round.st instanceof Set);
  assert.equal(round.st.has("x"), true);
  assert.equal(round.st.has(2), true);
  assert.equal(round.st.has(undefined), true);
  assert.ok(round.err instanceof Error);
  assert.equal(round.err.name, "TypeError");
  assert.equal(round.err.message, "bad input");
  assert.deepEqual(round.f, { $t: "bytes", v: [1] });
});

await test("13. Astra hardening: concurrent evalAsync, destroy during wait, encode error non-trap, C4/C5/C6/C7/C8/C9/C12/C13/C14", async () => {
  // C1: Overlapping evalAsync rejected with busy error
  {
    let release;
    const sb = engine.create({
      globals: { gate: () => new Promise((r) => { release = r; }) },
    });
    try {
      const p1 = sb.evalAsync("(async () => (await gate()) + 1)()");
      await assert.rejects(() => sb.evalAsync("2"), (e) => e instanceof SandboxError && /busy/i.test(e.message));
      release(42);
      assert.equal((await p1).value, 43);
    } finally {
      sb.destroy();
    }
  }

  // C2: destroy() wakes and rejects active evalAsync immediately
  {
    const sb = engine.create({ globals: { hang: () => new Promise(() => {}) } });
    const p = sb.evalAsync("(async () => await hang())()");
    setTimeout(() => sb.destroy(), 15);
    await assert.rejects(() => p, (e) => e instanceof SandboxError && e.terminated === true);
  }

  // C3: Async host-value encoding error does NOT trap/destroy the sandbox
  {
    const sb = engine.create({
      limits: { maxValueDepth: 4 },
      globals: {
        tooDeep: async () => {
          let o = {};
          for (let i = 0; i < 20; i++) o = { o };
          return o;
        },
      },
    });
    try {
      await assert.rejects(() => sb.evalAsync("(async () => await tooDeep())()"), SandboxError);
      assert.equal(sb.eval("20 + 22").value, 42);
    } finally {
      sb.destroy();
    }
  }

  // C4: Failed pending-value conversion rejects guest promise instead of stranding it
  {
    const sb = engine.create({
      limits: { maxStringLen: 16 },
      globals: { bigStr: async () => "x".repeat(100) },
    });
    try {
      await assert.rejects(() => sb.evalAsync("(async () => await bigStr())()"), SandboxError);
      assert.equal(sb.eval("1 + 1").value, 2);
    } finally {
      sb.destroy();
    }
  }

  // C5: Unadmitted pending host call under maxPendingPromises: 0 does not hang evalAsync
  {
    let finish;
    const sb = engine.create({
      limits: { maxPendingPromises: 0 },
      globals: { read: () => new Promise((r) => { finish = r; }) },
    });
    try {
      const r = await sb.evalAsync("try { read() } catch (e) { 42 }");
      assert.equal(r.value, 42);
      finish(123);
    } finally {
      sb.destroy();
    }
  }

  // C6: Cleanup cancellation does not pollute subsequent evalAsync unhandled rejection
  {
    const sb = engine.create({
      globals: { hang: () => new Promise(() => {}) },
    });
    try {
      await assert.rejects(() => sb.evalAsync("hang(); throw new Error('boom')"), SandboxError);
      assert.equal((await sb.evalAsync("99")).value, 99);
    } finally {
      sb.destroy();
    }
  }

  // C7: Synchronous abort during host callback triggers no native unhandledRejection
  {
    const unhandled = [];
    const onUnhandled = (e) => unhandled.push(e);
    process.on("unhandledRejection", onUnhandled);
    const ac = new AbortController();
    const sb = engine.create({
      signal: ac.signal,
      checkCancelled: () => ac.signal.aborted,
      globals: {
        abortNow: () => {
          ac.abort();
          return 1;
        },
      },
    });
    try {
      await assert.rejects(
        () => sb.evalAsync("abortNow(); while (true) {}"),
        (e) => e instanceof SandboxError && e.terminated === true,
      );
      await new Promise((r) => setTimeout(r, 10));
      assert.equal(unhandled.length, 0);
    } finally {
      process.off("unhandledRejection", onUnhandled);
      sb.destroy();
    }
  }

  // C8: Unresolved top-level guest Promise throws explicit error instead of returning {}
  {
    const sb = engine.create();
    try {
      await assert.rejects(() => sb.evalAsync("new Promise(() => {})"), (e) => e instanceof SandboxError && /pending/i.test(e.message));
    } finally {
      sb.destroy();
    }
  }

  // C9: Completion getter scheduling async host work drains inside same evalAsync
  {
    const sb = engine.create({ globals: { later: async () => 77 } });
    try {
      const r = await sb.evalAsync("globalThis.got = 0; ({ get x() { later().then(v => { got = v; }); return 5; } })");
      assert.deepEqual(r.value, { x: 5 });
      assert.equal(sb.eval("got").value, 77);
    } finally {
      sb.destroy();
    }
  }

  // C12: Flaky err.message getter does not trap/destroy sandbox
  {
    let reads = 0;
    const sb = engine.create({
      globals: {
        flaky() {
          const e = new Error("x");
          Object.defineProperty(e, "message", {
            get() {
              if (++reads === 1) return "ok";
              throw new Error("second read boom");
            },
          });
          throw e;
        },
      },
    });
    try {
      assert.equal(sb.eval("try { flaky(); } catch (e) { e.message }").value, "ok");
    } finally {
      sb.destroy();
    }
  }

  // C13: Failed createSandbox options getter does not leak a runtime handle
  {
    const before = engine.liveCount;
    assert.throws(
      () =>
        engine.create({
          get determinism() {
            throw new Error("bad options");
          },
        }),
      /bad options/,
    );
    assert.equal(engine.liveCount, before);
  }

  // C14: Empty-string unhandled rejection is reported
  {
    const sb = engine.create();
    try {
      await assert.rejects(() => sb.evalAsync("Promise.reject(''); 1"), (e) => e instanceof SandboxError && e.message === "");
    } finally {
      sb.destroy();
    }
  }
});

await test("14. Astra wire & Intl fidelity: Symbol, Uint8Array, sparse arrays, Temporal TZ, NumberFormat -0/BigInt, getCanonicalLocales, formatRange, resolvedOptions", () => {
  // D1, D2, D3
  {
    const seen = [];
    const sb = engine.create({
      globals: {
        capture: (v) => {
          seen.push(v);
          return v;
        },
      },
    });
    try {
      const sym = sb.eval("Symbol('abc')").value;
      assert.equal(sym.description, "abc");
      const emptySym = sb.eval("Symbol()").value;
      assert.equal(emptySym.description, "");

      sb.setGlobal("sparse", [, 1, undefined]);
      assert.deepEqual(sb.eval("sparse").value, [undefined, 1, undefined]);

      const u8 = sb.eval("capture(new Uint8Array([10, 20, 30]))").value;
      assert.equal(u8 instanceof Uint8Array, true);
      assert.deepEqual(Array.from(u8), [10, 20, 30]);
      assert.equal(seen[0] instanceof Uint8Array, true);

      // Nested "v" key with literal "$t" inside tagged object wire payload
      sb.setGlobal("tricky", { v: { $t: "undef" } });
      assert.deepEqual(sb.eval("tricky").value, { v: { $t: "undef" } });
    } finally {
      sb.destroy();
    }
  }

  // E1, E2, E3, E4, E5, E6, E7, E8
  const prevTz = process.env.TZ;
  try {
    process.env.TZ = "America/Los_Angeles";
    const sb = engine.create({ intl: { timeZone: "UTC" } });
    try {
      // E1: Temporal.PlainDateTime must NOT shift with host TZ
      assert.equal(
        sb.eval("Temporal.PlainDateTime.from('2026-01-15T12:00:00').toLocaleString('en-US', { hour: '2-digit', hour12: false })").value,
        "12",
      );
      // E2: Date.prototype.toLocaleString includes time
      assert.equal(
        sb.eval("new Date(0).toLocaleString('en-US')").value,
        new Date(0).toLocaleString("en-US", { timeZone: "UTC" }),
      );
      // E3: BigInt & exact decimal string & -0 precision
      assert.equal(
        sb.eval("new Intl.NumberFormat('en').format(9007199254740993n)").value,
        "9,007,199,254,740,993",
      );
      assert.equal(
        sb.eval("new Intl.NumberFormat('en').format('9007199254740993')").value,
        "9,007,199,254,740,993",
      );
      assert.equal(
        sb.eval("new Intl.NumberFormat('en').format(-0)").value,
        "-0",
      );
      // E4: Intl.getCanonicalLocales array
      assert.deepEqual(
        sb.eval("Intl.getCanonicalLocales(['iw', 'en-us'])").value,
        ["he", "en-US"],
      );
      // E5: Inherited options honored & timeZone getter read once
      assert.equal(
        sb.eval("new Intl.NumberFormat('en-US', Object.create({ minimumFractionDigits: 2 })).format(1)").value,
        "1.00",
      );
      assert.equal(
        sb.eval("let n = 0; new Intl.DateTimeFormat('en-US', { get timeZone() { n++; return 'UTC'; } }); n").value,
        1,
      );
      // E6: Invalid NumberFormat options throw instead of falling back
      assert.throws(
        () => sb.eval("new Intl.NumberFormat('en-US', { style: 'currency' }).format(1)"),
        SandboxError,
      );
      assert.throws(
        () => sb.eval("new Intl.NumberFormat('en-US', { minimumFractionDigits: 3, maximumFractionDigits: 2 }).format(1)"),
        SandboxError,
      );
      // E7: resolvedOptions delegates to host
      assert.equal(
        typeof sb.eval("new Intl.NumberFormat('en-US').resolvedOptions().useGrouping").value,
        "string",
      );
      // E8: DateTimeFormat.formatRange delegates to host
      assert.equal(
        sb.eval("new Intl.DateTimeFormat('en-US', { year: 'numeric' }).formatRange(0, 86400000)").value,
        "1970",
      );
    } finally {
      sb.destroy();
    }
  } finally {
    if (prevTz === undefined) delete process.env.TZ;
    else process.env.TZ = prevTz;
  }

  assert.equal(engine.liveCount, 0);
});

await test("15. Round-2 FFI & GC hardening: multi-batch evalAsync, sync re-entrancy, abort/cancel isolation, C1/C2/C3/C4/C11/C12/C13/C14/C17", async () => {
  // C1 on live WasmGC: [...a] and .map() under tight heap
  {
    const sb = engine.create({ limits: { maxMemoryBytes: 4 * 1024 * 1024 } });
    try {
      assert.equal(
        sb.eval("const a = []; for (let i = 0; i < 30000; i++) a.push(i); ([...a]).length").value,
        30000,
      );
    } finally {
      sb.destroy();
    }
    const sb2 = engine.create({ limits: { maxMemoryBytes: 1024 * 1024 } });
    try {
      assert.deepEqual(
        sb2.eval("[1, 2].map(x => { for (let i = 0; i < 400; i++) ({ g: 'z'.repeat(128), i }); return { x }; })").value,
        [{ x: 1 }, { x: 2 }],
      );
    } finally {
      sb2.destroy();
    }
  }

  // C3 / FFI-01 / H1: multi-batch concurrent Promise.all + staggered settlements
  {
    let n = 0;
    const sb = engine.create({
      globals: {
        h: async (x) => x * 10,
        staggered: () => (++n < 3 ? Promise.resolve(n) : Promise.resolve().then(() => n)),
      },
    });
    try {
      const r = await sb.evalAsync(`
        (async () => {
          const a = await Promise.all([h(1), h(2)]);
          const b = await Promise.all([h(3), h(4)]);
          const s = await Promise.all([staggered(), staggered(), staggered()]);
          return { a, b, s };
        })()
      `);
      assert.deepEqual(r.value, { a: [10, 20], b: [30, 40], s: [1, 2, 3] });
    } finally {
      sb.destroy();
    }
  }

  // C4 / FFI-03 / H2: sync host callback cannot re-enter eval/resetBudget or succeed after destroy
  {
    let reenterErr = null;
    let sb;
    sb = engine.create({
      globals: {
        reenter: () => {
          try {
            sb.eval("1");
          } catch (e) {
            reenterErr = e;
          }
          try {
            sb.resetBudget();
          } catch (e) {
            return e.message;
          }
          return "oops";
        },
      },
    });
    try {
      const msg = sb.eval("reenter()").value;
      assert.ok(reenterErr instanceof SandboxError && /busy/i.test(reenterErr.message));
      assert.match(msg, /busy/i);
    } finally {
      sb.destroy();
    }

    let sbKill;
    sbKill = engine.create({
      globals: {
        kill: () => {
          sbKill.destroy();
          return 1;
        },
      },
    });
    assert.throws(
      () => sbKill.eval("kill() + 1"),
      (e) => e instanceof SandboxError && e.terminated === true,
    );
  }

  // FFI-02: abort between dequeue and settlement leaves zero stranded pending tokens
  {
    let release;
    const ac = new AbortController();
    const sb = engine.create({
      signal: ac.signal,
      globals: {
        gate: () => new Promise((r) => { release = r; }),
      },
    });
    try {
      const p = sb.evalAsync("(async () => await gate())()");
      await new Promise((r) => setTimeout(r, 10));
      release(42);
      queueMicrotask(() => ac.abort());
      await assert.rejects(() => p, (e) => e instanceof SandboxError && e.terminated === true);
    } finally {
      sb.destroy();
    }
  }

  // FFI-04: cancelled hang().then(x => x) must not poison next evalAsync with child rejection
  {
    const sb = engine.create({
      globals: { hang: () => new Promise(() => {}) },
    });
    try {
      await assert.rejects(
        () => sb.evalAsync("hang().then(x => x); throw new Error('outer')"),
        SandboxError,
      );
      assert.equal((await sb.evalAsync("99")).value, 99);
    } finally {
      sb.destroy();
    }
  }

  // C11 / FFI-05: oversized async host result is catchable inside guest try/catch
  {
    const sb = engine.create({
      limits: { maxStringLen: 16 },
      globals: { bigStr: async () => "x".repeat(100) },
    });
    try {
      const r = await sb.evalAsync("(async () => { try { await bigStr(); return 'no'; } catch (e) { return 'caught'; } })()");
      assert.equal(r.value, "caught");
    } finally {
      sb.destroy();
    }
  }

  // FFI-06: completion getter scheduling VM-only microtask runs before evalAsync resolves
  {
    const sb = engine.create();
    try {
      await sb.evalAsync("globalThis.flag = 0; ({ get x() { Promise.resolve().then(() => { flag = 1; }); return 5; } })");
      assert.equal(sb.eval("flag").value, 1);
    } finally {
      sb.destroy();
    }
  }

  // FFI-07: cancellation during unhandled rejection stack getter preserves terminated: true
  {
    let cancelled = false;
    const sb = engine.create({
      checkCancelled: () => cancelled,
      globals: {
        stop: () => {
          cancelled = true;
          return 1;
        },
      },
    });
    try {
      await assert.rejects(
        () =>
          sb.evalAsync(
            "Promise.reject({ get stack() { stop(); [1].fill(0); return 'x'; } }); 1",
          ),
        (e) => e instanceof SandboxError && e.terminated === true,
      );
    } finally {
      sb.destroy();
    }
  }

  // FFI-09: invalid signal option throws TypeError before allocating handle
  {
    const before = engine.liveCount;
    assert.throws(() => engine.create({ signal: {} }), TypeError);
    assert.equal(engine.liveCount, before);
  }

  // C12 / M2: sync eval surfaces unhandled rejection, and multiple rejections don't bleed across turns
  {
    const sb = engine.create();
    try {
      assert.throws(() => sb.eval("Promise.reject(new Error('sync-boom')); 1"), /sync-boom/);
      assert.equal((await sb.evalAsync("2")).value, 2);

      await assert.rejects(
        () => sb.evalAsync("Promise.reject(new Error('first')); Promise.reject(new Error('second')); 1"),
        /first/,
      );
      assert.equal((await sb.evalAsync("3")).value, 3);
    } finally {
      sb.destroy();
    }
  }

  // C14 / M1: pending host call left by sync eval does not hang subsequent evalAsync
  {
    const sb = engine.create({ globals: { hang: () => new Promise(() => {}) } });
    try {
      assert.equal(sb.eval("hang(); 1").value, 1);
      assert.equal((await sb.evalAsync("2")).value, 2);
    } finally {
      sb.destroy();
    }
  }

  // C13 / C17 / FFI-10 / FFI-11 / FFI-14 / M6: compact base64 bytes at depth 0, pre-alloc encode cap, strict byte validation, sparse prototype isolation
  {
    const sb = engine.create({ limits: { maxValueDepth: 0 } });
    try {
      sb.setGlobal("b", new Uint8Array([1, 2, 255]));
      assert.deepEqual(Array.from(sb.eval("b").value), [1, 2, 255]);
    } finally {
      sb.destroy();
    }

    const sbCap = engine.create({ limits: { maxStringLen: 16, maxArrayLen: 2 } });
    try {
      assert.throws(() => sbCap.setGlobal("big", "x".repeat(100)), RangeError);
      assert.throws(() => sbCap.setGlobal("arr", [1, 2, 3]), RangeError);
    } finally {
      sbCap.destroy();
    }

    // Control-char expansion accounted in marshal budget (C13)
    const sbCtrl = engine.create({ limits: { maxMemoryBytes: 128 * 1024 } });
    try {
      assert.throws(
        () => sbCtrl.eval("'\\u0001'.repeat(20000)"),
        (e) => e instanceof SandboxError && /limit/i.test(e.message),
      );
    } finally {
      sbCtrl.destroy();
    }

    // Strict byte element validation in decodeWireValue (FFI-14)
    assert.throws(() => decodeWireValue({ $t: "bytes", v: [256] }), SandboxError);
    assert.throws(() => decodeWireValue({ $t: "bytes", v: [-1] }), SandboxError);
    assert.throws(() => decodeWireValue({ $t: "bytes", v: [1.5] }), SandboxError);

    // Sparse array encoding ignores Array.prototype properties (M6)
    Array.prototype[1] = "proto-leak";
    try {
      const enc = encodeWireValue([10, , 30]);
      assert.deepEqual(enc, [10, { $t: "undef" }, 30]);
    } finally {
      delete Array.prototype[1];
    }
  }
});

await test("16. Round-2 Intl hardening: typed errors, decimal toLocaleString, Temporal TZ, DisplayNames undefined, missing ops", () => {
  const prevTz = process.env.TZ;
  try {
    process.env.TZ = "Asia/Tokyo";
    const sb = engine.create({ intl: { timeZone: "America/Los_Angeles" } });
    try {
      // C6 / INTL-02 / INTL-03 / M4: host errors throw, NEVER leak "\x1eERR:" as data
      assert.throws(
        () => sb.eval("new Intl.PluralRules('en', { minimumIntegerDigits: 99 }).select(1)"),
        SandboxError,
      );
      assert.throws(
        () => sb.eval("new Intl.DateTimeFormat('en', { timeZone: 'Not/AZone' })"),
        SandboxError,
      );
      assert.throws(
        () => sb.eval("new Intl.DateTimeFormat('en', { timeZone: '' })"),
        SandboxError,
      );

      // C7 / INTL-01: non-integer Number.prototype.toLocaleString formats properly
      assert.equal(
        sb.eval("(1234567.891).toLocaleString('de-DE')").value,
        (1234567.891).toLocaleString("de-DE"),
      );

      // C7 / INTL-06: Temporal PlainTime, PlainDate, PlainMonthDay unaffected by host/default TZ
      assert.equal(
        sb.eval("Temporal.PlainTime.from('12:34').toLocaleString('en-US', { timeStyle: 'short' })").value,
        "12:34 PM",
      );
      assert.equal(
        sb.eval("Temporal.PlainDate.from('2025-01-01').toLocaleString('en-US', { dateStyle: 'short' })").value,
        "1/1/25",
      );
      assert.match(
        sb.eval("Temporal.PlainMonthDay.from('01-15').toLocaleString('en-US')").value,
        /1\/15/,
      );

      // C15 / L1: DisplayNames fallback 'none' returns undefined, not "undefined"
      assert.equal(
        sb.eval("new Intl.DisplayNames('en', { type: 'region', fallback: 'none' }).of('QX')").value,
        undefined,
      );

      // C16 / M3: delegated host ops now active
      assert.equal(
        sb.eval("new Intl.Locale('en').maximize().toString()").value,
        "en-Latn-US",
      );
      assert.equal(
        sb.eval("new Intl.Locale('en-Latn-US').minimize().toString()").value,
        "en",
      );
      assert.equal(
        sb.eval("new Intl.PluralRules('en').selectRange(1, 2)").value,
        new Intl.PluralRules("en").selectRange(1, 2),
      );
      assert.deepEqual(
        sb.eval("new Intl.ListFormat('en').formatToParts(['a', 'b'])").value,
        new Intl.ListFormat("en").formatToParts(["a", "b"]),
      );
      assert.deepEqual(
        sb.eval("new Intl.RelativeTimeFormat('en').formatToParts(-1, 'day')").value,
        new Intl.RelativeTimeFormat("en").formatToParts(-1, "day"),
      );
      assert.equal(
        sb.eval("Array.from(new Intl.Segmenter('en', { granularity: 'word' }).segment('hello world')).filter(s => s.isWordLike).length").value,
        2,
      );
    } finally {
      sb.destroy();
    }
  } finally {
    if (prevTz === undefined) delete process.env.TZ;
    else process.env.TZ = prevTz;
  }

  assert.equal(engine.liveCount, 0);
});

await test("17. Round-3 convergence hardening: abrupt sync cleanup, destroy-in-async, stale getter isolation, strict base64, Intl/Temporal, DoS caps", async () => {
  // Astra H2 & Opus H10: failed sync eval with pending async host call + queued jobs + rejection
  // must NOT hang subsequent evalAsync, run stale jobs, or bleed rejections.
  {
    let resolveStale;
    let staleGetterCalls = 0;
    const sb = engine.create({
      globals: {
        slow: () =>
          new Promise((resolve) => {
            resolveStale = resolve;
          }),
      },
    });
    try {
      assert.throws(
        () =>
          sb.eval(`
            globalThis.x = 0;
            slow();
            Promise.resolve().then(() => { x = 1; });
            Promise.reject('stale-turn');
            throw 'primary-err';
          `),
        /primary-err/,
      );
      // Resolve the stale promise from the failed sync turn with a getter object (Astra M3)
      const staleObj = {};
      Object.defineProperty(staleObj, "poison", {
        enumerable: true,
        get() {
          staleGetterCalls++;
          return 123;
        },
      });
      resolveStale(staleObj);
      await new Promise((r) => setTimeout(r, 10));

      // Next evalAsync must NOT hang, must NOT invoke stale getter, and must NOT run x = 1
      const res = await sb.evalAsync("x = 2; x");
      assert.equal(res.value, 2);
      assert.equal(staleGetterCalls, 0);
    } finally {
      sb.destroy();
    }
  }

  // Astra M2: destroy() inside an async host callback that subsequently rejects
  // must NOT produce an unhandledRejection on the host process.
  {
    let unhandled = null;
    const onUnhandled = (reason) => {
      unhandled = reason;
    };
    process.on("unhandledRejection", onUnhandled);
    let sb;
    try {
      sb = engine.create({
        globals: {
          close: async () => {
            sb.destroy();
            throw new Error("disposed-in-callback");
          },
        },
      });
      assert.throws(() => sb.eval("close()"), SandboxError);
      await new Promise((r) => setTimeout(r, 20));
      assert.equal(unhandled, null);
    } finally {
      process.off("unhandledRejection", onUnhandled);
      if (sb) sb.destroy();
    }
  }

  // Astra L2: strict cross-runtime base64 decoding rejects malformed inputs consistently
  assert.throws(() => decodeWireValue({ $t: "bytes", v: "***=" }), SandboxError);
  assert.throws(() => decodeWireValue({ $t: "bytes", v: "abc" }), SandboxError);
  assert.throws(() => decodeWireValue({ $t: "bytes", v: "a=== " }), SandboxError);
  assert.deepEqual(Array.from(decodeWireValue({ $t: "bytes", v: "" })), []);

  // Astra M8, M9, L1: Intl useGrouping: 0, DurationFormat({ seconds: 0 }), Temporal PlainDateTime & ZonedDateTime
  {
    const sb = engine.create({
      intl: { timeZone: "America/Los_Angeles" },
    });
    try {
      assert.equal(
        sb.eval("new Intl.NumberFormat('en-US', { useGrouping: 0 }).format(12345)").value,
        "12345",
      );
      if (typeof Intl.DurationFormat === "function") {
        assert.equal(
          sb.eval("new Intl.DurationFormat('en').format({ seconds: 0 })").value,
          new Intl.DurationFormat("en").format({ seconds: 0 }),
        );
      }
      // PlainDateTime includes time components by default (not date-only)
      const pdt = sb.eval(
        "Temporal.PlainDateTime.from('2025-05-12T12:34:00').toLocaleString('en-US')",
      ).value;
      assert.match(pdt, /12:34/);
      // ZonedDateTime preserves its own [UTC] zone rather than sandbox's America/Los_Angeles default
      const zdt = sb.eval(
        "Temporal.ZonedDateTime.from('2025-05-12T12:34:00+00:00[UTC]').toLocaleString('en-US', { timeStyle: 'short' })",
      ).value;
      assert.match(zdt, /12:34/);
    } finally {
      sb.destroy();
    }
  }

  // Live WasmGC DoS containment checks (Opus C1/H1/H2/H4/H5/H7/H8/H9 + DS2 H1/H2/H3/H5)
  {
    const sb = engine.create({ limits: { maxMemoryBytes: 4 * 1024 * 1024, maxSteps: 100_000 } });
    try {
      assert.throws(() => sb.eval("1n << 16000000n"), (e) => e instanceof SandboxError && e.terminated);
      sb.resetBudget();
      assert.throws(() => sb.eval("BigInt('9'.repeat(200000))"), (e) => e instanceof SandboxError && e.terminated);
      sb.resetBudget();
      assert.throws(() => sb.eval("2n ** 16777215n"), (e) => e instanceof SandboxError && e.terminated);
      sb.resetBudget();
      assert.equal(sb.eval("1n ** 6400n").value, 1n);
      sb.resetBudget();
      assert.throws(
        () => sb.eval("const u = new Uint8Array(500000); for (;;) u.indexOf(9);"),
        (e) => e instanceof SandboxError && e.terminated,
      );
      sb.resetBudget();
      assert.throws(
        () => sb.eval("'\\uFDFA'.repeat(1000000).normalize('NFKD')"),
        (e) => e instanceof SandboxError && /string length|step limit|heap limit/i.test(e.message),
      );
    } finally {
      sb.destroy();
    }
    const sbNf = engine.create({ limits: { maxStringLen: 131_072, maxSteps: 500_000 } });
    try {
      assert.throws(
        () => sbNf.eval("'\\uFDFA'.repeat(60000).normalize('NFKD')"),
        (e) => e instanceof SandboxError && /string length/i.test(e.message),
      );
    } finally {
      sbNf.destroy();
    }
  }

  assert.equal(engine.liveCount, 0);
});

await test("18. Round-4 convergence hardening: stack-getter cleanup, post-await module rollback, 4MB base64, extended Temporal, Unicode", async () => {
  // Astra H1: guest `stack` getter on unhandled rejection scheduling new job + async host call
  // must NOT leak into subsequent eval or hang subsequent evalAsync.
  {
    const sb = engine.create({
      globals: {
        greet: () => new Promise((r) => setTimeout(() => r("hi"), 5)),
      },
    });
    try {
      assert.throws(
        () =>
          sb.eval(`
            globalThis.leaked = false;
            const err = {
              get stack() {
                Promise.resolve().then(() => { leaked = true; });
                greet();
                return "getter-stack";
              }
            };
            Promise.reject(err);
            1;
          `),
        /getter-stack/,
      );
      const res = await sb.evalAsync("({ v: 2, leaked })");
      assert.deepEqual(res.value, { v: 2, leaked: false });
    } finally {
      sb.destroy();
    }
  }

  // Astra H2: post-await module cancellation rolls back so retry succeeds
  {
    let armed = true;
    let cancelled = false;
    let runs = 0;
    const sb = engine.create({
      checkCancelled: () => cancelled,
      globals: {
        trip: () => {
          runs++;
          if (armed) {
            armed = false;
            cancelled = true;
          }
          return true;
        },
      },
    });
    try {
      sb.addModule("mod:aw", "await 0; trip(); JSON.parse('1'); export const x = 77;");
      await assert.rejects(
        () => sb.evalAsync("import('mod:aw').then(m => m.x)"),
        (e) => e instanceof SandboxError && e.terminated,
      );
      assert.equal(runs, 1);
      cancelled = false;
      sb.resetBudget();
      const res = await sb.evalAsync("import('mod:aw').then(m => m.x)");
      assert.equal(res.value, 77);
      assert.equal(runs, 2);
    } finally {
      sb.destroy();
    }
  }

  // Astra M3: large 4 MiB Uint8Array roundtrip succeeds without V8 regex stack overflow,
  // and non-canonical base64 padding bits are rejected.
  {
    assert.throws(() => decodeWireValue({ $t: "bytes", v: "AB==" }), SandboxError);
    assert.throws(() => decodeWireValue({ $t: "bytes", v: "AAB=" }), SandboxError);
    const sb = engine.create();
    try {
      const res = sb.eval("const b = new Uint8Array(4 * 1024 * 1024); b[0] = 7; b[b.length - 1] = 9; b");
      assert.ok(res.value instanceof Uint8Array);
      assert.equal(res.value.length, 4 * 1024 * 1024);
      assert.equal(res.value[0], 7);
      assert.equal(res.value[res.value.length - 1], 9);
    } finally {
      sb.destroy();
    }
  }

  // Astra M4 & M5: Unicode chunking exactness + extended Temporal year UTC parsing
  {
    const prevTz = process.env.TZ;
    try {
      process.env.TZ = "America/Los_Angeles";
      const sb = engine.create({ intl: { timeZone: "UTC" } });
      try {
        assert.equal(
          sb.eval("('A'.repeat(4095) + '\\u03A3A').toLowerCase().slice(-3)").value,
          "a\u03c3a",
        );
        assert.equal(
          sb.eval("('x'.repeat(4095) + '\\uFF76\\uFF9E').normalize('NFKC').slice(-3)").value,
          "xx\u30ac",
        );
        const ext = sb.eval(
          "Temporal.PlainDateTime.from('+010000-02-03T04:05').toLocaleString('en-US', { timeStyle: 'short' })",
        ).value;
        assert.match(ext, /4:05\s*AM/);
      } finally {
        sb.destroy();
      }
    } finally {
      if (prevTz === undefined) delete process.env.TZ;
      else process.env.TZ = prevTz;
    }
  }

  assert.equal(engine.liveCount, 0);
});

await test("19. Round-5 convergence hardening: stackless cancel, module retry/TDZ, Segmenter fuel, wire base64", async () => {
  // Astra R5-H1: Error.prototype.name amplification during sync cancel_all_host_pending
  {
    const sb = engine.create({
      limits: { maxSteps: 50_000, maxMemoryBytes: 262_144 },
      globals: { f: async () => 1 },
    });
    try {
      const r1 = sb.eval(
        "Error.prototype.name = 'e'.repeat(8192); globalThis.arr = []; for (let i = 0; i < 24; i++) arr.push(f()); 42",
      );
      assert.equal(r1.value, 42);
      assert.ok(r1.heap < 262_144, `heap ${r1.heap} should stay below 262144`);
      sb.resetBudget();
      sb.collect();
      assert.equal(sb.eval("arr.length").value, 24);
    } finally {
      sb.destroy();
    }
  }

  // Astra R5-H2a: promise-quota exhaustion during module graph visit rolls back cleanly
  {
    const sb = engine.create({ limits: { maxPendingPromises: 3 } });
    try {
      sb.addModule("mod:a", 'import { b } from "mod:b"; export const x = b;');
      sb.addModule("mod:b", "export const b = 99;");
      await assert.rejects(
        () => sb.evalAsync('globalThis.tmp = new Promise(() => {}); import("mod:a")'),
        /Pending promise limit exceeded/,
      );
      sb.eval("tmp = null");
      sb.resetBudget();
      sb.collect();
      const ok = await sb.evalAsync('import("mod:a")');
      assert.equal(ok.value.x, 99);
    } finally {
      sb.destroy();
    }
  }

  // Astra R5-H2b: abrupt Promise.reject while TLA module awaits host call rolls back cleanly
  {
    let calls = 0;
    const sb = engine.create({
      globals: { getVal: async () => ++calls },
    });
    try {
      sb.addModule("mod:tla", "export const x = await getVal();");
      await assert.rejects(
        () => sb.evalAsync('import("mod:tla"); Promise.reject("oops")'),
        /oops/,
      );
      sb.resetBudget();
      const ok = await sb.evalAsync('import("mod:tla").then(m => m.x)');
      assert.equal(ok.value, 2);
      assert.equal(calls, 2);
    } finally {
      sb.destroy();
    }
  }

  // Astra R5-H2c: rollback after post-await cancellation resets local var & const TDZ bindings
  {
    let cancelled = false;
    let runs = 0;
    const sb = engine.create({
      checkCancelled: () => cancelled,
      globals: {
        trip() {
          if (++runs === 1) cancelled = true;
        },
      },
    });
    try {
      sb.addModule(
        "mod:tdz",
        'export let tdz = ""; try { typeof k; } catch (e) { tdz = e.name; } export var v = (v || 0) + 1; const k = 10; await 0; trip(); JSON.parse("1"); export const out = k + v;',
      );
      await assert.rejects(() => sb.evalAsync('import("mod:tdz")'), (e) => e.terminated === true);
      cancelled = false;
      sb.resetBudget();
      const ok = await sb.evalAsync('import("mod:tdz")');
      assert.deepEqual(ok.value, { tdz: "ReferenceError", v: 1, out: 11 });
    } finally {
      sb.destroy();
    }
  }

  // DS2 M1: Intl.Segmenter pure-MoonBit fallback loop enforces maxSteps
  {
    const sb = engine.create({ intl: false, limits: { maxSteps: 20_000 } });
    try {
      assert.throws(
        () => sb.eval("new Intl.Segmenter('en', { granularity: 'word' }).segment('a '.repeat(200000))"),
        (e) => e.terminated === true && /step limit/i.test(e.message),
      );
    } finally {
      sb.destroy();
    }
  }

  // DS2 L3: MoonBit wire decoder rejects non-canonical base64 padding bits
  {
    const mod = await WebAssembly.compile(wasmBytes, {
      builtins: ["js-string"],
      importedStringConstants: "wasm:js/string-constants",
    });
    const imports = {
      moonjs_host: {
        call_host: () => "E:unused",
        check_cancelled: () => 0,
        intl_call: () => "",
      },
    };
    const stringConstants = Object.create(null);
    let hasStringConstants = false;
    for (const imp of WebAssembly.Module.imports(mod)) {
      if (imp.module === "wasm:js/string-constants") {
        stringConstants[imp.name] = imp.name;
        hasStringConstants = true;
      }
    }
    if (hasStringConstants) {
      imports["wasm:js/string-constants"] = stringConstants;
    }
    const inst = await WebAssembly.instantiate(mod, imports);
    const h = inst.exports.sandbox_create(1, 10_000_000, 0, 16 * 1024 * 1024, 16 * 1024 * 1024, 1_000_000, 1024, 256, 1);
    try {
      const env1 = JSON.parse(
        inst.exports.sandbox_set_global_json(h, "badB64a", JSON.stringify({ $t: "bytes", v: "AB==" })),
      );
      assert.match(env1.err, /Non-canonical base64/);
      const env2 = JSON.parse(
        inst.exports.sandbox_set_global_json(h, "badB64b", JSON.stringify({ $t: "bytes", v: "AAB=" })),
      );
      assert.match(env2.err, /Non-canonical base64/);
    } finally {
      inst.exports.sandbox_destroy(h);
    }
  }

  assert.equal(engine.liveCount, 0);
});

await test("20. Round-6 convergence hardening: cyclic Proxy C1, module SCC/gen/TLA H1-H4, stack H5, marshal H6, enum H7, M1-M7", async () => {
  // C1: cyclic transparent proxy prototype chain terminates cleanly under maxSteps
  for (const expr of [
    "p instanceof Object",
    "Object.prototype.isPrototypeOf(p)",
    "for (let k in p) {}",
    "p.__lookupGetter__('x')",
  ]) {
    const sb = engine.create({ limits: { maxSteps: 200 } });
    try {
      assert.throws(
        () =>
          sb.eval(
            `const t = {}; const p = new Proxy(t, {}); Object.setPrototypeOf(t, p); ${expr}`,
          ),
        (e) => e instanceof SandboxError,
      );
    } finally {
      sb.destroy();
    }
  }

  // H1: rolled-back TLA continuation must not overwrite retried const export
  {
    const sb = engine.create();
    try {
      sb.addModule(
        "mod:h1",
        `
        let v;
        if (!globalThis.resolveFirst) {
          v = await new Promise((r) => { globalThis.resolveFirst = r; });
        } else {
          v = 2;
        }
        export const a = v;
        `,
      );
      await assert.rejects(
        () => sb.evalAsync('import("mod:h1"); Promise.reject("abort-turn")'),
        /abort-turn/,
      );
      sb.resetBudget();
      sb.collect();
      const first = await sb.evalAsync('import("mod:h1").then(m => m.a)');
      assert.equal(first.value, 2);
      const after = await sb.evalAsync(
        'resolveFirst(77); Promise.resolve().then(() => import("mod:h1").then(m => m.a))',
      );
      assert.equal(after.value, 2);
    } finally {
      sb.destroy();
    }
  }

  // H2: cyclic module SCC rollback recovers cleanly on retry
  {
    let calls = 0;
    const sb = engine.create({ globals: { getVal: async () => ++calls } });
    try {
      sb.addModule("mod:cycA", 'import { b } from "mod:cycB"; export const a = (await getVal()) + b;');
      sb.addModule("mod:cycB", 'import "mod:cycA"; export const b = 10;');
      await assert.rejects(
        () => sb.evalAsync('import("mod:cycA"); Promise.reject("boom")'),
        /boom/,
      );
      sb.resetBudget();
      const ok = await sb.evalAsync('import("mod:cycA").then(m => m.a)');
      assert.equal(ok.value, 12);
      assert.equal(calls, 2);
    } finally {
      sb.destroy();
    }
  }

  // H3: stale dependency reactions must not execute retried importer prematurely
  {
    const sb = engine.create({ limits: { maxPendingPromises: 14 } });
    try {
      sb.addModule("mod:b3", "await 0; export const b = 1;");
      sb.addModule("mod:c3", "await 0; await 0; export const c = 2;");
      sb.addModule("mod:a3", 'import { b } from "mod:b3"; import { c } from "mod:c3"; export const sum = b + c;');
      await sb.evalAsync(`(async () => {
        globalThis.hold = [];
        for (let i = 0; i < 7; i++) hold.push(new Promise(() => {}));
        try { await import("mod:a3"); } catch {}
        hold = null;
      })()`);
      sb.resetBudget();
      sb.collect();
      const ok = await sb.evalAsync('import("mod:a3").then(m => m.sum)');
      assert.equal(ok.value, 3);
    } finally {
      sb.destroy();
    }
  }

  // H4: TLA startup promise-quota exhaustion rolls back cleanly instead of poisoning module
  {
    const sb = engine.create({ limits: { maxPendingPromises: 3 } });
    try {
      sb.addModule("mod:h4", "export const a = await 33;");
      await assert.rejects(
        () => sb.evalAsync('globalThis.tmp = new Promise(() => {}); import("mod:h4")'),
        /Pending promise limit exceeded/,
      );
      sb.eval("tmp = null");
      sb.resetBudget();
      sb.collect();
      const ok = await sb.evalAsync('import("mod:h4")');
      assert.equal(ok.value.a, 33);
    } finally {
      sb.destroy();
    }
  }

  // H5: error stack stays bounded under maxStringLen & heapLimit
  {
    const sb = engine.create({ limits: { maxStringLen: 8192, maxMemoryBytes: 262_144 } });
    try {
      const r = sb.eval(`
        Error.stackTraceLimit = 64;
        const o = { constructor: { name: "X".repeat(6000) } };
        function f(n) { return n <= 0 ? new Error("boom").stack.length : f.call(o, n - 1); }
        f(32)
      `);
      assert.ok(r.value <= 8192, `stack len ${r.value} exceeded 8192`);
      assert.ok(r.heap <= 262_144, `heap ${r.heap} exceeded 262144`);
    } finally {
      sb.destroy();
    }
  }

  // H6: large host arguments incur proportional step charges
  {
    const sb = engine.create({ globals: { sink: (x) => (typeof x === "string" ? x.length : x.length) } });
    try {
      sb.eval('globalThis.smallStr = "a"; globalThis.bigStr = "a".repeat(65536); globalThis.smallBuf = new Uint8Array(4); globalThis.bigBuf = new Uint8Array(65536);');
      sb.resetBudget();
      const sSmall = sb.eval("sink(smallStr)").steps;
      sb.resetBudget();
      const sBig = sb.eval("sink(bigStr)").steps;
      assert.ok(sBig > sSmall + 4000, `bigStr steps ${sBig} should exceed smallStr ${sSmall}`);
      sb.resetBudget();
      const bSmall = sb.eval("sink(smallBuf)").steps;
      sb.resetBudget();
      const bBig = sb.eval("sink(bigBuf)").steps;
      assert.ok(bBig > bSmall + 4000, `bigBuf steps ${bBig} should exceed smallBuf ${bSmall}`);
    } finally {
      sb.destroy();
    }
  }

  // H7: TypedArray enumeration & getOwnPropertyDescriptors meter steps proportionally
  {
    const sb = engine.create();
    try {
      sb.eval("globalThis.ta10 = new Uint8Array(10); globalThis.ta8k = new Uint8Array(8000);");
      sb.resetBudget();
      const e10 = sb.eval("for (const k in ta10) break; 1").steps;
      sb.resetBudget();
      const e8k = sb.eval("for (const k in ta8k) break; 1").steps;
      assert.ok(e8k > e10 + 4000, `enumerate 8k steps ${e8k} should exceed 10 steps ${e10}`);
      sb.resetBudget();
      const d8k = sb.eval("Object.keys(Object.getOwnPropertyDescriptors(ta8k)).length").steps;
      assert.ok(d8k > 5000, `getOwnPropertyDescriptors 8k steps ${d8k} should be metered`);
    } finally {
      sb.destroy();
    }
  }

  // M1: caught deferred-module error does not leak as unhandled rejection
  {
    const sb = engine.create();
    try {
      sb.addModule("mod:failDef", 'throw new Error("def-boom"); export const x = 1;');
      const r = await sb.evalAsync(`(async () => {
        const ns = await import.defer("mod:failDef");
        let caught = "";
        try { ns.x; } catch (e) { caught = e.message; }
        return caught;
      })()`);
      assert.equal(r.value, "def-boom");
    } finally {
      sb.destroy();
    }
  }

  // M6: host-delegated Segmenter enforces maxArrayLen incrementally without full materialization
  {
    const sb = engine.create({ intl: true, limits: { maxArrayLen: 4 } });
    try {
      assert.throws(
        () => sb.eval("new Intl.Segmenter('en', { granularity: 'grapheme' }).segment('a'.repeat(8000))"),
        (e) => e instanceof SandboxError && /Array length exceeds sandbox limit/.test(e.message),
      );
    } finally {
      sb.destroy();
    }
  }

  assert.equal(engine.liveCount, 0);
});

await test("21. Round-7 convergence hardening: GC-safe heap admission, rope stack prefix, SCC timeout rollback, TLA promise release, Segmenter cap=1", async () => {
  // DS1-H1 & DS1-H2: Object.getOwnPropertyDescriptors & Array.prototype.slice on primitives near heapLimit
  {
    const sb = engine.create({ limits: { maxMemoryBytes: 262_144 } });
    try {
      const r = sb.eval(`
        let ok = true;
        for (let i = 0; i < 60; i++) {
          const d = Object.getOwnPropertyDescriptors("abcd");
          const s = Array.prototype.slice.call("abcd");
          if (d[0].value !== "a" || s.length !== 4 || s[3] !== "d") ok = false;
        }
        ok
      `);
      assert.equal(r.value, true);
    } finally {
      sb.destroy();
    }
  }

  // Astra R7 #1: 24 nested frames with 40KB rope receiver names stay under 256KB heap
  {
    const sb = engine.create({ limits: { maxMemoryBytes: 262_144, maxStringLen: 65_536 } });
    try {
      const r = sb.eval(`
        Error.stackTraceLimit = 40;
        const name = "x".repeat(40000);
        function f(n) {
          return n <= 0 ? new Error("test").stack.length : f.call({ constructor: { name: name + "!" } }, n - 1);
        }
        f(24)
      `);
      assert.ok(r.value > 0 && r.value <= 8192);
      assert.ok(r.heap <= 262_144, `heap ${r.heap} exceeded 262144`);
    } finally {
      sb.destroy();
    }
  }

  // Astra R7 #2: 2-module cycle step-limit timeout rolls back B too, so A throwing on retry rejects B as well
  {
    const sb = engine.create({ limits: { maxSteps: 1800 } });
    try {
      sb.addModule("file:///a.js", 'import "./b.js"; if (!globalThis.stop) while (true) {} throw "A failed";');
      sb.addModule("file:///b.js", 'import "./a.js"; export const b = 1;');
      await assert.rejects(() => sb.evalAsync('import("file:///a.js")'), (e) => e.terminated === true);
      sb.resetBudget();
      await assert.rejects(() => sb.evalAsync('globalThis.stop = true; import("file:///a.js")'), /A failed/);
      await assert.rejects(() => sb.evalAsync('import("file:///b.js")'), /A failed/);
    } finally {
      sb.destroy();
    }
  }

  // Astra R7 #3: suspended TLA releases its internal async_promise on rollback
  {
    const sb = engine.create({ limits: { maxPendingPromises: 4 } });
    try {
      sb.addModule(
        "file:///tla_cap.js",
        'globalThis.runs = (globalThis.runs || 0) + 1; if (!globalThis.ready) await gate; export const a = 42;',
      );
      sb.eval("globalThis.gate = new Promise((r) => { globalThis.release = r; }); 0");
      for (let i = 0; i < 2; i++) {
        await assert.rejects(() => sb.evalAsync('import("file:///tla_cap.js")'), /remained pending/);
        sb.resetBudget();
        sb.collect();
      }
      const ok = await sb.evalAsync('globalThis.ready = true; import("file:///tla_cap.js")');
      assert.equal(ok.value.a, 42);
    } finally {
      sb.destroy();
    }
  }

  // Astra R7 #4: mixed custom-species + ordinary reactions respect maxPendingPromises, and host Segmenter works at maxArrayLen=1
  {
    const sb = engine.create({ limits: { maxPendingPromises: 2 } });
    try {
      assert.throws(
        () =>
          sb.eval(`
            class P extends Promise {
              static get [Symbol.species]() { return function (ex) { ex(() => {}, () => {}); }; }
            }
            const p = new P(() => {});
            p.then(() => {});
            p.then(() => {});
            Promise.resolve().then(() => {});
          `),
        /Pending promise limit exceeded/,
      );
    } finally {
      sb.destroy();
    }

    const sbSeg = engine.create({ intl: true, limits: { maxArrayLen: 1 } });
    try {
      assert.equal(sbSeg.eval("new Intl.Segmenter('en').segment('a').containing(0).segment").value, "a");
      assert.throws(
        () => sbSeg.eval("new Intl.Segmenter('en').segment('ab')"),
        /Array length exceeds sandbox limit/,
      );
    } finally {
      sbSeg.destroy();
    }
  }

  assert.equal(engine.liveCount, 0);
});

await test("22. Unified Sandbox.create + Engine.create: nested globals, rich wire types, determinism.seed, per-tenant isolation", async () => {
  // Top-level Sandbox.create with nested globals, determinism.seed, and rich wire roundtrip
  const sb = await Sandbox.create({
    determinism: { nowMs: 1700000000000, seed: "tenant-seed-42" },
    globals: {
      add: (a, b) => Number(a) + Number(b),
      math: {
        mul: (a, b) => Number(a) * Number(b),
        asyncEcho: async (payload) => payload,
      },
    },
  });
  try {
    sb.addModule("mod:calc", "export const base = 10;");
    const res = await sb.evalAsync(`(async () => {
      const { base } = await import("mod:calc");
      const rich = await math.asyncEcho({
        u8: new Uint8Array([1, 2, 3]),
        dt: new Date(1700000000000),
        mp: new Map([["a", 9n]]),
        st: new Set(["ok", undefined]),
        re: /hi/i,
        undef: undefined,
      });
      return {
        sum: add(base, math.mul(4, 8)),
        isU8: rich.u8 instanceof Uint8Array && rich.u8[2] === 3,
        dtMs: rich.dt instanceof Date ? rich.dt.getTime() : -1,
        mapVal: rich.mp instanceof Map ? rich.mp.get("a") : null,
        hasUndef: rich.st instanceof Set && rich.st.has(undefined),
        reMatch: rich.re instanceof RegExp && rich.re.test("HI"),
        now: Date.now(),
        r1: Math.random(),
        uuid: crypto.randomUUID(),
      };
    })()`);
    assert.equal(res.value.sum, 42);
    assert.equal(res.value.isU8, true);
    assert.equal(res.value.dtMs, 1700000000000);
    assert.equal(res.value.mapVal, 9n);
    assert.equal(res.value.hasUndef, true);
    assert.equal(res.value.reMatch, true);
    assert.equal(res.value.now, 1700000000000);

    // Identical seed produces identical Math.random() & crypto.randomUUID()
    const sb2 = await Sandbox.create({
      determinism: { nowMs: 1700000000000, seed: "tenant-seed-42" },
    });
    try {
      const r2 = sb2.eval("({ r1: Math.random(), uuid: crypto.randomUUID() })").value;
      assert.equal(r2.r1, res.value.r1);
      assert.equal(r2.uuid, res.value.uuid);
    } finally {
      sb2.destroy();
    }
  } finally {
    sb.destroy();
  }

  // Explicit Engine.create() per-tenant isolation & instanceof Engine
  const e1 = await Engine.create();
  const e2 = await Engine.create();
  assert.equal(e1 instanceof Engine, true);
  assert.equal(e2 instanceof Engine, true);
  assert.notEqual(e1, e2);

  const s1 = e1.create();
  try {
    assert.equal(e1.liveCount, 1);
    assert.equal(e2.liveCount, 0);
    s1.eval("globalThis.secret = 'tenant-1'");
    const r2 = await e2.run("return typeof globalThis.secret");
    assert.equal(r2.ok, true);
    assert.equal(r2.value, "undefined");
  } finally {
    s1.destroy();
  }
  assert.equal(e1.liveCount, 0);
  assert.equal(e2.liveCount, 0);
  assert.equal(e1.sessionLiveCount, 0);
  assert.equal(e2.sessionLiveCount, 0);
});

console.log(`\nALL ${passed} SECURITY & HARDENING REGRESSION TESTS PASSED!`);
