// Independent contract tests for runtime/src/frame_stats.h (P4-PRESENT-PATHS, AC-29).
// Oracles come from the header's documented contract and docs/present-paths.md.
#include "frame_stats.h"

#include <cmath>
#include <thread>
#include <vector>

// Compiled from the exported entry text extracted out of angle_glue.cpp by independent.sh.
extern "C" void macapk_frame_stats_note(int source);

namespace fs = macapk::frame_stats;
using fs::Source;

static int g_fail = 0;
#define CHECK(c)                                                          \
    do {                                                                  \
        if (!(c)) {                                                       \
            std::fprintf(stdout, "FAIL line %d: %s\n", __LINE__, #c);     \
            ++g_fail;                                                     \
        }                                                                 \
    } while (0)

static void per_source_counting_and_reset() {
    fs::Reset();
    fs::NoteAt(Source::Gles, 10);
    fs::NoteAt(Source::Gles, 20);
    fs::NoteAt(Source::Skia, 30);
    CHECK(fs::Get(Source::Gles).count == 2);
    CHECK(fs::Get(Source::Skia).count == 1);
    CHECK(fs::Get(Source::Vulkan).count == 0);  // untouched source is 0
    fs::Reset();
    CHECK(fs::Get(Source::Gles).count == 0);
    CHECK(fs::Get(Source::Skia).count == 0);
    CHECK(fs::Get(Source::Gles).intervals == 0);
}

static void interval_and_idle_gap_semantics() {
    fs::Reset();
    const uint64_t ms = 1000000ull;
    fs::NoteAt(Source::Gles, 100 * ms);
    fs::NoteAt(Source::Gles, 116 * ms);  // 16 ms
    fs::NoteAt(Source::Gles, 150 * ms);  // 34 ms
    fs::Snapshot s = fs::Get(Source::Gles);
    CHECK(s.count == 3);
    CHECK(s.intervals == 2);
    CHECK(std::fabs(s.avg_ms - 25.0) < 1e-6);
    CHECK(std::fabs(s.max_ms - 34.0) < 1e-6);
    CHECK(std::fabs(s.last_ms - 34.0) < 1e-6);
    // An interval above kIdleGapNs is an idle gap, kept out of avg/max.
    fs::NoteAt(Source::Gles, 150 * ms + fs::kIdleGapNs + 1);
    s = fs::Get(Source::Gles);
    CHECK(s.count == 4);
    CHECK(s.idle_gaps == 1);
    CHECK(s.intervals == 2);
    CHECK(std::fabs(s.max_ms - 34.0) < 1e-6);
}

static void c_export_increments_same_counter_as_note() {
    fs::Reset();
    macapk_frame_stats_note(static_cast<int>(Source::Skia));
    CHECK(fs::Get(Source::Skia).count == 1);
    fs::Note(Source::Skia);
    CHECK(fs::Get(Source::Skia).count == 2);
    macapk_frame_stats_note(static_cast<int>(Source::Vulkan));
    CHECK(fs::Get(Source::Vulkan).count == 1);
    CHECK(fs::Get(Source::Gles).count == 0);
    macapk_frame_stats_note(-1);
    macapk_frame_stats_note(fs::kSourceCount);
    CHECK(fs::Get(Source::Gles).count == 0);
    CHECK(fs::Get(Source::Skia).count == 2);
}

static void vulkan_dedup_predicate() {
    int guest = 0, angle = 0, other = 0;
    fs::Reset();
    CHECK(fs::NoteVulkanAcquireAt(&guest, &guest, &angle, 5));    // guest, different angle
    CHECK(fs::NoteVulkanAcquireAt(&guest, &guest, nullptr, 6));   // guest, null angle
    CHECK(fs::Get(Source::Vulkan).count == 2);
    CHECK(!fs::NoteVulkanAcquireAt(&guest, &guest, &guest, 7));   // ANGLE-bound == guest
    CHECK(!fs::NoteVulkanAcquireAt(&other, &guest, &angle, 8));   // non-guest layer
    CHECK(!fs::NoteVulkanAcquireAt(nullptr, &guest, &angle, 9));  // null layer
    CHECK(!fs::NoteVulkanAcquireAt(nullptr, nullptr, nullptr, 10));
    CHECK(fs::Get(Source::Vulkan).count == 2);
    CHECK(fs::Get(Source::Gles).count == 0);                      // never leaks into Gles
    CHECK(fs::NoteVulkanAcquire(&guest, &guest, &angle));         // wall-clock overload
    CHECK(!fs::NoteVulkanAcquire(&guest, &guest, &guest));
    CHECK(fs::Get(Source::Vulkan).count == 3);
}

static void concurrent_notes_give_exact_total() {
    fs::Reset();
    const int kThreads = 8, kPer = 5000;
    std::vector<std::thread> ts;
    for (int t = 0; t < kThreads; ++t) {
        ts.emplace_back([] {
            for (int i = 0; i < kPer; ++i) fs::NoteAt(Source::Gles, 1000 + static_cast<uint64_t>(i));
        });
    }
    for (auto& t : ts) t.join();
    CHECK(fs::Get(Source::Gles).count == static_cast<uint64_t>(kThreads) * kPer);
    CHECK(fs::Get(Source::Skia).count == 0);
}

int main() {
    per_source_counting_and_reset();
    interval_and_idle_gap_semantics();
    c_export_increments_same_counter_as_note();
    vulkan_dedup_predicate();
    concurrent_notes_give_exact_total();
    if (g_fail) {
        std::fprintf(stdout, "%d check(s) failed\n", g_fail);
        return 1;
    }
    std::fprintf(stdout, "independent: all checks passed\n");
    return 0;
}
