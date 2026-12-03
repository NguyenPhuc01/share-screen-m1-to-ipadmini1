// Harness kiểm chứng logic phía iPad trên macOS:
// dùng đúng StreamReceiver.m và H264Renderer.m, nối tới host `DisplayProbe serve`.
// Build: ../build_test.sh   Chạy: ./receiver_test 60

#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import "StreamReceiver.h"
#import "H264Renderer.h"

@interface ReceiverProbe : NSObject <StreamReceiverDelegate>
@property (nonatomic) int connects;
@property (nonatomic) int configs;
@property (nonatomic) int keyframes;
@property (nonatomic) int frames;
@property (nonatomic) int failures;
@property (nonatomic, strong) H264Renderer *renderer;
@property (nonatomic, strong) AVSampleBufferDisplayLayer *layer;
@end

@implementation ReceiverProbe

- (void)streamReceiverDidConnect:(StreamReceiver *)receiver {
    self.connects++;
}

- (void)streamReceiver:(StreamReceiver *)receiver didReceiveSPS:(NSData *)sps pps:(NSData *)pps {
    self.configs++;
    [self.renderer setSPS:sps pps:pps];
}

- (void)streamReceiver:(StreamReceiver *)receiver
         didReceiveNAL:(NSData *)nal
              keyframe:(BOOL)keyframe
             ptsMicros:(int64_t)ptsMicros {
    self.frames++;
    if (keyframe) self.keyframes++;
    [self.renderer enqueueNAL:nal keyframe:keyframe ptsMicros:ptsMicros];
}

- (void)streamReceiver:(StreamReceiver *)receiver didFailWithMessage:(NSString *)message {
    self.failures++;
    NSLog(@"receiver lỗi: %@", message);
}

@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        int fps = argc > 1 ? atoi(argv[1]) : 60;
        NSTimeInterval seconds = 12;

        ReceiverProbe *probe = [[ReceiverProbe alloc] init];
        probe.layer = [AVSampleBufferDisplayLayer layer];
        probe.renderer = [[H264Renderer alloc] initWithLayer:probe.layer fps:fps];

        StreamReceiver *receiver = [[StreamReceiver alloc] init];
        receiver.delegate = probe;
        [receiver connectToHost:@"127.0.0.1" port:IPM_PORT fps:fps];

        // Chạy run loop để NSStream hoạt động, trong khoảng thời gian cố định.
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];

        NSLog(@"kết nối=%d config=%d keyframe=%d khung=%d lỗi=%d",
              probe.connects, probe.configs, probe.keyframes, probe.frames, probe.failures);
        NSLog(@"layer.status=%ld (0=unknown,1=rendering,2=failed) lỗi=%@",
              (long)probe.layer.status, probe.layer.error);

        [receiver disconnect];
    }
    return 0;
}
