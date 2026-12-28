#!/usr/bin/env bash
set -euo pipefail
export PATH="$HOME/.moon/bin:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo "==> Building unified WasmGC binary (release, stripped, --deny-warn)..."
moon build packages/wasm --target wasm-gc --release --strip --deny-warn

RAW="_build/wasm-gc/release/build/jmorrell/moonjs_wasm/moonjs_wasm.wasm"
mkdir -p dist

wasm-opt -Oz \
  --enable-gc --enable-reference-types --enable-multivalue \
  --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
  --enable-mutable-globals --enable-tail-call --enable-exception-handling \
  --strip-debug --strip-producers \
  "$RAW" -o dist/moonjs.wasm

RAW_BYTES=$(wc -c < "$RAW" | tr -d ' ')
OPT_BYTES=$(wc -c < dist/moonjs.wasm | tr -d ' ')
GZ_BYTES=$(gzip -9 -c dist/moonjs.wasm | wc -c | tr -d ' ')

printf "WasmGC raw : %d bytes (%.1f KiB)\n" "$RAW_BYTES" "$(awk "BEGIN{print $RAW_BYTES/1024}")"
printf "WasmGC -Oz : %d bytes (%.1f KiB)\n" "$OPT_BYTES" "$(awk "BEGIN{print $OPT_BYTES/1024}")"
printf "WasmGC gz9 : %d bytes (%.1f KiB)\n" "$GZ_BYTES" "$(awk "BEGIN{print $GZ_BYTES/1024}")"
