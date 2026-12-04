/*
 * ptrace_seize_test.c — Stage A1 gate test for the Zygisk-on-Huawei research.
 *
 * Checks whether a uid=0/permissive process can:
 *   1. PTRACE_SEIZE its own child with TRACEFORK (baseline: is ptrace sane)
 *   2. PTRACE_SEIZE pid 1 (init) with TRACEFORK|TRACEEXEC|TRACECLONE
 *      — first gate of the Zygisk monitor design (NeoZygisk/ZN): zygiskd
 *        ptrace-seizes init, TRACEFORKs every fork, catches the zygote execve
 *        and injects libzygisk.so before ZygoteInit runs.
 *   3. PTRACE_SEIZE the live zygote64 (informational: late attach cannot
 *      recreate the pre-ZygoteInit window — Vector #996 behavior).
 *
 * Every tracee is detached immediately; the baseline child is SIGCONT+SIGKILLed
 * so waitpid never blocks on a group-stopped child. A 25s SIGALRM guard turns
 * any unexpected block into a TIMEOUT line + exit(3) instead of a hung adb call.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ptrace.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

static void on_alarm(int sig) {
  (void)sig;
  printf("TIMEOUT after 25s — ptrace/test blocked\n");
  _exit(3);
}

static void print_context(void) {
  char buf[128] = {0};
  FILE *f = fopen("/proc/self/attr/current", "r");
  if (f) {
    if (fgets(buf, sizeof(buf), f)) {
      char *p = strchr(buf, '\n');
      if (p)
        *p = 0;
    }
    fclose(f);
  }
  printf("uid=%d euid=%d context=%s\n", getuid(), geteuid(), buf);
}

static long try_seize(pid_t pid, const char *name, int options) {
  errno = 0;
  long r = ptrace(PTRACE_SEIZE, pid, 0, (void *)(long)options);
  int e = errno;
  printf("seize_%s_rc=%ld errno=%d(%s)\n", name, r, e, strerror(e));
  if (r == 0) {
    errno = 0;
    long d = ptrace(PTRACE_DETACH, pid, 0, 0);
    int de = errno;
    printf("detach_%s_rc=%ld errno=%d(%s)\n", name, d, de, strerror(de));
    fflush(stdout);
    return d == 0 ? 0 : 1;
  }
  fflush(stdout);
  return 1;
}

static void child_baseline(void) {
  pid_t c = fork();
  if (c == 0) {
    raise(SIGSTOP);
    _exit(0);
  }
  int st = 0;
  if (waitpid(c, &st, WUNTRACED) != c) {
    printf("baseline_waitpid_unexpected errno=%d\n", errno);
  }
  try_seize(c, "child", PTRACE_O_TRACEFORK | PTRACE_O_TRACEEXEC);
  /* Always resume+kill the child: a detached group-stopped child would other-
   * wise keep waitpid blocked forever (that bug hung the first A1 run). */
  kill(c, SIGCONT);
  kill(c, SIGKILL);
  waitpid(c, NULL, 0);
  printf("baseline_child_cleaned\n");
  fflush(stdout);
}

static pid_t find_zygote(void) {
  FILE *f = popen("pidof zygote64 2>/dev/null || pidof zygote 2>/dev/null", "r");
  if (!f)
    return -1;
  char line[128] = {0};
  if (!fgets(line, sizeof(line), f)) {
    pclose(f);
    return -1;
  }
  pclose(f);
  return (pid_t)atoi(line);
}

int main(void) {
  signal(SIGALRM, on_alarm);
  alarm(25);
  setvbuf(stdout, NULL, _IONBF, 0);

  printf("=== ptrace_seize_test (stage A1, fixed) ===\n");
  print_context();

  {
    char b[64] = {0};
    FILE *f = fopen("/proc/sys/kernel/yama/ptrace_scope", "r");
    if (f) {
      if (fgets(b, sizeof(b), f)) {
        char *p = strchr(b, '\n');
        if (p)
          *p = 0;
      }
      fclose(f);
      printf("yama_ptrace_scope=%s\n", b);
    } else {
      printf("yama_ptrace_scope=absent\n");
    }
  }

  child_baseline();

  /* init: the real Zygisk monitor target */
  try_seize(1, "init", PTRACE_O_TRACEFORK | PTRACE_O_TRACEEXEC | PTRACE_O_TRACECLONE);

  /* already-running zygote (informational) */
  pid_t z = find_zygote();
  printf("zygote_pid=%d\n", (int)z);
  if (z > 1) {
    try_seize(z, "zygote", PTRACE_O_TRACEFORK | PTRACE_O_TRACEEXEC);
  }

  printf("=== done ===\n");
  alarm(0);
  return 0;
}
