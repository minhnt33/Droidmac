// P4-FPS-HUD-CAP host gate: drives macapk/fps_cap.h with synthetic timestamps on a
// simulated 120 Hz panel and feeds the real frame_stats counter.
#include <cstdio>
#include <string>

#include "macapk/fps_cap.h"
#include "../../src/frame_stats.h"

using namespace macapk;

static int g_fail = 0;
static void check(bool ok, const char* what) {
    std::printf("%s %s\n", ok ? "PASS" : "FAIL", what);
    if (!ok) g_fail = 1;
}

// Runs 10 simulated seconds of a 120 Hz display link through the pacer, notes each
// emitted frame into frame_stats, and measures FPS the way the HUD does.
static double Measure(int panel_hz, int user_cap) {
    frame_stats::Reset();
    const int ceiling = fpscap::CeilingFor(user_cap, 120);
    const int target = fpscap::EffectiveHz(panel_hz, ceiling);
    fpscap::Pacer pacer;
    fpscap::FpsWindow win;
    const uint64_t tick_ns = 1000000000ull / static_cast<uint64_t>(panel_hz);
    double last = -1.0;
    double sum = 0.0;
    int n = 0;
    for (uint64_t i = 0; i < static_cast<uint64_t>(panel_hz) * 10; ++i) {
        const uint64_t t = 1000 + i * tick_ns;
        if (pacer.Tick(panel_hz, target)) frame_stats::NoteAt(frame_stats::Source::Gles, t);
        const double f = win.Sample(frame_stats::Get(frame_stats::Source::Gles).count, t);
        if (f >= 0.0) {
            last = f;
            if (i > static_cast<uint64_t>(panel_hz)) {
                sum += f;
                ++n;
            }
        }
    }
    (void)last;
    return n ? sum / n : 0.0;
}

int main() {
    const int caps[] = {30, 60, 120};
    for (int cap : caps) {
        const double fps = Measure(120, cap);
        char what[96];
        std::snprintf(what, sizeof what, "cap %d on 120 Hz measures %.1f (within 10%%)", cap, fps);
        check(fps >= cap * 0.9 && fps <= cap * 1.1, what);
    }
    // Unlimited: no cap-side decimation. The ceiling is the panel (120), so it passes
    // every tick and clears 60; a 60 Hz panel still reports its own 60.
    const double unl = Measure(120, fpscap::kUnlimited);
    char what[96];
    std::snprintf(what, sizeof what, "unlimited on 120 Hz measures %.1f (> 60)", unl);
    check(unl > 60.0, what);
    check(fpscap::EffectiveHz(120, fpscap::CeilingFor(fpscap::kUnlimited, 120)) == 120, "unlimited ceiling lifts MACAPK_MAX_FPS");
    check(fpscap::EffectiveHz(144, fpscap::CeilingFor(fpscap::kUnlimited, 120)) == 144, "unlimited reaches a 144 Hz panel");
    check(fpscap::EffectiveHz(144, fpscap::CeilingFor(-1, 120)) == 120, "no user choice keeps env clamp");
    check(fpscap::EffectiveHz(60, fpscap::CeilingFor(120, 120)) == 60, "cap above panel never exceeds panel");
    check(fpscap::EffectiveHz(0, 120) == 60, "implausible panel rate falls back to 60");

    check(fpscap::ParseCap("30") == 30 && fpscap::ParseCap("120") == 120, "ParseCap numeric");
    check(fpscap::ParseCap("unlimited") == 0 && fpscap::ParseCap("off") == 0, "ParseCap unlimited");
    check(fpscap::ParseCap("45") == -1 && fpscap::ParseCap("") == -1 && fpscap::ParseCap(nullptr) == -1 &&
              fpscap::ParseCap("6x") == -1,
          "ParseCap rejects junk");
    check(fpscap::CapLabel(60) == "60 FPS" && fpscap::CapLabel(0) == "Unlimited", "CapLabel");

    check(fpscap::HudText(59.7, 16.7) == "FPS 60\n16.7 ms", "HudText rounds fps");
    check(fpscap::HudText(-1.0, 0.0) == "FPS --\n-- ms", "HudText before first sample");
    check(fpscap::HudSeverity(60, 60) == 0 && fpscap::HudSeverity(45, 60) == 1 && fpscap::HudSeverity(20, 60) == 2,
          "HudSeverity bands");
    check(fpscap::HudSeverity(100, 0) == 0, "HudSeverity unlimited is green");

    fpscap::FpsWindow w;
    check(w.Sample(0, 1000) < 0.0, "FpsWindow first call primes");
    check(w.Sample(10, 1000 + 100000000ull) < 0.0, "FpsWindow short window keeps collecting");
    check(w.Sample(60, 1000 + 1000000000ull) > 59.9, "FpsWindow reports rate");
    check(w.Sample(5, 2000000000ull) < 0.0, "FpsWindow counter reset re-primes");
    return g_fail;
}
