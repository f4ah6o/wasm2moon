#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <stdint.h>
#include "moonbit.h"

moonbit_bytes_t boot_read_file(moonbit_bytes_t path_bytes) {
  int32_t plen = Moonbit_array_length(path_bytes);
  char *path = (char *)malloc((size_t)plen + 1);
  memcpy(path, path_bytes, (size_t)plen);
  path[plen] = '\0';
  FILE *f = fopen(path, "rb");
  free(path);
  if (!f) return moonbit_make_bytes(0, 0);
  fseek(f, 0, SEEK_END);
  long sz = ftell(f);
  fseek(f, 0, SEEK_SET);
  if (sz <= 0) { fclose(f); return moonbit_make_bytes(0, 0); }
  moonbit_bytes_t buf = moonbit_make_bytes((int32_t)sz, 0);
  size_t n = fread(buf, 1, (size_t)sz, f);
  (void)n;
  fclose(f);
  return buf;
}

void boot_write_stdout(moonbit_bytes_t data, int32_t len) {
  if (len > 0) {
    fwrite(data, 1, (size_t)len, stdout);
    fflush(stdout);
  }
}

int64_t boot_clock_ns(int32_t clock_id) {
  struct timespec ts;
  clock_gettime(clock_id == 0 ? CLOCK_REALTIME : CLOCK_MONOTONIC, &ts);
  return (int64_t)ts.tv_sec * 1000000000LL + (int64_t)ts.tv_nsec;
}

void boot_exit(int32_t code) {
  fflush(stdout);
  exit(code);
}
