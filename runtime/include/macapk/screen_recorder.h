// screen_recorder.h -- the View > Start/Stop Recording menu item's engine.
//
// Frames come from the app's OWN presented frame through the permission-free
// self-capture protocol (self_capture.h, the same one View > Screenshot uses):
// raise /tmp/macapk_capture_req_<pid>, wait for the .done marker, read the PNG the
// app wrote. No window- or display-capture API is used, so macOS never shows a
// Screen Recording prompt. The frames are encoded to H.264
// in a QuickTime .mov by AVAssetWriter and saved under ~/Pictures/Droidmac.
//
// The header is free of AppKit and Objective-C so a host test can include it:
// runtime/test/recording/run.sh. The implementation is src/screen_recorder.mm.
#pragma once

#include <ctime>
#include <functional>
#include <memory>
#include <string>

#include <CoreGraphics/CoreGraphics.h>

namespace macapk {
namespace rec {

// Droidmac-<app>-<time>.mov, same naming scheme as the screenshots.
std::string FileName(const std::string& appName, time_t when);

// A path under `dir` that does not exist yet (adds -2, -3 ... on a clash). Empty
// when `dir` cannot be created.
std::string UniquePath(const std::string& dir, const std::string& appName, time_t when);

// H.264 .mov writer over AVAssetWriter. Not thread-safe; one owner at a time.
class Writer {
public:
    Writer();
    ~Writer();
    Writer(const Writer&) = delete;
    Writer& operator=(const Writer&) = delete;

    // Opens `path` for a width x height video. Odd sizes are rounded down to even
    // (H.264 needs it); a zero or oversize (> 8192) dimension is refused.
    bool Open(const std::string& path, size_t width, size_t height);
    bool IsOpen() const;
    size_t Width() const;
    size_t Height() const;

    // Appends `image` (scaled to the output size) at `seconds` from the start of
    // the recording. Timestamps are forced strictly increasing. False on failure.
    bool Append(CGImageRef image, double seconds);

    // Ends the clip `tailSeconds` after the last frame and finalises the file.
    // True when the file is complete and playable.
    bool Finish(double tailSeconds);

    // Abandons the clip and removes the partial file.
    void Cancel();

private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};

// One recording: a worker thread that requests a self-capture every `interval`
// seconds and feeds the writer. When the app does not present a new frame in time
// (a still screen), the previous frame is repeated so the clip never stalls below
// one frame per second.
class Session {
public:
    Session();
    ~Session();
    Session(const Session&) = delete;
    Session& operator=(const Session&) = delete;

    // False when already running, or the output cannot be created.
    bool Start(const std::string& tmpdir, int pid, const std::string& dir,
               const std::string& appName, double intervalSeconds = 0.5);
    bool Active() const;

    // Ends the recording. `done` runs on the worker thread with the saved path, or
    // an empty string when no frame was ever captured. Returns at once. When the
    // session already ended itself (repeated write failures), `done` runs at once
    // with the path it saved, once; later calls get an empty string.
    void Stop(std::function<void(const std::string& savedPath)> done);

    // Test seam: after `frames` appended frames every further Append counts as a
    // failure, so the session ends itself. Negative (default) disables it.
    void FailAppendsAfterForTest(int frames);

private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};

}  // namespace rec
}  // namespace macapk
