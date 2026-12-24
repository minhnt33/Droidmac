#import <Foundation/Foundation.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "photos_type_fallback.h"

static int Check(NSString* label, UTType* contentType, NSString* uti, NSString* filename) {
    UTType* contentPath = MacapkResourceTypeFrom(contentType, nil, nil);
    UTType* utiPath = MacapkResourceTypeFrom(nil, uti, nil);
    UTType* extensionPath = MacapkResourceTypeFrom(nil, nil, filename);
    BOOL ok = contentPath != nil && utiPath != nil && extensionPath != nil &&
        [contentPath.preferredFilenameExtension isEqualToString:utiPath.preferredFilenameExtension] &&
        [contentPath.preferredFilenameExtension isEqualToString:extensionPath.preferredFilenameExtension] &&
        [contentPath.preferredMIMEType isEqualToString:utiPath.preferredMIMEType] &&
        [contentPath.preferredMIMEType isEqualToString:extensionPath.preferredMIMEType];
    printf("%s %s\n", ok ? "PASS" : "FAIL", label.UTF8String);
    return ok ? 0 : 1;
}

int main(void) {
    int failures = 0;
    failures += Check(@"jpg", UTTypeJPEG, @"public.jpeg", @"IMG_1.JPG");
    failures += Check(@"png", UTTypePNG, @"public.png", @"IMG_1.PNG");
    failures += Check(@"heic", UTTypeHEIC, @"public.heic", @"IMG_1.HEIC");
    failures += Check(@"mov", UTTypeQuickTimeMovie, @"com.apple.quicktime-movie", @"IMG_1.MOV");
    BOOL nilOk = MacapkResourceTypeFrom(nil, nil, nil) == nil;
    printf("%s nil inputs\n", nilOk ? "PASS" : "FAIL");
    failures += nilOk ? 0 : 1;
    return failures == 0 ? 0 : 1;
}
