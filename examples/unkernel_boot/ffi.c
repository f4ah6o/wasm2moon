#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <stdint.h>
#include <pthread.h>
#include <unistd.h>
#include <poll.h>
#include <fcntl.h>
#include "moonbit.h"

// ============================================================================
// Embedded Binary Blobs (Single-Binary Linux Support)
//
// Weak defaults return NULL/0 so standard builds without embedded blobs
// transparently fall back to reading external files from disk.
// `moon run tools/build_split_native -- --single-binary / --embed-*` links strong
// overrides backed by `.incbin` sections so the executable can boot standalone.
// ============================================================================

#if defined(__GNUC__) || defined(__clang__)
#define W2M_WEAK __attribute__((weak))
#else
#define W2M_WEAK
#endif

W2M_WEAK const uint8_t *w2m_embed_data_ptr(size_t *out_len) {
  if (out_len) *out_len = 0;
  return NULL;
}

W2M_WEAK const uint8_t *w2m_embed_initrd_ptr(size_t *out_len) {
  if (out_len) *out_len = 0;
  return NULL;
}

W2M_WEAK const uint8_t *w2m_embed_disk_ptr(size_t *out_len) {
  if (out_len) *out_len = 0;
  return NULL;
}

W2M_WEAK const uint8_t *w2m_embed_data_img_ptr(size_t *out_len) {
  if (out_len) *out_len = 0;
  return NULL;
}

static moonbit_bytes_t boot_make_embedded_bytes(
  const uint8_t *(*getter)(size_t *)
) {
  size_t len = 0;
  const uint8_t *ptr = getter(&len);
  if (!ptr || len == 0 || len > (size_t)INT32_MAX) {
    return moonbit_make_bytes(0, 0);
  }
  moonbit_bytes_t buf = moonbit_make_bytes((int32_t)len, 0);
  memcpy(buf, ptr, len);
  return buf;
}

moonbit_bytes_t boot_embedded_data(void) {
  return boot_make_embedded_bytes(w2m_embed_data_ptr);
}

moonbit_bytes_t boot_embedded_initrd(void) {
  return boot_make_embedded_bytes(w2m_embed_initrd_ptr);
}

moonbit_bytes_t boot_embedded_disk(void) {
  return boot_make_embedded_bytes(w2m_embed_disk_ptr);
}

moonbit_bytes_t boot_embedded_data_img(void) {
  return boot_make_embedded_bytes(w2m_embed_data_img_ptr);
}

// ============================================================================
// File I/O, Console, Clock, Persistent Block Device I/O
// ============================================================================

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

int32_t boot_blk_open(moonbit_bytes_t path_bytes) {
  int32_t plen = Moonbit_array_length(path_bytes);
  char *path = (char *)malloc((size_t)plen + 1);
  memcpy(path, path_bytes, (size_t)plen);
  path[plen] = '\0';
  int fd = open(path, O_RDWR);
  free(path);
  return (int32_t)fd;
}

int32_t boot_blk_pwrite_slice(
  int32_t fd,
  int64_t disk_off,
  moonbit_bytes_t data,
  int32_t src_off,
  int32_t len
) {
  if (fd < 0 || len <= 0) return 0;
  size_t written = 0;
  while (written < (size_t)len) {
    ssize_t n = pwrite(
      fd,
      (const uint8_t *)data + src_off + written,
      (size_t)len - written,
      (off_t)(disk_off + (int64_t)written)
    );
    if (n <= 0) return -1;
    written += (size_t)n;
  }
  return (int32_t)written;
}

int32_t boot_blk_pwrite_zero(int32_t fd, int64_t disk_off, int32_t len) {
  if (fd < 0 || len <= 0) return 0;
  uint8_t zeros[4096];
  memset(zeros, 0, sizeof(zeros));
  size_t done = 0;
  while (done < (size_t)len) {
    size_t chunk = (size_t)len - done;
    if (chunk > sizeof(zeros)) chunk = sizeof(zeros);
    ssize_t n = pwrite(fd, zeros, chunk, (off_t)(disk_off + (int64_t)done));
    if (n <= 0) return -1;
    done += (size_t)n;
  }
  return 0;
}

int32_t boot_blk_fsync(int32_t fd) {
  if (fd < 0) return 0;
  return fsync(fd);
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

moonbit_bytes_t boot_read_stdin(int32_t max_len) {
  if (max_len <= 0) return moonbit_make_bytes(0, 0);
  struct pollfd pfd;
  pfd.fd = 0;
  pfd.events = POLLIN;
  pfd.revents = 0;
  int r = poll(&pfd, 1, 0);
  if (r <= 0 || !(pfd.revents & POLLIN)) {
    return moonbit_make_bytes(0, 0);
  }
  if (max_len > 4096) max_len = 4096;
  uint8_t tmp[4096];
  ssize_t n = read(0, tmp, (size_t)max_len);
  if (n <= 0) return moonbit_make_bytes(0, 0);
  moonbit_bytes_t out = moonbit_make_bytes((int32_t)n, 0);
  memcpy(out, tmp, (size_t)n);
  return out;
}

int32_t boot_poll_stdin(int32_t timeout_ms) {
  struct pollfd pfd;
  pfd.fd = 0;
  pfd.events = POLLIN;
  pfd.revents = 0;
  int r = poll(&pfd, 1, timeout_ms);
  return (r > 0 && (pfd.revents & POLLIN)) ? 1 : 0;
}

void boot_exit(int32_t code) {
  fflush(stdout);
  exit(code);
}

// ============================================================================
// Cooperative Stackful Task Switcher for unkernel wasm_switch_to
//
// Each Linux kernel task gets its own OS thread (2 MiB stack), but strictly
// ONE thread holds the CPU token (`runnable == 1`) at any instant, so MoonBit
// runtime state is never accessed concurrently.
// Works identically on Linux (x86_64/arm64) and macOS (arm64).
// ============================================================================

typedef void (*fork_fn_t)(int64_t prev, int64_t next);

typedef struct Task {
  int64_t id;
  pthread_t tid;
  pthread_cond_t cv;
  int runnable;
  int dead;
  int is_main;
  int64_t from_prev;
  struct Task *next;
} Task;

static pthread_mutex_t g_sched_mu = PTHREAD_MUTEX_INITIALIZER;
static Task *g_tasks = NULL;
static Task *g_current = NULL;
static fork_fn_t g_fork_fn = NULL;
static int g_shutdown = 0;

static Task *find_task_locked(int64_t id) {
  for (Task *t = g_tasks; t != NULL; t = t->next) {
    if (t->id == id) return t;
  }
  return NULL;
}

static void remove_task_locked(Task *target) {
  Task **pp = &g_tasks;
  while (*pp) {
    if (*pp == target) {
      *pp = target->next;
      return;
    }
    pp = &(*pp)->next;
  }
}

static Task *alloc_task_locked(int64_t id, int is_main) {
  Task *t = (Task *)calloc(1, sizeof(Task));
  t->id = id;
  t->is_main = is_main;
  pthread_cond_init(&t->cv, NULL);
  t->next = g_tasks;
  g_tasks = t;
  return t;
}

static void *task_trampoline(void *arg) {
  Task *self = (Task *)arg;
  pthread_mutex_lock(&g_sched_mu);
  while (!self->runnable && !g_shutdown) {
    pthread_cond_wait(&self->cv, &g_sched_mu);
  }
  if (g_shutdown) {
    pthread_mutex_unlock(&g_sched_mu);
    return NULL;
  }
  g_current = self;
  int64_t prev = self->from_prev;
  int64_t next = self->id;
  pthread_mutex_unlock(&g_sched_mu);

  if (g_fork_fn) {
    g_fork_fn(prev, next);
  }

  // If a task returns from ret_from_fork without switching away, clean up.
  pthread_mutex_lock(&g_sched_mu);
  remove_task_locked(self);
  pthread_mutex_unlock(&g_sched_mu);
  pthread_cond_destroy(&self->cv);
  free(self);
  return NULL;
}

void boot_sched_init(fork_fn_t fork_fn) {
  pthread_mutex_lock(&g_sched_mu);
  g_fork_fn = fork_fn;
  g_shutdown = 0;
  if (!g_current) {
    Task *main_t = alloc_task_locked(0, 1);
    main_t->runnable = 1;
    g_current = main_t;
  }
  pthread_mutex_unlock(&g_sched_mu);
}

int64_t boot_wasm_switch_to(
  int64_t prev,
  int64_t next,
  int32_t is_new,
  int32_t prev_dead
) {
  pthread_mutex_lock(&g_sched_mu);

  Task *cur = g_current;
  if (!cur) {
    cur = alloc_task_locked(prev, 1);
    g_current = cur;
  }
  // Bind current task's real Linux task_struct address on first switch.
  if (cur->id == 0 && prev != 0) {
    cur->id = prev;
  }

  if (prev_dead) {
    cur->dead = 1;
    remove_task_locked(cur);
  } else {
    cur->runnable = 0;
  }

  Task *nxt = find_task_locked(next);
  if (is_new || !nxt) {
    if (nxt) {
      // Old task with same address being replaced
      remove_task_locked(nxt);
    }
    nxt = alloc_task_locked(next, 0);
    nxt->from_prev = prev;
    nxt->runnable = 1;

    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
    pthread_attr_setstacksize(&attr, 2 * 1024 * 1024);
    pthread_create(&nxt->tid, &attr, task_trampoline, nxt);
    pthread_attr_destroy(&attr);
  } else {
    nxt->from_prev = prev;
    nxt->runnable = 1;
    pthread_cond_signal(&nxt->cv);
  }

  if (prev_dead) {
    int is_main = cur->is_main;
    pthread_mutex_unlock(&g_sched_mu);
    if (!is_main) {
      pthread_cond_destroy(&cur->cv);
      free(cur);
      pthread_exit(NULL);
    }
    // Main thread parked until process exit if task 0 ever dies.
    pthread_mutex_lock(&g_sched_mu);
    while (!g_shutdown) {
      pthread_cond_wait(&cur->cv, &g_sched_mu);
    }
    pthread_mutex_unlock(&g_sched_mu);
    return prev;
  }

  while (!cur->runnable && !g_shutdown) {
    pthread_cond_wait(&cur->cv, &g_sched_mu);
  }
  g_current = cur;
  int64_t ret = cur->from_prev;
  pthread_mutex_unlock(&g_sched_mu);
  return ret;
}

/* Pin long-lived Runtime/Memory/Host objects as immortal (rc = -1) to work around
   moonc v1.0.0-rc1 Perceus RC bug on borrowed struct fields in noreturn functions. */
void boot_pin_immortal(void *ptr) {
  if (!ptr) return;
  struct moonbit_object *h = Moonbit_object_header(ptr);
  h->rc = (h->rc & 0x1f) | ((int32_t)(-1) << 5);
}

void boot_pin_immortal_mem_all(void *mem_ptr) {
  if (!mem_ptr) return;
  boot_pin_immortal(mem_ptr);
  void *data_ptr = *(void **)mem_ptr;
  if (data_ptr) boot_pin_immortal(data_ptr);
}
