// Exercise inherited guest TLS after fork, before any exec can reset it.
#include <errno.h>
#include <limits.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>

static _Thread_local volatile unsigned counter;

// "clone0" mode reaches the in-layer ptrace-emulation fork branch of the shim's
// syscall router (clone with flags == 0, the pairip self-supervisor shape),
// which neither fork() nor the clone-as-fork path takes.
// "clone17" issues clone(SIGCHLD), the fork-shaped clone the shim maps to fork()
// when MACAPK_CLONE_FORK allows it, then runs the normal TLS loop in the child.
// Exit 5: the fork was refused with EAGAIN (the legacy-variant fallback).
int main(int argc, char **argv) {
    long iterations = 10000;
    int clone0 = 0, clone17 = 0;
    if (argc > 3) return 2;
    for (int i = 1; i < argc; ++i) {
        if (!strcmp(argv[i], "clone0")) { clone0 = 1; continue; }
        if (!strcmp(argv[i], "clone17")) { clone17 = 1; continue; }
        char *end;
        errno = 0;
        iterations = strtol(argv[i], &end, 10);
        if (errno || *end || iterations < 1 || iterations > INT_MAX) return 2;
    }

    // A fresh, zero-filled TLS block in the child must fail the first check.
    counter = 1;
#ifdef SYS_clone
    pid_t child = (clone0 || clone17) ? (pid_t)syscall(SYS_clone, clone17 ? 17L : 0L, 0L, 0L, 0L, 0L) : fork();
#else
    pid_t child = fork();  // host compile (fork_fixture_test.sh) has no Linux clone
#endif
    if (child < 0) {
        int e = errno;
        printf("%s = -1 errno=%d%s\n", clone0 ? "clone(0)" : clone17 ? "clone(SIGCHLD)" : "fork()", e,
               e == EAGAIN ? " (EAGAIN)" : "");
        fflush(stdout);
        return e == EAGAIN ? 5 : 3;
    }
    if (child == 0 && clone0) {
        static const char m[] = "CHILD-RAN-GUEST-CODE\n";
        write(2, m, sizeof m - 1);
        _exit(0);
    }
    if (child == 0) {
        pthread_t self = pthread_self();
        for (unsigned i = 0; i < (unsigned)iterations; ++i) {
            errno = 0;
            if (close(-1) != -1 || errno != EBADF) _exit(10);
            if (++counter != i + 2) _exit(11);
            if (!self || !pthread_equal(self, pthread_self())) _exit(12);
        }
        _exit(0);
    }

    int status;
    while (waitpid(child, &status, 0) < 0) {
        if (errno == EINTR) continue;
        perror("waitpid");
        return 4;
    }
    if (WIFEXITED(status)) return WEXITSTATUS(status);
    if (WIFSIGNALED(status)) return 128 + WTERMSIG(status);
    return 4;
}
