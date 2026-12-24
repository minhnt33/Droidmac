// Shared frame-time counter for every present path (docs/present-paths.md).
//
// One process-wide table, one row per present path. Each path calls Note() once per
// frame it hands to the display; the row keeps the frame count and the interval
// between consecutive notes (the frame time). Header-only and lock-free so a hook
// is safe on the GL thread, the Metal acquire path and the Java UI thread alike.
//
// The macapk-skia-metal dylib is a separate image and would get its own copy of
// these statics, so it reaches the runtime's table through the exported
// macapk_frame_stats_note (angle_glue.cpp) instead of including this header.
#pragma once

#include <atomic>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>

namespace macapk {
namespace frame_stats {

enum class Source : int { Gles = 0, Vulkan = 1, Skia = 2 };
constexpr int kSourceCount = 3;

// An interval longer than this is an idle pause (backgrounded window, a
// RENDERMODE_WHEN_DIRTY app with nothing to draw), not a frame time. It is
// counted in idle_gaps and kept out of avg/max so one pause cannot hide a
// healthy frame rate.
constexpr uint64_t kIdleGapNs = 1000ull * 1000ull * 1000ull;
constexpr uint64_t kSummaryEvery = 300;

struct Snapshot {
    uint64_t count = 0;       // every Note()
    uint64_t intervals = 0;   // frame times that entered avg/max
    uint64_t idle_gaps = 0;   // intervals above kIdleGapNs, excluded
    double avg_ms = 0.0;
    double max_ms = 0.0;
    double last_ms = 0.0;
};

namespace detail {

struct Row {
    std::atomic<uint64_t> count{0};
    std::atomic<uint64_t> last_ns{0};
    std::atomic<uint64_t> intervals{0};
    std::atomic<uint64_t> idle_gaps{0};
    std::atomic<uint64_t> sum_ns{0};
    std::atomic<uint64_t> max_ns{0};
    std::atomic<uint64_t> last_interval_ns{0};
};

inline Row* Rows() {
    static Row rows[kSourceCount];
    return rows;
}

inline const char* Name(Source s) {
    switch (s) {
        case Source::Gles: return "gles";
        case Source::Vulkan: return "vulkan";
        case Source::Skia: return "skia";
    }
    return "unknown";
}

inline bool SummaryEnabled() {
    static const bool on = [] {
        const char* v = std::getenv("MACAPK_FRAME_STATS");
        return v && *v && *v != '0';
    }();
    return on;
}

inline uint64_t NowNs() {
    return static_cast<uint64_t>(std::chrono::duration_cast<std::chrono::nanoseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count());
}

}  // namespace detail

inline Snapshot Get(Source s) {
    const int i = static_cast<int>(s);
    Snapshot out;
    if (i < 0 || i >= kSourceCount) return out;
    detail::Row& r = detail::Rows()[i];
    out.count = r.count.load(std::memory_order_relaxed);
    out.intervals = r.intervals.load(std::memory_order_relaxed);
    out.idle_gaps = r.idle_gaps.load(std::memory_order_relaxed);
    const uint64_t sum = r.sum_ns.load(std::memory_order_relaxed);
    out.avg_ms = out.intervals ? (static_cast<double>(sum) / static_cast<double>(out.intervals)) / 1e6 : 0.0;
    out.max_ms = static_cast<double>(r.max_ns.load(std::memory_order_relaxed)) / 1e6;
    out.last_ms = static_cast<double>(r.last_interval_ns.load(std::memory_order_relaxed)) / 1e6;
    return out;
}

inline void Reset() {
    for (int i = 0; i < kSourceCount; ++i) {
        detail::Row& r = detail::Rows()[i];
        r.count.store(0);
        r.last_ns.store(0);
        r.intervals.store(0);
        r.idle_gaps.store(0);
        r.sum_ns.store(0);
        r.max_ns.store(0);
        r.last_interval_ns.store(0);
    }
}

// Records one presented frame at an explicit monotonic time (tests inject it).
// A zero timestamp is bumped to 1 because 0 marks "no previous frame".
inline void NoteAt(Source s, uint64_t now_ns) {
    const int i = static_cast<int>(s);
    if (i < 0 || i >= kSourceCount) return;
    if (now_ns == 0) now_ns = 1;
    detail::Row& r = detail::Rows()[i];
    const uint64_t n = r.count.fetch_add(1, std::memory_order_relaxed) + 1;
    const uint64_t prev = r.last_ns.exchange(now_ns, std::memory_order_acq_rel);
    if (prev != 0 && now_ns >= prev) {
        const uint64_t dt = now_ns - prev;
        if (dt > kIdleGapNs) {
            r.idle_gaps.fetch_add(1, std::memory_order_relaxed);
        } else {
            r.intervals.fetch_add(1, std::memory_order_relaxed);
            r.sum_ns.fetch_add(dt, std::memory_order_relaxed);
            r.last_interval_ns.store(dt, std::memory_order_relaxed);
            uint64_t cur = r.max_ns.load(std::memory_order_relaxed);
            while (dt > cur && !r.max_ns.compare_exchange_weak(cur, dt, std::memory_order_relaxed)) {
            }
        }
    }
    if (n == 1) {
        std::fprintf(stderr, "[frame-stats] first present path=%s\n", detail::Name(s));
    } else if (detail::SummaryEnabled() && n % kSummaryEvery == 0) {
        const Snapshot snap = Get(s);
        std::fprintf(stderr, "[frame-stats] path=%s n=%llu avg=%.2f max=%.2f last=%.2f (ms) idle_gaps=%llu\n",
                     detail::Name(s), static_cast<unsigned long long>(snap.count), snap.avg_ms, snap.max_ms,
                     snap.last_ms, static_cast<unsigned long long>(snap.idle_gaps));
    }
}

inline void Note(Source s) { NoteAt(s, detail::NowNs()); }

// A drawable acquire on `layer` is a guest-Vulkan frame only when it is the guest's
// dedicated layer and not the layer ANGLE's GLES path presents to. ANGLE over
// MoltenVK (ANGLE_DEFAULT_PLATFORM=vulkan) acquires through the same swizzle, and
// AngleEndFrame already counted that frame as Gles. Returns whether it was counted.
inline bool NoteVulkanAcquireAt(const void* layer, const void* guest_layer, const void* angle_layer,
                                uint64_t now_ns) {
    if (!layer || layer != guest_layer || layer == angle_layer) return false;
    NoteAt(Source::Vulkan, now_ns);
    return true;
}

inline bool NoteVulkanAcquire(const void* layer, const void* guest_layer, const void* angle_layer) {
    return NoteVulkanAcquireAt(layer, guest_layer, angle_layer, detail::NowNs());
}

}  // namespace frame_stats
}  // namespace macapk
