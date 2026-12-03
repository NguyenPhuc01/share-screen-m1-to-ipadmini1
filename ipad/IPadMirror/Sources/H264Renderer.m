#import "H264Renderer.h"
#import "MirrorView.h"
#import "H264Format.h"
#import "VTLoader.h"
#import <CoreMedia/CoreMedia.h>

@implementation H264Renderer {
    __weak MirrorView *_view;
    int _fps;
    CMVideoFormatDescriptionRef _format;
    VTDecompressionSessionRef _session;
    NSData *_sps;
    NSData *_pps;
    BOOL _waitingForKeyframe;
    BOOL _ready;
    BOOL _stopped;
    NSUInteger _notReadyCount;
    NSUInteger _skippedWaitingKeyframe;
    NSUInteger _failedCount;
    dispatch_queue_t _decodeQueue;
    // Số block đang chờ/đang decode — bỏ khung P khi quá tải để khỏi phình RAM/latency.
    NSUInteger _queued;
    NSUInteger _maxQueued;
}

- (NSUInteger)notReadyCount { return _notReadyCount; }
- (NSUInteger)skippedWaitingKeyframe { return _skippedWaitingKeyframe; }
- (NSUInteger)failedCount { return _failedCount; }

static void IPMDecompressionCallback(
    void *decompressionOutputRefCon,
    void *sourceFrameRefCon,
    OSStatus status,
    VTDecodeInfoFlags infoFlags,
    CVImageBufferRef imageBuffer,
    CMTime presentationTimeStamp,
    CMTime presentationDuration) {
    (void)sourceFrameRefCon;
    (void)infoFlags;
    (void)presentationTimeStamp;
    (void)presentationDuration;

    H264Renderer *renderer = (__bridge H264Renderer *)decompressionOutputRefCon;
    [renderer handleDecodedImage:imageBuffer status:status];
}

- (void)handleDecodedImage:(CVImageBufferRef)imageBuffer status:(OSStatus)status {
    if (_stopped) return;
    if (status != noErr || !imageBuffer) {
        _failedCount++;
        return;
    }

    MirrorView *view = _view;
    if (view) {
        [view enqueuePixelBuffer:(CVPixelBufferRef)imageBuffer];
        void (^cb)(void) = self.onFrameDisplayed;
        if (cb) {
            dispatch_async(dispatch_get_main_queue(), cb);
        }
    }
}

- (instancetype)initWithView:(MirrorView *)view fps:(int)fps {
    self = [super init];
    if (self) {
        _view = view;
        _fps = fps > 0 ? fps : 30;
        _waitingForKeyframe = YES;
        // 4 khung: đủ mượt khi decode lệch nhịp, vẫn bỏ được khi quá tải.
        _maxQueued = 4;
        _decodeQueue = dispatch_queue_create("ipm.decode", DISPATCH_QUEUE_SERIAL);
        BOOL glOK = [view setupGL];
        BOOL vtOK = [VTLoader sharedLoader].available;
        _ready = glOK && vtOK;
        NSString *line = [NSString stringWithFormat:@"%.3f renderer init gl=%d vt=%d\n",
                          CACurrentMediaTime(), (int)glOK, (int)vtOK];
        NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:@"/tmp/ipadmirror_debug.log"];
        if (h) {
            [h seekToEndOfFile];
            [h writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
            [h closeFile];
        } else {
            [line writeToFile:@"/tmp/ipadmirror_debug.log" atomically:NO encoding:NSUTF8StringEncoding error:nil];
        }
    }
    return self;
}

- (BOOL)isReady {
    return _ready;
}

- (void)dealloc {
    [self stop];
}

- (void)stop {
    _stopped = YES;
    if (_decodeQueue) {
        dispatch_sync(_decodeQueue, ^{
            [self destroySession];
            if (_format) {
                CFRelease(_format);
                _format = NULL;
            }
        });
    } else {
        [self destroySession];
        if (_format) {
            CFRelease(_format);
            _format = NULL;
        }
    }
}

- (void)destroySession {
    if (_session) {
        VTLoader *loader = [VTLoader sharedLoader];
        if (loader.invalidateSession) {
            loader.invalidateSession(_session);
        }
        CFRelease(_session);
        _session = NULL;
    }
    _queued = 0;
}

- (void)setSPS:(NSData *)sps pps:(NSData *)pps {
    if (!_ready || _stopped) return;
    NSData *spsCopy = [sps copy];
    NSData *ppsCopy = [pps copy];
    dispatch_async(_decodeQueue, ^{
        [self setSPSOnDecodeQueue:spsCopy pps:ppsCopy];
    });
}

- (void)setSPSOnDecodeQueue:(NSData *)sps pps:(NSData *)pps {
    if (_stopped) return;
    if (_format && [sps isEqualToData:_sps] && [pps isEqualToData:_pps]) return;

    [self destroySession];
    if (_format) {
        CFRelease(_format);
        _format = NULL;
    }

    _sps = sps;
    _pps = pps;
    _format = IPMCreateFormatDescriptionFromSPSPPS(sps, pps, 1024, 768);
    if (!_format) {
        _failedCount++;
        return;
    }

    VTLoader *loader = [VTLoader sharedLoader];
    VTDecompressionOutputCallbackRecord callback;
    callback.decompressionOutputCallback = IPMDecompressionCallback;
    callback.decompressionOutputRefCon = (__bridge void *)self;

    // BGRA ổn định trên iOS 6 VT+GL (NV12 texture cache từng cho màn hình trắng).
    NSArray *attrTries = @[
        @{
            (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA),
            (id)kCVPixelBufferOpenGLESCompatibilityKey: @YES,
            (id)kCVPixelBufferIOSurfacePropertiesKey: @{}
        },
        @{
            (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA),
            (id)kCVPixelBufferOpenGLESCompatibilityKey: @YES
        },
        @{
            (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
            (id)kCVPixelBufferOpenGLESCompatibilityKey: @YES
        }
    ];

    VTDecompressionSessionRef session = NULL;
    OSStatus status = -1;
    for (NSDictionary *attrs in attrTries) {
        status = loader.createSession(
            kCFAllocatorDefault,
            _format,
            NULL,
            (__bridge CFDictionaryRef)attrs,
            &callback,
            &session);
        if (status == noErr && session) break;
        session = NULL;
    }
    if (status != noErr || !session) {
        _failedCount++;
        NSString *line = [NSString stringWithFormat:@"vt create failed %d\n", (int)status];
        NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:@"/tmp/ipadmirror_debug.log"];
        if (!h) {
            [line writeToFile:@"/tmp/ipadmirror_debug.log" atomically:NO encoding:NSUTF8StringEncoding error:nil];
        } else {
            [h seekToEndOfFile];
            [h writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
            [h closeFile];
        }
        return;
    }

    {
        NSString *line = [NSString stringWithFormat:@"vt create ok status=%d\n", (int)status];
        NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:@"/tmp/ipadmirror_debug.log"];
        if (h) {
            [h seekToEndOfFile];
            [h writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
            [h closeFile];
        }
    }

    _session = session;
    _waitingForKeyframe = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        [self->_view flush];
    });
}

/// AVCC: nhận diện IDR (NAL type 5) phòng khi cờ keyframe phía Mac thiếu.
static BOOL IPMIsIDRNAL(NSData *nal) {
    const uint8_t *bytes = nal.bytes;
    NSUInteger length = nal.length;
    NSUInteger offset = 0;
    while (offset + 5 <= length) {
        uint32_t nalLen = ((uint32_t)bytes[offset] << 24) | ((uint32_t)bytes[offset + 1] << 16)
            | ((uint32_t)bytes[offset + 2] << 8) | (uint32_t)bytes[offset + 3];
        offset += 4;
        if (nalLen == 0 || offset + nalLen > length) break;
        if ((bytes[offset] & 0x1F) == 5) return YES;
        offset += nalLen;
    }
    return NO;
}

- (void)enqueueNAL:(NSData *)nal keyframe:(BOOL)keyframe ptsMicros:(int64_t)ptsMicros {
    if (!_ready || _stopped) return;
    BOOL isKey = keyframe || IPMIsIDRNAL(nal);

    @synchronized (self) {
        // Keyframe luôn xếp hàng. Khung P chỉ bỏ khi queue đầy — không khóa chờ key.
        if (!isKey && _queued >= _maxQueued) {
            _notReadyCount++;
            return;
        }
        _queued++;
    }

    NSData *nalCopy = [nal copy];
    dispatch_async(_decodeQueue, ^{
        [self enqueueNALOnDecodeQueue:nalCopy keyframe:isKey ptsMicros:ptsMicros];
        @synchronized (self) {
            if (self->_queued > 0) self->_queued--;
        }
    });
}

- (void)enqueueNALOnDecodeQueue:(NSData *)nal keyframe:(BOOL)keyframe ptsMicros:(int64_t)ptsMicros {
    if (_stopped || !_session || !_format) return;

    if (_waitingForKeyframe && !keyframe) {
        _skippedWaitingKeyframe++;
        return;
    }

    CMSampleBufferRef sample = [self makeSampleBuffer:nal ptsMicros:ptsMicros];
    if (!sample) return;

    CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sample, YES);
    if (attachments && CFArrayGetCount(attachments) > 0) {
        CFMutableDictionaryRef dict = (CFMutableDictionaryRef)CFArrayGetValueAtIndex(attachments, 0);
        if (!keyframe) {
            CFDictionarySetValue(dict, kCMSampleAttachmentKey_NotSync, kCFBooleanTrue);
        }
    }

    VTDecodeInfoFlags infoFlags = 0;
    OSStatus status = [VTLoader sharedLoader].decodeFrame(
        _session,
        sample,
        kVTDecodeFrame_EnableAsynchronousDecompression,
        NULL,
        &infoFlags);
    CFRelease(sample);

    if (status != noErr) {
        _failedCount++;
        // Mất sync → chờ keyframe.
        _waitingForKeyframe = YES;
        return;
    }
    if (keyframe) {
        _waitingForKeyframe = NO;
    }
}

- (void)resetStats {
    dispatch_async(_decodeQueue, ^{
        self->_notReadyCount = 0;
        self->_skippedWaitingKeyframe = 0;
        self->_failedCount = 0;
    });
}

- (CMSampleBufferRef)makeSampleBuffer:(NSData *)nal ptsMicros:(int64_t)ptsMicros {
    size_t length = nal.length;
    CMBlockBufferRef block = NULL;
    OSStatus status = CMBlockBufferCreateWithMemoryBlock(
        kCFAllocatorDefault, NULL, length, kCFAllocatorDefault, NULL, 0, length, 0, &block);
    if (status != kCMBlockBufferNoErr || !block) return NULL;

    status = CMBlockBufferReplaceDataBytes(nal.bytes, block, 0, length);
    if (status != kCMBlockBufferNoErr) {
        CFRelease(block);
        return NULL;
    }

    CMSampleTimingInfo timing;
    timing.duration = CMTimeMake(1, _fps);
    timing.presentationTimeStamp = CMTimeMake(ptsMicros, 1000000);
    timing.decodeTimeStamp = kCMTimeInvalid;

    size_t sampleSize = length;
    CMSampleBufferRef sample = NULL;
    status = CMSampleBufferCreate(
        kCFAllocatorDefault, block, true, NULL, NULL, _format, 1, 1, &timing, 1, &sampleSize, &sample);
    CFRelease(block);
    return status == noErr ? sample : NULL;
}

@end
