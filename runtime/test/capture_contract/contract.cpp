// P3-CAPTURE / AC-24 contract: engage/release idempotence and the SIGTERM path,
// exercised through the public API of macapk/pointer_capture.h only.
#include <macapk/pointer_capture.h>

#include <cstdio>
#include <cstring>
#include <string>
#include <sys/wait.h>
#include <unistd.h>

using namespace macapk::capture;

static int checks = 0;
static int failures = 0;
static void check(bool ok, const char* name) {
    checks++;
    if (!ok) { failures++; std::printf("FAIL: %s\n", name); }
}

static int associateCalls, hideCalls, notifyCalls;
static std::string lastReason;
static int resultFd = -1;

static void onAssociate(bool) { associateCalls++; }
static void onHidden(bool) { hideCalls++; }
static void onNotify(const char* reason) {
    notifyCalls++;
    lastReason = reason;
    if (resultFd >= 0) { (void)!write(resultFd, "N", 1); }
}
static bool onMain() { return true; }

static void resetCounters() { associateCalls = hideCalls = notifyCalls = 0; lastReason.clear(); }

int main() {
    Hooks& h = hooks();
    h.associate_mouse = onAssociate;
    h.set_cursor_hidden = onHidden;
    h.notify_released = onNotify;
    h.on_main = onMain;

    check(!engaged(), "initially not engaged");
    check(!release("resign"), "release without engage is a no-op (returns false)");
    check(notifyCalls == 0 && associateCalls == 0 && hideCalls == 0, "release without engage runs no hooks");

    check(engage(), "first engage returns true");
    check(engaged(), "engaged after engage");
    int assocAfterEngage = associateCalls, hideAfterEngage = hideCalls;
    check(!engage(), "second engage is a no-op (returns false)");
    check(associateCalls == assocAfterEngage && hideCalls == hideAfterEngage, "second engage runs no hooks");

    check(release("close"), "first release returns true");
    check(!engaged(), "not engaged after release");
    check(lastReason == "close" && notifyCalls == 1, "release records its reason and notifies once");
    int assocAfterRelease = associateCalls, hideAfterRelease = hideCalls;
    check(!release("exit"), "second release returns false");
    check(notifyCalls == 1 && lastReason == "close", "second release does not notify or overwrite reason");
    check(associateCalls == assocAfterRelease && hideCalls == hideAfterRelease, "second release runs no platform hooks");

    resetCounters();
    check(engage(), "re-engage after release works");
    check(release("resign"), "re-release after re-engage works");
    check(notifyCalls == 1 && lastReason == "resign", "one effective release per engagement");

    // SIGTERM path in a child: one release on drain, then death by SIGTERM.
    int res[2], err[2];
    check(pipe(res) == 0 && pipe(err) == 0, "pipes for child");
    std::fflush(stdout);
    std::fflush(stderr);
    pid_t pid = fork();
    if (pid == 0) {
        dup2(err[1], STDERR_FILENO);
        close(res[0]);
        close(err[0]);
        resultFd = res[1];
        install_signal_handlers();
        engage();
        raise(SIGTERM);
        drain_signal();
        _exit(77);
    }
    close(res[1]);
    close(err[1]);
    int status = 0;
    waitpid(pid, &status, 0);
    char buf[256];
    ssize_t rn = read(res[0], buf, sizeof buf);
    std::string errText;
    ssize_t en;
    while ((en = read(err[0], buf, sizeof buf)) > 0) errText.append(buf, (size_t)en);
    check(rn == 1, "SIGTERM: exactly one release notification");
    int released = 0;
    const std::string line = "[capture] released reason=signal main=1\n";
    for (size_t p = 0; (p = errText.find(line, p)) != std::string::npos; p++) released++;
    check(released == 1, "SIGTERM: exactly one 'released reason=signal main=1' log line");
    check(WIFSIGNALED(status) && WTERMSIG(status) == SIGTERM, "SIGTERM: process terminates by SIGTERM");

    if (failures) {
        std::printf("capture_contract FAILED (%d of %d)\n", failures, checks);
        return 1;
    }
    std::printf("capture_contract OK (%d checks)\n", checks);
    return 0;
}
