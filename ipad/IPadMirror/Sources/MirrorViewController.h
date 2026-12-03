#import <UIKit/UIKit.h>

/// Màn hình hiển thị luồng từ Mac, toàn màn hình. Chạm để thoát.
@interface MirrorViewController : UIViewController
- (instancetype)initWithHost:(NSString *)host port:(uint16_t)port fps:(int)fps;
/// USB/usbmux: lắng nghe, chờ Mac nối vào.
- (instancetype)initListeningOnPort:(uint16_t)port fps:(int)fps;
@end
