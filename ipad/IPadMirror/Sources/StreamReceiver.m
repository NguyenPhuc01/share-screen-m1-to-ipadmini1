#import "StreamReceiver.h"
#import <CFNetwork/CFNetwork.h>
#import <sys/socket.h>
#import <netinet/in.h>
#import <netinet/tcp.h>
#import <errno.h>
#import <unistd.h>
#import <fcntl.h>

static const uint8_t kMagic[4] = {'I', 'P', 'D', 'M'};
static const uint8_t kVersion = 1;
static const NSUInteger kHelloSize = 6;
static const NSUInteger kHeaderSize = 5;
static const uint32_t kMaxPacketSize = 4 * 1024 * 1024;

enum {
    PacketTypeConfig = 1,
    PacketTypeFrame = 2,
};

static BOOL ParseConfig(NSData *payload, NSData **sps, NSData **pps) {
    const uint8_t *b = payload.bytes;
    NSUInteger n = payload.length;
    if (n < 2) return NO;

    NSUInteger spsLen = ((NSUInteger)b[0] << 8) | b[1];
    NSUInteger offset = 2;
    if (offset + spsLen + 2 > n) return NO;
    *sps = [payload subdataWithRange:NSMakeRange(offset, spsLen)];
    offset += spsLen;

    NSUInteger ppsLen = ((NSUInteger)b[offset] << 8) | b[offset + 1];
    offset += 2;
    if (offset + ppsLen > n) return NO;
    *pps = [payload subdataWithRange:NSMakeRange(offset, ppsLen)];
    return YES;
}

static void IPMSetNoDelayAndBuffers(int sock) {
    if (sock <= 0) return;
    int yes = 1;
    setsockopt(sock, IPPROTO_TCP, TCP_NODELAY, &yes, sizeof(yes));
    int rcv = 1024 * 1024;
    setsockopt(sock, SOL_SOCKET, SO_RCVBUF, &rcv, sizeof(rcv));
    int snd = 256 * 1024;
    setsockopt(sock, SOL_SOCKET, SO_SNDBUF, &snd, sizeof(snd));
}

static void IPMAbortiveClose(int sock) {
    if (sock <= 0) return;
    struct linger ling;
    ling.l_onoff = 1;
    ling.l_linger = 0;
    setsockopt(sock, SOL_SOCKET, SO_LINGER, &ling, sizeof(ling));
    close(sock);
}

@interface StreamReceiver ()
@property (nonatomic, strong) NSInputStream *input;
@property (nonatomic, strong) NSOutputStream *output;
@property (nonatomic, strong) NSMutableData *inBuffer;
@property (nonatomic, strong) NSMutableData *pendingOutput;
@property (nonatomic, strong) NSThread *networkThread;
@property (nonatomic, strong) NSRunLoop *networkRunLoop;
@property (nonatomic, strong) NSPort *keepAlivePort;
@property (nonatomic) BOOL stopThread;
@property (nonatomic) int listenFD;
@property (nonatomic) int listenFPS;
@property (nonatomic) BOOL listening;
@property (nonatomic) BOOL inSession;
@end

@implementation StreamReceiver

- (instancetype)init {
    self = [super init];
    if (self) {
        _listenFD = -1;
    }
    return self;
}

- (void)connectToHost:(NSString *)host port:(uint16_t)port fps:(int)fps {
    [self disconnect];
    [self startNetworkThread];

    NSDictionary *params = @{
        @"host": host ?: @"",
        @"port": @(port),
        @"fps": @(fps)
    };
    [self performSelector:@selector(openOnNetworkThread:)
                 onThread:self.networkThread
               withObject:params
            waitUntilDone:NO];
}

- (void)listenOnPort:(uint16_t)port fps:(int)fps {
    [self disconnect];
    [self startNetworkThread];

    NSDictionary *params = @{
        @"port": @(port),
        @"fps": @(fps)
    };
    [self performSelector:@selector(listenOnNetworkThread:)
                 onThread:self.networkThread
               withObject:params
            waitUntilDone:NO];
}

- (void)listenOnNetworkThread:(NSDictionary *)params {
    uint16_t port = [params[@"port"] unsignedShortValue];
    self.listenFPS = [params[@"fps"] intValue];

    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) {
        [self notifyFail:@"Không tạo được socket USB"];
        return;
    }
    int yes = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons(port);
    addr.sin_addr.s_addr = htonl(INADDR_ANY);
    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
        int err = errno;
        IPMAbortiveClose(fd);
        [self notifyFail:[NSString stringWithFormat:@"Không mở cổng USB 7373 (errno %d)", err]];
        return;
    }
    if (listen(fd, 2) < 0) {
        int err = errno;
        IPMAbortiveClose(fd);
        [self notifyFail:[NSString stringWithFormat:@"Không listen USB (errno %d)", err]];
        return;
    }

    // Non-blocking — accept được bơm trong networkThreadMain (không chặn runloop/stream).
    int flags = fcntl(fd, F_GETFL, 0);
    fcntl(fd, F_SETFL, flags | O_NONBLOCK);

    self.listenFD = fd;
    self.listening = YES;
    self.inSession = NO;
}

- (void)attachAcceptedSocket:(int)child {
    if (self.inSession || self.input) {
        IPMAbortiveClose(child);
        return;
    }

    IPMSetNoDelayAndBuffers(child);

    // Gửi hello NGAY trên socket thô — không chờ CFStream open (tránh Mac đọc nil).
    uint8_t hello[6] = {
        kMagic[0], kMagic[1], kMagic[2], kMagic[3], kVersion, (uint8_t)self.listenFPS
    };
    ssize_t sent = 0;
    while (sent < (ssize_t)sizeof(hello)) {
        ssize_t n = send(child, hello + sent, sizeof(hello) - (size_t)sent, 0);
        if (n < 0) {
            if (errno == EINTR) continue;
            IPMAbortiveClose(child);
            return;
        }
        if (n == 0) {
            IPMAbortiveClose(child);
            return;
        }
        sent += n;
    }

    // Socket về blocking cho CFStream.
    int flags = fcntl(child, F_GETFL, 0);
    if (flags >= 0) fcntl(child, F_SETFL, flags & ~O_NONBLOCK);

    CFReadStreamRef readStream = NULL;
    CFWriteStreamRef writeStream = NULL;
    CFStreamCreatePairWithSocket(kCFAllocatorDefault, child, &readStream, &writeStream);
    if (!readStream || !writeStream) {
        if (readStream) CFRelease(readStream);
        if (writeStream) CFRelease(writeStream);
        IPMAbortiveClose(child);
        return;
    }
    CFReadStreamSetProperty(readStream, kCFStreamPropertyShouldCloseNativeSocket, kCFBooleanTrue);

    NSInputStream *input = CFBridgingRelease(readStream);
    NSOutputStream *output = CFBridgingRelease(writeStream);
    self.input = input;
    self.output = output;
    self.inBuffer = [NSMutableData dataWithCapacity:256 * 1024];
    self.pendingOutput = [NSMutableData data]; // hello đã gửi
    self.inSession = YES;

    for (NSStream *stream in @[input, output]) {
        stream.delegate = self;
        [stream scheduleInRunLoop:self.networkRunLoop forMode:NSDefaultRunLoopMode];
        [stream open];
    }
}

- (void)startNetworkThread {
    if (self.networkThread) return;
    self.stopThread = NO;
    self.networkThread = [[NSThread alloc] initWithTarget:self
                                                 selector:@selector(networkThreadMain)
                                                   object:nil];
    self.networkThread.name = @"ipm.network";
    self.networkThread.threadPriority = 1.0;
    [self.networkThread start];

    while (!self.networkRunLoop && !self.stopThread) {
        [NSThread sleepForTimeInterval:0.001];
    }
}

- (void)networkThreadMain {
    @autoreleasepool {
        self.keepAlivePort = [NSMachPort port];
        self.networkRunLoop = [NSRunLoop currentRunLoop];
        [self.networkRunLoop addPort:self.keepAlivePort forMode:NSDefaultRunLoopMode];
        while (!self.stopThread) {
            @autoreleasepool {
                [self pollListenSocket];
                [self.networkRunLoop runMode:NSDefaultRunLoopMode
                                  beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
            }
        }
        self.networkRunLoop = nil;
    }
}

- (void)pollListenSocket {
    if (!self.listening || self.inSession || self.listenFD <= 0) return;

    fd_set readfds;
    FD_ZERO(&readfds);
    FD_SET(self.listenFD, &readfds);
    struct timeval tv = {0, 0};
    int sel = select(self.listenFD + 1, &readfds, NULL, NULL, &tv);
    if (sel <= 0 || !FD_ISSET(self.listenFD, &readfds)) return;

    struct sockaddr_in peer;
    socklen_t peerLen = sizeof(peer);
    int child = accept(self.listenFD, (struct sockaddr *)&peer, &peerLen);
    if (child < 0) return;

    // Giữ listen mở — handshake lỗi vẫn nhận Mac retry.
    [self attachAcceptedSocket:child];
}

- (void)openOnNetworkThread:(NSDictionary *)params {
    NSString *host = params[@"host"];
    uint16_t port = [params[@"port"] unsignedShortValue];
    int fps = [params[@"fps"] intValue];

    CFReadStreamRef readStream = NULL;
    CFWriteStreamRef writeStream = NULL;
    CFStreamCreatePairWithSocketToHost(
        kCFAllocatorDefault,
        (__bridge CFStringRef)host,
        port,
        &readStream,
        &writeStream);
    if (!readStream || !writeStream) {
        if (readStream) CFRelease(readStream);
        if (writeStream) CFRelease(writeStream);
        [self notifyFail:@"Không tạo được kết nối"];
        return;
    }

    CFReadStreamSetProperty(readStream, kCFStreamPropertyShouldCloseNativeSocket, kCFBooleanTrue);

    NSInputStream *input = CFBridgingRelease(readStream);
    NSOutputStream *output = CFBridgingRelease(writeStream);
    self.input = input;
    self.output = output;
    self.inBuffer = [NSMutableData dataWithCapacity:256 * 1024];
    self.inSession = YES;

    uint8_t hello[6] = {kMagic[0], kMagic[1], kMagic[2], kMagic[3], kVersion, (uint8_t)fps};
    self.pendingOutput = [NSMutableData dataWithBytes:hello length:kHelloSize];

    for (NSStream *stream in @[input, output]) {
        stream.delegate = self;
        [stream scheduleInRunLoop:self.networkRunLoop forMode:NSDefaultRunLoopMode];
        [stream open];
    }
}

- (void)tuneSocket:(NSStream *)stream {
    CFDataRef handleData = (__bridge CFDataRef)[stream propertyForKey:(__bridge NSString *)kCFStreamPropertySocketNativeHandle];
    if (!handleData || CFDataGetLength(handleData) < (CFIndex)sizeof(CFSocketNativeHandle)) return;
    CFSocketNativeHandle sock = 0;
    memcpy(&sock, CFDataGetBytePtr(handleData), sizeof(sock));
    if (sock <= 0) return;
    IPMSetNoDelayAndBuffers((int)sock);
}

- (void)disconnect {
    if (self.networkThread && ![[NSThread currentThread] isEqual:self.networkThread]) {
        if (self.networkThread.isExecuting) {
            [self performSelector:@selector(disconnectOnNetworkThread)
                         onThread:self.networkThread
                       withObject:nil
                    waitUntilDone:YES];
        }
        self.stopThread = YES;
        self.listening = NO;
        NSThread *old = self.networkThread;
        self.networkThread = nil;
        self.networkRunLoop = nil;
        for (int i = 0; i < 100 && old.isExecuting; i++) {
            [NSThread sleepForTimeInterval:0.01];
        }
        return;
    }
    [self disconnectOnNetworkThread];
    self.stopThread = YES;
    self.listening = NO;
}

- (void)disconnectOnNetworkThread {
    self.listening = NO;
    self.inSession = NO;
    if (self.listenFD > 0) {
        IPMAbortiveClose(self.listenFD);
        self.listenFD = -1;
    }
    [self closeStream:self.input];
    [self closeStream:self.output];
    self.input = nil;
    self.output = nil;
    self.inBuffer = nil;
    self.pendingOutput = nil;
}

- (void)closeSessionKeepListening {
    // Handshake/phiên chết nhưng vẫn listen để Mac nối lại không cần thoát app.
    [self closeStream:self.input];
    [self closeStream:self.output];
    self.input = nil;
    self.output = nil;
    self.inBuffer = nil;
    self.pendingOutput = nil;
    self.inSession = NO;
}

- (void)closeStream:(NSStream *)stream {
    if (!stream) return;
    stream.delegate = nil;
    if (self.networkRunLoop) {
        [stream removeFromRunLoop:self.networkRunLoop forMode:NSDefaultRunLoopMode];
    }
    [stream close];
}

#pragma mark - NSStreamDelegate (network thread)

- (void)stream:(NSStream *)stream handleEvent:(NSStreamEvent)eventCode {
    switch (eventCode) {
        case NSStreamEventOpenCompleted:
            [self tuneSocket:stream];
            if (stream == self.output) {
                [self notifyConnected];
            }
            break;
        case NSStreamEventHasSpaceAvailable:
            [self flushPendingOutput];
            break;
        case NSStreamEventHasBytesAvailable:
            [self readAvailableBytes];
            break;
        case NSStreamEventErrorOccurred: {
            NSString *message = stream.streamError.localizedDescription ?: @"Lỗi mạng";
            if (self.listening) {
                [self closeSessionKeepListening];
                [self notifyFail:[message stringByAppendingString:@" — vẫn chờ Mac USB…"]];
            } else {
                [self notifyFail:message];
            }
            break;
        }
        case NSStreamEventEndEncountered:
            if (self.listening) {
                [self closeSessionKeepListening];
                [self notifyFail:@"Mac đã ngắt — vẫn chờ nối lại USB…"];
            } else {
                [self notifyFail:@"Mac đã ngắt kết nối"];
            }
            break;
        default:
            break;
    }
}

- (void)flushPendingOutput {
    while (self.pendingOutput.length > 0 && self.output.hasSpaceAvailable) {
        NSInteger written = [self.output write:self.pendingOutput.bytes maxLength:self.pendingOutput.length];
        if (written <= 0) break;
        [self.pendingOutput replaceBytesInRange:NSMakeRange(0, (NSUInteger)written) withBytes:NULL length:0];
    }
}

- (void)readAvailableBytes {
    uint8_t chunk[65536];
    while (self.input.hasBytesAvailable) {
        NSInteger count = [self.input read:chunk maxLength:sizeof chunk];
        if (count <= 0) break;
        [self.inBuffer appendBytes:chunk length:(NSUInteger)count];
    }
    [self parsePackets];
}

- (void)parsePackets {
    while (self.inBuffer.length >= kHeaderSize) {
        const uint8_t *b = self.inBuffer.bytes;
        uint8_t type = b[0];
        uint32_t length = ((uint32_t)b[1] << 24) | ((uint32_t)b[2] << 16) | ((uint32_t)b[3] << 8) | (uint32_t)b[4];
        if (length > kMaxPacketSize) {
            [self notifyFail:@"Gói dữ liệu không hợp lệ"];
            [self disconnectOnNetworkThread];
            return;
        }
        if (self.inBuffer.length < kHeaderSize + length) return;

        NSData *payload = [self.inBuffer subdataWithRange:NSMakeRange(kHeaderSize, length)];
        [self.inBuffer replaceBytesInRange:NSMakeRange(0, kHeaderSize + length) withBytes:NULL length:0];
        [self handlePacketType:type payload:payload];
    }
}

- (void)handlePacketType:(uint8_t)type payload:(NSData *)payload {
    id<StreamReceiverDelegate> delegate = self.delegate;
    if (!delegate) return;

    if (type == PacketTypeConfig) {
        NSData *sps = nil;
        NSData *pps = nil;
        if (ParseConfig(payload, &sps, &pps)) {
            [delegate streamReceiver:self didReceiveSPS:sps pps:pps];
        }
        return;
    }

    if (type == PacketTypeFrame) {
        if (payload.length <= 9) return;
        const uint8_t *b = payload.bytes;
        BOOL keyframe = (b[0] & 1) == 1;
        int64_t pts = 0;
        for (int i = 0; i < 8; i++) {
            pts = (pts << 8) | b[1 + i];
        }
        NSData *nal = [payload subdataWithRange:NSMakeRange(9, payload.length - 9)];
        [delegate streamReceiver:self didReceiveNAL:nal keyframe:keyframe ptsMicros:pts];
    }
}

#pragma mark - Notify

- (void)notifyConnected {
    id<StreamReceiverDelegate> delegate = self.delegate;
    if (!delegate) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [delegate streamReceiverDidConnect:self];
    });
}

- (void)notifyFail:(NSString *)message {
    id<StreamReceiverDelegate> delegate = self.delegate;
    if (!delegate) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [delegate streamReceiver:self didFailWithMessage:message];
    });
}

@end
