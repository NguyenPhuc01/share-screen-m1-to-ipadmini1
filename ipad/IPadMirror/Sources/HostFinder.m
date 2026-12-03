#import "HostFinder.h"
#import "StreamReceiver.h"
#import <arpa/inet.h>
#import <netinet/in.h>
#import <objc/runtime.h>
#import <objc/message.h>

// NSNetServiceBrowser nằm ở Foundation trên iOS 6, CFNetwork trên iOS 9.
// Dùng runtime để không hard-link symbol CFNetwork (crash dyld trên iOS 6).

@interface HostFinder ()
@property (nonatomic, strong) id browser;
@property (nonatomic, strong) NSMutableArray *services;
@end

@implementation HostFinder

- (void)start {
    [self stop];
    Class browserClass = NSClassFromString(@"NSNetServiceBrowser");
    if (!browserClass) {
        return;
    }

    self.services = [NSMutableArray array];
    self.browser = [[browserClass alloc] init];
    ((void (*)(id, SEL, id))objc_msgSend)(self.browser, @selector(setDelegate:), self);
    ((void (*)(id, SEL, id, id))objc_msgSend)(
        self.browser,
        @selector(searchForServicesOfType:inDomain:),
        IPM_BONJOUR_TYPE,
        @"local.");
}

- (void)stop {
    if (self.browser) {
        ((void (*)(id, SEL))objc_msgSend)(self.browser, @selector(stop));
        ((void (*)(id, SEL, id))objc_msgSend)(self.browser, @selector(setDelegate:), nil);
        self.browser = nil;
    }
    for (id service in self.services) {
        ((void (*)(id, SEL, id))objc_msgSend)(service, @selector(setDelegate:), nil);
        ((void (*)(id, SEL))objc_msgSend)(service, @selector(stop));
    }
    self.services = nil;
}

#pragma mark - NSNetServiceBrowserDelegate (via informal runtime)

- (void)netServiceBrowser:(id)browser
           didFindService:(id)service
               moreComing:(BOOL)moreComing {
    (void)browser;
    (void)moreComing;
    ((void (*)(id, SEL, id))objc_msgSend)(service, @selector(setDelegate:), self);
    [self.services addObject:service];
    ((void (*)(id, SEL, NSTimeInterval))objc_msgSend)(service, @selector(resolveWithTimeout:), 5.0);
}

#pragma mark - NSNetServiceDelegate

- (void)netServiceDidResolveAddress:(id)sender {
    NSArray *addresses = ((id (*)(id, SEL))objc_msgSend)(sender, @selector(addresses));
    NSString *name = ((id (*)(id, SEL))objc_msgSend)(sender, @selector(name));
    for (NSData *data in addresses) {
        const struct sockaddr *address = data.bytes;
        if (address->sa_family != AF_INET) continue;

        const struct sockaddr_in *ipv4 = (const struct sockaddr_in *)address;
        char buffer[INET_ADDRSTRLEN];
        if (inet_ntop(AF_INET, &ipv4->sin_addr, buffer, sizeof buffer) == NULL) continue;

        NSString *ip = [NSString stringWithUTF8String:buffer];
        if (self.onFound) {
            self.onFound(name, ip);
        }
        return;
    }
}

@end
