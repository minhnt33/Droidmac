// P4-WINDOW-MENU host harness: mute persistence per package across a fresh
// process, the audio mute seam on a buffer, and the level mapping + log line.
#include <sys/wait.h>
#include <unistd.h>

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>

#include "macapk/window_prefs.h"

namespace w = macapk::wprefs;

static int g_fail = 0;
#define CHECK(c, name)                                  \
    do {                                                \
        if (c) std::printf("PASS %s\n", name);          \
        else { std::printf("FAIL %s\n", name); g_fail = 1; } \
    } while (0)

int main(int argc, char** argv) {
    if (argc < 3) return 2;
    const std::string home = argv[1];
    const std::string mode = argv[2];

    // Child mode: a fresh process that only reads what an earlier run wrote.
    if (mode == "read") {
        std::printf("A=%d B=%d\n", w::MutedFor(home, "com.example.a") ? 1 : 0,
                    w::MutedFor(home, "com.example.b") ? 1 : 0);
        return 0;
    }

    CHECK(!w::MutedFor(home, "com.example.a"), "default is unmuted");
    CHECK(w::SetMutedFor(home, "com.example.a", true), "mute A saved");
    CHECK(w::MutedFor(home, "com.example.a"), "A muted");
    CHECK(!w::MutedFor(home, "com.example.b"), "B unaffected by A");

    // Simulated relaunch: a separate process re-reads the store.
    const std::string cmd = std::string("\"") + argv[0] + "\" \"" + home + "\" read";
    FILE* p = popen(cmd.c_str(), "r");
    char line[64] = {0};
    if (p) { if (!std::fgets(line, sizeof line, p)) line[0] = 0; pclose(p); }
    CHECK(std::strcmp(line, "A=1 B=0\n") == 0, "relaunch: A muted, B not");

    CHECK(w::SetMutedFor(home, "com.example.a", false), "unmute A saved");
    CHECK(!w::MutedFor(home, "com.example.a"), "A unmuted after clear");
    CHECK(w::SetMutedFor(home, "com.example.a", false), "clearing an absent mute is ok");

    // Hostile keys cannot escape the prefs dir.
    const std::string hostile = w::MutePath(home, "../../x");
    CHECK(hostile.compare(0, w::PrefsDir(home).size() + 1, w::PrefsDir(home) + "/") == 0 &&
              hostile.find('/', w::PrefsDir(home).size() + 1) == std::string::npos,
          "key sanitised (stays one level inside prefs dir)");
    CHECK(w::SanitizeKey("") == "app" && w::SanitizeKey("..") == "app", "empty/dots key");

    setenv("MACAPK_APP_CACHE_DIR", "/x/.macapk/code", 1);
    setenv("MACAPK_PACKAGE", "com.example.a", 1);
    const std::string ka = w::AppKey("Title");
    setenv("MACAPK_PACKAGE", "com.example.b", 1);
    const char* src = nullptr;
    const std::string kb = w::AppKey("Title", &src);
    CHECK(ka != kb && ka == "com.example.a" && kb == "com.example.b",
          "same cache dir, different packages -> different keys");
    CHECK(src && std::strcmp(src, "MACAPK_PACKAGE") == 0, "source reported: MACAPK_PACKAGE");
    unsetenv("MACAPK_PACKAGE");
    const std::string kt = w::AppKey("My Title", &src);
    CHECK(kt == "My_Title" && kt.find("code") == std::string::npos,
          "cache dir basename never used; title is the fallback");
    CHECK(src && std::strstr(src, "app title") != nullptr, "source reported: app title");

    float buf[6] = {0.5f, -0.5f, 1.0f, -1.0f, 0.25f, 0.75f};
    float keep[6];
    std::memcpy(keep, buf, sizeof buf);
    w::ApplyMute(buf, 6, false);
    CHECK(std::memcmp(buf, keep, sizeof buf) == 0, "unmuted buffer untouched");
    w::ApplyMute(buf, 6, true);
    bool silent = true;
    for (float f : buf) silent = silent && f == 0.0f;
    CHECK(silent, "muted buffer silenced");

    CHECK(w::LevelFor(true) == 3 && w::LevelFor(false) == 0, "level normal<->floating");
    CHECK(w::IsOnTop(3) && !w::IsOnTop(0), "IsOnTop mapping");
    CHECK(w::LevelLogLine(true) == "[I] cocoa: window level -> floating (3)", "debug log on");
    CHECK(w::LevelLogLine(false) == "[I] cocoa: window level -> normal (0)", "debug log off");
    return g_fail;
}
