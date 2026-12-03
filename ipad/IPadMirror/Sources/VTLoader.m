#import "VTLoader.h"
#import <dlfcn.h>

@implementation VTLoader {
    void *_handle;
}

+ (instancetype)sharedLoader {
    static VTLoader *loader;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        loader = [[VTLoader alloc] init];
    });
    return loader;
}

- (instancetype)init {
    self = [super init];
    if (!self) return nil;

    _handle = dlopen("/System/Library/Frameworks/VideoToolbox.framework/VideoToolbox", RTLD_LAZY | RTLD_LOCAL);
    if (!_handle) {
        // Một số build chỉ có binary trong dyld shared cache; dlopen theo đường framework vẫn resolve được.
        _handle = dlopen("VideoToolbox", RTLD_LAZY | RTLD_LOCAL);
    }
    if (!_handle) return self;

    _createSession = (VTDecompressionSessionCreateFn)dlsym(_handle, "VTDecompressionSessionCreate");
    _decodeFrame = (VTDecompressionSessionDecodeFrameFn)dlsym(_handle, "VTDecompressionSessionDecodeFrame");
    _invalidateSession = (VTDecompressionSessionInvalidateFn)dlsym(_handle, "VTDecompressionSessionInvalidate");
    return self;
}

- (BOOL)isAvailable {
    return _createSession && _decodeFrame && _invalidateSession;
}

@end
