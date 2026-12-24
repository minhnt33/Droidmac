// Host test for macapk/screenshot_save.h: blank refusal, source choice, saved file.
#include "macapk/screenshot_save.h"

#include <cstdlib>
#include <iostream>

using namespace macapk::shot;

static int failures = 0;
#define CHECK(c) do { if (!(c)) { std::cerr << "FAIL line " << __LINE__ << ": " #c "\n"; ++failures; } } while (0)

static bool WritePng(const std::string& path, int w, int h, bool noisy) {
    std::vector<uint8_t> px((size_t)w * h * 4, 0);
    for (int i = 0; i < w * h; ++i) {
        px[i * 4 + 3] = 255;
        if (noisy) { px[i * 4] = (uint8_t)(i * 7); px[i * 4 + 1] = (uint8_t)(i * 13); px[i * 4 + 2] = (uint8_t)(i * 3); }
    }
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(px.data(), w, h, 8, w * 4, cs,
        (CGBitmapInfo)kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CFStringRef p = CFStringCreateWithCString(nullptr, path.c_str(), kCFStringEncodingUTF8);
    CFURLRef url = CFURLCreateWithFileSystemPath(nullptr, p, kCFURLPOSIXPathStyle, false);
    CGImageDestinationRef dst = CGImageDestinationCreateWithURL(url, CFSTR("public.png"), 1, nullptr);
    CGImageDestinationAddImage(dst, img, nullptr);
    bool ok = CGImageDestinationFinalize(dst);
    CFRelease(dst); CFRelease(url); CFRelease(p);
    CGImageRelease(img); CGContextRelease(ctx); CGColorSpaceRelease(cs);
    return ok;
}

int main(int argc, char** argv) {
    if (argc < 2) { std::cerr << "usage: png <scratch dir>\n"; return 2; }
    const std::string root = argv[1];
    const int pid = 4242;

    CHECK(WritePng(root + "/black.png", 32, 32, false));
    CHECK(WritePng(root + "/noise.png", 32, 32, true));
    CHECK(PngIsBlank(root + "/black.png"));
    CHECK(!PngIsBlank(root + "/noise.png"));
    CHECK(PngIsBlank(root + "/missing.png"));

    CHECK(ScreenshotDir("/Users/x") == "/Users/x/Pictures/Droidmac");
    CHECK(ScreenshotDir("").empty());
    CHECK(SanitizeName("Crossy Road: 2!") == "Crossy-Road-2");
    CHECK(SanitizeName("///") == "app");
    CHECK(FileName("A b", 0).find("Droidmac-A-b-") == 0);

    CHECK(WritePng(SourcePath(root, pid, "gl"), 16, 16, true));
    CHECK(RequestCapture(root, pid));
    CHECK(!FileExists(SourcePath(root, pid, "gl")));
    CHECK(FileExists(RequestPath(root, pid)));

    CHECK(WritePng(SourcePath(root, pid, "composite"), 16, 16, false));
    CHECK(PickSource(root, pid).empty());
    CHECK(WritePng(SourcePath(root, pid, "canvas"), 16, 16, true));
    CHECK(PickSource(root, pid) == SourcePath(root, pid, "canvas"));

    const std::string dir = root + "/Pictures/Droidmac";
    std::string out, out2;
    CHECK(!SaveScreenshot(root + "/black.png", dir, "App", 1000, &out));
    CHECK(SaveScreenshot(root + "/noise.png", dir, "App", 1000, &out));
    CHECK(SaveScreenshot(root + "/noise.png", dir, "App", 1000, &out2));
    CHECK(out != out2 && FileExists(out) && FileExists(out2));
    CHECK(!out.empty() && out.compare(0, dir.size(), dir) == 0);
    CHECK(!PngIsBlank(out));
    struct stat a, b;
    CHECK(::stat(out.c_str(), &a) == 0 && ::stat((root + "/noise.png").c_str(), &b) == 0 && a.st_size == b.st_size);
    CHECK(!SaveScreenshot("", dir, "App", 1000, &out));
    CHECK(!SaveScreenshot(root + "/noise.png", "", "App", 1000, &out));

    if (failures) { std::cerr << failures << " failure(s)\n"; return 1; }
    std::cout << "screenshot_save: all checks passed\n";
    return 0;
}
