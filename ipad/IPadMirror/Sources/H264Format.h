#import <CoreMedia/CoreMedia.h>
#import <Foundation/Foundation.h>

/// Tạo CMVideoFormatDescription từ SPS/PPS (avcC) — dùng được trên iOS 6.
CMVideoFormatDescriptionRef IPMCreateFormatDescriptionFromSPSPPS(NSData *sps, NSData *pps, int fallbackWidth, int fallbackHeight);
