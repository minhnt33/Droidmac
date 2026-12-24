// screen_recorder.mm -- View > Start/Stop Recording. See include/macapk/screen_recorder.h.
//
// Self-capture frames in, H.264 .mov out. No window- or display-capture API is
// used, so there is no Screen Recording (TCC) prompt. ARC.

#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>

#include "macapk/screen_recorder.h"
#include "macapk/screenshot_save.h"

#include <atomic>
#include <chrono>
#include <cstdio>
#include <mutex>
#include <thread>

namespace macapk {
namespace rec {

namespace {

constexpr size_t kMaxDim = 8192;
constexpr CMTimeScale kTimescale = 600;

NSString* NS(const std::string& s) { return [NSString stringWithUTF8String:s.c_str()]; }

// Decode a PNG the app wrote of its own frame. Caller releases.
CGImageRef LoadImage(const std::string& path) {
    NSURL* url = [NSURL fileURLWithPath:NS(path)];
    if (!url) return nullptr;
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)url, nullptr);
    if (!src) return nullptr;
    CGImageRef img = CGImageSourceCreateImageAtIndex(src, 0, nullptr);
    CFRelease(src);
    return img;
}

}  // namespace

std::string FileName(const std::string& appName, time_t when) {
    const std::string png = shot::FileName(appName, when);
    return png.substr(0, png.size() - 4) + ".mov";
}

std::string UniquePath(const std::string& dir, const std::string& appName, time_t when) {
    if (dir.empty() || !shot::MakeDirs(dir)) return std::string();
    const std::string base = FileName(appName, when);
    std::string dest = dir + "/" + base;
    for (int n = 2; shot::FileExists(dest) && n < 1000; ++n) {
        dest = dir + "/" + base.substr(0, base.size() - 4) + "-" + std::to_string(n) + ".mov";
    }
    return shot::FileExists(dest) ? std::string() : dest;
}

// ---------------------------------------------------------------- Writer

struct Writer::Impl {
    AVAssetWriter* writer = nil;
    AVAssetWriterInput* input = nil;
    AVAssetWriterInputPixelBufferAdaptor* adaptor = nil;
    std::string path;
    size_t width = 0, height = 0;
    bool haveBase = false;
    double base = 0.0;
    CMTime last = kCMTimeInvalid;
    size_t frames = 0;
};

Writer::Writer() : impl_(new Impl) {}
Writer::~Writer() {
    if (impl_ && impl_->writer) Cancel();
}

bool Writer::IsOpen() const { return impl_->writer != nil; }
size_t Writer::Width() const { return impl_->width; }
size_t Writer::Height() const { return impl_->height; }

bool Writer::Open(const std::string& path, size_t width, size_t height) {
    if (impl_->writer || path.empty()) return false;
    width &= ~(size_t)1;
    height &= ~(size_t)1;
    if (width == 0 || height == 0 || width > kMaxDim || height > kMaxDim) return false;
    NSURL* url = [NSURL fileURLWithPath:NS(path)];
    if (!url) return false;
    [[NSFileManager defaultManager] removeItemAtURL:url error:nil];
    NSError* err = nil;
    AVAssetWriter* w = [AVAssetWriter assetWriterWithURL:url
                                                fileType:AVFileTypeQuickTimeMovie
                                                   error:&err];
    if (!w) {
        std::fprintf(stderr, "[W] recording: cannot create writer: %s\n",
                     err ? [[err localizedDescription] UTF8String] : "unknown");
        return false;
    }
    const long bitrate = (long)std::max<size_t>(1000000, width * height * 3);
    NSDictionary* settings = @{
        AVVideoCodecKey : AVVideoCodecTypeH264,
        AVVideoWidthKey : @(width),
        AVVideoHeightKey : @(height),
        AVVideoCompressionPropertiesKey : @{
            AVVideoAverageBitRateKey : @(bitrate),
            AVVideoProfileLevelKey : AVVideoProfileLevelH264HighAutoLevel,
            AVVideoMaxKeyFrameIntervalKey : @30,
        },
    };
    AVAssetWriterInput* in = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo
                                                                 outputSettings:settings];
    in.expectsMediaDataInRealTime = YES;
    NSDictionary* attrs = @{
        (id)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_32BGRA),
        (id)kCVPixelBufferWidthKey : @(width),
        (id)kCVPixelBufferHeightKey : @(height),
    };
    AVAssetWriterInputPixelBufferAdaptor* ad =
        [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:in
                                                                          sourcePixelBufferAttributes:attrs];
    if (![w canAddInput:in]) return false;
    [w addInput:in];
    if (![w startWriting]) {
        std::fprintf(stderr, "[W] recording: startWriting failed: %s\n",
                     [[[w error] localizedDescription] UTF8String]);
        return false;
    }
    [w startSessionAtSourceTime:kCMTimeZero];
    impl_->writer = w;
    impl_->input = in;
    impl_->adaptor = ad;
    impl_->path = path;
    impl_->width = width;
    impl_->height = height;
    impl_->haveBase = false;
    impl_->last = kCMTimeInvalid;
    impl_->frames = 0;
    return true;
}

bool Writer::Append(CGImageRef image, double seconds) {
    Impl& s = *impl_;
    if (!s.writer || !image || s.writer.status != AVAssetWriterStatusWriting) return false;
    if (!s.haveBase) { s.base = seconds; s.haveBase = true; }
    CMTime pts = CMTimeMakeWithSeconds(std::max(0.0, seconds - s.base), kTimescale);
    if (CMTIME_IS_VALID(s.last) && CMTimeCompare(pts, s.last) <= 0) {
        pts = CMTimeAdd(s.last, CMTimeMake(1, kTimescale));
    }
    for (int i = 0; i < 400 && !s.input.readyForMoreMediaData; ++i) {
        std::this_thread::sleep_for(std::chrono::milliseconds(5));
    }
    if (!s.input.readyForMoreMediaData || !s.adaptor.pixelBufferPool) return false;

    CVPixelBufferRef pb = nullptr;
    if (CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, s.adaptor.pixelBufferPool, &pb) !=
            kCVReturnSuccess || !pb) {
        return false;
    }
    CVPixelBufferLockBaseAddress(pb, 0);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(
        CVPixelBufferGetBaseAddress(pb), CVPixelBufferGetWidth(pb), CVPixelBufferGetHeight(pb), 8,
        CVPixelBufferGetBytesPerRow(pb), cs,
        (CGBitmapInfo)kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(cs);
    bool ok = false;
    if (ctx) {
        const CGRect r = CGRectMake(0, 0, (CGFloat)s.width, (CGFloat)s.height);
        CGContextSetRGBFillColor(ctx, 0, 0, 0, 1);
        CGContextFillRect(ctx, r);
        CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
        CGContextDrawImage(ctx, r, image);
        CGContextRelease(ctx);
        ok = true;
    }
    CVPixelBufferUnlockBaseAddress(pb, 0);
    if (ok) ok = [s.adaptor appendPixelBuffer:pb withPresentationTime:pts];
    CVPixelBufferRelease(pb);
    if (!ok) {
        std::fprintf(stderr, "[W] recording: append failed: %s\n",
                     s.writer.error ? [[s.writer.error localizedDescription] UTF8String] : "no frame");
        return false;
    }
    s.last = pts;
    ++s.frames;
    return true;
}

bool Writer::Finish(double tailSeconds) {
    Impl& s = *impl_;
    if (!s.writer) return false;
    if (s.frames == 0 || s.writer.status != AVAssetWriterStatusWriting) {
        Cancel();
        return false;
    }
    const CMTime end = CMTimeAdd(s.last, CMTimeMakeWithSeconds(std::max(0.0, tailSeconds), kTimescale));
    [s.writer endSessionAtSourceTime:end];
    [s.input markAsFinished];
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    AVAssetWriter* w = s.writer;
    [w finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(sem); }];
    const bool waited =
        dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC)) == 0;
    const bool ok = waited && w.status == AVAssetWriterStatusCompleted;
    if (!ok) {
        std::fprintf(stderr, "[W] recording: finalising failed: %s\n",
                     w.error ? [[w.error localizedDescription] UTF8String] : "timed out");
        ::unlink(s.path.c_str());
    }
    s.writer = nil;
    s.input = nil;
    s.adaptor = nil;
    return ok;
}

void Writer::Cancel() {
    Impl& s = *impl_;
    if (!s.writer) return;
    if (s.writer.status == AVAssetWriterStatusWriting) [s.writer cancelWriting];
    ::unlink(s.path.c_str());
    s.writer = nil;
    s.input = nil;
    s.adaptor = nil;
}

// --------------------------------------------------------------- Session

struct Session::Impl {
    std::thread worker;
    std::atomic<bool> running{false};
    std::atomic<bool> stop{false};
    std::function<void(const std::string&)> done;
    // Guards done/lastSaved against the worker finishing while Stop() runs.
    std::mutex m;
    // Path of a session that ended itself, kept until the next Stop() reports it.
    std::string lastSaved;
    std::atomic<int> appendLimit{-1};
};

Session::Session() : impl_(new Impl) {}
Session::~Session() {
    impl_->stop = true;
    if (impl_->worker.joinable()) impl_->worker.join();
}

bool Session::Active() const { return impl_->running.load(); }

bool Session::Start(const std::string& tmpdir, int pid, const std::string& dir,
                    const std::string& appName, double intervalSeconds) {
    Impl* s = impl_.get();
    if (s->running.load()) return false;
    if (s->worker.joinable()) s->worker.join();
    const std::string path = UniquePath(dir, appName, std::time(nullptr));
    if (path.empty() || !(intervalSeconds > 0.0)) return false;
    {
        std::lock_guard<std::mutex> lock(s->m);
        s->lastSaved.clear();
        s->done = nullptr;
    }
    s->stop = false;
    s->running = true;
    s->worker = std::thread([s, tmpdir, pid, path, intervalSeconds] {
        using Clock = std::chrono::steady_clock;
        const auto start = Clock::now();
        auto since = [&](Clock::time_point t) {
            return std::chrono::duration<double>(t - start).count();
        };
        auto sleepUntil = [&](Clock::time_point t) {
            while (!s->stop.load() && Clock::now() < t) {
                std::this_thread::sleep_for(std::chrono::milliseconds(15));
            }
        };
        Writer writer;
        CGImageRef held = nullptr;
        int failures = 0;
        int appended = 0;
        while (!s->stop.load() && failures < 5) {
            const auto tick = Clock::now();
            std::string src;
            if (shot::RequestCapture(tmpdir, pid)) {
                const auto limit = tick + std::chrono::milliseconds(1500);
                while (!s->stop.load() && Clock::now() < limit &&
                       !shot::FileExists(shot::DonePath(tmpdir, pid))) {
                    std::this_thread::sleep_for(std::chrono::milliseconds(15));
                }
                if (shot::FileExists(shot::DonePath(tmpdir, pid))) src = shot::PickSource(tmpdir, pid);
            }
            CGImageRef img = src.empty() ? nullptr : LoadImage(src);
            if (img) {
                if (held) CGImageRelease(held);
                held = img;
            }
            if (held) {
                if (!writer.IsOpen() &&
                    !writer.Open(path, CGImageGetWidth(held), CGImageGetHeight(held))) {
                    ++failures;
                } else if ((s->appendLimit.load() < 0 || appended < s->appendLimit.load()) &&
                           writer.Append(held, since(Clock::now()))) {
                    failures = 0;
                    ++appended;
                } else {
                    ++failures;
                }
            }
            sleepUntil(tick + std::chrono::duration_cast<Clock::duration>(
                                  std::chrono::duration<double>(intervalSeconds)));
        }
        if (held) CGImageRelease(held);
        std::string saved;
        if (writer.IsOpen() && writer.Finish(intervalSeconds)) saved = path;
        ::unlink(shot::RequestPath(tmpdir, pid).c_str());
        std::function<void(const std::string&)> cb;
        {
            std::lock_guard<std::mutex> lock(s->m);
            cb = std::move(s->done);
            s->done = nullptr;
            if (!cb) s->lastSaved = saved;
            s->running = false;
        }
        if (cb) cb(saved);
    });
    return true;
}

void Session::Stop(std::function<void(const std::string&)> done) {
    std::string saved;
    {
        std::lock_guard<std::mutex> lock(impl_->m);
        if (impl_->running.load()) {
            impl_->done = std::move(done);
            impl_->stop = true;
            return;
        }
        saved.swap(impl_->lastSaved);
    }
    if (done) done(saved);
}

void Session::FailAppendsAfterForTest(int frames) { impl_->appendLimit = frames; }

}  // namespace rec
}  // namespace macapk
