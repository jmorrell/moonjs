#!/usr/bin/env bash
set -euo pipefail
export PATH="$HOME/.moon/bin:/opt/homebrew/bin:$HOME/.local/bin:$PATH"
DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
cd "$ROOT"

SEED="${1:-20261228}"
DIFF_COUNT="${2:-3000}"

echo "==> Building native fuzzer (--target native --release --deny-warn)..."
moon build fuzz --target native --release --deny-warn

BIN="$ROOT/_build/native/release/build/jmorrell/moonjs_fuzz/moonjs_fuzz.exe"

echo "==> Running Targets 1–4 (105,000+ cases, seed=$SEED)..."
"$BIN" --all --seed "$SEED"

echo "==> Running Target 5 Differential Fuzzing vs. Node/V8 ($DIFF_COUNT cases, seed=$SEED)..."
node "$DIR/diff_node.mjs" --seed "$SEED" --count "$DIFF_COUNT" --bin "$BIN"
