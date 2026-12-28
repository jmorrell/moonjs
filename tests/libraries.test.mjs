#!/usr/bin/env node
// Real-world pure-JS npm library smoke & resumable snapshot tests inside `@jmorrell/moonjs`.
// Bundles popular npm packages (devDependencies only) in-memory with esbuild and executes
// real workloads inside MoonJS WasmGC with default `webGlobals: true` & `intl: true`,
// plus cross-isolate MJSN v1 pause/resume while `zod` and `yaml` are loaded in the VM.

import assert from "node:assert/strict";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import * as esbuild from "esbuild";
import { createEngine, Runtime, Sandbox } from "../dist/index.js";

const __dirname = dirname(fileURLToPath(import.meta.url));
const ROOT = resolve(__dirname, "..");

async function bundlePackage(entryCode, globalName) {
  const res = await esbuild.build({
    stdin: {
      contents: entryCode,
      resolveDir: ROOT,
      loader: "js",
    },
    bundle: true,
    format: "iife",
    globalName,
    platform: "neutral",
    mainFields: ["module", "browser", "main"],
    target: "es2022",
    write: false,
    minify: false,
  });
  return res.outputFiles[0].text;
}

let passed = 0;
let failed = 0;

async function test(name, fn) {
  const t0 = performance.now();
  try {
    await fn();
    const dt = (performance.now() - t0).toFixed(1);
    console.log(`  PASS  ${name} (${dt} ms)`);
    passed++;
  } catch (err) {
    console.error(`  FAIL  ${name}`);
    console.error("       ", err?.stack || err);
    failed++;
  }
}

console.log("=== MoonJS Real-World npm Library Smoke Tests ===");

// Pre-bundle all 5 libraries in parallel via esbuild (in-memory, zero disk writes).
const [zodBundle, markedBundle, yamlBundle, dayjsBundle, esToolkitBundle] =
  await Promise.all([
    bundlePackage(`export * from "zod";`, "__zod"),
    bundlePackage(`export { marked, Marked } from "marked";`, "__marked"),
    bundlePackage(
      `export { parse, stringify, parseDocument, parseAllDocuments } from "yaml";`,
      "__yaml",
    ),
    bundlePackage(
      `import dayjs from "dayjs";
       import utc from "dayjs/plugin/utc.js";
       import relativeTime from "dayjs/plugin/relativeTime.js";
       import customParseFormat from "dayjs/plugin/customParseFormat.js";
       import duration from "dayjs/plugin/duration.js";
       import "dayjs/locale/es.js";
       export { dayjs, utc, relativeTime, customParseFormat, duration };`,
      "__dayjs",
    ),
    bundlePackage(
      `export {
         chunk, groupBy, keyBy, uniqBy, orderBy, merge, cloneDeep,
         pick, omit, flattenDeep, partition, zip, differenceBy,
         intersectionBy, camelCase, snakeCase, kebabCase, capitalize,
         clamp, round, sumBy, meanBy, memoize, curry, flow, once, isEqual
       } from "es-toolkit";`,
      "__estk",
    ),
  ]);

console.log(
  `  [bundles] zod=${(zodBundle.length / 1024).toFixed(0)} KiB, marked=${(markedBundle.length / 1024).toFixed(0)} KiB, yaml=${(yamlBundle.length / 1024).toFixed(0)} KiB, dayjs=${(dayjsBundle.length / 1024).toFixed(0)} KiB, es-toolkit=${(esToolkitBundle.length / 1024).toFixed(0)} KiB`,
);

// ----------------------------------------------------------------------------
// 1. Zod: schemas, nested objects, discriminated unions, transforms, refinements,
//    error formatting, and regex/URL/UUID/email validation inside Runtime.make.
// ----------------------------------------------------------------------------
await test("1. zod: complex schemas, transforms, refinements, error formatting", async () => {
  const rt = Runtime.make({
    maxSteps: 10_000_000,
    maxMemoryBytes: 64 * 1024 * 1024,
    globals: {
      api: {
        fetchUser: async (id) => ({
          id,
          email: "  Alice@Example.COM ",
          website: "https://moonjs.dev/docs",
          role: "admin",
          permissions: ["read", "write", "deploy"],
          profile: {
            displayName: "Alice",
            tags: ["security", "wasm", "security"],
            joinedAt: "2026-01-15T12:00:00Z",
          },
          billing: { kind: "enterprise", seats: 25, poNumber: "PO-2026-99" },
          scores: [10, 20, 30],
        }),
      },
    },
  });

  const res = await rt.execute(`
    ${zodBundle}
    const { z } = __zod;

    const BillingSchema = z.discriminatedUnion("kind", [
      z.object({ kind: z.literal("free") }),
      z.object({
        kind: z.literal("enterprise"),
        seats: z.number().int().min(5).max(10000),
        poNumber: z.string().regex(/^PO-\\d{4}-\\d+$/),
      }),
    ]);

    const UserSchema = z.object({
      id: z.string().uuid(),
      email: z.string().trim().toLowerCase().email(),
      website: z.string().url(),
      role: z.enum(["viewer", "editor", "admin"]).default("viewer"),
      permissions: z.array(z.string()).min(1),
      profile: z.object({
        displayName: z.string().min(2).max(40),
        tags: z.array(z.string()).transform((ts) => [...new Set(ts)].sort()),
        joinedAt: z.coerce.date(),
      }),
      billing: BillingSchema,
      scores: z.tuple([z.number(), z.number(), z.number()]),
    }).refine(
      (u) => u.role !== "admin" || u.permissions.includes("deploy"),
      { message: "Admins must have deploy permission", path: ["permissions"] },
    );

    const raw = await api.fetchUser("550e8400-e29b-41d4-a716-446655440000");
    const parsed = UserSchema.parse(raw);

    const bad = UserSchema.safeParse({
      id: "not-a-uuid",
      email: "bad-email",
      website: "ftp://",
      role: "admin",
      permissions: ["read"],
      profile: { displayName: "A", tags: [], joinedAt: "invalid" },
      billing: { kind: "enterprise", seats: 1, poNumber: "BAD" },
      scores: [1, 2],
    });

    const refineBad = UserSchema.safeParse({
      ...raw,
      permissions: ["read", "write"],
    });

    return {
      email: parsed.email,
      tags: parsed.profile.tags,
      joinedYear: parsed.profile.joinedAt.getUTCFullYear(),
      seats: parsed.billing.seats,
      badOk: bad.success,
      badIssueCount: bad.success ? 0 : bad.error.issues.length,
      badPaths: bad.success ? [] : bad.error.issues.map((i) => i.path.join(".")),
      refineOk: refineBad.success,
      refineMsg: refineBad.success ? null : refineBad.error.issues[0].message,
    };
  `);

  assert.equal(res.ok, true, `zod failed: ${res.error}`);
  assert.equal(res.value.email, "alice@example.com");
  assert.deepEqual(res.value.tags, ["security", "wasm"]);
  assert.equal(res.value.joinedYear, 2026);
  assert.equal(res.value.seats, 25);
  assert.equal(res.value.badOk, false);
  assert.ok(res.value.badIssueCount >= 5, `expected >= 5 issues, got ${res.value.badIssueCount}`);
  assert.equal(res.value.refineOk, false);
  assert.equal(res.value.refineMsg, "Admins must have deploy permission");
});

// ----------------------------------------------------------------------------
// 2. Marked: GFM tables, fenced code blocks, task lists, links, custom renderer
// ----------------------------------------------------------------------------
await test("2. marked: GFM Markdown -> HTML, tables, code blocks, links, custom renderer", async () => {
  const engine = await createEngine();
  const sb = engine.createSandbox({
    limits: { maxSteps: 10_000_000, heapLimit: 64 * 1024 * 1024 },
  });
  try {
    sb.eval(markedBundle, "marked.bundle.js");
    const { value } = sb.eval(`
      const { Marked } = __marked;
      const md = [
        "# MoonJS Release Notes",
        "",
        "Visit [MoonJS](https://moonjs.dev \\"Homepage\\") and check ~~old~~ **new** features.",
        "",
        "| Feature | Status | Size |",
        "| :--- | :---: | ---: |",
        "| WasmGC | Ready | 431 KiB |",
        "| Snapshots | Ready | 325 B |",
        "",
        "- [x] ES2026 Test262",
        "- [x] libFuzzer + ASan",
        "- [ ] Next milestone",
        "",
        "\`\`\`ts",
        "const x: number = 42;",
        "\`\`\`",
        "",
        "> Sandboxed by default.",
      ].join("\\n");

      const m = new Marked({ gfm: true, breaks: false });
      const html = m.parse(md);
      const tokens = m.lexer(md);
      const tableToken = tokens.find((t) => t.type === "table");

      const custom = new Marked({ gfm: true });
      custom.use({
        renderer: {
          heading({ tokens: hTokens, depth }) {
            return \`<h\${depth} class="doc-h">\${this.parser.parseInline(hTokens)}</h\${depth}>\\n\`;
          },
        },
      });
      const customHtml = custom.parse("# Hello *World*");

      ({
        html,
        customHtml,
        tokenTypes: tokens.filter((t) => t.type !== "space").map((t) => t.type),
        tableRows: tableToken ? tableToken.rows.length : 0,
        tableAligns: tableToken ? tableToken.align : [],
      });
    `);

    assert.match(value.html, /<h1>MoonJS Release Notes<\/h1>/);
    assert.match(value.html, /<a href="https:\/\/moonjs\.dev" title="Homepage">MoonJS<\/a>/);
    assert.match(value.html, /<del>old<\/del> <strong>new<\/strong>/);
    assert.match(value.html, /<table>/);
    assert.match(value.html, /<th align="right">Size<\/th>/);
    assert.match(value.html, /<input checked="" disabled="" type="checkbox">/);
    assert.match(value.html, /<code class="language-ts">/);
    assert.match(value.html, /<blockquote>/);
    assert.equal(value.customHtml.trim(), `<h1 class="doc-h">Hello <em>World</em></h1>`);
    assert.equal(value.tableRows, 2);
    assert.deepEqual(value.tableAligns, ["left", "center", "right"]);
    assert.ok(value.tokenTypes.includes("table"));
    assert.ok(value.tokenTypes.includes("code"));
  } finally {
    sb.destroy();
    assert.equal(engine.liveCount, 0);
  }
});

// ----------------------------------------------------------------------------
// 3. YAML: YAML 1.2 parse & stringify, anchors/aliases, multiline scalars, comments
// ----------------------------------------------------------------------------
await test("3. yaml: YAML 1.2 parse & stringify with anchors, aliases, multiline, comments", async () => {
  const rt = Runtime.make({
    maxSteps: 10_000_000,
    maxMemoryBytes: 64 * 1024 * 1024,
  });

  const res = await rt.execute(`
    ${yamlBundle}
    const { parse, stringify, parseDocument, parseAllDocuments } = __yaml;

    const src = [
      "# Top-level deployment config",
      "defaults: &def",
      "  retries: 3",
      "  timeout: 1500",
      "  env:",
      "    MODE: production",
      "services:",
      "  api:",
      "    base: *def",
      "    ports: [8080, 8443]",
      "    script: |",
      "      echo line1",
      "      echo line2",
      "    description: >-",
      "      Folded multi-line",
      "      description text.",
      "    limits:",
      "      infinity: .inf",
      "      hex: 0x2a",
      "      empty: null",
    ].join("\\n");

    const obj = parse(src);
    const roundTripText = stringify(obj);
    const reparsed = parse(roundTripText);

    const doc = parseDocument(src);
    doc.setIn(["services", "api", "ports", 0], 9090);
    const updatedYaml = doc.toString();

    const multi = parseAllDocuments("---\\na: 1\\n---\\nb: [2, 3]\\n").map((d) => d.toJSON());

    return {
      aliasMatch: obj.services.api.base.retries === 3 && obj.services.api.base.env.MODE === "production",
      script: obj.services.api.script,
      description: obj.services.api.description,
      isInf: obj.services.api.limits.infinity === Infinity,
      hex: obj.services.api.limits.hex,
      empty: obj.services.api.limits.empty,
      reparsedPorts: reparsed.services.api.ports,
      preservesComment: updatedYaml.includes("# Top-level deployment config"),
      updatedPort: parse(updatedYaml).services.api.ports[0],
      multi,
    };
  `);

  assert.equal(res.ok, true, `yaml failed: ${res.error}`);
  assert.equal(res.value.aliasMatch, true);
  assert.equal(res.value.script, "echo line1\necho line2\n");
  assert.equal(res.value.description, "Folded multi-line description text.");
  assert.equal(res.value.isInf, true);
  assert.equal(res.value.hex, 42);
  assert.equal(res.value.empty, null);
  assert.deepEqual(res.value.reparsedPorts, [8080, 8443]);
  assert.equal(res.value.preservesComment, true);
  assert.equal(res.value.updatedPort, 9090);
  assert.deepEqual(res.value.multi, [{ a: 1 }, { b: [2, 3] }]);
});

// ----------------------------------------------------------------------------
// 4. Day.js: parsing, formatting, manipulation, plugins (utc, relativeTime,
//    customParseFormat, duration) & Spanish locale
// ----------------------------------------------------------------------------
await test("4. dayjs: date parsing, formatting, manipulation, plugins & locales", async () => {
  const rt = Runtime.make({
    maxSteps: 10_000_000,
    maxMemoryBytes: 64 * 1024 * 1024,
    determinism: { nowMs: Date.UTC(2026, 11, 28, 12, 0, 0), seed: 1 },
  });

  const res = await rt.execute(`
    ${dayjsBundle}
    const { dayjs, utc, relativeTime, customParseFormat, duration } = __dayjs;
    dayjs.extend(utc);
    dayjs.extend(relativeTime);
    dayjs.extend(customParseFormat);
    dayjs.extend(duration);

    const d = dayjs.utc("2024-01-31T14:30:45Z");
    const plusMonth = d.add(1, "month").format("YYYY-MM-DD HH:mm:ss");
    const leap = dayjs.utc("2024-02-29").add(1, "year").format("YYYY-MM-DD");
    const custom = dayjs("28/12/2026 09:15", "DD/MM/YYYY HH:mm");
    const diffDays = dayjs.utc("2026-12-28").diff(dayjs.utc("2026-01-01"), "day");
    const relEn = dayjs.utc("2026-12-28T10:00:00Z").from(dayjs.utc("2026-12-28T12:00:00Z"));
    const relEs = dayjs.utc("2026-12-28T10:00:00Z").locale("es").from(dayjs.utc("2026-12-28T12:00:00Z"));
    const esFmt = dayjs.utc("2026-12-28").locale("es").format("dddd, D [de] MMMM [de] YYYY");
    const durMins = dayjs.duration({ hours: 2, minutes: 35 }).asMinutes();

    return {
      plusMonth,
      leap,
      customIso: custom.format("YYYY-MM-DD HH:mm"),
      diffDays,
      relEn,
      relEs,
      esFmt,
      durMins,
      isBefore: dayjs.utc("2026-01-01").isBefore(dayjs.utc("2026-12-28")),
      nowUtc: dayjs.utc().format("YYYY-MM-DD HH:mm"),
    };
  `);

  assert.equal(res.ok, true, `dayjs failed: ${res.error}`);
  assert.equal(res.value.plusMonth, "2024-02-29 14:30:45");
  assert.equal(res.value.leap, "2025-02-28");
  assert.equal(res.value.customIso, "2026-12-28 09:15");
  assert.equal(res.value.diffDays, 361);
  assert.equal(res.value.relEn, "2 hours ago");
  assert.equal(res.value.relEs, "hace 2 horas");
  assert.match(res.value.esFmt, /lunes, 28 de diciembre de 2026/i);
  assert.equal(res.value.durMins, 155);
  assert.equal(res.value.isBefore, true);
  assert.equal(res.value.nowUtc, "2026-12-28 12:00");
});

// ----------------------------------------------------------------------------
// 5. es-toolkit: collection, object, string, math, and functional utilities
// ----------------------------------------------------------------------------
await test("5. es-toolkit: chunk, groupBy, merge, uniqBy, cloneDeep, memoize, flow, etc.", async () => {
  const engine = await createEngine();
  const sb = engine.createSandbox({
    limits: { maxSteps: 10_000_000, heapLimit: 64 * 1024 * 1024 },
  });
  try {
    sb.eval(esToolkitBundle, "es-toolkit.bundle.js");
    const { value } = sb.eval(`
      const {
        chunk, groupBy, keyBy, uniqBy, orderBy, merge, cloneDeep,
        pick, omit, flattenDeep, partition, zip, differenceBy,
        intersectionBy, camelCase, snakeCase, kebabCase, capitalize,
        clamp, round, sumBy, meanBy, memoize, curry, flow, once, isEqual,
      } = __estk;

      const items = [
        { id: 1, dept: "eng", score: 91 },
        { id: 2, dept: "sec", score: 98 },
        { id: 3, dept: "eng", score: 85 },
        { id: 2, dept: "sec", score: 50 },
      ];

      let memoHits = 0;
      const expensive = memoize((n) => { memoHits++; return n * n; });
      const m1 = expensive(7);
      const m2 = expensive(7);

      let onceCount = 0;
      const init = once(() => ++onceCount);
      init(); init(); init();

      const add3 = curry((a, b, c) => a + b + c);
      const pipeline = flow((x) => x + 1, (x) => x * 3, (x) => clamp(x, 0, 20));

      const base = { a: { x: 1, y: 2 }, list: [1, 2] };
      const cloned = cloneDeep(base);
      cloned.a.x = 99;
      const merged = merge(cloneDeep(base), { a: { y: 20, z: 30 } });

      ({
        chunks: chunk([1, 2, 3, 4, 5], 2),
        groupedEng: groupBy(items, (i) => i.dept).eng.length,
        keyed: Object.keys(keyBy(items, (i) => String(i.id))).sort(),
        uniqIds: uniqBy(items, (i) => i.id).map((i) => i.id),
        ordered: orderBy(uniqBy(items, (i) => i.id), ["score"], ["desc"]).map((i) => i.id),
        baseUnchanged: base.a.x === 1,
        merged,
        picked: pick({ a: 1, b: 2, c: 3 }, ["a", "c"]),
        omitted: omit({ a: 1, b: 2, c: 3 }, ["b"]),
        flat: flattenDeep([1, [2, [3, [4]]]]),
        part: partition([1, 2, 3, 4], (n) => n % 2 === 0),
        zipped: zip(["a", "b"], [1, 2]),
        diff: differenceBy([{ x: 1 }, { x: 2 }], [{ x: 2 }], (o) => o.x),
        inter: intersectionBy([{ x: 1 }, { x: 2 }], [{ x: 2 }, { x: 3 }], (o) => o.x),
        cases: [camelCase("foo_bar-baz"), snakeCase("fooBarBaz"), kebabCase("fooBarBaz"), capitalize("moonjs")],
        math: [round(3.14159, 2), sumBy(items, (i) => i.score), meanBy([{ v: 10 }, { v: 20 }, { v: 30 }], (o) => o.v)],
        memoOk: m1 === 49 && m2 === 49 && memoHits === 1,
        onceCount,
        curried: add3(10)(20)(12),
        piped: pipeline(5),
        equalOk: isEqual({ a: [1, { b: 2 }] }, { a: [1, { b: 2 }] }),
      });
    `);

    assert.deepEqual(value.chunks, [[1, 2], [3, 4], [5]]);
    assert.equal(value.groupedEng, 2);
    assert.deepEqual(value.keyed, ["1", "2", "3"]);
    assert.deepEqual(value.uniqIds, [1, 2, 3]);
    assert.deepEqual(value.ordered, [2, 1, 3]);
    assert.equal(value.baseUnchanged, true);
    assert.deepEqual(value.merged, { a: { x: 1, y: 20, z: 30 }, list: [1, 2] });
    assert.deepEqual(value.picked, { a: 1, c: 3 });
    assert.deepEqual(value.omitted, { a: 1, c: 3 });
    assert.deepEqual(value.flat, [1, 2, 3, 4]);
    assert.deepEqual(value.part, [[2, 4], [1, 3]]);
    assert.deepEqual(value.zipped, [["a", 1], ["b", 2]]);
    assert.deepEqual(value.diff, [{ x: 1 }]);
    assert.deepEqual(value.inter, [{ x: 2 }]);
    assert.deepEqual(value.cases, ["fooBarBaz", "foo_bar_baz", "foo-bar-baz", "Moonjs"]);
    assert.deepEqual(value.math, [3.14, 324, 20]);
    assert.equal(value.memoOk, true);
    assert.equal(value.onceCount, 1);
    assert.equal(value.curried, 42);
    assert.equal(value.piped, 18);
    assert.equal(value.equalOk, true);
  } finally {
    sb.destroy();
    assert.equal(engine.liveCount, 0);
  }
});

// ----------------------------------------------------------------------------
// 6. Resumable MJSN v1 pause/resume WITH live `zod` & `yaml` loaded in the VM!
//    Constructs a live Zod schema + parsed YAML document BEFORE `await`,
//    serializes to MJSN v1 bytes, destroys isolate #1, restores in brand-new
//    isolate #2, and validates + updates + re-stringifies after resume!
// ----------------------------------------------------------------------------
await test("6. MJSN v1 cross-isolate pause/resume with live zod schema & yaml document", async () => {
  const code = `
    ${zodBundle}
    ${yamlBundle}
    const { z } = __zod;
    const { parseDocument, parse } = __yaml;

    const ApprovalSchema = z.object({
      approved: z.boolean(),
      reviewer: z.string().min(2),
      replicas: z.number().int().min(1).max(100),
    });

    const doc = parseDocument("# service manifest\\nservice: billing\\nreplicas: 2\\n");
    const decisionRaw = await tools.requestApproval(doc.get("service"));
    const decision = ApprovalSchema.parse(decisionRaw);

    if (decision.approved) {
      doc.set("replicas", decision.replicas);
      doc.set("approvedBy", decision.reviewer);
    }
    const outYaml = doc.toString();
    return {
      outYaml,
      parsed: parse(outYaml),
    };
  `;

  const s1 = await Sandbox.start(code, {
    maxSteps: 10_000_000,
    maxMemoryBytes: 64 * 1024 * 1024,
    namespaces: { tools: [["requestApproval", 1]] },
  });
  assert.equal(s1.status, "suspended", `Expected suspended, got ${s1.status}: ${s1.error}`);
  assert.equal(s1.pendingCalls.length, 1);
  assert.deepEqual(s1.pendingCalls[0].args, ["billing"]);

  const pid = s1.pendingCalls[0].promiseId;
  const snap = s1.toBytes();
  s1.destroy();

  // Restore into a completely fresh WasmGC isolate
  const s2 = await Sandbox.fromBytes(snap, {
    maxSteps: 10_000_000,
    maxMemoryBytes: 64 * 1024 * 1024,
  });
  try {
    s2.step([
      {
        promiseId: pid,
        ok: true,
        value: { approved: true, reviewer: "jeremy", replicas: 7 },
      },
    ]);
    assert.equal(s2.status, "completed", `Resume failed: ${s2.error}`);
    assert.ok(s2.value.outYaml.includes("# service manifest"));
    assert.deepEqual(s2.value.parsed, {
      service: "billing",
      replicas: 7,
      approvedBy: "jeremy",
    });
    console.log(
      `        [metrics] live zod+yaml MJSN v1 snapshot size: ${(snap.byteLength / 1024).toFixed(1)} KiB`,
    );
  } finally {
    s2.destroy();
  }
});

console.log(`\nResults: ${passed} passed, ${failed} failed`);
if (failed > 0) process.exit(1);
