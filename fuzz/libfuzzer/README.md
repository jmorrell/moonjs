# MoonJS Coverage-Guided Fuzzing (`libFuzzer` + ASan + UBSan)

Compiles MoonBit's native C output for `packages/js` (and `packages/unorm`) directly with LLVM's `libFuzzer`, AddressSanitizer (ASan), and UndefinedBehaviorSanitizer (UBSan), replacing the default mimalloc allocator with `MOONBIT_ALLOCATOR_SYSTEM` so ASan instruments every MoonBit heap allocation and catches heap-buffer-overflow, stack-buffer-overflow, heap-use-after-free, signed/shift/null/alignment UB, MoonBit panics, and timeouts.

## Targets

1. **`fuzz_eval`** (`libfuzz_eval`): Untrusted JS source (UTF-8 or raw UTF-16LE with lone surrogates, with and without `webGlobals`) -> parse, compile, and execute under strict step & heap budgets (`25_000` steps, `2 MiB` heap).
2. **`fuzz_msbc`** (`libfuzz_msbc`): Untrusted `MSBC` v1 bytecode bytes -> `CompiledScript::from_bytes`, re-encode via `to_bytes()`, and execute under strict budgets.
3. **`fuzz_mjsn`** (`libfuzz_mjsn`): Untrusted `MJSN` v1 live VM snapshot bytes -> `SandboxSession::from_bytes`, `to_bytes()`, `step()`, and `to_bytes()` under strict budgets. On 7/8 of inputs with the `MJSN` magic, the harness recomputes a valid IEEE CRC32 over `data[12:]` so libFuzzer penetrates deep into the object-graph validator and VM resume loop, while still testing corrupt-CRC rejection on 1/8 of inputs.
4. **`fuzz_regexp`** (`libfuzz_regexp`): Untrusted RegExp pattern, flags, method (`test`/`exec`/`match`/`matchAll`/`replace`/`split`/`search`), and input string -> compile and execute under strict ReDoS fuel budget (`10_000` steps).

## Usage

Requires Homebrew LLVM (`brew install llvm`) on macOS or Clang with `libFuzzer` on Linux, plus the MoonBit toolchain (`moon`).

```bash
# Build and run all 4 targets (default: 120s per target, 4 parallel workers each)
./fuzz/libfuzzer/run.sh

# Customize duration, concurrency, or target subset
FUZZ_TIME=180 FUZZ_JOBS=4 FUZZ_WORKERS=4 ./fuzz/libfuzzer/run.sh
FUZZ_TARGETS="mjsn msbc" FUZZ_TIME=60 ./fuzz/libfuzzer/run.sh

# Build binaries + dump seed corpus only (no fuzz run)
FUZZ_BUILD_ONLY=1 ./fuzz/libfuzzer/run.sh

# Reproduce a single crash/timeout input
ASAN_OPTIONS=detect_leaks=0:symbolize=1 UBSAN_OPTIONS=print_stacktrace=1:halt_on_error=1 \
  _build/libfuzzer/fuzz_mjsn path/to/crash-file
```

## Notes on MoonBit Runtime Flags

- `-fwrapv -fno-strict-aliasing -ffp-contract=off` match MoonBit's native C codegen semantics (wrapping two's-complement integer arithmetic).
- `-DMOONBIT_ALLOCATOR=MOONBIT_ALLOCATOR_SYSTEM` disables MoonBit's bundled mimalloc so ASan intercepts every `malloc`/`free` inside `runtime.c`.
- `ASAN_OPTIONS=detect_leaks=0:allocator_may_return_null=1` is used because LeakSanitizer is unsupported on Apple Silicon macOS and MoonBit maintains immortal/static caches initialized in `moonbit_init()`.
- `moonbit_flush_cycles()` is called every 1,024 iterations inside `LLVMFuzzerTestOneInput` to reclaim cyclic objects cleanly across millions of executions.
