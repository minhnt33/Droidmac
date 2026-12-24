#pragma once

#include <atomic>
#include <cstdint>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>

// The main executable's SDK identifies the variant, never capability.
// Unknown stamps (zero) must not trigger legacy diagnostics.
inline uint32_t macapk_x18_main_sdk() {
    const auto* mh = reinterpret_cast<const mach_header_64*>(_dyld_get_image_header(0));
    if (!mh || mh->magic != MH_MAGIC_64 || mh->filetype != MH_EXECUTE) return 0;
    const auto* p = reinterpret_cast<const uint8_t*>(mh + 1);
    size_t remaining = mh->sizeofcmds;
    for (uint32_t i = 0; i < mh->ncmds && remaining >= sizeof(load_command); ++i) {
        const auto* lc = reinterpret_cast<const load_command*>(p);
        if (lc->cmdsize < sizeof(load_command) || lc->cmdsize > remaining) break;
        if (lc->cmd == LC_BUILD_VERSION && lc->cmdsize >= sizeof(build_version_command))
            return reinterpret_cast<const build_version_command*>(p)->sdk;
        remaining -= lc->cmdsize;
        p += lc->cmdsize;
    }
    return 0;
}

inline bool macapk_x18_legacy_sdk(uint32_t sdk) {
    return sdk && sdk < (13u << 16);
}

// Check dyld in the parent. The child may only use async-signal-safe operations.
inline bool macapk_x18_legacy_variant() {
    static const bool legacy = macapk_x18_legacy_sdk(macapk_x18_main_sdk());
    return legacy;
}

extern std::atomic<bool> macapk_x18_guest_fork_child_unprotected;
void macapk_x18_mark_fork_child(const char* prefix);
// Writes "[x18] guest fork refused on legacy variant (fork child would lose x18) pid=<p><suffix>\n"
// to stderr. Preserves errno. suffix may be "" or e.g. " path=ptrace-emu".
void macapk_x18_log_fork_refused(const char* suffix);
