#import <Foundation/Foundation.h>

/// Tìm Mac đang quảng bá dịch vụ Bonjour `_ipadmirror._tcp`.
@interface HostFinder : NSObject
/// Gọi khi tìm được một Mac, với tên máy và địa chỉ IPv4.
@property (nonatomic, copy) void (^onFound)(NSString *name, NSString *ipAddress);

- (void)start;
- (void)stop;
@end
