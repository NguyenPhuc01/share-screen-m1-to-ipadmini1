#import "MirrorViewController.h"
#import "MirrorView.h"
#import "StreamReceiver.h"
#import "H264Renderer.h"
#import "VTLoader.h"
#import <QuartzCore/QuartzCore.h>

static NSString *const kDebugLogPath = @"/tmp/ipadmirror_debug.log";

static void IPMDebugLog(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);
static void IPMDebugLog(NSString *fmt, ...) {
    va_list args;
    va_start(args, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:args];
    va_end(args);
    NSString *line = [NSString stringWithFormat:@"%.3f %@\n", CACurrentMediaTime(), msg];
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:kDebugLogPath];
    if (!handle) {
        [@"\n" writeToFile:kDebugLogPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        handle = [NSFileHandle fileHandleForWritingAtPath:kDebugLogPath];
    }
    if (!handle) {
        [data writeToFile:kDebugLogPath atomically:NO];
        return;
    }
    [handle seekToEndOfFile];
    [handle writeData:data];
    [handle closeFile];
}

@interface MirrorViewController () <StreamReceiverDelegate>
@property (nonatomic, copy) NSString *host;
@property (nonatomic) uint16_t port;
@property (nonatomic) int fps;
@property (nonatomic) BOOL listenMode;
@property (nonatomic, strong) MirrorView *mirrorView;
@property (nonatomic, strong) StreamReceiver *receiver;
@property (nonatomic, strong) H264Renderer *renderer;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIButton *closeButton;
@property (nonatomic, strong) NSTimer *hideCloseTimer;
@property (nonatomic) BOOL hasFrame;
@end

@implementation MirrorViewController

- (instancetype)initWithHost:(NSString *)host port:(uint16_t)port fps:(int)fps {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _host = [host copy];
        _port = port;
        _fps = fps;
        _listenMode = NO;
    }
    return self;
}

- (instancetype)initListeningOnPort:(uint16_t)port fps:(int)fps {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _host = @"usb";
        _port = port;
        _fps = fps;
        _listenMode = YES;
    }
    return self;
}

- (void)loadView {
    // Quan trọng trên iOS 6: không đặt UILabel làm subview của CAEAGLLayer view
    // (chữ không hiện → nhìn như màn hình trắng).
    CGRect bounds = [UIScreen mainScreen].bounds;
    UIView *root = [[UIView alloc] initWithFrame:bounds];
    root.backgroundColor = [UIColor blackColor];
    root.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

    self.mirrorView = [[MirrorView alloc] initWithFrame:bounds];
    self.mirrorView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [root addSubview:self.mirrorView];

    self.view = root;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [@"" writeToFile:kDebugLogPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
    IPMDebugLog(@"viewDidLoad host=%@ port=%u fps=%d vt=%d",
                self.host, self.port, self.fps, (int)[VTLoader sharedLoader].available);

    self.renderer = [[H264Renderer alloc] initWithView:self.mirrorView fps:self.fps];
    __weak typeof(self) weakSelf = self;
    self.renderer.onFrameDisplayed = ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.statusLabel.hidden = YES;
    };
    self.receiver = [[StreamReceiver alloc] init];
    self.receiver.delegate = self;
    IPMDebugLog(@"renderer.ready=%d", (int)self.renderer.ready);

    self.statusLabel = [[UILabel alloc] initWithFrame:self.view.bounds];
    self.statusLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.textColor = [UIColor whiteColor];
    self.statusLabel.backgroundColor = [UIColor clearColor];
    self.statusLabel.numberOfLines = 0;
    if (self.renderer.ready) {
        self.statusLabel.text = self.listenMode
            ? @"USB: đang chờ Mac tự nối…\n(chạm đúp → Đóng, hoặc giữ lâu để thoát)"
            : [NSString stringWithFormat:@"Đang kết nối tới %@...\n(chạm đúp → Đóng, hoặc giữ lâu để thoát)", self.host];
    } else {
        self.statusLabel.text = @"Thiết bị không hỗ trợ giải mã phần cứng\n(giữ lâu để thoát)";
    }
    [self.view addSubview:self.statusLabel];

    // Nút Đóng ẩn mặc định — chạm đúp mới hiện vài giây (không che hình suốt).
    self.closeButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.closeButton.frame = CGRectMake(8, 4, 72, 32);
    self.closeButton.autoresizingMask = UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleBottomMargin;
    self.closeButton.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
    [self.closeButton setTitle:@"Đóng" forState:UIControlStateNormal];
    [self.closeButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.closeButton.titleLabel.font = [UIFont boldSystemFontOfSize:15];
    self.closeButton.hidden = YES;
    [self.closeButton addTarget:self action:@selector(closeTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.closeButton];

    UITapGestureRecognizer *doubleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(doubleTapped)];
    doubleTap.numberOfTapsRequired = 2;
    [self.view addGestureRecognizer:doubleTap];

    UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(longPressed:)];
    longPress.minimumPressDuration = 1.0;
    [self.view addGestureRecognizer:longPress];

    if (self.renderer.ready) {
        if (self.listenMode) {
            [self.receiver listenOnPort:self.port fps:self.fps];
            IPMDebugLog(@"listen started port=%u", self.port);
        } else {
            [self.receiver connectToHost:self.host port:self.port fps:self.fps];
            IPMDebugLog(@"connect started");
        }
    }
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [UIApplication sharedApplication].idleTimerDisabled = YES;
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.hideCloseTimer invalidate];
    self.hideCloseTimer = nil;
    [self.receiver disconnect];
    [UIApplication sharedApplication].idleTimerDisabled = NO;
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskLandscape;
}

- (void)doubleTapped {
    [self showCloseButtonTemporarily];
}

- (void)longPressed:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    [self closeTapped];
}

- (void)showCloseButtonTemporarily {
    [self.hideCloseTimer invalidate];
    self.closeButton.hidden = NO;
    [self.view bringSubviewToFront:self.closeButton];
    self.hideCloseTimer = [NSTimer scheduledTimerWithTimeInterval:3.0
                                                          target:self
                                                        selector:@selector(hideCloseButton)
                                                        userInfo:nil
                                                         repeats:NO];
}

- (void)hideCloseButton {
    self.closeButton.hidden = YES;
    self.hideCloseTimer = nil;
}

- (void)closeTapped {
    [self.hideCloseTimer invalidate];
    self.hideCloseTimer = nil;
    [self dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark - StreamReceiverDelegate

- (void)streamReceiverDidConnect:(StreamReceiver *)receiver {
    IPMDebugLog(@"connected listen=%d", (int)self.listenMode);
    self.statusLabel.hidden = NO;
    self.statusLabel.text = self.listenMode
        ? @"USB đã nối, đang chờ hình..."
        : @"Đã kết nối, đang chờ hình...";
}

- (void)streamReceiver:(StreamReceiver *)receiver didReceiveSPS:(NSData *)sps pps:(NSData *)pps {
    IPMDebugLog(@"SPS %lu PPS %lu", (unsigned long)sps.length, (unsigned long)pps.length);
    [self.renderer setSPS:sps pps:pps];
}

- (void)streamReceiver:(StreamReceiver *)receiver
         didReceiveNAL:(NSData *)nal
              keyframe:(BOOL)keyframe
             ptsMicros:(int64_t)ptsMicros {
    [self.renderer enqueueNAL:nal keyframe:keyframe ptsMicros:ptsMicros];

    BOOL isKey = keyframe;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.hasFrame) {
            self.hasFrame = YES;
            self.statusLabel.hidden = NO;
            self.statusLabel.text = isKey
                ? @"Đang giải mã..."
                : @"Đã nhận luồng, đang chờ keyframe...";
        }
    });
}

- (void)streamReceiver:(StreamReceiver *)receiver didFailWithMessage:(NSString *)message {
    IPMDebugLog(@"fail: %@", message);
    self.statusLabel.hidden = NO;
    self.statusLabel.text = [NSString stringWithFormat:@"%@\n(chạm đúp → Đóng, hoặc giữ lâu để thoát)", message];
    self.hasFrame = NO;
}

@end
