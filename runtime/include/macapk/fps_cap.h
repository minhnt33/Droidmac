// fps_cap.h -- the user-selectable frame-rate cap (30 / 60 / 120 / unlimited) and the
// FPS HUD text. Pure functions of plain values (no AppKit, no clock) so
// test/fps_cap/run.sh drives the exact logic cocoa_bridge.mm runs, with synthetic
// timestamps and a simulated panel.
//
// The cap is applied through the ONE rate function the runtime already has
// (cocoa_bridge.mm CocoaDisplayHz -> MTKView.preferredFramesPerSecond, the drive
// cadence and Display.getRefreshRate), so the guest is told the capped rate and
// paces itself to it. EGL has no producer-side "wait K refreshes" (max swap interval
// is 1), so a swap interval cannot express 30; the rate does.
#pragma once

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>

namespace macapk {
namespace fpscap {

constexpr int kUnlimited = 0;
constexpr int kCaps[] = {30, 60, 120, kUnlimited};
constexpr int kCapCount = 4;
// "Unlimited" lifts the MACAPK_MAX_FPS clamp up to this ceiling; the panel's own
// maximumFramesPerSecond is still the real limit.
constexpr int kUnlimitedCeiling = 480;

inline bool IsValidCap(int cap) {
    for (int i = 0; i < kCapCount; ++i) if (kCaps[i] == cap) return true;
    return false;
}

// Parses "30", "60", "120", "unlimited"/"0"/"off". Returns -1 for anything else
// (so a stale or hand-edited value can never select a bogus cap).
inline int ParseCap(const char* s) {
    if (!s || !*s) return -1;
    if (!std::strcmp(s, "unlimited") || !std::strcmp(s, "off")) return kUnlimited;
    char* end = nullptr;
    const long v = std::strtol(s, &end, 10);
    if (end == s || *end != '\0') return -1;
    return IsValidCap(static_cast<int>(v)) ? static_cast<int>(v) : -1;
}

inline std::string CapLabel(int cap) {
    return cap == kUnlimited ? std::string("Unlimited") : std::to_string(cap) + " FPS";
}

// The clamp CocoaDisplayHz applies to the measured panel rate. env_cap is the
// MACAPK_MAX_FPS value already resolved by the caller (default 120).
inline int CeilingFor(int user_cap, int env_cap) {
    if (user_cap < 0) return env_cap;
    return user_cap == kUnlimited ? kUnlimitedCeiling : user_cap;
}

// The rate the app is driven (and told) at: the panel rate clamped by the ceiling.
inline int EffectiveHz(int panel_hz, int ceiling) {
    if (panel_hz < 24 || panel_hz > 480) panel_hz = 60;
    return panel_hz > ceiling ? ceiling : panel_hz;
}

// Decimates a display link ticking at panel_hz down to target_hz. Whole-tick
// accumulation, so a 120 Hz link at 60 emits every second tick and at 30 every
// fourth; a target at or above the panel rate passes every tick.
struct Pacer {
    double acc = 0.0;
    bool Tick(int panel_hz, int target_hz) {
        if (panel_hz <= 0 || target_hz >= panel_hz) return true;
        if (target_hz <= 0) return false;
        acc += static_cast<double>(target_hz) / static_cast<double>(panel_hz);
        if (acc >= 1.0 - 1e-9) {
            acc -= 1.0;
            return true;
        }
        return false;
    }
};

// FPS over a window: feed the cumulative presented-frame count and a monotonic
// time; once at least min_window_ns has elapsed it returns the rate since the last
// sample and restarts the window. Returns a negative value while still collecting.
struct FpsWindow {
    uint64_t last_count = 0;
    uint64_t last_ns = 0;
    bool primed = false;
    double Sample(uint64_t count, uint64_t now_ns, uint64_t min_window_ns = 500ull * 1000ull * 1000ull) {
        if (!primed || count < last_count || now_ns < last_ns) {
            primed = true;
            last_count = count;
            last_ns = now_ns;
            return -1.0;
        }
        const uint64_t dt = now_ns - last_ns;
        if (dt < min_window_ns) return -1.0;
        const double fps = static_cast<double>(count - last_count) * 1e9 / static_cast<double>(dt);
        last_count = count;
        last_ns = now_ns;
        return fps;
    }
};

// "FPS 60" / "16.6 ms"; fps < 0 (no sample yet) renders dashes.
inline std::string HudText(double fps, double frame_ms) {
    char buf[64];
    if (fps < 0.0) return "FPS --\n-- ms";
    std::snprintf(buf, sizeof buf, "FPS %d\n%.1f ms", static_cast<int>(fps + 0.5), frame_ms);
    return buf;
}

// Green at/near the cap, amber when behind, red when far behind: 0 green, 1 amber, 2 red.
inline int HudSeverity(double fps, int target_hz) {
    if (fps < 0.0 || target_hz <= 0) return 0;
    const double r = fps / static_cast<double>(target_hz);
    return r >= 0.9 ? 0 : (r >= 0.6 ? 1 : 2);
}

}  // namespace fpscap
}  // namespace macapk
