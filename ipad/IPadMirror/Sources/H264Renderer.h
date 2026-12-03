#import <Foundation/Foundation.h>

@class MirrorView;

/// Giải mã H.264 bằng VideoToolbox (HW) và vẽ lên MirrorView.
@interface H264Renderer : NSObject

@property (nonatomic, readonly) NSUInteger notReadyCount;
@property (nonatomic, readonly) NSUInteger skippedWaitingKeyframe;
@property (nonatomic, readonly) NSUInteger failedCount;
@property (nonatomic, readonly, getter=isReady) BOOL ready;

@property (nonatomic, copy) void (^onFrameDisplayed)(void);

- (instancetype)initWithView:(MirrorView *)view fps:(int)fps;
- (void)setSPS:(NSData *)sps pps:(NSData *)pps;
- (void)enqueueNAL:(NSData *)nal keyframe:(BOOL)keyframe ptsMicros:(int64_t)ptsMicros;
- (void)resetStats;
@end
