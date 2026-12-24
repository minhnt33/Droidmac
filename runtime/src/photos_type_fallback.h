#ifndef MACAPK_PHOTOS_TYPE_FALLBACK_H
#define MACAPK_PHOTOS_TYPE_FALLBACK_H

#import <Foundation/Foundation.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static inline UTType* MacapkResourceTypeFrom(UTType* contentTypeOrNil,
                                             NSString* uti,
                                             NSString* originalFilename) {
    if (contentTypeOrNil != nil) return contentTypeOrNil;
    if (uti.length > 0) {
        UTType* type = [UTType typeWithIdentifier:uti];
        if (type != nil) return type;
    }
    NSString* extension = originalFilename.pathExtension;
    return extension.length > 0 ? [UTType typeWithFilenameExtension:extension] : nil;
}

#endif
