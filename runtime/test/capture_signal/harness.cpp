// P3-CAPTURE host gate: links the same pointer_capture.h the runtime uses, with
// the platform hooks stubbed (no GUI session needed).
#include "macapk/pointer_capture.h"

#include <cerrno>
#include <cstdlib>
#include <cstring>
#include <poll.h>
#include <pthread.h>

static void assoc(bool) {}
static void cursor(bool) {}
static bool on_main() { return pthread_main_np() != 0; }

int main(int argc, char** argv) {
    using namespace macapk::capture;
    if (argc < 2) return 2;
    Hooks& h = hooks();
    h.associate_mouse = assoc;
    h.set_cursor_hidden = cursor;
    h.on_main = on_main;
    const char* mode = argv[1];

    if (std::strcmp(mode, "signal") == 0) {
        int fd = install_signal_handlers();
        engage();
        std::fprintf(stderr, "[harness] ready\n");
        pollfd p{fd, POLLIN, 0};
        // SIGTERM arrives from the driver; the main thread drains the wakeup fd.
        while (poll(&p, 1, 10000) < 0 && errno == EINTR) {}
        drain_signal();
        return 4;   // unreachable when SIGTERM arrived: drain_signal re-raises with SIG_DFL
    }
    engage();
    if (std::strcmp(mode, "resign-close") == 0) { release("focus"); release("close"); }
    else if (std::strcmp(mode, "close-exit") == 0) { release("close"); release("exit"); }
    else return 2;
    return 0;
}
