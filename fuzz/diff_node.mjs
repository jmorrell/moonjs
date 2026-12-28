#!/usr/bin/env node
// Target 5 — Differential Sanity Fuzzing: MoonJS Native vs. Node/V8.
// Usage: node diff_node.mjs [--seed N] [--count N] [--bin /path/to/moonjs_fuzz.exe]

import { spawn } from 'node:child_process';
import { createInterface } from 'node:readline';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

const DIR = dirname(fileURLToPath(import.meta.url));
let seed = '20261228';
let count = '2500';
let bin = join(DIR, '../_build/native/release/build/jmorrell/moonjs_fuzz/moonjs_fuzz.exe');

for (let i = 2; i < process.argv.length; i += 1) {
  const a = process.argv[i];
  if (a === '--seed' && process.argv[i + 1]) seed = process.argv[++i];
  else if (a === '--count' && process.argv[i + 1]) count = process.argv[++i];
  else if (a === '--bin' && process.argv[i + 1]) bin = process.argv[++i];
}

const child = spawn(bin, ['--diff', '--seed', seed, '--count', count], {
  stdio: ['ignore', 'pipe', 'inherit'],
});

const rl = createInterface({ input: child.stdout, crlfDelay: Infinity });

let total = 0;
let matched = 0;
let diffs = 0;
const t0 = performance.now();

rl.on('line', (line) => {
  if (!line.startsWith('DIFF\t')) return;
  const parts = line.split('\t');
  if (parts.length < 4) return;
  const idx = Number(parts[1]);
  const code = JSON.parse(parts[2]);
  const msOut = JSON.parse(parts[3]);
  total += 1;

  let v8Out;
  try {
    v8Out = String(vm.runInNewContext(code, {}, { timeout: 1000 }));
  } catch (err) {
    v8Out = `UNCAUGHT:${err && err.message ? err.message : String(err)}`;
  }

  if (msOut === v8Out) {
    matched += 1;
  } else {
    diffs += 1;
    if (diffs <= 20) {
      console.error(`\n[DIFF #${diffs}] seed=${seed} case=${idx}`);
      console.error(`  MoonJS  : ${msOut}`);
      console.error(`  Node/V8 : ${v8Out}`);
      console.error(`  Code    : ${code.slice(0, 400)}`);
    }
  }
});

child.on('close', (exitCode) => {
  const elapsedMs = (performance.now() - t0).toFixed(1);
  console.log(
    `SUMMARY target=5 cases=${total} matched=${matched} diffs=${diffs} wall=${elapsedMs} ms`,
  );
  if (exitCode !== 0) {
    console.error(`ERROR: fuzzer child exited with code ${exitCode}`);
    process.exit(exitCode || 1);
  }
  if (diffs > 0 || total === 0) {
    process.exit(1);
  }
});
