#include <moonbit.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <dirent.h>
#include <time.h>

MOONBIT_FFI_EXPORT
moonbit_bytes_t probe_read_file(moonbit_bytes_t path_bytes) {
  int32_t plen = Moonbit_array_length(path_bytes);
  char *path = (char *)malloc((size_t)plen + 1);
  if (!path) return moonbit_make_bytes_raw(0);
  memcpy(path, path_bytes, (size_t)plen);
  path[plen] = '\0';

  FILE *f = fopen(path, "rb");
  free(path);
  if (!f) {
    return moonbit_make_bytes_raw(0);
  }
  fseek(f, 0, SEEK_END);
  long sz = ftell(f);
  if (sz < 0) sz = 0;
  fseek(f, 0, SEEK_SET);

  moonbit_bytes_t out = moonbit_make_bytes_raw((int32_t)sz);
  if (sz > 0) {
    size_t n = fread(out, 1, (size_t)sz, f);
    if ((long)n < sz) {
      memset(out + n, 0, (size_t)(sz - (long)n));
    }
  }
  fclose(f);
  return out;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t probe_list_dir(moonbit_bytes_t dir_bytes) {
  int32_t dlen = Moonbit_array_length(dir_bytes);
  char *dir = (char *)malloc((size_t)dlen + 1);
  if (!dir) return moonbit_make_bytes_raw(0);
  memcpy(dir, dir_bytes, (size_t)dlen);
  dir[dlen] = '\0';

  DIR *dp = opendir(dir);
  free(dir);
  if (!dp) return moonbit_make_bytes_raw(0);

  size_t cap = 4096;
  size_t len = 0;
  char *buf = (char *)malloc(cap);
  if (!buf) {
    closedir(dp);
    return moonbit_make_bytes_raw(0);
  }
  struct dirent *ent;
  while ((ent = readdir(dp)) != NULL) {
    if (strcmp(ent->d_name, ".") == 0 || strcmp(ent->d_name, "..") == 0) continue;
    size_t nlen = strlen(ent->d_name);
    while (len + nlen + 2 > cap) {
      cap *= 2;
      buf = (char *)realloc(buf, cap);
    }
    memcpy(buf + len, ent->d_name, nlen);
    len += nlen;
    buf[len++] = '\n';
  }
  closedir(dp);

  moonbit_bytes_t out = moonbit_make_bytes_raw((int32_t)len);
  if (len > 0) memcpy(out, buf, len);
  free(buf);
  return out;
}

MOONBIT_FFI_EXPORT
uint64_t probe_now_ns(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec;
}

MOONBIT_FFI_EXPORT
void probe_write_stdout(moonbit_bytes_t data) {
  int32_t len = Moonbit_array_length(data);
  if (len > 0) {
    fwrite(data, 1, (size_t)len, stdout);
  }
  fflush(stdout);
}
