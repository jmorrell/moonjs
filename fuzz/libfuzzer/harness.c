// Coverage-guided libFuzzer + ASan/UBSan C harness for MoonJS native C output.
// Compile with -DTARGET_EVAL | -DTARGET_MSBC | -DTARGET_MJSN | -DTARGET_REGEXP.

#include <moonbit.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

extern void moonbit_runtime_init(int argc, char **argv);
extern void moonbit_init(void);
extern void moonbit_flush_cycles(void);

extern int32_t libfuzz_eval(moonbit_bytes_t data);
extern int32_t libfuzz_msbc(moonbit_bytes_t data);
extern int32_t libfuzz_mjsn(moonbit_bytes_t data);
extern int32_t libfuzz_regexp(moonbit_bytes_t data);

static int g_initialized = 0;
static uint64_t g_iters = 0;

int LLVMFuzzerInitialize(int *argc, char ***argv) {
  (void)argc;
  (void)argv;
  if (!g_initialized) {
    static char prog[] = "moonjs_libfuzzer";
    static char *fake_argv[] = { prog, NULL };
    moonbit_runtime_init(1, fake_argv);
    moonbit_init();
    g_initialized = 1;
  }
  return 0;
}

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
  if (!g_initialized) {
    LLVMFuzzerInitialize(NULL, NULL);
  }
  if (size > 65536) {
    return 0;
  }
  moonbit_bytes_t buf = moonbit_make_bytes((int32_t)size, 0);
  if (size > 0) {
    memcpy(buf, data, size);
  }
#if defined(TARGET_EVAL)
  (void)libfuzz_eval(buf);
#elif defined(TARGET_MSBC)
  (void)libfuzz_msbc(buf);
#elif defined(TARGET_MJSN)
  (void)libfuzz_mjsn(buf);
#elif defined(TARGET_REGEXP)
  (void)libfuzz_regexp(buf);
#else
#error "Define one of TARGET_EVAL, TARGET_MSBC, TARGET_MJSN, TARGET_REGEXP"
#endif
  moonbit_decref(buf);

  g_iters++;
  if ((g_iters & 0x3FFULL) == 0ULL) {
    moonbit_flush_cycles();
  }
  return 0;
}
