// Host unit test for runtime/src/frame_stats.h (P4-PRESENT-PATHS).
#include <cmath>
#include <cstdio>
#include <thread>
#include <vector>

#include "frame_stats.h"

using macapk::frame_stats::Get;
using macapk::frame_stats::NoteAt;
using macapk::frame_stats::Reset;
using macapk::frame_stats::Source;

static int g_fail = 0;
#define CHECK(cond, msg)                                       \
    do {                                                       \
        if (cond) {                                            \
            std::printf("PASS %s\n", msg);                     \
        } else {                                               \
            std::printf("FAIL %s (line %d)\n", msg, __LINE__); \
            g_fail = 1;                                        \
        }                                                      \
    } while (0)

static bool near(double a, double b) { return std::fabs(a - b) < 1e-6; }

int main() {
    constexpr uint64_t ms = 1000000ull;

    Reset();
    NoteAt(Source::Gles, 100 * ms);
    NoteAt(Source::Vulkan, 100 * ms);
    NoteAt(Source::Skia, 100 * ms);
    CHECK(Get(Source::Gles).count == 1 && Get(Source::Vulkan).count == 1 && Get(Source::Skia).count == 1,
          "each of the three paths increments its own row");
    CHECK(Get(Source::Gles).intervals == 0 && near(Get(Source::Gles).avg_ms, 0.0),
          "first frame has no frame time");

    NoteAt(Source::Gles, 116 * ms);
    NoteAt(Source::Gles, 150 * ms);
    NoteAt(Source::Gles, 166 * ms);
    auto g = Get(Source::Gles);
    CHECK(g.count == 4 && g.intervals == 3, "gles count and interval count");
    CHECK(near(g.avg_ms, (16.0 + 34.0 + 16.0) / 3.0), "gles average frame time");
    CHECK(near(g.max_ms, 34.0) && near(g.last_ms, 16.0), "gles max and last frame time");
    CHECK(Get(Source::Vulkan).count == 1 && Get(Source::Skia).count == 1, "rows are independent");

    NoteAt(Source::Skia, 100 * ms + 5000 * ms);
    auto s = Get(Source::Skia);
    CHECK(s.count == 2 && s.intervals == 0 && s.idle_gaps == 1 && near(s.max_ms, 0.0),
          "an idle pause counts as a gap, not a frame time");

    NoteAt(Source::Vulkan, 0);
    CHECK(Get(Source::Vulkan).count == 2, "zero timestamp is still a counted frame");
    NoteAt(static_cast<Source>(7), 1);
    NoteAt(static_cast<Source>(-1), 1);
    CHECK(Get(static_cast<Source>(7)).count == 0, "out-of-range source is ignored");

    NoteAt(Source::Vulkan, 90 * ms);
    CHECK(Get(Source::Vulkan).count == 3, "a clock step backwards is counted without a bogus interval");

    Reset();
    CHECK(Get(Source::Gles).count == 0 && Get(Source::Skia).count == 0, "reset clears every row");

    Reset();
    int guest = 0, angle = 0, other = 0;
    const void* guest_layer = &guest;
    const void* angle_layer = &angle;
    // A GLES frame on the ANGLE layer: AngleEndFrame notes Gles, the swizzled acquire must not add Vulkan.
    NoteAt(Source::Gles, 10 * ms);
    CHECK(!macapk::frame_stats::NoteVulkanAcquireAt(angle_layer, guest_layer, angle_layer, 10 * ms),
          "acquire on the ANGLE layer is not a Vulkan frame");
    CHECK(Get(Source::Gles).count == 1 && Get(Source::Vulkan).count == 0, "ANGLE GLES frame counts exactly once");
    // ANGLE-over-MoltenVK rendering into g_unity_layer itself: the ANGLE layer is the guest layer.
    NoteAt(Source::Gles, 20 * ms);
    CHECK(!macapk::frame_stats::NoteVulkanAcquireAt(guest_layer, guest_layer, guest_layer, 20 * ms),
          "GLES frame whose layer is g_unity_layer is not double counted");
    CHECK(Get(Source::Gles).count == 2 && Get(Source::Vulkan).count == 0, "GLES-on-g_unity_layer counts exactly once");
    // A true guest-Vulkan frame.
    CHECK(macapk::frame_stats::NoteVulkanAcquireAt(guest_layer, guest_layer, angle_layer, 30 * ms),
          "acquire on the guest layer with no ANGLE binding is a Vulkan frame");
    CHECK(macapk::frame_stats::NoteVulkanAcquireAt(guest_layer, guest_layer, nullptr, 46 * ms),
          "guest Vulkan counts when ANGLE is not bound");
    CHECK(Get(Source::Vulkan).count == 2 && Get(Source::Gles).count == 2, "Vulkan frames counted once each");
    CHECK(!macapk::frame_stats::NoteVulkanAcquireAt(&other, guest_layer, angle_layer, 50 * ms) &&
              !macapk::frame_stats::NoteVulkanAcquireAt(nullptr, nullptr, nullptr, 50 * ms),
          "other layers and null layers are never counted");

    Reset();
    constexpr int kThreads = 4, kPer = 20000;
    std::vector<std::thread> ts;
    for (int t = 0; t < kThreads; ++t) {
        ts.emplace_back([t] {
            for (int i = 0; i < kPer; ++i)
                NoteAt(static_cast<Source>(t % 3), 1 + static_cast<uint64_t>(i) * ms / 100);
        });
    }
    for (auto& t : ts) t.join();
    CHECK(Get(Source::Gles).count + Get(Source::Vulkan).count + Get(Source::Skia).count ==
              static_cast<uint64_t>(kThreads) * kPer,
          "concurrent notes are never lost");
    return g_fail;
}
