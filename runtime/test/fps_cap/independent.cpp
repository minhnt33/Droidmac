// Independent contract test for P4-FPS-HUD-CAP (AC-29): caps 30/60/120/unlimited,
// FPS HUD text, pacing on a simulated 120 Hz tick source.
#include <macapk/fps_cap.h>

#include <cstdio>
#include <string>

using namespace macapk::fpscap;

static int g_pass = 0, g_fail = 0;
static void check(bool c, const char* name) {
    if (c) { ++g_pass; std::printf("PASS %s\n", name); }
    else   { ++g_fail; std::printf("FAIL %s\n", name); }
}

// Run a tick source at panel_hz for `seconds`, pace to the effective rate for the cap,
// and return the measured FPS from the presented-frame count over the elapsed time.
static double MeasureFps(int user_cap, int panel_hz, int seconds) {
    const int hz = EffectiveHz(panel_hz, CeilingFor(user_cap, 120));
    Pacer p;
    FpsWindow w;
    uint64_t frames = 0;
    double result = -1.0;
    const long ticks = static_cast<long>(panel_hz) * seconds;
    for (long i = 0; i <= ticks; ++i) {
        const uint64_t ns = static_cast<uint64_t>(i) * 1000000000ull / static_cast<uint64_t>(panel_hz);
        if (p.Tick(panel_hz, hz)) ++frames;
        const double s = w.Sample(frames, ns, static_cast<uint64_t>(seconds) * 1000000000ull);
        if (s >= 0.0) result = s;
    }
    return result;
}

int main() {
    // Ceiling per cap, 120 Hz panel.
    check(EffectiveHz(120, CeilingFor(30, 120)) == 30, "cap 30 ceiling");
    check(EffectiveHz(120, CeilingFor(60, 120)) == 60, "cap 60 ceiling");
    check(EffectiveHz(120, CeilingFor(120, 120)) == 120, "cap 120 ceiling");
    // Unlimited exceeds 60 on 120 Hz.
    check(EffectiveHz(120, CeilingFor(kUnlimited, 120)) > 60, "unlimited exceeds 60 on 120 Hz");
    // Cap above the panel cannot exceed the panel.
    check(EffectiveHz(60, CeilingFor(120, 120)) <= 60, "cap 120 on 60 Hz panel <= 60");
    check(EffectiveHz(60, CeilingFor(kUnlimited, 120)) <= 60, "unlimited on 60 Hz panel <= 60");
    // Invalid input rejected.
    check(ParseCap("45") == -1, "invalid 45 rejected");
    check(ParseCap("abc") == -1, "invalid text rejected");
    check(ParseCap("") == -1, "empty rejected");
    check(ParseCap(nullptr) == -1, "null rejected");
    check(!IsValidCap(45) && !IsValidCap(-1), "IsValidCap rejects bogus");
    check(CeilingFor(-1, 90) == 90, "no user choice falls back to env ceiling");
    check(ParseCap("30") == 30 && ParseCap("60") == 60 && ParseCap("120") == 120 &&
          ParseCap("unlimited") == kUnlimited, "valid caps parse");
    // Pacing within +-10% of each cap on a 120 Hz tick source.
    const int caps[] = {30, 60, 120};
    for (int c : caps) {
        const double f = MeasureFps(c, 120, 4);
        char n[64];
        std::snprintf(n, sizeof n, "paced fps within 10%% of %d (got %.1f)", c, f);
        check(f >= c * 0.9 && f <= c * 1.1, n);
    }
    check(MeasureFps(kUnlimited, 120, 4) > 60.0, "unlimited paced fps > 60 on 120 Hz");
    // HUD text.
    const std::string t = HudText(60.0, 16.6);
    check(t.find("60") != std::string::npos, "HUD shows fps");
    check(t.find("16.6") != std::string::npos, "HUD shows frame time");
    check(t.find("FPS") != std::string::npos && t.find("ms") != std::string::npos, "HUD labels");

    std::printf("%d passed, %d failed\n", g_pass, g_fail);
    return g_fail ? 1 : 0;
}
