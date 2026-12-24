// Exercise inherited guest TLS after fork, before any exec can reset it.
#include <errno.h>
#include <limits.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/wait.h>
#include <unistd.h>

static _Thread_local volatile unsigned counter;

int main(int argc, char **argv) {
    long iterations = 10000;
    if (argc > 2) return 2;
    if (argc == 2) {
        char *end;
        errno = 0;
        iterations = strtol(argv[1], &end, 10);
        if (errno || *end || iterations < 1 || iterations > INT_MAX) return 2;
    }

    // A fresh, zero-filled TLS block in the child must fail the first check.
    counter = 1;
    pid_t child = fork();
    if (child < 0) {
        perror("fork");
        return 3;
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
