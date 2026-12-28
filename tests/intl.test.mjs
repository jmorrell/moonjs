#!/usr/bin/env node
// Dedicated tests for default `intl: true` across ALL 3 API surfaces:
// 1. `Runtime.make` (Code Mode)
// 2. `Sandbox.start` / `Sandbox.fromBytes` (Resumable MJSN v1)
// 3. `engine.createSandbox` (Classic MoonSandbox)
// Plus `timeZone`, custom `intlProvider`, and `intl: false` opt-out.

import assert from "node:assert/strict";
import { createEngine, Runtime, Sandbox } from "../dist/index.js";

let passed = 0;
let failed = 0;

async function test(name, fn) {
  try {
    await fn();
    console.log(`  PASS  ${name}`);
    passed++;
  } catch (err) {
    console.error(`  FAIL  ${name}`);
    console.error("       ", err?.stack || err);
    failed++;
  }
}

console.log("=== MoonJS Default Intl Tests (All 3 Surfaces) ===");

const INTL_CHECK_EXPR = `({
  eur: new Intl.NumberFormat("de-DE", { style: "currency", currency: "EUR" }).format(1234.5),
  dtUtc: new Intl.DateTimeFormat("en-US", { dateStyle: "short", timeStyle: "short" }).format(new Date(0)),
  dtNy: new Intl.DateTimeFormat("en-US", { timeZone: "America/New_York", hour: "2-digit", hour12: false }).format(new Date("2026-01-15T12:00:00Z")),
  rtf: new Intl.RelativeTimeFormat("en", { numeric: "auto" }).format(-1, "day"),
  seg: [...new Intl.Segmenter("en", { granularity: "word" }).segment("Hello, world!")].filter(s => s.isWordLike).map(s => s.segment),
  temporal: Temporal.Instant.from("2026-01-15T12:00:00Z").toZonedDateTimeISO("America/New_York").toLocaleString("en-US", { hour: "2-digit", hour12: false }),
  canon: Intl.getCanonicalLocales("iw")[0],
})`;

function assertIntlResult(r) {
  assert.match(r.eur, /1\.234,50/);
  assert.match(r.dtUtc, /1\/1\/70.*12:00\s*AM/);
  assert.equal(r.dtNy, "07");
  assert.equal(r.rtf, "yesterday");
  assert.deepEqual(r.seg, ["Hello", "world"]);
  assert.match(r.temporal, /07/);
  assert.equal(r.canon, "he");
}

await test("1. MoonSandbox (engine.createSandbox) has intl: true by default with UTC default TZ", async () => {
  const prevTz = process.env.TZ;
  process.env.TZ = "America/Los_Angeles";
  try {
    const engine = await createEngine();
    const sb = engine.createSandbox();
    try {
      const r = sb.eval(INTL_CHECK_EXPR).value;
      assertIntlResult(r);
    } finally {
      sb.destroy();
    }
    assert.equal(engine.liveCount, 0);
  } finally {
    if (prevTz === undefined) delete process.env.TZ;
    else process.env.TZ = prevTz;
  }
});

await test("2. Resumable Sandbox.start + Sandbox.fromBytes have intl: true by default", async () => {
  const s1 = await Sandbox.start(`
    const before = ${INTL_CHECK_EXPR};
    const tag = await tools.pause();
    const after = ${INTL_CHECK_EXPR};
    return { tag, before, after };
  `, { namespaces: { tools: ["pause"] } });
  assert.equal(s1.status, "suspended");
  const pid = s1.pendingCalls[0].promiseId;
  const snap = s1.toBytes();
  s1.destroy();

  const s2 = await Sandbox.fromBytes(snap);
  s2.step([{ promiseId: pid, ok: true, value: "resumed" }]);
  assert.equal(s2.status, "completed");
  assert.equal(s2.value.tag, "resumed");
  assertIntlResult(s2.value.before);
  assertIntlResult(s2.value.after);
  s2.destroy();
});

await test("3. Code Mode Runtime.make has intl: true by default", async () => {
  const rt = Runtime.make();
  const res = await rt.execute(`return ${INTL_CHECK_EXPR};`);
  assert.equal(res.ok, true);
  assertIntlResult(res.value);
});

await test("4. Custom timeZone and custom intlProvider across surfaces", async () => {
  const engine = await createEngine();
  const sbTz = engine.createSandbox({ timeZone: "Asia/Tokyo" });
  try {
    const hr = sbTz.eval(
      `new Intl.DateTimeFormat("en-US", { hour: "2-digit", hour12: false }).format(new Date("2026-01-15T00:00:00Z"))`,
    ).value;
    assert.equal(hr, "09");
  } finally {
    sbTz.destroy();
  }

  const seenOps = [];
  const rtCustom = Runtime.make({
    intlProvider(op, locale, _optionsJson, value) {
      seenOps.push(`${op}:${locale}:${value}`);
      if (op === "NumberFormat.format") return `S:CUSTOM(${value})`;
      return "";
    },
  });
  const res = await rtCustom.execute(
    `return new Intl.NumberFormat("en-US").format(123);`,
  );
  assert.equal(res.ok, true);
  assert.equal(res.value, "CUSTOM(123)");
  assert.ok(seenOps.some((s) => s.startsWith("NumberFormat.format:en-US:123")));
});

await test("5. intl: false opt-out cleanly disables host Intl bridge across all 3 surfaces", async () => {
  let called = false;
  const sentinelProvider = () => {
    called = true;
    return "S:SHOULD_NOT_RUN";
  };

  // Classic MoonSandbox
  const engine = await createEngine();
  const sb = engine.createSandbox({ intl: false, intlProvider: sentinelProvider });
  try {
    const s = sb.eval(`new Intl.NumberFormat("en-US").format(42)`).value;
    assert.equal(typeof s, "string");
    assert.notEqual(s, "SHOULD_NOT_RUN");
  } finally {
    sb.destroy();
  }

  // Resumable Sandbox
  const sess = await Sandbox.start(
    `return new Intl.NumberFormat("en-US").format(42);`,
    { intl: false, intlProvider: sentinelProvider },
  );
  assert.equal(sess.status, "completed");
  assert.notEqual(sess.value, "SHOULD_NOT_RUN");
  sess.destroy();

  // Code Mode Runtime
  const rt = Runtime.make({ intl: false, intlProvider: sentinelProvider });
  const r = await rt.execute(`return new Intl.NumberFormat("en-US").format(42);`);
  assert.equal(r.ok, true);
  assert.notEqual(r.value, "SHOULD_NOT_RUN");

  assert.equal(called, false, "intlProvider must never be invoked when intl: false");
});

console.log(`\nResults: ${passed} passed, ${failed} failed`);
if (failed > 0) process.exit(1);
