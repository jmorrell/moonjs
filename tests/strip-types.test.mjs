#!/usr/bin/env node
// E2E test suite for opt-in erasable TypeScript support (`stripTypes: true`)
// across Sandbox.run, Sandbox.create, Sandbox.start/toBytes/fromBytes/step,
// ES modules, exact stack line numbers, unsupported TS syntax, and DoS security caps.

import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { Engine, Sandbox, SandboxError } from "../dist/index.js";

const __dirname = dirname(fileURLToPath(import.meta.url));
const WASM_PATH = resolve(__dirname, "../dist/moonjs.wasm");
const wasmBytes = readFileSync(WASM_PATH);

let passed = 0;
let failed = 0;

async function test(name, fn) {
  const t0 = performance.now();
  try {
    await fn();
    const dt = (performance.now() - t0).toFixed(2);
    console.log(`  PASS  ${name} (${dt} ms)`);
    passed++;
  } catch (err) {
    console.error(`  FAIL  ${name}`);
    console.error("       ", err?.stack || err);
    failed++;
  }
}

console.log("=== MoonJS Opt-In Erasable TypeScript (`stripTypes`) E2E Tests ===");

await test("1. Sandbox.run with realistic LLM-generated TypeScript (interfaces, generics, as const, satisfies, Web Globals, Intl)", async () => {
  const tsCode = `
    type Priority = "low" | "high" | "critical";
    interface Issue {
      readonly id: number;
      title: string;
      priority: Priority;
      tags?: readonly string[];
    }
    type Summary<T extends Issue> = {
      readonly requestId: string;
      readonly host: string;
      readonly formattedTotal: string;
      readonly count: number;
      readonly items: readonly Pick<T, "id" | "title">[];
    };
    type Pick<T, K extends keyof T> = { [P in K]: T[P] };

    const pluck = <T, K extends keyof T>(list: readonly T[], keys: readonly K[]): Pick<T, K>[] =>
      list.map((item: T): Pick<T, K> => {
        const out = {} as Pick<T, K>;
        for (const k of keys) out[k] = item[k];
        return out;
      });

    const issues = (await github.issues("security")) as Issue[];
    const url = new URL("https://api.example.com/v1/issues?label=security");
    const fmt = new Intl.NumberFormat("en-US", { style: "currency", currency: "USD" });
    const reqId: string = crypto.randomUUID();

    return {
      requestId: reqId,
      host: url.host,
      formattedTotal: fmt.format(issues.length * 100),
      count: issues.length,
      items: pluck<Issue, "id" | "title">(issues, ["id", "title"] as const),
    } satisfies Summary<Issue>;
  `;

  const res = await Sandbox.run(tsCode, {
    stripTypes: true,
    determinism: { nowMs: 1700000000000, seed: "ts-e2e-1" },
    globals: {
      github: {
        issues: async (label) => [
          { id: 1, title: `Harden ${label}`, priority: "critical" },
          { id: 2, title: `Audit ${label}`, priority: "high" },
        ],
      },
    },
  });

  assert.equal(res.ok, true, `Expected ok, got: ${res.error}`);
  assert.equal(res.value.host, "api.example.com");
  assert.equal(res.value.formattedTotal, "$200.00");
  assert.equal(res.value.count, 2);
  assert.deepEqual(res.value.items, [
    { id: 1, title: "Harden security" },
    { id: 2, title: "Audit security" },
  ]);
  assert.match(res.value.requestId, /^[0-9a-f-]{36}$/);
});

await test("2. Sandbox.start -> toBytes() -> Sandbox.fromBytes() -> step() with TS guest code across isolates", async () => {
  const tsCode = `
    interface Approval { approved: boolean; reviewer: string; }
    type DeployResult = { status: "shipped" | "denied"; by: string; dynamicCheck: number };

    const decision = (await tools.approve("release-42")) as Approval;
    const bonus: number = eval("const n: number = 7; n as number");
    return {
      status: decision.approved ? "shipped" : "denied",
      by: decision.reviewer!,
      dynamicCheck: bonus,
    } satisfies DeployResult;
  `;

  // (a) Standard TS approval pause stays tiny (~358 B, 0 extra bytes for stripTypes flag bit)
  const iso0 = await Engine.fromBytes(wasmBytes);
  const s0 = iso0.start(
    `type Status = "shipped" | "cancelled";
     const ok = (await tools.approve("deploy")) as boolean;
     return (ok ? "shipped" : "cancelled") satisfies Status;`,
    { stripTypes: true, capabilities: { tools: [["approve", 1]] } },
  );
  assert.equal(s0.status, "suspended");
  const snapSmall = s0.toBytes();
  assert.ok(snapSmall.byteLength <= 400, `Expected <= 400 B TS approval snapshot, got ${snapSmall.byteLength} B`);
  s0.destroy();

  // (b) TS snapshot with eval() restores stripTypes: true automatically via MJSN header bit
  const iso1 = await Engine.fromBytes(wasmBytes);
  const s1 = iso1.start(tsCode, {
    stripTypes: true,
    capabilities: { tools: [["approve", 1]] },
  });
  assert.equal(s1.status, "suspended");
  assert.equal(s1.pendingCalls.length, 1);
  assert.deepEqual(s1.pendingCalls[0].args, ["release-42"]);

  const snap = s1.toBytes();
  assert.ok(snap.byteLength <= 800, `Expected compact MJSN snapshot, got ${snap.byteLength} B`);
  const callId = s1.pendingCalls[0].id;
  s1.destroy();

  const iso2 = await Engine.fromBytes(wasmBytes);
  // Restoring without explicit stripTypes inherits stripTypes=true from MJSN header bit 6
  const s2 = iso2.fromBytes(snap);
  s2.step([{ id: callId, ok: true, value: { approved: true, reviewer: "alice" } }]);
  assert.equal(s2.status, "completed");
  assert.deepEqual(s2.value, { status: "shipped", by: "alice", dynamicCheck: 7 });
  s2.destroy();

  // Explicitly passing mismatched stripTypes: false rejects the TS snapshot
  assert.throws(() => iso2.fromBytes(snap, { stripTypes: false }), SandboxError);
});

await test("3. Sandbox.create({ stripTypes: true }) with .ts ES modules, import type / export type, and per-call overrides", async () => {
  const sb = await Sandbox.create({ stripTypes: true });
  try {
    sb.addModule(
      "mod:types-and-math.ts",
      `
      export type Vec2 = readonly [number, number];
      export interface Metric { label: string; value: number }
      export function dot(a: Vec2, b: Vec2): number {
        return a[0] * b[0] + a[1] * b[1];
      }
      export { type Vec2 as Point };
      `,
    );
    sb.addModule(
      "mod:consumer.ts",
      `
      import type { MissingType } from "mod:nonexistent-types-only.ts";
      import { type Vec2, dot } from "mod:types-and-math.ts";
      export type Combined = { score: number; extra?: MissingType };
      const u: Vec2 = [3, 4];
      const v: Vec2 = [5, 6];
      export const score: number = dot(u, v);
      `,
    );

    const modRes = await sb.evalAsync(
      `(async (): Promise<number> => { const m = await import("mod:consumer.ts"); return m.score as number; })()`,
    );
    assert.equal(modRes.value, 39);

    // Per-call override: stripTypes: false inside a stripTypes: true sandbox rejects TS syntax
    assert.throws(
      () => sb.eval("const x: number = 1; x", { name: "strict.js", stripTypes: false }),
      SandboxError,
    );

    // Backwards-compatible string `name` arg still works
    const stackRes = sb.eval(
      `type A = {\n  x: number;\n};\nfunction fail(a: A): never {\n  throw new Error("boom");\n}\nlet s = "";\ntry { fail({ x: 1 }); } catch (e: unknown) { s = (e as Error).stack!; }\ns`,
      "exact-lines.ts",
    );
    assert.ok(
      String(stackRes.value).includes("exact-lines.ts:5:"),
      `Expected exact line 5 in stack, got: ${stackRes.value}`,
    );
  } finally {
    sb.destroy();
  }

  // Plain JS sandbox (stripTypes: false default) auto-strips `.ts` / `.mts` modules unless overridden
  const sbJs = await Sandbox.create();
  try {
    assert.throws(() => sbJs.eval("const x: number = 1; x"), SandboxError);
    // Per-call opt-in works
    assert.equal(
      sbJs.eval("const x: number = 21; (x * 2) as number", { stripTypes: true }).value,
      42,
    );
    // `.ts` module auto-strips types
    sbJs.addModule("mod:auto.ts", "export const answer: number = 99;");
    const autoMod = await sbJs.evalAsync("import('mod:auto.ts').then(m => m.answer)");
    assert.equal(autoMod.value, 99);
    // Explicit `{ stripTypes: false }` on a `.ts` module rejects TS syntax
    sbJs.addModule("mod:no-strip.ts", "export const bad: number = 1;", { stripTypes: false });
    await assert.rejects(
      () => sbJs.evalAsync("import('mod:no-strip.ts')"),
      SandboxError,
    );
  } finally {
    sbJs.destroy();
  }
});

await test("4. Core TS semantics: `this` erasure, overloads, abstract classes, nested generics `>>>`, disambiguation", async () => {
  const res = await Sandbox.run(
    `
    function sumWith(this: { base: number }, a: number, b?: number, ...rest: number[]): number {
      return this.base + a + (b ?? 0) + rest.reduce((x: number, y: number) => x + y, 0) + arguments.length * 100;
    }
    function fmt(x: string): string;
    function fmt(x: number): string;
    function fmt(x: string | number): string { return String(x); }

    abstract class Base<T> {
      abstract compute(): T;
      declare skipped: string;
      public readonly tag: string = "ok";
      [k: string]: unknown;
    }
    class Impl extends Base<number> {
      override compute(): number { return 7; }
    }
    const inst = new Impl();
    const deep = new Map<string, Array<Set<number>>>();
    deep.set("k", [new Set<number>([1, 2, 3])]);
    const wrap = <T,>(x: T): T => x;
    const cmpOk = (1 < 2 && 4 > 3) && (1 < 2 > 0) && (1 < 1 + 1 > (0));
    const tern = true ? (10) : (x => x + 1);
    const ternArrow = (true ? (x): number => x * 2 : () => 0)(21);
    return {
      len: sumWith.length,
      sum: sumWith.call({ base: 10 }, 1, 2, 3),
      fmt: fmt("a") + fmt(2),
      hasSkipped: Object.hasOwn(inst, "skipped"),
      tag: inst.tag,
      computed: inst.compute(),
      deepSize: deep.get("k")![0]!.size,
      wrapped: wrap<number>(5),
      cmpOk,
      tern,
      ternArrow,
    };
    `,
    { stripTypes: true },
  );
  assert.equal(res.ok, true, `Expected ok, got: ${res.error}`);
  assert.deepEqual(res.value, {
    len: 2,
    sum: 316,
    fmt: "a2",
    hasSkipped: false,
    tag: "ok",
    computed: 7,
    deepSize: 3,
    wrapped: 5,
    cmpOk: true,
    tern: 10,
    ternArrow: 42,
  });
});

await test("5. Unsupported non-erasable TS syntax fails cleanly, and stripTypes: false rejects all TS", async () => {
  for (const [code, needle] of [
    ["enum Color { Red, Green }", "enum"],
    ["const enum Color { Red }", "enum"],
    ["namespace Foo { export const x = 1; }", "namespace"],
    ["class C { constructor(public x: number) {} }", "constructor parameter properties"],
  ]) {
    const res = await Sandbox.run(code, { stripTypes: true });
    assert.equal(res.ok, false);
    assert.ok(
      res.error.includes("SyntaxError") && res.error.includes(needle),
      `Expected SyntaxError mentioning '${needle}', got: ${res.error}`,
    );
  }

  // Plain JS default (`stripTypes: false`) strictly rejects TS syntax
  for (const code of [
    "const x: number = 1; return x;",
    "type T = number; return 1;",
    "interface I { a: number } return 1;",
    "return 1 as number;",
    "return 1 satisfies number;",
    "const x = 1; return x!;",
    "const f = <T>(x: T) => x; return f(1);",
  ]) {
    const res = await Sandbox.run(code);
    assert.equal(res.ok, false, `Expected plain JS rejection for: ${code}`);
    assert.ok(res.error.includes("SyntaxError"), `Expected SyntaxError, got: ${res.error}`);
  }
});

await test("6. Security & DoS hardening: 2000-deep nested types and pathological generics obey depth & step limits", async () => {
  // 2000-deep nested type must hit parser recursion depth limit cleanly (no stack overflow / trap)
  const deepType = `type Deep = ${"Array<".repeat(2000)}number${">".repeat(2000)}; return 1;`;
  const deepRes = await Sandbox.run(deepType, { stripTypes: true });
  assert.equal(deepRes.ok, false);
  assert.ok(
    deepRes.error.includes("nested too deeply"),
    `Expected depth error, got: ${deepRes.error}`,
  );

  // Pathological 2000-deep nested parens without arrow must not go quadratic or overflow
  const deepParens = `${"(".repeat(2000)}1${")".repeat(2000)}`;
  const parenRes = await Sandbox.run(deepParens, {
    stripTypes: true,
    limits: { maxSteps: 100_000 },
  });
  assert.equal(parenRes.ok, false);
  assert.ok(
    parenRes.error.includes("nested too deeply") || parenRes.error.includes("step limit"),
    `Expected depth/step error, got: ${parenRes.error}`,
  );

  // Pathological chained `<` comparisons must stay fast O(N) and succeed cleanly
  const chainedLt = `const a = 1; return ${"a < ".repeat(1500)}2;`;
  const t0 = performance.now();
  const ltRes = await Sandbox.run(chainedLt, {
    stripTypes: true,
    limits: { maxSteps: 200_000 },
  });
  const dt = performance.now() - t0;
  assert.equal(ltRes.ok, true, `Expected ok, got: ${ltRes.error}`);
  assert.equal(ltRes.value, true);
  assert.ok(dt < 2000, `Pathological '<' took too long: ${dt.toFixed(1)} ms`);

  // Huge union type under tight maxSteps limit terminates deterministically
  const hugeUnion = `type Big = ${Array.from({ length: 5000 }, () => "number").join(" | ")}; return 1;`;
  const stepRes = await Sandbox.run(hugeUnion, {
    stripTypes: true,
    limits: { maxSteps: 500 },
  });
  assert.equal(stepRes.ok, false);
  assert.ok(
    stepRes.error.includes("step limit") || stepRes.error.includes("Execution step limit"),
    `Expected step limit error, got: ${stepRes.error}`,
  );

  // H5 regression: large string + `=>` inside deeply nested parens must hit maxSteps fast (< 500ms)
  const bigStrNested = `${"(".repeat(250)}"${"x".repeat(100_000)}", x => x${")".repeat(250)}`;
  const tBig0 = performance.now();
  const bigRes = await Sandbox.run(bigStrNested, {
    stripTypes: true,
    limits: { maxSteps: 500_000 },
  });
  const dtBig = performance.now() - tBig0;
  assert.equal(bigRes.ok, false);
  assert.ok(
    bigRes.error.includes("step limit") || bigRes.error.includes("Execution step limit"),
    `Expected step limit error on H5 nested large-string bomb, got: ${bigRes.error}`,
  );
  assert.ok(dtBig < 1500, `H5 nested large-string bomb took too long: ${dtBig.toFixed(1)} ms`);
});

await test("7. Cross-model review regressions: H1-H6, M1-M4, << splitting, and per-call direct eval", async () => {
  // H1 + H2 + H3 + H4 + H6 + M2 + M3 + M4 + `<<` all executed end-to-end!
  const res = await Sandbox.run(
    `
    // H1: function and method with newline before '{'
    function newlineBrace(): string
    {
      return "ok";
    }
    class NewlineMethod {
      #priv(x: string): number;
      #priv(x: number): number;
      #priv(x: string | number): number
      {
        return typeof x === "string" ? x.length : x;
      }
      run(): number { return this.#priv("abcd") + this.#priv(10); }
    }

    // H2: return-typed arrows inside ternary true branch
    const mapped = true ? [1, 2, 3].map((x: number): number => x * 2) : [];

    // H3: ASI after type annotation before '['
    interface IfaceAsi {
      name: string
      [k: string]: unknown
    }
    let a = 1, b = 2;
    let unused: number
    [a, b] = [b, a];

    // H4: typed arrow inside template literal (Code Mode wraps whole script in parens!)
    const tmpl = \`vals=\${[10, 20].map((n: number) => n + 1).join(",")}\`;

    // H6: parenthesized return type (string | null)
    const maybe = (x: string): (string | null) => x || null;

    // M3: a < b > followed by newline and -c remains comparison (5 < 3 => false => 0 > -1 => true)
    const nA = 5, nB = 3, nC = 1;
    const m3 = nA < nB >
      -nC;

    // M4: ternary colon scan must not cross into next statement
    const m4fn = false ? (nA) : y => y + 1
    const q: number = 99;

    // << splitting
    type Identity = <T>(x: T) => T;
    const apply = <F extends Identity>(fn: F): number => fn(7);
    const shl = apply<<T>(x: T) => T>((x) => x);

    return {
      h1: newlineBrace(),
      m2: new NewlineMethod().run(),
      h2: mapped,
      h3: [a, b],
      h4: tmpl,
      h6: maybe("hi"),
      m3,
      m4: m4fn(q),
      shl,
    };
    `,
    { stripTypes: true },
  );
  assert.equal(res.ok, true, `Expected ok, got: ${res.error}`);
  assert.deepEqual(res.value, {
    h1: "ok",
    m2: 14,
    h2: [2, 4, 6],
    h3: [2, 1],
    h4: "vals=11,21",
    h6: "hi",
    m3: true,
    m4: 100,
    shl: 7,
  });

  // M1: explicit `stripTypes: false` MUST win over `.ts` module suffix!
  const sbExplicitFalse = await Sandbox.create({ stripTypes: false });
  try {
    sbExplicitFalse.addModule(
      "mod:plain.ts",
      "const a = 1, b = 2, c = 0; export const val = a < b > (c);",
    );
    const m1Res = await sbExplicitFalse.evalAsync(
      "import('mod:plain.ts').then(m => m.val)",
    );
    assert.equal(m1Res.value, true);

    // Per-call override `{ stripTypes: true }` also propagates to direct eval()
    const evalOverride = sbExplicitFalse.eval(
      "eval('const x: number = 42; x as number')",
      { stripTypes: true },
    );
    assert.equal(evalOverride.value, 42);
  } finally {
    sbExplicitFalse.destroy();
  }
});

console.log(`\nSummary: ${passed} passed, ${failed} failed`);
if (failed > 0) process.exit(1);
