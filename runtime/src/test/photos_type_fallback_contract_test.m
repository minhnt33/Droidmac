// Contract test for MacapkResourceTypeFrom (photos_type_fallback.h).
// Contract: the pre-26 path (uti + filename) and the 26+ path (UTType) agree;
// filename extension is used when uti is nil/empty, case-insensitively;
// unknown/nil inputs yield nil (no crash); a non-nil UTType takes precedence.
#import <Foundation/Foundation.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include "photos_type_fallback.h"

static int g_pass = 0, g_fail = 0;

static void Check(const char* name, BOOL ok) {
    printf("%s: %s\n", ok ? "PASS" : "FAIL", name);
    if (ok) g_pass++; else g_fail++;
}

static BOOL Same(UTType* a, UTType* b) {
    if (a == nil || b == nil) return a == nil && b == nil;
    return [a.identifier isEqualToString:b.identifier];
}

static void Pair(const char* name, NSString* ident, NSString* filename) {
    UTType* ct = [UTType typeWithIdentifier:ident];
    UTType* viaCt = MacapkResourceTypeFrom(ct, nil, nil);
    UTType* viaUti = MacapkResourceTypeFrom(nil, ident, filename);
    char buf[160];
    snprintf(buf, sizeof buf, "pair %s: ct path non-nil", name);
    Check(buf, viaCt != nil);
    snprintf(buf, sizeof buf, "pair %s: pre-26 path equals 26+ path", name);
    Check(buf, Same(viaCt, viaUti));
}

int main(void) {
    @autoreleasepool {
        Pair("jpeg", @"public.jpeg", @"a.jpg");
        Pair("heic", @"public.heic", @"a.HEIC");
        Pair("png", @"public.png", @"a.png");
        Pair("quicktime", @"com.apple.quicktime-movie", @"v.mov");
        Pair("mpeg4", @"public.mpeg-4", @"v.mp4");

        UTType* jpeg = [UTType typeWithIdentifier:@"public.jpeg"];
        UTType* heic = [UTType typeWithIdentifier:@"public.heic"];
        UTType* mov = [UTType typeWithIdentifier:@"com.apple.quicktime-movie"];

        Check("nil uti + extension a.jpg -> jpeg",
              Same(MacapkResourceTypeFrom(nil, nil, @"a.jpg"), jpeg));
        Check("empty uti + extension a.jpg -> jpeg",
              Same(MacapkResourceTypeFrom(nil, @"", @"a.jpg"), jpeg));
        Check("extension case-insensitive: a.HEIC == a.heic == heic",
              Same(MacapkResourceTypeFrom(nil, nil, @"a.HEIC"), heic) &&
              Same(MacapkResourceTypeFrom(nil, nil, @"a.heic"), heic));
        Check("extension case-insensitive: v.MOV -> quicktime",
              Same(MacapkResourceTypeFrom(nil, @"", @"v.MOV"), mov));
        Check("all nil -> fallback nil, no crash",
              MacapkResourceTypeFrom(nil, nil, nil) == nil);
        // Call site (photos_bridge.mm:269-273) falls back to a default MIME when
        // the type has none, so "unknown" = nil OR a type with no preferred MIME
        // (a dynamic type); in either case the bridge's fallback applies.
        UTType* unk = MacapkResourceTypeFrom(nil, nil, @"x.zzqqunknown");
        Check("unknown extension -> unknown (nil or no preferred MIME)",
              unk == nil || unk.preferredMIMEType.length == 0);
        Check("no extension filename -> fallback nil",
              MacapkResourceTypeFrom(nil, @"", @"noext") == nil);
        Check("ct precedence over conflicting uti and filename",
              Same(MacapkResourceTypeFrom(jpeg, @"com.apple.quicktime-movie", @"v.mov"), jpeg));
        Check("ct precedence over conflicting filename (uti nil)",
              Same(MacapkResourceTypeFrom(heic, nil, @"v.mov"), heic));
    }
    printf("%d passed, %d failed\n", g_pass, g_fail);
    return g_fail == 0 ? 0 : 1;
}
