// window_prefs.h -- the logic half of the Window-menu items "Always on Top" and
// "Mute Audio" (P4-WINDOW-MENU).
//
// Mute is persisted per app as a marker file
// ~/Library/Application Support/Droidmac/window_prefs/<key>.muted, so the next
// launch of the same app starts silent and another app is unaffected. Kept free
// of AppKit so a host test can compile it alone: runtime/test/window_menu/run.sh.
#pragma once

#include <sys/stat.h>
#include <unistd.h>

#include <cerrno>
#include <cstddef>
#include <cstdio>
#include <cstdlib>
#include <string>

namespace macapk {
namespace wprefs {

// Mirrors NSWindowLevel: NSNormalWindowLevel = 0, NSFloatingWindowLevel = 3.
inline constexpr long kLevelNormal = 0;
inline constexpr long kLevelFloating = 3;

inline long LevelFor(bool on_top) { return on_top ? kLevelFloating : kLevelNormal; }
inline bool IsOnTop(long level) { return level >= kLevelFloating; }

inline std::string LevelLogLine(bool on_top) {
    return std::string("[I] cocoa: window level -> ") + (on_top ? "floating" : "normal") +
           " (" + std::to_string(LevelFor(on_top)) + ")";
}

// A file-name-safe form of a package id or app title. Never empty, never "." or "..".
inline std::string SanitizeKey(const std::string& raw) {
    std::string out;
    for (char c : raw) {
        const bool ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
                        (c >= '0' && c <= '9') || c == '.' || c == '_' || c == '-';
        out.push_back(ok ? c : '_');
    }
    if (out.empty() || out == "." || out == "..") return "app";
    return out;
}

// The key for this process: MACAPK_PACKAGE (set by main.cpp from the APK manifest),
// else `fallback` (the app title). MACAPK_APP_CACHE_DIR is never a key: a launcher
// run points it at one dir shared by every app. `source` reports which was used.
inline std::string AppKey(const std::string& fallback, const char** source = nullptr) {
    if (const char* p = std::getenv("MACAPK_PACKAGE"); p && *p) {
        if (source) *source = "MACAPK_PACKAGE";
        return SanitizeKey(p);
    }
    if (source) *source = "app title (MACAPK_PACKAGE unset)";
    return SanitizeKey(fallback);
}

inline std::string PrefsDir(const std::string& home) {
    return home + "/Library/Application Support/Droidmac/window_prefs";
}

inline std::string MutePath(const std::string& home, const std::string& key) {
    return PrefsDir(home) + "/" + SanitizeKey(key) + ".muted";
}

inline bool MutedFor(const std::string& home, const std::string& key) {
    struct stat st;
    return !home.empty() && ::stat(MutePath(home, key).c_str(), &st) == 0;
}

inline bool MkdirP(const std::string& path) {
    std::string cur;
    for (size_t i = 0; i <= path.size(); ++i) {
        if (i == path.size() || path[i] == '/') {
            if (!cur.empty() && ::mkdir(cur.c_str(), 0755) != 0 && errno != EEXIST) return false;
        }
        if (i < path.size()) cur.push_back(path[i]);
    }
    return true;
}

// Returns false (and logs why) when the state could not be persisted.
inline bool SetMutedFor(const std::string& home, const std::string& key, bool muted) {
    if (home.empty()) return false;
    const std::string path = MutePath(home, key);
    if (!muted) {
        if (::unlink(path.c_str()) != 0 && errno != ENOENT) {
            std::fprintf(stderr, "[W] window_prefs: cannot clear %s: errno %d\n", path.c_str(), errno);
            return false;
        }
        return true;
    }
    if (!MkdirP(PrefsDir(home))) {
        std::fprintf(stderr, "[W] window_prefs: cannot create %s: errno %d\n",
                     PrefsDir(home).c_str(), errno);
        return false;
    }
    FILE* f = std::fopen(path.c_str(), "w");
    if (!f) {
        std::fprintf(stderr, "[W] window_prefs: cannot write %s: errno %d\n", path.c_str(), errno);
        return false;
    }
    std::fputs("1\n", f);
    std::fclose(f);
    return true;
}

// Silence a float sample buffer when muted (the render-callback seam).
inline void ApplyMute(float* samples, size_t n, bool muted) {
    if (!muted) return;
    for (size_t i = 0; i < n; ++i) samples[i] = 0.0f;
}

}  // namespace wprefs
}  // namespace macapk
