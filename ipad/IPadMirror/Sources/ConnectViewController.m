#import "ConnectViewController.h"
#import "MirrorViewController.h"
#import "HostFinder.h"
#import "StreamReceiver.h"

static NSString *const kHostDefaultsKey = @"ipm.host";
static NSString *const kFpsDefaultsKey = @"ipm.fps";
static NSString *const kPreferUSBKey = @"ipm.preferUSB";

@interface ConnectViewController ()
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UITextField *hostField;
@property (nonatomic, strong) UISegmentedControl *fpsControl;
@property (nonatomic, strong) UISwitch *preferUSBSwitch;
@property (nonatomic, strong) UILabel *preferUSBLabel;
@property (nonatomic, strong) UIButton *findButton;
@property (nonatomic, strong) UIButton *usbButton;
@property (nonatomic, strong) UIButton *connectButton;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) HostFinder *finder;
/// Chỉ tự vào USB một lần khi mở app — không nhảy lại sau khi thoát/tắt switch.
@property (nonatomic) BOOL didLaunchAutoUSB;
@end

@implementation ConnectViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithWhite:0.1 alpha:1];

    self.titleLabel = [[UILabel alloc] init];
    self.titleLabel.text = @"IPadMirror";
    self.titleLabel.font = [UIFont boldSystemFontOfSize:28];
    self.titleLabel.textColor = [UIColor whiteColor];
    self.titleLabel.textAlignment = NSTextAlignmentCenter;

    self.hostField = [[UITextField alloc] init];
    self.hostField.borderStyle = UITextBorderStyleRoundedRect;
    self.hostField.placeholder = @"IP của Mac (Wi‑Fi), ví dụ 192.168.1.10";
    self.hostField.text = [[NSUserDefaults standardUserDefaults] stringForKey:kHostDefaultsKey];
    self.hostField.keyboardType = UIKeyboardTypeDecimalPad;
    self.hostField.autocorrectionType = UITextAutocorrectionTypeNo;
    self.hostField.autocapitalizationType = UITextAutocapitalizationTypeNone;

    self.fpsControl = [[UISegmentedControl alloc] initWithItems:@[@"30 fps", @"60 fps"]];
    NSInteger savedFps = [[NSUserDefaults standardUserDefaults] integerForKey:kFpsDefaultsKey];
    self.fpsControl.selectedSegmentIndex = (savedFps == 30) ? 0 : 1;

    self.preferUSBLabel = [[UILabel alloc] init];
    self.preferUSBLabel.text = @"Ưu tiên USB (tự nối khi có cáp)";
    self.preferUSBLabel.textColor = [UIColor colorWithWhite:0.85 alpha:1];
    self.preferUSBLabel.font = [UIFont systemFontOfSize:15];

    self.preferUSBSwitch = [[UISwitch alloc] init];
    BOOL preferUSB = YES;
    if ([[NSUserDefaults standardUserDefaults] objectForKey:kPreferUSBKey] != nil) {
        preferUSB = [[NSUserDefaults standardUserDefaults] boolForKey:kPreferUSBKey];
    }
    self.preferUSBSwitch.on = preferUSB;
    [self.preferUSBSwitch addTarget:self action:@selector(preferUSBChanged) forControlEvents:UIControlEventValueChanged];

    self.findButton = [self makeButtonWithTitle:@"Tìm Mac tự động (Wi‑Fi)" action:@selector(findTapped)];
    self.usbButton = [self makeButtonWithTitle:@"Kết nối USB (dây)" action:@selector(usbTapped)];
    self.connectButton = [self makeButtonWithTitle:@"Kết nối Wi‑Fi" action:@selector(connectTapped)];

    self.statusLabel = [[UILabel alloc] init];
    self.statusLabel.textColor = [UIColor colorWithWhite:0.7 alpha:1];
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.text = preferUSB
        ? @"USB ưu tiên: lần mở app sẽ tự chờ cáp (tắt switch để dùng Wi‑Fi)"
        : @"Wi‑Fi: nhập IP Mac rồi bấm Kết nối Wi‑Fi";

    for (UIView *view in @[self.titleLabel, self.hostField, self.fpsControl,
                           self.preferUSBLabel, self.preferUSBSwitch,
                           self.findButton, self.usbButton, self.connectButton, self.statusLabel]) {
        [self.view addSubview:view];
    }
}

- (UIButton *)makeButtonWithTitle:(NSString *)title action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:[UIColor colorWithRed:0.3 green:0.6 blue:1 alpha:1] forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont boldSystemFontOfSize:18];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat width = MIN(self.view.bounds.size.width, 520);
    CGFloat x = (self.view.bounds.size.width - width) / 2;
    self.titleLabel.frame = CGRectMake(x, 28, width, 36);
    self.hostField.frame = CGRectMake(x, 78, width, 40);
    self.fpsControl.frame = CGRectMake(x, 128, width, 32);
    self.preferUSBLabel.frame = CGRectMake(x, 172, width - 70, 28);
    self.preferUSBSwitch.frame = CGRectMake(x + width - 60, 170, 60, 28);
    self.findButton.frame = CGRectMake(x, 214, width, 40);
    self.usbButton.frame = CGRectMake(x, 258, width, 40);
    self.connectButton.frame = CGRectMake(x, 302, width, 44);
    self.statusLabel.frame = CGRectMake(x, 356, width, 70);
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.presentedViewController) return;
    if (!self.preferUSBSwitch.on) return;
    // Không tự nhảy USB lại sau khi user vừa thoát màn chờ / tắt switch.
    if (self.didLaunchAutoUSB) return;

    self.didLaunchAutoUSB = YES;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(usbTapped) object:nil];
    [self performSelector:@selector(usbTapped) withObject:nil afterDelay:0.35];
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskLandscape;
}

- (void)preferUSBChanged {
    BOOL on = self.preferUSBSwitch.on;
    [[NSUserDefaults standardUserDefaults] setBool:on forKey:kPreferUSBKey];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(usbTapped) object:nil];

    if (!on) {
        // Tắt hẳn auto — về màn hình chọn Wi‑Fi, không present lại.
        self.didLaunchAutoUSB = YES;
        if (self.presentedViewController) {
            [self dismissViewControllerAnimated:YES completion:nil];
        }
        self.statusLabel.text = @"Đã tắt ưu tiên USB — nhập IP rồi Kết nối Wi‑Fi";
        return;
    }

    self.statusLabel.text = @"USB ưu tiên: đang vào chế độ chờ cáp…";
    if (!self.presentedViewController) {
        [self performSelector:@selector(usbTapped) withObject:nil afterDelay:0.2];
    }
}

- (void)findTapped {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(usbTapped) object:nil];
    self.didLaunchAutoUSB = YES;
    [self.hostField resignFirstResponder];
    self.statusLabel.text = @"Đang tìm Mac...";

    self.finder = [[HostFinder alloc] init];
    __weak typeof(self) weakSelf = self;
    self.finder.onFound = ^(NSString *name, NSString *ipAddress) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.hostField.text = ipAddress;
        self.statusLabel.text = [NSString stringWithFormat:@"Đã tìm thấy: %@ (%@)", name, ipAddress];
        [self.finder stop];
    };
    [self.finder start];
}

- (int)selectedFps {
    return (self.fpsControl.selectedSegmentIndex == 0) ? 30 : 60;
}

- (void)usbTapped {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(usbTapped) object:nil];
    if (self.presentedViewController) return;
    // User/manual hoặc auto lần đầu — đánh dấu đã dùng auto để không loop khi dismiss.
    self.didLaunchAutoUSB = YES;

    [self.hostField resignFirstResponder];
    int fps = [self selectedFps];
    [[NSUserDefaults standardUserDefaults] setInteger:fps forKey:kFpsDefaultsKey];
    self.statusLabel.text = [NSString stringWithFormat:
                             @"USB @%d fps — thoát rồi tắt switch nếu muốn Wi‑Fi", fps];

    MirrorViewController *mirror = [[MirrorViewController alloc] initListeningOnPort:IPM_PORT fps:fps];
    [self presentViewController:mirror animated:YES completion:nil];
}

- (void)connectTapped {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(usbTapped) object:nil];
    self.didLaunchAutoUSB = YES;
    [self.hostField resignFirstResponder];
    NSString *host = [self.hostField.text stringByTrimmingCharactersInSet:
                      [NSCharacterSet whitespaceCharacterSet]];
    if (host.length == 0) {
        self.statusLabel.text = @"Nhập IP của Mac trước";
        return;
    }

    int fps = [self selectedFps];
    [[NSUserDefaults standardUserDefaults] setObject:host forKey:kHostDefaultsKey];
    [[NSUserDefaults standardUserDefaults] setInteger:fps forKey:kFpsDefaultsKey];

    if ([host isEqualToString:@"127.0.0.1"] || [host isEqualToString:@"localhost"]) {
        self.statusLabel.text = @"127.0.0.1 không dùng cho Wi‑Fi. Tắt ưu tiên USB và nhập IP LAN.";
        return;
    }

    MirrorViewController *mirror = [[MirrorViewController alloc] initWithHost:host port:IPM_PORT fps:fps];
    [self presentViewController:mirror animated:YES completion:nil];
}

@end
