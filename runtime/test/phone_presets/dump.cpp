// Prints the runtime parser's view of a presets JSON: `dump <json>` (Load, with
// fallback) or `dump --builtin`. Format: macapk::presets::Dump.
#include <cstdio>
#include <cstring>
#include <string>

#include "macapk/phone_presets.h"

int main(int argc, char** argv) {
    if (argc == 2 && std::strcmp(argv[1], "--builtin") == 0) {
        std::fputs(macapk::presets::Dump(macapk::presets::Builtin()).c_str(), stdout);
        return 0;
    }
    if (argc != 2) return 2;
    std::string source;
    auto list = macapk::presets::Load(argv[1], &source);
    std::fprintf(stderr, "source: %s\n", source.c_str());
    std::fputs(macapk::presets::Dump(list).c_str(), stdout);
    return 0;
}
