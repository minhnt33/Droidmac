// P3-CAPTURE: pointer-capture state and its teardown, with no ObjC/AppKit/CG
// symbol so a plain C++ harness (runtime/test/capture_signal) links the same
// code the runtime runs. The platform effects (hide the cursor, detach it from
// the mouse) are injected through Hooks.
//
// release() is idempotent: an atomic exchange on the engaged flag lets resign,
// close, exit and signal each call it in any order and only the first does work.
#pragma once

#include <atomic>
#include <cerrno>
#include <csignal>
#include <cstdio>
#include <fcntl.h>
#include <unistd.h>

namespace macapk {
namespace capture {

struct Hooks {
    void (*associate_mouse)(bool associated) = nullptr;    // CGAssociateMouseAndMouseCursorPosition
    void (*set_cursor_hidden)(bool hidden) = nullptr;      // [NSCursor hide] / [NSCursor unhide]
    void (*notify_released)(const char* reason) = nullptr; // sync the Java-side state
    bool (*on_main)() = nullptr;                           // for the "main=" log field
};

inline Hooks& hooks() { static Hooks h; return h; }
inline std::atomic<bool>& engaged_flag() { static std::atomic<bool> f{false}; return f; }

inline bool engaged() { return engaged_flag().load(); }

// True when this call moved the state from released to engaged.
inline bool engage() {
    if (engaged_flag().exchange(true)) return false;
    const Hooks& h = hooks();
    if (h.associate_mouse) h.associate_mouse(false);
    if (h.set_cursor_hidden) h.set_cursor_hidden(true);
    std::fprintf(stderr, "[capture] engaged\n");
    std::fflush(stderr);
    return true;
}

// True when this call did the release. notify_released runs last; the runtime's
// hook skips Java for the reasons that precede process death.
inline bool release(const char* reason) {
    if (!engaged_flag().exchange(false)) return false;
    const Hooks& h = hooks();
    if (h.associate_mouse) h.associate_mouse(true);
    if (h.set_cursor_hidden) h.set_cursor_hidden(false);
    std::fprintf(stderr, "[capture] released reason=%s main=%d\n", reason ? reason : "?",
                 (h.on_main && h.on_main()) ? 1 : 0);
    std::fflush(stderr);
    if (h.notify_released) h.notify_released(reason ? reason : "?");
    return true;
}

// ---- signal path -----------------------------------------------------------
// The handler runs on an arbitrary thread, so it may do nothing but store a flag
// and write(2) one byte to the wakeup pipe. The main thread drains the pipe and
// runs drain_signal().

inline volatile sig_atomic_t& pending_signal() { static volatile sig_atomic_t s = 0; return s; }
inline int& wake_write_fd() { static int fd = -1; return fd; }
inline int& wake_read_fd() { static int fd = -1; return fd; }
inline struct sigaction& old_action(int sig) {
    static struct sigaction term, intr;
    return sig == SIGTERM ? term : intr;
}

// P3-CAPTURE handler begin
inline void signal_handler(int sig) {
    const int saved_errno = errno;
    pending_signal() = sig;
    (void)write(wake_write_fd(), "x", 1);
    errno = saved_errno;
}
// P3-CAPTURE handler end

// Idempotent. Returns the read end of the wakeup pipe, or -1 on failure. A
// pre-existing handler for SIGTERM/SIGINT is remembered and chained into by
// drain_signal() instead of being overwritten silently.
inline int install_signal_handlers() {
    if (wake_read_fd() >= 0) return wake_read_fd();
    int fds[2];
    if (pipe(fds) != 0) { std::perror("[capture] pipe"); return -1; }
    for (int i = 0; i < 2; i++) {
        fcntl(fds[i], F_SETFD, FD_CLOEXEC);
        fcntl(fds[i], F_SETFL, fcntl(fds[i], F_GETFL) | O_NONBLOCK);
    }
    wake_read_fd() = fds[0];
    wake_write_fd() = fds[1];
    struct sigaction sa;
    sa.sa_handler = signal_handler;
    sigemptyset(&sa.sa_mask);
    sa.sa_flags = SA_RESTART;
    sigaction(SIGTERM, &sa, &old_action(SIGTERM));
    sigaction(SIGINT, &sa, &old_action(SIGINT));
    return wake_read_fd();
}

// Main thread only. Releases the capture, then ends the process with the signal's
// original semantics: a handler that was installed before ours gets the signal;
// otherwise the default action is restored and the signal re-raised.
inline void drain_signal() {
    char buf[16];
    while (read(wake_read_fd(), buf, sizeof buf) > 0) {}
    const int sig = pending_signal();
    if (sig == 0) return;
    pending_signal() = 0;
    release("signal");
    const struct sigaction& old = old_action(sig);
    if (!(old.sa_flags & SA_SIGINFO) && old.sa_handler != SIG_DFL && old.sa_handler != SIG_IGN
            && old.sa_handler != nullptr) {
        old.sa_handler(sig);
        return;
    }
    if (old.sa_handler == SIG_IGN && !(old.sa_flags & SA_SIGINFO)) return;
    signal(sig, SIG_DFL);
    sigset_t unblock;
    sigemptyset(&unblock);
    sigaddset(&unblock, sig);
    pthread_sigmask(SIG_UNBLOCK, &unblock, nullptr);
    raise(sig);
}

}  // namespace capture
}  // namespace macapk
