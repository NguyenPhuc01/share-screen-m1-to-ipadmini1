#import "VTPrivate.h"

@interface VTLoader : NSObject
@property (nonatomic, readonly, getter=isAvailable) BOOL available;
@property (nonatomic, readonly) VTDecompressionSessionCreateFn createSession;
@property (nonatomic, readonly) VTDecompressionSessionDecodeFrameFn decodeFrame;
@property (nonatomic, readonly) VTDecompressionSessionInvalidateFn invalidateSession;

+ (instancetype)sharedLoader;
@end
