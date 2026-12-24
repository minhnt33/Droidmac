// P4-RECORDING host gate: write a 5 s synthetic recording through the real
// Writer, then read it back with AVFoundation. argv[1] = scratch dir.
#import <AVFoundation/AVFoundation.h>
#import <Foundation/Foundation.h>

#include "macapk/screen_recorder.h"
#include "macapk/screenshot_save.h"

#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <thread>
#include <vector>
#import <ImageIO/ImageIO.h>

static CGImageRef MakeFrame(size_t w, size_t h, int n) {
    std::vector<uint8_t> px(w * h * 4);
    for (size_t y = 0; y < h; ++y)
        for (size_t x = 0; x < w; ++x) {
            uint8_t* p = &px[(y * w + x) * 4];
            p[0] = (uint8_t)((x + n * 17) & 0xff);
            p[1] = (uint8_t)((y + n * 29) & 0xff);
            p[2] = (uint8_t)(n * 40);
            p[3] = 255;
        }
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(
        px.data(), w, h, 8, w * 4, cs,
        (CGBitmapInfo)kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return img;
}

#define CHECK(c, ...)                                  \
    do {                                               \
        if (!(c)) {                                    \
            std::fprintf(stderr, "FAIL: " __VA_ARGS__); \
            std::fprintf(stderr, "\n");                \
            return 1;                                  \
        }                                              \
    } while (0)

static bool WritePng(CGImageRef img, const std::string& path) {
    NSURL* url = [NSURL fileURLWithPath:@(path.c_str())];
    CGImageDestinationRef d = CGImageDestinationCreateWithURL(
        (__bridge CFURLRef)url, CFSTR("public.png"), 1, nullptr);
    if (!d) return false;
    CGImageDestinationAddImage(d, img, nullptr);
    const bool ok = CGImageDestinationFinalize(d);
    CFRelease(d);
    return ok;
}

int main(int argc, char** argv) {
    @autoreleasepool {
        CHECK(argc == 2, "usage: record <dir>");
        const std::string dir = argv[1];
        const std::string path = macapk::rec::UniquePath(dir, "Test App!", time(nullptr));
        CHECK(!path.empty() && path.size() > 4 && path.substr(path.size() - 4) == ".mov",
              "unique path: %s", path.c_str());
        CHECK(path.find("Droidmac-Test-App-") != std::string::npos, "file name: %s", path.c_str());

        macapk::rec::Writer w;
        CHECK(!w.Open(path, 0, 100), "zero width must be refused");
        CHECK(!w.Open(path, 99999, 100), "oversize must be refused");
        CHECK(w.Open(path, 321, 241), "open");
        CHECK(w.Width() == 320 && w.Height() == 240, "odd size rounded to even");
        // 5 s at 2 fps = 10 frames, exercising the non-realtime path of Append.
        CGImageRef imgs[3];
        for (int i = 0; i < 3; ++i) imgs[i] = MakeFrame(320, 240, i);
        for (int i = 0; i < 10; ++i) CHECK(w.Append(imgs[i % 3], i * 0.5), "append %d", i);
        // A timestamp that does not advance must still be accepted and ordered.
        CHECK(w.Append(imgs[0], 4.5), "repeated timestamp");
        for (int i = 0; i < 3; ++i) CGImageRelease(imgs[i]);
        CHECK(w.Finish(0.5), "finish");
        CHECK(!w.IsOpen(), "closed after finish");

        AVURLAsset* asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:@(path.c_str())]
                                                options:nil];
        NSArray<AVAssetTrack*>* tracks = [asset tracksWithMediaType:AVMediaTypeVideo];
        CHECK(tracks.count == 1, "one video track, got %lu", (unsigned long)tracks.count);
        AVAssetTrack* t = tracks[0];
        const double dur = CMTimeGetSeconds(asset.duration);
        CHECK(dur > 4.5 && dur < 6.0, "duration %.2f", dur);
        CHECK(asset.playable, "playable");

        CMFormatDescriptionRef fd = (__bridge CMFormatDescriptionRef)t.formatDescriptions.firstObject;
        CHECK(fd && CMFormatDescriptionGetMediaSubType(fd) == kCMVideoCodecType_H264, "codec is H.264");
        CHECK((int)t.naturalSize.width == 320 && (int)t.naturalSize.height == 240, "size %.0fx%.0f",
              t.naturalSize.width, t.naturalSize.height);

        NSError* err = nil;
        AVAssetReader* rd = [AVAssetReader assetReaderWithAsset:asset error:&err];
        CHECK(rd, "reader: %s", err ? [[err description] UTF8String] : "?");
        AVAssetReaderTrackOutput* out = [AVAssetReaderTrackOutput
            assetReaderTrackOutputWithTrack:t
                             outputSettings:@{(id)kCVPixelBufferPixelFormatTypeKey :
                                                  @(kCVPixelFormatType_32BGRA)}];
        [rd addOutput:out];
        CHECK([rd startReading], "startReading");
        int frames = 0;
        while (CMSampleBufferRef sb = [out copyNextSampleBuffer]) {
            ++frames;
            CFRelease(sb);
        }
        const double need = 1.0 * 5.0;
        CHECK(frames >= need, "frames %d < 1 fps x 5 s", frames);
        std::printf("recording ok: %d frames, %.2f s, H.264, %s\n", frames, dur,
                    path.c_str());

        // A writer with no frames must not leave a file behind.
        const std::string empty = dir + "/empty.mov";
        macapk::rec::Writer e;
        CHECK(e.Open(empty, 64, 64), "open empty");
        CHECK(!e.Finish(0.0), "finish with no frames must fail");
        CHECK(!macapk::shot::FileExists(empty), "no partial file");

        // A session that ends itself (repeated write failures) keeps its saved
        // file, and a later Stop reports that path instead of "nothing saved".
        const std::string tmp = dir + "/selfend";
        CHECK(macapk::shot::MakeDirs(tmp), "mkdir selfend");
        const int pid = 424242;
        CGImageRef frame = MakeFrame(160, 120, 1);
        const std::string png = tmp + "/frame.png";
        CHECK(WritePng(frame, png), "write frame png");
        CGImageRelease(frame);
        std::atomic<bool> stopResponder{false};
        std::thread responder([&] {
            while (!stopResponder.load()) {
                if (macapk::shot::FileExists(macapk::shot::RequestPath(tmp, pid))) {
                    ::unlink(macapk::shot::RequestPath(tmp, pid).c_str());
                    NSData* d = [NSData dataWithContentsOfFile:@(png.c_str())];
                    [d writeToFile:@(macapk::shot::SourcePath(tmp, pid, "composite").c_str())
                        atomically:YES];
                    FILE* f = std::fopen(macapk::shot::DonePath(tmp, pid).c_str(), "w");
                    if (f) std::fclose(f);
                }
                std::this_thread::sleep_for(std::chrono::milliseconds(5));
            }
        });
        std::string reported = "unset";
        bool ended = false;
        {
            macapk::rec::Session sess;
            sess.FailAppendsAfterForTest(3);
            CHECK(sess.Start(tmp, pid, tmp + "/out", "SelfEnd", 0.05), "session start");
            for (int i = 0; i < 1000 && sess.Active(); ++i)
                std::this_thread::sleep_for(std::chrono::milliseconds(10));
            ended = !sess.Active();
            if (ended) {
                sess.Stop([&](const std::string& p) { reported = p; });
            }
            std::string again = "unset";
            if (ended) sess.Stop([&](const std::string& p) { again = p; });
            stopResponder = true;
            responder.join();
            CHECK(ended, "session did not end itself");
            CHECK(!reported.empty() && reported != "unset", "Stop after self-end reported nothing");
            CHECK(macapk::shot::FileExists(reported), "reported path missing: %s", reported.c_str());
            CHECK(again.empty(), "saved path must be reported once, got %s", again.c_str());
        }
        std::printf("self-ended session reports %s\n", reported.c_str());
    }
    return 0;
}
