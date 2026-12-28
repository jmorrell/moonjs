// Seed corpus dumper for the 4 libFuzzer targets.
// Emits compact, valid seeds into <out_dir>/{eval,msbc,mjsn,regexp}/.

#include <moonbit.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

extern void moonbit_runtime_init(int argc, char **argv);
extern void moonbit_init(void);
extern void moonbit_flush_cycles(void);

extern int32_t libfuzz_seed_count(int32_t kind);
extern moonbit_bytes_t libfuzz_seed_bytes(int32_t kind, int32_t idx);

static void ensure_dir(const char *path) {
  if (mkdir(path, 0755) != 0 && errno != EEXIST) {
    perror(path);
    exit(1);
  }
}

int main(int argc, char **argv) {
  const char *out_dir = argc > 1 ? argv[1] : "corpus";
  moonbit_runtime_init(argc, argv);
  moonbit_init();

  ensure_dir(out_dir);
  const char *names[4] = { "eval", "msbc", "mjsn", "regexp" };
  for (int k = 1; k <= 4; k++) {
    char sub[512];
    snprintf(sub, sizeof(sub), "%s/%s", out_dir, names[k - 1]);
    ensure_dir(sub);
    int32_t n = libfuzz_seed_count(k);
    int written = 0;
    for (int32_t i = 0; i < n; i++) {
      moonbit_bytes_t b = libfuzz_seed_bytes(k, i);
      int32_t len = Moonbit_array_length(b);
      if (len > 0) {
        char path[600];
        snprintf(path, sizeof(path), "%s/seed_%02d.bin", sub, i);
        FILE *f = fopen(path, "wb");
        if (!f) {
          perror(path);
          exit(1);
        }
        if (fwrite(b, 1, (size_t)len, f) != (size_t)len) {
          perror("fwrite");
          fclose(f);
          exit(1);
        }
        fclose(f);
        written++;
      }
      moonbit_decref(b);
    }
    fprintf(stderr, "[seeds] %s: wrote %d valid seeds into %s\n", names[k - 1], written, sub);
  }
  moonbit_flush_cycles();
  return 0;
}
