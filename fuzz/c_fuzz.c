#include <moonbit.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <time.h>
#include <unistd.h>
#ifdef __APPLE__
#include <mach/mach.h>
#endif

static volatile int32_t g_cur_target = 0;
static volatile uint64_t g_cur_seed = 0;
static volatile int32_t g_cur_case = -1;

static void write_str_async(const char *s) {
  size_t n = 0;
  while (s[n]) n++;
  if (n > 0) {
    ssize_t unused = write(STDERR_FILENO, s, n);
    (void)unused;
  }
}

static void write_u64_async(uint64_t v) {
  char buf[32];
  int i = 0;
  if (v == 0) {
    buf[i++] = '0';
  } else {
    char tmp[32];
    int j = 0;
    while (v > 0) {
      tmp[j++] = (char)('0' + (v % 10));
      v /= 10;
    }
    while (j > 0) buf[i++] = tmp[--j];
  }
  ssize_t unused = write(STDERR_FILENO, buf, (size_t)i);
  (void)unused;
}

static void crash_handler(int sig) {
  write_str_async("\n!!! FUZZ CRASH sig=");
  write_u64_async((uint64_t)sig);
  write_str_async(" target=");
  write_u64_async((uint64_t)(g_cur_target >= 0 ? g_cur_target : 0));
  write_str_async(" seed=");
  write_u64_async(g_cur_seed);
  write_str_async(" case=");
  if (g_cur_case < 0) {
    write_str_async("-1");
  } else {
    write_u64_async((uint64_t)g_cur_case);
  }
  write_str_async(" !!!\n");
  signal(sig, SIG_DFL);
  raise(sig);
}

static char g_alt_stack[65536];

MOONBIT_FFI_EXPORT
void fuzz_install_crash_handler(void) {
  stack_t ss;
  ss.ss_sp = g_alt_stack;
  ss.ss_size = sizeof(g_alt_stack);
  ss.ss_flags = 0;
  sigaltstack(&ss, NULL);

  struct sigaction sa;
  memset(&sa, 0, sizeof(sa));
  sa.sa_handler = crash_handler;
  sigemptyset(&sa.sa_mask);
  sa.sa_flags = SA_RESETHAND | SA_ONSTACK;
  sigaction(SIGSEGV, &sa, NULL);
  sigaction(SIGABRT, &sa, NULL);
  sigaction(SIGBUS, &sa, NULL);
  sigaction(SIGILL, &sa, NULL);
  sigaction(SIGFPE, &sa, NULL);
  sigaction(SIGTRAP, &sa, NULL);
}

MOONBIT_FFI_EXPORT
void fuzz_set_case(int32_t target, uint64_t seed, int32_t case_idx) {
  g_cur_target = target;
  g_cur_seed = seed;
  g_cur_case = case_idx;
}

MOONBIT_FFI_EXPORT
uint64_t fuzz_now_ns(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec;
}

MOONBIT_FFI_EXPORT
uint64_t fuzz_rss_bytes(void) {
#ifdef __APPLE__
  struct mach_task_basic_info info;
  mach_msg_type_number_t count = MACH_TASK_BASIC_INFO_COUNT;
  if (task_info(mach_task_self(), MACH_TASK_BASIC_INFO, (task_info_t)&info, &count) == KERN_SUCCESS) {
    return (uint64_t)info.resident_size;
  }
#endif
  struct rusage ru;
  if (getrusage(RUSAGE_SELF, &ru) == 0) {
#ifdef __APPLE__
    return (uint64_t)ru.ru_maxrss;
#else
    return (uint64_t)ru.ru_maxrss * 1024ULL;
#endif
  }
  return 0ULL;
}

MOONBIT_FFI_EXPORT
uint64_t fuzz_peak_rss_bytes(void) {
  struct rusage ru;
  if (getrusage(RUSAGE_SELF, &ru) == 0) {
#ifdef __APPLE__
    return (uint64_t)ru.ru_maxrss;
#else
    return (uint64_t)ru.ru_maxrss * 1024ULL;
#endif
  }
  return 0ULL;
}

MOONBIT_FFI_EXPORT
void fuzz_write_stdout(moonbit_bytes_t data) {
  int32_t len = Moonbit_array_length(data);
  if (len > 0) {
    fwrite(data, 1, (size_t)len, stdout);
  }
  fflush(stdout);
}

MOONBIT_FFI_EXPORT
void fuzz_write_stderr(moonbit_bytes_t data) {
  int32_t len = Moonbit_array_length(data);
  if (len > 0) {
    fwrite(data, 1, (size_t)len, stderr);
  }
  fflush(stderr);
}
