#import <Foundation/Foundation.h>

// Giao thức khớp với mac/DisplayProbe/Sources/DisplayProbe/StreamProtocol.swift
#define IPM_PORT 7373
#define IPM_BONJOUR_TYPE @"_ipadmirror._tcp."

@class StreamReceiver;

@protocol StreamReceiverDelegate <NSObject>
- (void)streamReceiverDidConnect:(StreamReceiver *)receiver;
- (void)streamReceiver:(StreamReceiver *)receiver
    didReceiveSPS:(NSData *)sps
              pps:(NSData *)pps;
- (void)streamReceiver:(StreamReceiver *)receiver
      didReceiveNAL:(NSData *)nal
           keyframe:(BOOL)keyframe
          ptsMicros:(int64_t)ptsMicros;
- (void)streamReceiver:(StreamReceiver *)receiver didFailWithMessage:(NSString *)message;
@end

/// Nhận luồng H.264: hoặc kết nối tới Mac (Wi‑Fi), hoặc lắng nghe để Mac nối qua USB/usbmux.
@interface StreamReceiver : NSObject <NSStreamDelegate>
@property (nonatomic, weak) id<StreamReceiverDelegate> delegate;

- (void)connectToHost:(NSString *)host port:(uint16_t)port fps:(int)fps;
/// USB thật: iPad listen, Mac + iproxy nối vào — không qua Wi‑Fi/SSH.
- (void)listenOnPort:(uint16_t)port fps:(int)fps;
- (void)disconnect;
@end
