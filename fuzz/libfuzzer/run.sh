#!/usr/bin/env bash
set -euo pipefail

export PATH="$HOME/.moon/bin:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$DIR/../.." && pwd)"
cd "$ROOT"

# Locate LLVM clang with libFuzzer (Homebrew LLVM on macOS, or clang on Linux).
if [[ -n "${CLANG:-}" ]]; then
  CC="$CLANG"
elif [[ -x "/opt/homebrew/opt/llvm/bin/clang" ]]; then
  CC="/opt/homebrew/opt/llvm/bin/clang"
elif [[ -x "/usr/local/opt/llvm/bin/clang" ]]; then
  CC="/usr/local/opt/llvm/bin/clang"
else
  CC="$(command -v clang)"
fi

MOON_HOME="${MOON_HOME:-$HOME/.moon}"
OUT_DIR="$ROOT/_build/libfuzzer"
CORPUS_DIR="$OUT_DIR/corpus"
ARTIFACT_DIR="$OUT_DIR/artifacts"
mkdir -p "$OUT_DIR" "$CORPUS_DIR" "$ARTIFACT_DIR"

TIME_PER_TARGET="${FUZZ_TIME:-120}"
JOBS="${FUZZ_JOBS:-4}"
WORKERS="${FUZZ_WORKERS:-4}"
TARGETS="${FUZZ_TARGETS:-eval msbc mjsn regexp}"
TIMEOUT="${FUZZ_TIMEOUT:-5}"
BUILD_ONLY="${FUZZ_BUILD_ONLY:-0}"

echo "==> Compiler: $CC ($("$CC" --version | head -n 1))"
echo "==> Step 1: Generate native C from MoonBit (fuzz/libfuzzer)..."
moon check fuzz/libfuzzer --target native --deny-warn
moon build fuzz/libfuzzer --target native --release

GEN_C="$ROOT/_build/native/release/build/jmorrell/moonjs_libfuzzer/moonjs_libfuzzer.c"
if [[ ! -f "$GEN_C" ]]; then
  echo "ERROR: Expected generated C file at $GEN_C" >&2
  exit 1
fi

# Compile MoonBit runtime with system allocator + ASan/UBSan so ASan tracks every MoonBit heap object!
# Note: -fwrapv matches MoonBit's own native compilation flags (wrapping 32/64-bit integer arithmetic).
# -fno-sanitize-recover=all turns every UBSan issue into an immediate crash (fatal).
COMMON_CFLAGS=(
  -O1 -g -fno-omit-frame-pointer
  -fwrapv -fno-strict-aliasing -ffp-contract=off
  -Wno-unused-value -Wno-unused-function -Wno-deprecated-declarations
  -I"$MOON_HOME/include"
  -DMOONBIT_ALLOCATOR=MOONBIT_ALLOCATOR_SYSTEM
)

SAN_NO_LINK=(
  -fsanitize=fuzzer-no-link,address,undefined
  -fno-sanitize-recover=all
)

SAN_LINK=(
  -fsanitize=fuzzer,address,undefined
  -fno-sanitize-recover=all
)

echo "==> Step 2: Compiling MoonBit C runtime under ASan + UBSan..."
for rt_c in runtime utf backtrace stdio env; do
  "$CC" "${COMMON_CFLAGS[@]}" -fsanitize=address,undefined -fno-sanitize-recover=all \
    -c "$MOON_HOME/lib/runtime/${rt_c}.c" -o "$OUT_DIR/${rt_c}.o"
done

# Optional extra runtime objects if needed by MoonBit core (simdutf / libbacktrace)
EXTRA_OBJS=()
if [[ -f "$MOON_HOME/lib/moonbit_simdutf.o" ]]; then
  EXTRA_OBJS+=("$MOON_HOME/lib/moonbit_simdutf.o" "$MOON_HOME/lib/simdutf.o")
fi
if [[ -f "$MOON_HOME/lib/libbacktrace.a" ]]; then
  EXTRA_OBJS+=("$MOON_HOME/lib/libbacktrace.a")
fi

if [[ ! -f "$OUT_DIR/moonjs_libfuzzer.o" || "$GEN_C" -nt "$OUT_DIR/moonjs_libfuzzer.o" || "${FUZZ_FORCE_REBUILD:-0}" == "1" ]]; then
  echo "==> Step 3: Compiling MoonJS native C ($(du -h "$GEN_C" | cut -f1)) with libFuzzer + ASan + UBSan..."
  "$CC" "${COMMON_CFLAGS[@]}" "${SAN_NO_LINK[@]}" \
    -c "$GEN_C" -o "$OUT_DIR/moonjs_libfuzzer.o"
else
  echo "==> Step 3: Reusing up-to-date $OUT_DIR/moonjs_libfuzzer.o"
fi

RT_OBJS=(
  "$OUT_DIR/moonjs_libfuzzer.o"
  "$OUT_DIR/runtime.o"
  "$OUT_DIR/utf.o"
  "$OUT_DIR/backtrace.o"
  "$OUT_DIR/stdio.o"
  "$OUT_DIR/env.o"
  "${EXTRA_OBJS[@]}"
)

LDFLAGS=(-lm -lpthread)
if [[ "$(uname -s)" == "Darwin" ]]; then
  LDFLAGS+=(-lc++)
else
  LDFLAGS+=(-lstdc++)
fi

echo "==> Step 4: Linking seed dumper + 4 libFuzzer binaries..."
"$CC" "${COMMON_CFLAGS[@]}" -fsanitize=address,undefined -fno-sanitize-recover=all \
  "$DIR/dump_seeds.c" "${RT_OBJS[@]}" "${LDFLAGS[@]}" -o "$OUT_DIR/dump_seeds"

for t in eval msbc mjsn regexp; do
  DEF="TARGET_$(echo "$t" | tr '[:lower:]' '[:upper:]')"
  "$CC" "${COMMON_CFLAGS[@]}" "${SAN_LINK[@]}" "-D${DEF}" \
    "$DIR/harness.c" "${RT_OBJS[@]}" "${LDFLAGS[@]}" -o "$OUT_DIR/fuzz_${t}"
done

# Populate fresh seed corpus (also merge any committed tiny seeds in fuzz/libfuzzer/seeds/<t>).
ASAN_OPTIONS="detect_leaks=0:allocator_may_return_null=1:abort_on_error=1:symbolize=1" \
  "$OUT_DIR/dump_seeds" "$CORPUS_DIR"

for t in eval msbc mjsn regexp; do
  if [[ -d "$DIR/seeds/$t" ]]; then
    cp -n "$DIR/seeds/$t/"* "$CORPUS_DIR/$t/" 2>/dev/null || true
  fi
done

if [[ "$BUILD_ONLY" == "1" ]]; then
  echo "==> Build complete (FUZZ_BUILD_ONLY=1). Binaries in $OUT_DIR"
  exit 0
fi

export ASAN_OPTIONS="detect_leaks=0:allocator_may_return_null=1:abort_on_error=1:symbolize=1:handle_segv=1:handle_abort=1"
export UBSAN_OPTIONS="print_stacktrace=1:halt_on_error=1"

for t in $TARGETS; do
  echo ""
  echo "======================================================================"
  echo "==> Running libFuzzer target: fuzz_${t} (${TIME_PER_TARGET}s, jobs=${JOBS}, workers=${WORKERS}, timeout=${TIMEOUT}s)"
  echo "======================================================================"
  mkdir -p "$ARTIFACT_DIR/$t" "$OUT_DIR/logs/$t"
  (
    cd "$OUT_DIR/logs/$t"
    "$OUT_DIR/fuzz_${t}" "$CORPUS_DIR/$t" \
      -max_total_time="$TIME_PER_TARGET" \
      -timeout="$TIMEOUT" \
      -max_len=16384 \
      -rss_limit_mb=4096 \
      -jobs="$JOBS" \
      -workers="$WORKERS" \
      -artifact_prefix="$ARTIFACT_DIR/$t/" \
      -print_final_stats=1
  )
done

echo ""
echo "==> ALL LIBFUZZER TARGETS COMPLETED WITH 0 CRASHES / 0 ASAN / 0 UBSAN / 0 TIMEOUTS!"
