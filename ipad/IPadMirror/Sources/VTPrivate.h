// Khai báo tối thiểu VideoToolbox cho iOS 6 (framework private; public từ iOS 8).
// Không link VideoToolbox — resolve bằng dlopen/dlsym lúc chạy.
#ifndef IPM_VT_PRIVATE_H
#define IPM_VT_PRIVATE_H

#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>

typedef struct OpaqueVTDecompressionSession *VTDecompressionSessionRef;
typedef UInt32 VTDecodeFrameFlags;
typedef UInt32 VTDecodeInfoFlags;

enum {
    kVTInvalidSessionErr = -12903,
    kVTDecodeFrame_EnableAsynchronousDecompression = 1u << 0,
};

typedef void (*VTDecompressionOutputCallback)(
    void *decompressionOutputRefCon,
    void *sourceFrameRefCon,
    OSStatus status,
    VTDecodeInfoFlags infoFlags,
    CVImageBufferRef imageBuffer,
    CMTime presentationTimeStamp,
    CMTime presentationDuration);

// Đúng 2 field — không có version. Thêm field sẽ lệch ABI trên iOS 6 và crash.
typedef struct {
    VTDecompressionOutputCallback decompressionOutputCallback;
    void *decompressionOutputRefCon;
} VTDecompressionOutputCallbackRecord;

typedef OSStatus (*VTDecompressionSessionCreateFn)(
    CFAllocatorRef allocator,
    CMVideoFormatDescriptionRef videoFormatDescription,
    CFDictionaryRef videoDecoderSpecification,
    CFDictionaryRef destinationImageBufferAttributes,
    const VTDecompressionOutputCallbackRecord *outputCallback,
    VTDecompressionSessionRef *decompressionSessionOut);

typedef OSStatus (*VTDecompressionSessionDecodeFrameFn)(
    VTDecompressionSessionRef session,
    CMSampleBufferRef sampleBuffer,
    VTDecodeFrameFlags decodeFlags,
    void *sourceFrameRefCon,
    VTDecodeInfoFlags *infoFlagsOut);

typedef void (*VTDecompressionSessionInvalidateFn)(VTDecompressionSessionRef session);

#endif
