#import <UIKit/UIKit.h>
#import <CoreVideo/CoreVideo.h>

/// View OpenGL ES hiển thị khung NV12. Chỉ giữ frame mới nhất, vẽ theo CADisplayLink.
@interface MirrorView : UIView
- (BOOL)setupGL;
/// Thread-safe: chỉ giữ pixel buffer mới nhất (frame cũ bị bỏ).
- (void)enqueuePixelBuffer:(CVPixelBufferRef)pixelBuffer;
- (void)flush;
@end
