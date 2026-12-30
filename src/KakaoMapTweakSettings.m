// KakaoMapTweakSettings 1.0.0 - 카카오맵 하단 탭바의 "홈" 탭을 길게 누르면 트윅 설정 화면을 띄운다.
// (KakaoMapDark.m 과 함께 단일 KakaoMapTweaks.dylib 로 빌드되며, Substrate 없이 Objective-C 런타임만 사용한다.)
//
// - 길게 누르기는 KakaoMapFigmaUI.FloatingPillTabBar 에 붙인다.
// - 가장 왼쪽에 보이는 FloatingPillTabBarItemView(홈 탭) 영역만 반응한다.
// - KakaoMapDark 의 NSUserDefaults 키 "KBMDarkTweakXXX" 는 반전된 의미다:
//   YES = 다크모드 OFF (gOff = YES), NO(또는 미설정) = 다크모드 ON (기본값).
// - KakaoMapDark 로드 여부는 휘발성 도메인 "KakaoMapTweakLoaded" 의 "dark" 키로 확인한다.
// - 앱 실행 화면 멈춤 방지를 위해 메서드 스위즐링 없이 앱 활성화 1초 후 탭바를 탐색한다.

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <stdlib.h>

static NSString *const kLoadedDomain   = @"KakaoMapTweakLoaded";
static NSString *const kTargetBundleID = @"net.daum.maps";
static NSString *const kDarkOffKey     = @"KBMDarkTweakXXX";

static BOOL gBootDarkEnabled = YES;

static NSString *DarkModuleVersion(void) {
    NSString *ver = [[NSUserDefaults standardUserDefaults] volatileDomainForName:kLoadedDomain][@"dark"];
    if ([ver isKindOfClass:[NSString class]] && ver.length > 0) return ver;
    if (NSClassFromString(@"KBMDarkV4Marker") || NSClassFromString(@"KBMToggler")) return @"V19";
    return nil;
}

static BOOL IsDarkTweakLoaded(void) {
    return DarkModuleVersion() != nil;
}

static BOOL IsDarkModeEnabled(void) {
    // KBMDarkTweakXXX == YES 이면 다크모드 OFF, NO(미설정 포함) 이면 ON
    return ![[NSUserDefaults standardUserDefaults] boolForKey:kDarkOffKey];
}

static void SetDarkModeEnabled(BOOL on) {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    [d setBool:!on forKey:kDarkOffKey];
    [d synchronize];
}

// ---- 설정 화면 ---------------------------------------------------------

@interface KMSettingsViewController : UITableViewController
@end

@implementation KMSettingsViewController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"트윅 설정";
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                      target:self
                                                      action:@selector(done)];
}

- (void)done {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return 1;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    return s == 0 ? @"기능" : nil;
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    return s == 0 ? @"스위치를 바꾼 뒤에는 앱을 완전히 종료하고 다시 열어야 적용돼요." : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    if (ip.section == 1) {
        cell.textLabel.text = @"앱 종료";
        cell.textLabel.textColor = UIColor.systemRedColor;
        cell.detailTextLabel.text = @"종료한 뒤 앱을 직접 다시 열어주세요.";
        cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
        return cell;
    }

    NSString *ver = DarkModuleVersion();
    BOOL loaded = ver != nil;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.textLabel.text = @"다크모드";
    cell.detailTextLabel.numberOfLines = 0;
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    cell.detailTextLabel.text = loaded
        ? [NSString stringWithFormat:@"카카오맵 다크모드 (로드뷰 사진은 원본 색상 유지)\n설치됨 %@", ver]
        : @"카카오맵 다크모드 (로드뷰 사진은 원본 색상 유지)\n설치되지 않음";

    UISwitch *sw = [[UISwitch alloc] init];
    sw.on = IsDarkModeEnabled();
    sw.enabled = loaded;
    [sw addTarget:self action:@selector(darkSwitchChanged:) forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = sw;
    return cell;
}

- (void)darkSwitchChanged:(UISwitch *)sw {
    SetDarkModeEnabled(sw.on);
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section != 1) return;

    UIAlertController *a =
        [UIAlertController alertControllerWithTitle:@"앱을 종료할까요?"
                                            message:@"종료한 뒤 앱을 직접 다시 열면 설정이 적용돼요."
                                     preferredStyle:UIAlertControllerStyleAlert];
    if (self.navigationController) {
        a.overrideUserInterfaceStyle = self.navigationController.overrideUserInterfaceStyle;
    }
    [a addAction:[UIAlertAction actionWithTitle:@"취소" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"종료" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        [[NSUserDefaults standardUserDefaults] synchronize];
        exit(0);
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

@end

// ---- 길게 누르기 -------------------------------------------------------

static __weak UIViewController *gShowing;

static UIViewController *TopViewController(void) {
    UIWindow *key = nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:[UIWindowScene class]] || sc.activationState != UISceneActivationStateForegroundActive) {
            continue;
        }
        for (UIWindow *w in ((UIWindowScene *)sc).windows) {
            if (w.isKeyWindow) {
                key = w;
                break;
            }
        }
        if (key) break;
    }
    UIViewController *vc = key.rootViewController;
    for (int i = 0; vc.presentedViewController && i < 20; i++) {
        vc = vc.presentedViewController;
    }
    return vc;
}

static UIUserInterfaceStyle CurrentKakaoMapInterfaceStyle(UIView *bar, UIViewController *top) {
    if (IsDarkTweakLoaded()) {
        return gBootDarkEnabled ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
    }
    if (bar && bar.traitCollection.userInterfaceStyle != UIUserInterfaceStyleUnspecified) {
        return bar.traitCollection.userInterfaceStyle;
    }
    if (top && top.traitCollection.userInterfaceStyle != UIUserInterfaceStyleUnspecified) {
        return top.traitCollection.userInterfaceStyle;
    }
    UIWindow *win = bar.window ?: top.view.window;
    if (win && win.overrideUserInterfaceStyle != UIUserInterfaceStyleUnspecified) {
        return win.overrideUserInterfaceStyle;
    }
    return UIUserInterfaceStyleUnspecified;
}

static void ShowSettings(UIView *bar) {
    if (gShowing) return;
    UIViewController *top = TopViewController();
    if (!top) return;
    UINavigationController *nav =
        [[UINavigationController alloc] initWithRootViewController:[[KMSettingsViewController alloc] init]];
    nav.overrideUserInterfaceStyle = CurrentKakaoMapInterfaceStyle(bar, top);
    gShowing = nav;
    [top presentViewController:nav animated:YES completion:nil];
}

static void FindByName(UIView *v, NSString *needle, NSMutableArray<UIView *> *out) {
    if ([NSStringFromClass([v class]) containsString:needle]) {
        [out addObject:v];
    }
    for (UIView *s in v.subviews) {
        FindByName(s, needle, out);
    }
}

static BOOL IsVisible(UIView *v) {
    return v.window && !v.hidden && v.alpha > 0.01 && v.bounds.size.width > 1 && v.bounds.size.height > 1;
}

// bar 좌표계의 점 p 가 첫 번째(홈) 탭 영역인지 판단한다.
static BOOL PointIsHomeTab(UIView *bar, CGPoint p) {
    NSMutableArray<UIView *> *items = [NSMutableArray array];
    FindByName(bar, @"FloatingPillTabBarItemView", items);
    UIView *first = nil;
    CGFloat minX = CGFLOAT_MAX;
    for (UIView *item in items) {
        if (!IsVisible(item)) continue;
        CGRect rect = [bar convertRect:item.bounds fromView:item];
        if (CGRectGetMinX(rect) < minX) {
            minX = CGRectGetMinX(rect);
            first = item;
        }
    }
    if (first) {
        return CGRectContainsPoint([bar convertRect:first.bounds fromView:first], p);
    }
    // 폴백: 아이템 뷰를 찾지 못하면 탭바 왼쪽 1/4 영역을 홈 탭으로 간주한다.
    if (bar.bounds.size.width > 1 && bar.bounds.size.height > 1) {
        CGRect leftQuarter = CGRectMake(0, 0, bar.bounds.size.width / 4.0, bar.bounds.size.height);
        return CGRectContainsPoint(leftQuarter, p);
    }
    return NO;
}

@interface KMLongPressTarget : NSObject <UIGestureRecognizerDelegate>
@end

@implementation KMLongPressTarget

- (void)fired:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    UIView *bar = g.view;
    if (!bar || !PointIsHomeTab(bar, [g locationInView:bar])) return;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
    ShowSettings(bar);
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)a
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)b {
    return YES;
}

@end

static const void *kInstalledKey = &kInstalledKey;
static KMLongPressTarget *gTarget;
static __weak UIView *gAttachedBar;

static void InstallLongPress(UIView *bar) {
    if (objc_getAssociatedObject(bar, kInstalledKey)) {
        gAttachedBar = bar;
        return;
    }
    if (!gTarget) gTarget = [KMLongPressTarget new];
    UILongPressGestureRecognizer *g =
        [[UILongPressGestureRecognizer alloc] initWithTarget:gTarget action:@selector(fired:)];
    g.minimumPressDuration = 0.7;
    g.delegate = gTarget;
    // 인식되면(0.7초 후) 탭 버튼이 눌린 것으로 처리되지 않도록 터치를 취소한다 (기본값 YES).
    [bar addGestureRecognizer:g];
    objc_setAssociatedObject(bar, kInstalledKey, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    gAttachedBar = bar;
}

static Class TabBarClass(void) {
    Class c = NSClassFromString(@"_TtC15KakaoMapFigmaUI18FloatingPillTabBar");
    if (!c) c = NSClassFromString(@"KakaoMapFigmaUI.FloatingPillTabBar");
    return c;
}

static void ScanExistingTabBars(void) {
    if (gAttachedBar && gAttachedBar.window) return;
    Class c = TabBarClass();
    if (!c) return;
    UIApplication *app = [UIApplication sharedApplication];
    if (!app) return;
    for (UIScene *sc in app.connectedScenes) {
        if (![sc isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) {
            NSMutableArray<UIView *> *bars = [NSMutableArray array];
            FindByName(w, @"FloatingPillTabBar", bars);
            for (UIView *v in bars) {
                if ([v isKindOfClass:c] && v.window) {
                    InstallLongPress(v);
                }
            }
        }
    }
}

static BOOL IsTargetProcess(void) {
    NSBundle *bundle = [NSBundle mainBundle];
    if ([bundle.bundlePath hasSuffix:@".appex"]) return NO;
    NSString *bid = bundle.bundleIdentifier;
    if (bid && [bid hasPrefix:kTargetBundleID]) return YES;
    return [bundle.executablePath.lastPathComponent isEqualToString:@"KakaoMap"];
}

__attribute__((constructor)) static void KakaoMapTweakSettingsInit(void) {
    if (!IsTargetProcess()) return;
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                      object:nil
                                                       queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(NSNotification *note) {
                                                      static dispatch_once_t onceToken;
                                                      dispatch_once(&onceToken, ^{
                                                          dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                                                                         dispatch_get_main_queue(), ^{
                                                              gBootDarkEnabled = IsDarkModeEnabled();
                                                              ScanExistingTabBars();
                                                              [NSTimer scheduledTimerWithTimeInterval:1.5
                                                                                              repeats:YES
                                                                                                block:^(NSTimer *t) {
                                                                  if (!gAttachedBar || !gAttachedBar.window) {
                                                                      ScanExistingTabBars();
                                                                  }
                                                              }];
                                                          });
                                                      });
                                                  }];
}
