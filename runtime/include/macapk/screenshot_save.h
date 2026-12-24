// screenshot_save.h -- the file half of the View > Screenshot menu item.
//
// The menu item asks the running app for a capture through the permission-free
// self-capture protocol (self_capture.h: touch /tmp/macapk_capture_req_<pid>,
// wait for /tmp/macapk_capture_<pid>.done), then calls into here to pick the
// PNG the app wrote of its OWN frame, refuse a blank one, and save it under
// ~/Pictures/Droidmac. Nothing here touches CGWindowList / ScreenCaptureKit /
// screencapture, so macOS never shows a Screen Recording prompt.
//
// Kept free of AppKit (CoreFoundation + ImageIO + POSIX only) so a host test can
// compile it alone: runtime/test/screenshot/run.sh.
#pragma once

#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>
#include <sys/stat.h>
#include <unistd.h>

#include <cctype>
#include <cstdint>
#include <cstdio>
#include <ctime>
#include <string>
#include <vector>

namespace macapk {
namespace shot {

// Capture sources in the order a user would want them: `composite` is the one
// image of what is on screen; the per-layer sources are fallbacks.
inline const std::vector<const char*>& SourceOrder() {
    static const std::vector<const char*> order = {
        "composite", "layer", "layer2", "canvas", "dc", "gl"};
    return order;
}

inline std::string RequestPath(const std::string& tmpdir, int pid) {
    return tmpdir + "/macapk_capture_req_" + std::to_string(pid);
}
inline std::string DonePath(const std::string& tmpdir, int pid) {
    return tmpdir + "/macapk_capture_" + std::to_string(pid) + ".done";
}
inline std::string SourcePath(const std::string& tmpdir, int pid, const char* tag) {
    return tmpdir + "/macapk_capture_" + std::to_string(pid) + "_" + tag + ".png";
}

inline bool FileExists(const std::string& p) {
    struct stat st;
    return ::stat(p.c_str(), &st) == 0;
}

// ~/Pictures/Droidmac. An empty home yields an empty path (caller must refuse).
inline std::string ScreenshotDir(const std::string& home) {
    return home.empty() ? std::string() : home + "/Pictures/Droidmac";
}

inline std::string SanitizeName(const std::string& name) {
    std::string out;
    for (unsigned char c : name) {
        if (std::isalnum(c) || c == '-' || c == '_') out.push_back((char)c);
        else if (!out.empty() && out.back() != '-') out.push_back('-');
    }
    while (!out.empty() && out.back() == '-') out.pop_back();
    return out.empty() ? std::string("app") : out;
}

inline std::string FileName(const std::string& appName, time_t when) {
    struct tm tmv;
    localtime_r(&when, &tmv);
    char stamp[32];
    std::strftime(stamp, sizeof(stamp), "%Y%m%d-%H%M%S", &tmv);
    return "Droidmac-" + SanitizeName(appName) + "-" + stamp + ".png";
}

inline bool MakeDirs(const std::string& path) {
    if (path.empty()) return false;
    for (size_t i = 1; i <= path.size(); ++i) {
        if (i == path.size() || path[i] == '/') {
            const std::string part = path.substr(0, i);
            if (::mkdir(part.c_str(), 0755) != 0 && !FileExists(part)) return false;
        }
    }
    struct stat st;
    return ::stat(path.c_str(), &st) == 0 && S_ISDIR(st.st_mode);
}

// True when the PNG cannot be decoded or every pixel is one colour (an all-black
// readback of an undrawn framebuffer is the failure this guards against).
inline bool PngIsBlank(const std::string& path) {
    CFStringRef cfPath = CFStringCreateWithBytes(
        kCFAllocatorDefault, (const UInt8*)path.data(), (CFIndex)path.size(),
        kCFStringEncodingUTF8, false);
    if (!cfPath) return true;
    CFURLRef url = CFURLCreateWithFileSystemPath(kCFAllocatorDefault, cfPath,
                                                 kCFURLPOSIXPathStyle, false);
    CFRelease(cfPath);
    if (!url) return true;
    CGImageSourceRef src = CGImageSourceCreateWithURL(url, nullptr);
    CFRelease(url);
    if (!src) return true;
    CGImageRef img = CGImageSourceCreateImageAtIndex(src, 0, nullptr);
    CFRelease(src);
    if (!img) return true;
    const size_t w = CGImageGetWidth(img), h = CGImageGetHeight(img);
    if (w == 0 || h == 0 || w > 16384 || h > 16384) { CGImageRelease(img); return true; }
    std::vector<uint8_t> px(w * h * 4);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(
        px.data(), w, h, 8, w * 4, cs,
        (CGBitmapInfo)kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) { CGImageRelease(img); return true; }
    CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h), img);
    CGContextRelease(ctx);
    CGImageRelease(img);
    for (size_t i = 4; i + 3 < px.size(); i += 4) {
        if (px[i] != px[0] || px[i + 1] != px[1] || px[i + 2] != px[2]) return false;
    }
    return true;
}

// First non-blank source PNG, in SourceOrder(). Empty when none qualifies.
inline std::string PickSource(const std::string& tmpdir, int pid) {
    for (const char* tag : SourceOrder()) {
        const std::string p = SourcePath(tmpdir, pid, tag);
        if (FileExists(p) && !PngIsBlank(p)) return p;
    }
    return std::string();
}

// Remove the previous capture's files so a stale PNG is never saved as this one,
// then raise the request. Returns false when the request file cannot be created.
inline bool RequestCapture(const std::string& tmpdir, int pid) {
    ::unlink(DonePath(tmpdir, pid).c_str());
    for (const char* tag : SourceOrder()) ::unlink(SourcePath(tmpdir, pid, tag).c_str());
    FILE* f = std::fopen(RequestPath(tmpdir, pid).c_str(), "w");
    if (!f) return false;
    std::fclose(f);
    return true;
}

// Copy `srcPng` into `dir` as a fresh Droidmac-<app>-<time>.png (never
// overwriting). Refuses a blank or unreadable source. On success `*outPath` is
// the saved file.
inline bool SaveScreenshot(const std::string& srcPng, const std::string& dir,
                           const std::string& appName, time_t when,
                           std::string* outPath) {
    if (srcPng.empty() || dir.empty() || PngIsBlank(srcPng)) return false;
    if (!MakeDirs(dir)) return false;
    const std::string base = FileName(appName, when);
    std::string dest = dir + "/" + base;
    for (int n = 2; FileExists(dest) && n < 1000; ++n) {
        dest = dir + "/" + base.substr(0, base.size() - 4) + "-" + std::to_string(n) + ".png";
    }
    if (FileExists(dest)) return false;
    FILE* in = std::fopen(srcPng.c_str(), "rb");
    if (!in) return false;
    const std::string tmp = dest + ".part";
    FILE* out = std::fopen(tmp.c_str(), "wb");
    if (!out) { std::fclose(in); return false; }
    char buf[65536];
    size_t n;
    bool ok = true;
    while ((n = std::fread(buf, 1, sizeof(buf), in)) > 0) {
        if (std::fwrite(buf, 1, n, out) != n) { ok = false; break; }
    }
    if (std::ferror(in)) ok = false;
    std::fclose(in);
    if (std::fclose(out) != 0) ok = false;
    if (!ok || ::rename(tmp.c_str(), dest.c_str()) != 0) {
        ::unlink(tmp.c_str());
        return false;
    }
    if (outPath) *outPath = dest;
    return true;
}

}  // namespace shot
}  // namespace macapk
