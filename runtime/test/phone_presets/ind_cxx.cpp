// Independent C++ dumper: ind_cxx <json-path> | --builtin ; prints id|w|h|label.
#include <cstdio>
#include <cstring>
#include "macapk/phone_presets.h"
int main(int argc, char** argv) {
    if (argc < 2) return 2;
    std::vector<macapk::presets::Preset> l;
    if (std::strcmp(argv[1], "--builtin") == 0) l = macapk::presets::Builtin();
    else { std::string src; l = macapk::presets::Load(argv[1], &src); }
    std::fputs(macapk::presets::Dump(l).c_str(), stdout);
    return 0;
}
