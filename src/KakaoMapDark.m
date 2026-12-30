// KakaoMapDark.m - KakaoMap 다크모드 (V19 복원본)
// - 로드뷰 사진은 원본 색상 유지 (분할 로드뷰 하단 미니맵만 CABackdropLayer로 다크 처리)
// - 배너 광고 레이어/셀 숨김
// - NSUserDefaults 키 "KBMDarkTweakXXX" (반전 의미):
//   YES = 다크모드 OFF (gOff = YES), NO(또는 미설정) = 다크모드 ON (기본값)
// - 토글 UI는 KakaoMapTweakSettings.m (홈 탭 길게 누르기) 에서 제공한다.

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <math.h>
#import <stdlib.h>
#import <string.h>

static NSString *const kLoadedDomain   = @"KakaoMapTweakLoaded";
static NSString *const kTargetBundleID = @"net.daum.maps";
static NSString *const kDarkOffKey     = @"KBMDarkTweakXXX";

typedef struct {
    float m11, m12, m13, m14, m15;
    float m21, m22, m23, m24, m25;
    float m31, m32, m33, m34, m35;
    float m41, m42, m43, m44, m45;
} KBMColorMatrix;

// 지도 다크 컬러 매트릭스: 0.92 * (I - 2 * [0.213, 0.715, 0.072]), offset 0.98
static const KBMColorMatrix kDarkMapMatrix = {
     0.52808f, -1.3156f,  -0.13248f,  0.0f,  0.98f,
    -0.39192f, -0.3956f,  -0.13248f,  0.0f,  0.98f,
    -0.39192f, -1.3156f,   0.78752f,  0.0f,  0.98f,
     0.0f,      0.0f,      0.0f,      1.0f,  0.0f
};

// SwiftUI HostingView 스마트 반전 매트릭스: 0.89 * (I - 2 * [0.213, 0.715, 0.072]), offset 1.0
static const KBMColorMatrix kWWFilterMatrix = {
     0.51086f, -1.2727f,  -0.12816f,  0.0f,  1.0f,
    -0.37914f, -0.3827f,  -0.12816f,  0.0f,  1.0f,
    -0.37914f, -1.2727f,   0.76184f,  0.0f,  1.0f,
     0.0f,      0.0f,      0.0f,      1.0f,  0.0f
};

// ---- 전역 상태 & 원본 IMP ----------------------------------------------

static BOOL gOff = NO;
static void (*orig_lsb)(CALayer *, SEL, CGRect);
static void (*orig_lsf)(CALayer *, SEL, CGRect);
static void (*orig_dmw)(UIView *, SEL);
static void (*orig_lbg)(CALayer *, SEL, CGColorRef);
static void (*orig_viewSet)(UIView *, SEL, UIUserInterfaceStyle);
static void (*orig_viewSet_raw)(UIView *, SEL, UIUserInterfaceStyle);
static void (*orig_vcSet)(UIViewController *, SEL, UIUserInterfaceStyle);
static void (*orig_vwa)(UIViewController *, SEL, BOOL);
static void (*orig_setBG)(UIView *, SEL, UIColor *);
static void (*orig_setText)(UILabel *, SEL, UIColor *);
static void (*orig_setImg)(UIImageView *, SEL, UIImage *);
static void (*orig_dmtw)(id, SEL);

static NSMutableSet<NSString *> *gPatchedSBClasses;
static NSMapTable<UIImage *, UIImage *> *gImgCache;
static NSMutableSet<NSString *> *gSeenVCClasses;
static int32_t gWWCount = 0;
static BOOL gInstalled = NO;

static char kWWKey;
static char kLastSplitKey;
static char kLastKindKey;

// ---- 전방 선언 ---------------------------------------------------------

static void ApplyFilter(UIView *view);
static BOOL SkipHosting(UIView *view);
static void EvalHosting(UIView *view, int pass);
static void ApplyWW(UIView *view);

// ---- 공통 도우미 -------------------------------------------------------

static void RegisterDarkModule(void) {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *m = [[d volatileDomainForName:kLoadedDomain] mutableCopy] ?: [NSMutableDictionary dictionary];
    m[@"dark"] = @"V19";
    [d setVolatileDomain:m forName:kLoadedDomain];
}

static BOOL IsTargetProcess(void) {
    NSBundle *bundle = [NSBundle mainBundle];
    if ([bundle.bundlePath hasSuffix:@".appex"]) return NO;
    NSString *bid = bundle.bundleIdentifier;
    if (bid && [bid hasPrefix:kTargetBundleID]) return YES;
    return [bundle.executablePath.lastPathComponent isEqualToString:@"KakaoMap"];
}

static inline BOOL InWW(UIView *v) {
    if (gWWCount == 0) return NO;
    for (UIView *cur = v; cur != nil; cur = cur.superview) {
        if ([objc_getAssociatedObject(cur, &kWWKey) intValue] == 1) return YES;
    }
    return NO;
}

static inline BOOL LayerInWW(CALayer *layer) {
    if (gWWCount == 0) return NO;
    for (CALayer *l = layer; l != nil; l = l.superlayer) {
        id del = l.delegate;
        if ([del isKindOfClass:[UIView class]] && InWW((UIView *)del)) {
            return YES;
        }
    }
    return NO;
}

static id CreateColorMatrixFilter(const KBMColorMatrix *matrix, NSString *name) {
    Class caFilterCls = NSClassFromString(@"CAFilter");
    SEL sel = @selector(filterWithType:);
    if (!caFilterCls || ![caFilterCls respondsToSelector:sel]) return nil;
    id filter = ((id (*)(id, SEL, id))objc_msgSend)(caFilterCls, sel, @"colorMatrix");
    if (!filter) return nil;
    NSValue *val = [NSValue valueWithBytes:matrix objCType:"{CAColorMatrix=ffffffffffffffffffff}"];
    [filter setValue:val forKey:@"inputColorMatrix"];
    [filter setValue:name forKey:@"name"];
    return filter;
}

static inline void RVLog(NSString *msg) {
    const char *cur = getenv("KBM_RVLOG");
    NSString *existing = cur ? [NSString stringWithUTF8String:cur] : @"";
    if (existing.length <= 7000) {
        NSString *updated = [existing stringByAppendingFormat:@"%@\n", msg];
        setenv("KBM_RVLOG", updated.UTF8String, 1);
    }
}

static inline void WWLog(NSString *msg) {
    const char *env = getenv("KBM_WWLOG");
    NSString *cur = env ? [NSString stringWithUTF8String:env] : @"";
    if (cur.length <= 2500) {
        NSString *next = [cur stringByAppendingFormat:@"%@\n", msg];
        setenv("KBM_WWLOG", next.UTF8String, 1);
    }
}

// ---- 색상 / 밝기 계산 --------------------------------------------------

static BOOL StaticColor(UIColor *color, CGFloat *r, CGFloat *g, CGFloat *b, CGFloat *a) {
    if (!color) return NO;

    UIColor *light = [color resolvedColorWithTraitCollection:
        [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleLight]];
    if (![light getRed:r green:g blue:b alpha:a]) {
        CGFloat w = 0;
        if (![light getWhite:&w alpha:a]) return NO;
        *r = *g = *b = w;
    }

    UIColor *dark = [color resolvedColorWithTraitCollection:
        [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleDark]];
    CGFloat dr = 0, dg = 0, db = 0, da = 0;
    if (![dark getRed:&dr green:&dg blue:&db alpha:&da]) {
        CGFloat w = 0;
        if (![dark getWhite:&w alpha:&da]) return NO;
        dr = dg = db = w;
    }

    return fabs(*r - dr) < 0.004 &&
           fabs(*g - dg) < 0.004 &&
           fabs(*b - db) < 0.004 &&
           fabs(*a - da) < 0.004;
}

static UIColor *MapBG(UIColor *color) {
    CGFloat r, g, b, a;
    if (!StaticColor(color, &r, &g, &b, &a)) return color;
    if (a < 0.5) return color;

    CGFloat chroma = fmax(fmax(r, g), b) - fmin(fmin(r, g), b);
    if (chroma > 0.1) return color;

    CGFloat lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    if (lum < 0.85) return color;

    CGFloat w = (1.0 - lum) + 0.11;
    if (w > 0.30) w = 0.30;
    return [UIColor colorWithWhite:w alpha:a];
}

static UIColor *MapBlack(UIView *view, UIColor *color) {
    if (!color) return color;

    const char *cls = class_getName(object_getClass(view));
    if (strstr(cls, "MapSafe") ||
        strstr(cls, "KMViewContainer") ||
        strstr(cls, "MTLMapContainer") ||
        strstr(cls, "TKakaoMapView")) {
        return color;
    }

    UIWindow *win = view.window;
    if (win &&
        view.bounds.size.width  >= win.bounds.size.width  - 1.0 &&
        view.bounds.size.height >= win.bounds.size.height - 1.0) {
        return color;
    }

    UIUserInterfaceStyle style = view.traitCollection.userInterfaceStyle;
    if (style == UIUserInterfaceStyleLight) style = UIUserInterfaceStyleDark;
    UIColor *res = [color resolvedColorWithTraitCollection:
        [UITraitCollection traitCollectionWithUserInterfaceStyle:style]];

    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![res getRed:&r green:&g blue:&b alpha:&a]) {
        CGFloat w = 0;
        if (![res getWhite:&w alpha:&a]) return color;
        r = g = b = w;
    }
    if (a < 0.95) return color;

    CGFloat lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    if (lum >= 0.04) return color;

    for (UIView *sv = view.superview; sv != nil; sv = sv.superview) {
        UIColor *sbg = sv.backgroundColor;
        if (!sbg) continue;

        UIUserInterfaceStyle sstyle = sv.traitCollection.userInterfaceStyle;
        if (sstyle == UIUserInterfaceStyleLight) sstyle = UIUserInterfaceStyleDark;
        UIColor *sres = [sbg resolvedColorWithTraitCollection:
            [UITraitCollection traitCollectionWithUserInterfaceStyle:sstyle]];

        CGFloat sr = 0, sg = 0, sb = 0, sa = 0;
        if (![sres getRed:&sr green:&sg blue:&sb alpha:&sa]) {
            CGFloat sw = 0;
            if (![sres getWhite:&sw alpha:&sa]) continue;
            sr = sg = sb = sw;
        }
        if (sa < 0.95) continue;

        CGFloat slum = 0.2126 * sr + 0.7152 * sg + 0.0722 * sb;
        if (slum >= 0.04 && slum < 0.30) {
            return [UIColor colorWithRed:sr green:sg blue:sb alpha:1.0];
        }
        if (slum >= 0.30) break;
    }
    return [UIColor colorWithWhite:0.149 alpha:1.0];
}

static UIColor *MapText(UIColor *color) {
    CGFloat r, g, b, a;
    if (!StaticColor(color, &r, &g, &b, &a)) return color;
    if (a < 0.30) return color;

    CGFloat chroma = fmax(fmax(r, g), b) - fmin(fmin(r, g), b);
    if (chroma > 0.15) return color;

    CGFloat lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    if (lum >= 0.50) return color;

    CGFloat w = 0.93 - 0.4 * lum;
    return [UIColor colorWithWhite:w alpha:a];
}

static BOOL BgDark(UIView *view) {
    for (UIView *sv = view.superview; sv != nil; sv = sv.superview) {
        if ([sv isKindOfClass:[UIImageView class]]) return NO;
        UIColor *bg = sv.backgroundColor;
        if (!bg) continue;

        UIColor *res = [bg resolvedColorWithTraitCollection:
            [UITraitCollection traitCollectionWithUserInterfaceStyle:sv.traitCollection.userInterfaceStyle]];
        CGFloat r = 0, g = 0, b = 0, a = 0;
        if (![res getRed:&r green:&g blue:&b alpha:&a]) {
            CGFloat w = 0;
            if (![res getWhite:&w alpha:&a]) continue;
            r = g = b = w;
        }
        if (a < 0.5) continue;

        CGFloat lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        return lum < 0.4;
    }
    return YES;
}

// ---- 아이콘 밝기 보정 --------------------------------------------------

static BOOL IsDarkIcon(UIImage *img) {
    CGImageRef cg = img.CGImage;
    if (!cg) return NO;

    uint8_t buf[12 * 12 * 4];
    memset(buf, 0, sizeof(buf));
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(
        buf, 12, 12, 8, 12 * 4, cs,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big
    );
    CGColorSpaceRelease(cs);
    if (!ctx) return NO;

    CGContextDrawImage(ctx, CGRectMake(0, 0, 12, 12), cg);
    CGContextRelease(ctx);

    double lumSum = 0.0, chromaSum = 0.0, alphaSum = 0.0;
    int opaqueCount = 0;

    for (size_t i = 0; i < sizeof(buf); i += 4) {
        double a = buf[i + 3] / 255.0;
        if (a > 0.8) opaqueCount++;
        if (a < 0.30) continue;

        double r = (buf[i + 0] / 255.0) / a;
        double g = (buf[i + 1] / 255.0) / a;
        double b = (buf[i + 2] / 255.0) / a;

        double lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        lumSum += lum * a;

        double chroma = fmax(fmax(r, g), b) - fmin(fmin(r, g), b);
        chromaSum += chroma * a;
        alphaSum += a;
    }

    if (alphaSum < 1.0) return NO;
    if (opaqueCount > 115) return NO;
    if (lumSum / alphaSum >= 0.4) return NO;
    return (chromaSum / alphaSum) < 0.2;
}

static UIImage *LightImage(UIImage *img) {
    if (!img) return img;
    if (img.isSymbolImage) return img;
    if (img.renderingMode == UIImageRenderingModeAlwaysTemplate) return img;
    if (img.size.width > 40.0 || img.size.height > 40.0) return img;

    if (!gImgCache) gImgCache = [NSMapTable weakToStrongObjectsMapTable];
    UIImage *cached = [gImgCache objectForKey:img];
    if (cached) return cached;

    UIImage *out = img;
    if (IsDarkIcon(img)) {
        out = [img imageWithTintColor:[UIColor colorWithWhite:0.92 alpha:1.0]
                        renderingMode:UIImageRenderingModeAlwaysOriginal];
    }
    [gImgCache setObject:out forKey:img];
    [gImgCache setObject:out forKey:out];
    return out;
}

// ---- 광고 숨김 ---------------------------------------------------------

static BOOL AdLayerSize(CALayer *layer, CGFloat w, CGFloat h) {
    if (fabs(h - 90.0) > 1.5) return NO;
    if ([layer.delegate isKindOfClass:[UIView class]]) return NO;
    CGFloat sw = [UIScreen mainScreen].bounds.size.width;
    if (fabs(w - sw) < 1.5) return YES;
    if (fabs(w - 320.0) < 1.5) {
        return strstr(class_getName(object_getClass(layer)), "ImageLayer") != NULL;
    }
    return NO;
}

static void new_lsb(CALayer *self, SEL _cmd, CGRect b) {
    if (AdLayerSize(self, b.size.width, b.size.height)) {
        self.hidden = YES;
    }
    orig_lsb(self, _cmd, b);
}

static void new_lsf(CALayer *self, SEL _cmd, CGRect f) {
    if (AdLayerSize(self, f.size.width, f.size.height)) {
        self.hidden = YES;
    }
    orig_lsf(self, _cmd, f);
}

static void new_dmw_ad(UIView *self, SEL _cmd) {
    orig_dmw(self, _cmd);
    if (self.window) {
        const char *cn = class_getName(object_getClass(self));
        if (strstr(cn, "ShortcutPubransBannerCell") ||
            strstr(cn, "SuggestNearPlaceAdTableViewCell") ||
            strstr(cn, "KMAdFit")) {
            self.hidden = YES;
        }
    }
}

static void ScanLayers(CALayer *layer, int depth, CGFloat targetWidth) {
    if (depth > 6) return;

    for (CALayer *sub in layer.sublayers) {
        if ([sub.delegate isKindOfClass:[UIView class]]) continue;

        CGFloat w = sub.bounds.size.width;
        CGFloat h = sub.bounds.size.height;
        const char *cls = class_getName(object_getClass(sub));

        BOOL hIs90 = fabs(h - 90.0) < 1.5;
        BOOL fullWidthBanner = hIs90 && (fabs(w - targetWidth) < 1.5);
        BOOL imageBanner320 = hIs90 && (fabs(w - 320.0) < 1.5) && (strstr(cls, "ImageLayer") != NULL);

        if ((fullWidthBanner || imageBanner320) && !sub.isHidden) {
            sub.hidden = YES;
            continue;
        }

        if (sub.sublayers.count > 0) {
            ScanLayers(sub, depth + 1, targetWidth);
        }
    }
}

static void ScanAds(UIView *v, CGFloat sw, int depth) {
    if (depth > 40) return;
    const char *cn = class_getName(object_getClass(v));
    if (strstr(cn, "ShortcutPubransBannerCell") ||
        strstr(cn, "SuggestNearPlaceAdTableViewCell") ||
        strstr(cn, "KMAdFit")) {
        if (!v.isHidden) {
            v.hidden = YES;
        }
        return;
    }
    if (strstr(cn, "KMViewContainer")) {
        if (!gOff) {
            ApplyFilter(v);
        }
        return;
    }
    if (v.layer.sublayers.count > v.subviews.count + 2 &&
        (strstr(cn, "PlatformGroupContainer") || strstr(cn, "HostingView"))) {
        if (!SkipHosting(v)) {
            ScanLayers(v.layer, 0, sw);
        }
    }
    for (UIView *sub in v.subviews) {
        ScanAds(sub, sw, depth + 1);
    }
}

static void AdTick(void) {
    UIApplication *app = [UIApplication sharedApplication];
    if (!app || app.applicationState != UIApplicationStateActive) return;
    for (UIScene *scene in app.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            if (w.isHidden) continue;
            ScanAds(w, w.bounds.size.width, 0);
        }
    }
}

// ---- 지도 필터 & 로드뷰 예외 -------------------------------------------

static BOOL HasMapLayer(UIView *view, int depth) {
    if (depth > 6) return NO;

    // V19 원본 바이너리 동작 유지: isHidden / alpha < 0.01 조기 반환 없음.
    const char *cls = class_getName(object_getClass(view));
    if (strstr(cls, "KMMapLayerView") != NULL) {
        return YES;
    }

    for (UIView *sub in view.subviews) {
        if (HasMapLayer(sub, depth + 1)) {
            return YES;
        }
    }
    return NO;
}

static int DetectRoadviewKind(UIView *view) {
    UIWindow *win = view.window;
    if (!win) return 0;
    CGSize winSize = win.bounds.size;
    if (view.bounds.size.width < winSize.width - 1.0 ||
        view.bounds.size.height < winSize.height - 1.0) {
        return 0;
    }
    UIView *root = view.superview.superview ?: view.superview;
    if (!root) return 0;

    int kind = !HasMapLayer(root, 0);
    NSNumber *prev = objc_getAssociatedObject(view, &kLastKindKey);
    if (!prev || [prev intValue] != kind) {
        objc_setAssociatedObject(view, &kLastKindKey, @(kind), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        RVLog([NSString stringWithFormat:@"RV kind=%d root=%s subviews=%lu",
               kind,
               class_getName(object_getClass(root)),
               (unsigned long)root.subviews.count]);
    }
    return kind;
}

static void SplitScan(UIView *root, UIView *view, int depth, BOOL *found,
                      NSMutableString *log, CGFloat winW, CGFloat winH) {
    if (depth > 3 || view.isHidden || view.alpha < 0.01) return;

    CGFloat minW = winW - 1.0;
    CGFloat minY = winH * 0.6;
    CGFloat maxY = winH * 0.75;

    for (UIView *sub in view.subviews) {
        if (sub.isHidden || sub.alpha < 0.01) continue;

        CGRect r = [view convertRect:sub.frame toView:root];

        if (log && log.length < 1400) {
            [log appendFormat:@" d%d %s (%.0f,%.0f %.0fx%.0f)",
             depth,
             class_getName(object_getClass(sub)),
             r.origin.x, r.origin.y, r.size.width, r.size.height];
        }

        if (r.size.width >= minW && r.origin.y >= minY && r.origin.y <= maxY) {
            *found = YES;
        }

        SplitScan(root, sub, depth + 1, found, log, winW, winH);
    }
}

static BOOL IsSplit(UIView *view, BOOL logTree) {
    UIView *root = view.superview.superview ?: view.superview;
    if (!root || !view.window) return NO;

    BOOL found = NO;
    NSMutableString *tree = logTree ? [NSMutableString string] : nil;
    CGSize winSize = view.window.bounds.size;
    SplitScan(root, root, 0, &found, tree, winSize.width, winSize.height);

    if (tree) {
        RVLog([NSString stringWithFormat:@"RVTREE split=%d%@", found, tree]);
    }
    return found;
}

static void SetBottomBackdrop(UIView *view, BOOL enabled) {
    CALayer *existing = nil;
    for (CALayer *sub in view.layer.sublayers) {
        if ([sub.name isEqual:@"kbmapdarkbd"]) {
            existing = sub;
            break;
        }
    }

    if (!enabled) {
        if (existing) {
            [existing removeFromSuperlayer];
        }
        return;
    }

    CGFloat h = view.bounds.size.height;
    CGFloat w = view.bounds.size.width;
    CGFloat y = floor(h * 0.679);
    CGRect frame = CGRectMake(0.0, y, w, h - y);

    if (existing) {
        if (!CGRectEqualToRect(existing.frame, frame)) {
            existing.frame = frame;
        }
        return;
    }

    Class backdropClass = NSClassFromString(@"CABackdropLayer");
    if (!backdropClass) return;

    CALayer *bd = [[backdropClass alloc] init];
    bd.name = @"kbmapdarkbd";
    bd.frame = frame;

    id filter = CreateColorMatrixFilter(&kDarkMapMatrix, @"kbmapdark");
    if (!filter) return;
    bd.filters = @[filter];

    @try {
        [bd setValue:@YES forKey:@"allowsGroupBlending"];
    } @catch (id e) {
    }
    [view.layer addSublayer:bd];
}

static void ApplyFilter(UIView *view) {
    int kind = view.window ? DetectRoadviewKind(view) : 0;

    if (kind == 1) {
        NSMutableArray *kept = [NSMutableArray array];
        for (id f in view.layer.filters) {
            if (![[f valueForKey:@"name"] isEqual:@"kbmapdark"]) {
                [kept addObject:f];
            }
        }
        if (kept.count != view.layer.filters.count) {
            view.layer.filters = kept.count ? kept : nil;
        }

        BOOL split = IsSplit(view, NO);
        NSNumber *prevSplit = objc_getAssociatedObject(view, &kLastSplitKey);
        if (!prevSplit || [prevSplit boolValue] != split) {
            objc_setAssociatedObject(view, &kLastSplitKey, @(split), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            IsSplit(view, YES);
        }
        SetBottomBackdrop(view, split);
        return;
    }

    SetBottomBackdrop(view, NO);

    for (id f in view.layer.filters) {
        if ([[f valueForKey:@"name"] isEqual:@"kbmapdark"]) {
            return;
        }
    }

    id filter = CreateColorMatrixFilter(&kDarkMapMatrix, @"kbmapdark");
    if (!filter) return;
    view.layer.filters = @[filter];
}

// ---- SwiftUI HostingView 스마트 반전 -----------------------------------

static BOOL SkipHosting(UIView *view) {
    const char *cls = class_getName(object_getClass(view));
    if (strstr(cls, "FloatingBar") ||
        strstr(cls, "PillMultiplySelection") ||
        strstr(cls, "WeatherButton") ||
        strstr(cls, "BottomSheetHandler") ||
        strstr(cls, "DisasterPopup") ||
        strstr(cls, "AdButton")) {
        return YES;
    }

    UIWindow *win = view.window;
    if (!win) return YES;

    if (view.bounds.size.width < 40.0 || view.bounds.size.height < 20.0) {
        return YES;
    }
    if (view.bounds.size.width >= win.bounds.size.width - 1.0 &&
        view.bounds.size.height >= win.bounds.size.height - 1.0) {
        return YES;
    }

    for (UIView *v = view; v != nil; v = v.superview) {
        if ([v isKindOfClass:[UINavigationBar class]]) {
            return YES;
        }
    }
    return NO;
}

static void ApplyWW(UIView *view) {
    if ([objc_getAssociatedObject(view, &kWWKey) intValue] == 1) return;
    objc_setAssociatedObject(view, &kWWKey, @(1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    gWWCount++;

    if (orig_viewSet_raw) {
        orig_viewSet_raw(view, @selector(setOverrideUserInterfaceStyle:), UIUserInterfaceStyleLight);
    }

    for (id f in view.layer.filters) {
        if ([[f valueForKey:@"name"] isEqualToString:@"kbmww"]) return;
    }

    id filter = CreateColorMatrixFilter(&kWWFilterMatrix, @"kbmww");
    if (!filter) return;

    NSMutableArray *filters = [NSMutableArray arrayWithArray:view.layer.filters ?: @[]];
    [filters addObject:filter];
    view.layer.filters = filters;
}

static void EvalHosting(UIView *view, int pass) {
    if (!view.window) return;
    if ([objc_getAssociatedObject(view, &kWWKey) intValue] == 1) return;

    if (SkipHosting(view)) {
        WWLog([NSString stringWithFormat:@"p%d SKIP %s",
               pass, class_getName(object_getClass(view))]);
    } else {
        CGRect b = view.bounds;
        if (b.size.width <= 0 || b.size.height <= 0) return;
        double hd = b.size.height * 40.0 / b.size.width;
        if (hd > 90.0) hd = 90.0;
        hd = fmax(hd, 8.0);
        int h = (int)hd;

        int totalPixels = 40 * h;
        uint8_t *buf = calloc((size_t)totalPixels * 4, 1);
        if (!buf) return;
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGContextRef ctx = CGBitmapContextCreate(
            buf, 40, h, 8, 40 * 4, cs,
            kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big
        );
        CGColorSpaceRelease(cs);

        BOOL ok = NO;
        double frac = 0.0, cover = 0.0;

        if (ctx) {
            CGContextTranslateCTM(ctx, 0, (CGFloat)h);
            CGContextScaleCTM(ctx, 40.0 / b.size.width, -(CGFloat)h / b.size.height);

            UIGraphicsPushContext(ctx);
            ok = [view drawViewHierarchyInRect:view.bounds afterScreenUpdates:NO];
            UIGraphicsPopContext();

            BOOL hasNonZeroAlpha = NO;
            for (int i = 0; i < totalPixels; i++) {
                if (buf[i * 4 + 3] != 0) { hasNonZeroAlpha = YES; break; }
            }
            if (!hasNonZeroAlpha) {
                [view.layer renderInContext:ctx];
                ok = YES;
            }
            CGContextRelease(ctx);

            int opaque = 0, white = 0;
            for (int i = 0; i < totalPixels; i++) {
                double a = buf[i * 4 + 3] / 255.0;
                if (a < 0.9) continue;
                opaque++;

                double r = (buf[i * 4 + 0] / 255.0) / a;
                double g = (buf[i * 4 + 1] / 255.0) / a;
                double bl = (buf[i * 4 + 2] / 255.0) / a;
                if (fmin(fmin(r, g), bl) > 0.88) white++;
            }
            free(buf);

            cover = (double)opaque / (double)totalPixels;
            frac  = (opaque > 0) ? ((double)white / (double)opaque) : 0.0;
        } else {
            free(buf);
        }

        WWLog([NSString stringWithFormat:@"p%d %s ok=%d frac=%.2f cover=%.2f",
               pass, class_getName(object_getClass(view)), ok, frac, cover]);

        if (ok && ((cover > 0.2 && frac > 0.70) || (cover > 0.02 && frac > 0.90))) {
            ApplyWW(view);
            return;
        }
    }

    if (pass <= 3) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            EvalHosting(view, pass + 1);
        });
    }
}

// ---- UIKit 후킹 --------------------------------------------------------

static void new_viewSet(UIView *self, SEL _cmd, UIUserInterfaceStyle style) {
    orig_viewSet(self, _cmd, UIUserInterfaceStyleDark);
}

static void new_vcSet(UIViewController *self, SEL _cmd, UIUserInterfaceStyle style) {
    orig_vcSet(self, _cmd, UIUserInterfaceStyleDark);
}

static UIStatusBarStyle new_sbs(id self, SEL _cmd) {
    return UIStatusBarStyleLightContent;
}

static void new_vwa(UIViewController *self, SEL _cmd, BOOL animated) {
    if (!gSeenVCClasses) gSeenVCClasses = [NSMutableSet set];
    NSString *clsName = NSStringFromClass(object_getClass(self));
    if (![gSeenVCClasses containsObject:clsName]) {
        [gSeenVCClasses addObject:clsName];
        if (!gPatchedSBClasses) gPatchedSBClasses = [NSMutableSet set];

        for (Class c = object_getClass(self); c != Nil; c = class_getSuperclass(c)) {
            NSString *cName = NSStringFromClass(c);
            if ([gPatchedSBClasses containsObject:cName]) break;
            [gPatchedSBClasses addObject:cName];

            unsigned int count = 0;
            Method *methods = class_copyMethodList(c, &count);
            for (unsigned int i = 0; i < count; i++) {
                if (method_getName(methods[i]) == @selector(preferredStatusBarStyle)) {
                    method_setImplementation(methods[i], (IMP)new_sbs);
                }
            }
            free(methods);
            if (c == [UIViewController class]) break;
        }
        [self setNeedsStatusBarAppearanceUpdate];
    }

    if (self.overrideUserInterfaceStyle != UIUserInterfaceStyleDark) {
        self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    }
    orig_vwa(self, _cmd, animated);
}

static void new_lbg(CALayer *self, SEL _cmd, CGColorRef cg) {
    if (cg) {
        UIColor *orig = [UIColor colorWithCGColor:cg];
        UIColor *mapped = MapBG(orig);
        if (mapped != orig && !LayerInWW(self)) {
            cg = mapped.CGColor;
        }
    }
    orig_lbg(self, _cmd, cg);
}

static void new_setBG(UIView *self, SEL _cmd, UIColor *color) {
    if (InWW(self)) {
        orig_setBG(self, _cmd, color);
        return;
    }
    UIColor *mapped = MapBG(color);
    if (self.window) {
        mapped = MapBlack(self, mapped);
    }
    orig_setBG(self, _cmd, mapped);
}

static void FixAttr(UILabel *lbl) {
    NSAttributedString *attr = lbl.attributedText;
    if (attr.length == 0 || !BgDark(lbl)) return;

    __block BOOL changed = NO;
    NSMutableAttributedString *mut = [attr mutableCopy];
    [attr enumerateAttribute:NSForegroundColorAttributeName
                     inRange:NSMakeRange(0, attr.length)
                     options:0
                  usingBlock:^(id val, NSRange range, BOOL *stop) {
        if ([val isKindOfClass:[UIColor class]]) {
            UIColor *mapped = MapText((UIColor *)val);
            if (mapped != val) {
                [mut addAttribute:NSForegroundColorAttributeName value:mapped range:range];
                changed = YES;
            }
        }
    }];
    if (changed) lbl.attributedText = mut;
}

static void new_dmw(UIView *self, SEL _cmd) {
    orig_dmw(self, _cmd);

    if (!self.window) return;

    const char *cls = class_getName(object_getClass(self));
    if (strstr(cls, "ShortcutPubransBannerCell") ||
        strstr(cls, "SuggestNearPlaceAdTableViewCell") ||
        strstr(cls, "KMAdFit")) {
        self.hidden = YES;
        return;
    }

    if (!InWW(self)) {
        UIColor *bg = MapBlack(self, MapBG(self.backgroundColor));
        if (bg != self.backgroundColor) {
            self.backgroundColor = bg;
        }

        if ([self isKindOfClass:[UILabel class]]) {
            UILabel *lbl = (UILabel *)self;
            UIColor *tc = MapText(lbl.textColor);
            if (tc != lbl.textColor && BgDark(lbl)) {
                lbl.textColor = tc;
            }
            FixAttr(lbl);
        } else if ([self isKindOfClass:[UIButton class]]) {
            UIButton *btn = (UIButton *)self;
            if (BgDark(btn)) {
                UIColor *tc = [btn titleColorForState:UIControlStateNormal];
                UIColor *mt = MapText(tc);
                if (tc && mt != tc) [btn setTitleColor:mt forState:UIControlStateNormal];

                UIImage *img = [btn imageForState:UIControlStateNormal];
                UIImage *li = LightImage(img);
                if (img && li != img) [btn setImage:li forState:UIControlStateNormal];
            }
        } else if ([self isKindOfClass:[UIImageView class]]) {
            UIImageView *iv = (UIImageView *)self;
            if (BgDark(iv)) {
                UIImage *li = LightImage(iv.image);
                if (iv.image && li != iv.image) iv.image = li;

                if (iv.image.renderingMode == UIImageRenderingModeAlwaysTemplate) {
                    CGFloat r, g, b, a;
                    if (StaticColor(iv.tintColor, &r, &g, &b, &a)) {
                        CGFloat chroma = fmax(fmax(r, g), b) - fmin(fmin(r, g), b);
                        if (chroma < 0.15) {
                            CGFloat lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
                            if (lum < 0.25) {
                                iv.tintColor = [UIColor colorWithWhite:0.92 alpha:1.0];
                            }
                        }
                    }
                }
            }
        }
    }

    if (strstr(cls, "TitleDynamicBizTagView")) {
        ApplyWW(self);
    } else if (strstr(cls, "HostingView")) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            EvalHosting(self, 0);
        });
    }
}

static void new_setText(UILabel *self, SEL _cmd, UIColor *color) {
    if (self.window && !InWW(self)) {
        UIColor *mapped = MapText(color);
        if (mapped != color && BgDark(self)) {
            color = mapped;
        }
    }
    orig_setText(self, _cmd, color);
}

static void new_setImg(UIImageView *self, SEL _cmd, UIImage *img) {
    if (img && self.window && !InWW(self) && BgDark(self)) {
        img = LightImage(img);
    }
    orig_setImg(self, _cmd, img);
}

static void new_dmtw(id self, SEL _cmd) {
    if (orig_dmtw) orig_dmtw(self, _cmd);
    if ([self isKindOfClass:[UIView class]]) {
        ApplyFilter((UIView *)self);
    }
}

static void ApplyExisting(UIView *view) {
    if (strstr(class_getName(object_getClass(view)), "KMViewContainer")) {
        ApplyFilter(view);
    }
    for (UIView *sub in view.subviews) {
        ApplyExisting(sub);
    }
}

static void TryInstall(void) {
    if (gInstalled) return;
    Class cls = objc_getClass("KMViewContainer");
    if (!cls) {
        unsigned int count = 0;
        Class *list = objc_copyClassList(&count);
        for (unsigned int i = 0; i < count && !cls; i++) {
            const char *name = class_getName(list[i]);
            size_t len = strlen(name);
            if (len >= 15 && strcmp(name + len - 15, "KMViewContainer") == 0) {
                cls = list[i];
            }
        }
        free(list);
    }
    if (!cls) return;
    Method m = class_getInstanceMethod(cls, @selector(didMoveToWindow));
    if (!m) return;
    gInstalled = YES;
    orig_dmtw = (void (*)(id, SEL))method_getImplementation(m);
    if (!class_addMethod(cls, @selector(didMoveToWindow), (IMP)new_dmtw, method_getTypeEncoding(m))) {
        method_setImplementation(m, (IMP)new_dmtw);
    }
    UIApplication *app = [UIApplication sharedApplication];
    if (!app) return;
    for (UIScene *scene in app.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            ApplyExisting(w);
        }
    }
}

static void ForceAll(void) {
    UIApplication *app = [UIApplication sharedApplication];
    if (!app) return;
    for (UIScene *scene in app.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            if (w.overrideUserInterfaceStyle != UIUserInterfaceStyleDark) {
                w.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
            }
        }
    }
}

static void RegisterMarkerClass(const char *name) {
    if (!objc_getClass(name)) {
        Class cls = objc_allocateClassPair([NSObject class], name, 0);
        if (cls) objc_registerClassPair(cls);
    }
}

// ---- 진입점 ------------------------------------------------------------

__attribute__((constructor))
static void KakaoMapDarkInit(void) {
    @autoreleasepool {
        if (!IsTargetProcess()) return;

        RegisterDarkModule();
        gOff = [[NSUserDefaults standardUserDefaults] boolForKey:kDarkOffKey];

        Method m;
        if ((m = class_getInstanceMethod([CALayer class], @selector(setBounds:)))) {
            orig_lsb = (void (*)(CALayer *, SEL, CGRect))method_getImplementation(m);
            method_setImplementation(m, (IMP)new_lsb);
        }
        if ((m = class_getInstanceMethod([CALayer class], @selector(setFrame:)))) {
            orig_lsf = (void (*)(CALayer *, SEL, CGRect))method_getImplementation(m);
            method_setImplementation(m, (IMP)new_lsf);
        }

        if (gOff) {
            if ((m = class_getInstanceMethod([UIView class], @selector(didMoveToWindow)))) {
                orig_dmw = (void (*)(UIView *, SEL))method_getImplementation(m);
                method_setImplementation(m, (IMP)new_dmw_ad);
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                [NSTimer scheduledTimerWithTimeInterval:0.15 repeats:YES block:^(NSTimer *t) {
                    AdTick();
                }];
            });
            return;
        }

        RegisterMarkerClass("KBMDarkV4Marker");

        if ((m = class_getInstanceMethod([UIView class], @selector(setOverrideUserInterfaceStyle:)))) {
            orig_viewSet = orig_viewSet_raw = (void (*)(UIView *, SEL, UIUserInterfaceStyle))method_getImplementation(m);
            method_setImplementation(m, (IMP)new_viewSet);
        }
        if ((m = class_getInstanceMethod([UIViewController class], @selector(setOverrideUserInterfaceStyle:)))) {
            orig_vcSet = (void (*)(UIViewController *, SEL, UIUserInterfaceStyle))method_getImplementation(m);
            method_setImplementation(m, (IMP)new_vcSet);
        }
        if ((m = class_getInstanceMethod([UIViewController class], @selector(viewWillAppear:)))) {
            orig_vwa = (void (*)(UIViewController *, SEL, BOOL))method_getImplementation(m);
            method_setImplementation(m, (IMP)new_vwa);
        }
        if ((m = class_getInstanceMethod([UIView class], @selector(setBackgroundColor:)))) {
            orig_setBG = (void (*)(UIView *, SEL, UIColor *))method_getImplementation(m);
            method_setImplementation(m, (IMP)new_setBG);
        }
        if ((m = class_getInstanceMethod([UIView class], @selector(didMoveToWindow)))) {
            orig_dmw = (void (*)(UIView *, SEL))method_getImplementation(m);
            method_setImplementation(m, (IMP)new_dmw);
        }
        if ((m = class_getInstanceMethod([UILabel class], @selector(setTextColor:)))) {
            orig_setText = (void (*)(UILabel *, SEL, UIColor *))method_getImplementation(m);
            method_setImplementation(m, (IMP)new_setText);
        }
        if ((m = class_getInstanceMethod([UIImageView class], @selector(setImage:)))) {
            orig_setImg = (void (*)(UIImageView *, SEL, UIImage *))method_getImplementation(m);
            method_setImplementation(m, (IMP)new_setImg);
        }
        if ((m = class_getInstanceMethod([CALayer class], @selector(setBackgroundColor:)))) {
            orig_lbg = (void (*)(CALayer *, SEL, CGColorRef))method_getImplementation(m);
            method_setImplementation(m, (IMP)new_lbg);
        }

        RegisterMarkerClass("KBMDarkV3Marker");

        dispatch_async(dispatch_get_main_queue(), ^{
            [NSTimer scheduledTimerWithTimeInterval:0.15 repeats:YES block:^(NSTimer *t) {
                AdTick();
            }];
            TryInstall();
            ForceAll();
        });

        for (NSNotificationName name in @[UIWindowDidBecomeVisibleNotification, UIWindowDidBecomeKeyNotification]) {
            [[NSNotificationCenter defaultCenter] addObserverForName:name
                                                              object:nil
                                                               queue:[NSOperationQueue mainQueue]
                                                          usingBlock:^(NSNotification *n) {
                if ([n.object isKindOfClass:[UIWindow class]]) {
                    UIWindow *w = (UIWindow *)n.object;
                    if (w.overrideUserInterfaceStyle != UIUserInterfaceStyleDark) {
                        w.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
                    }
                }
            }];
        }

        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *n) {
            ForceAll();
        }];

        for (NSNumber *d in @[@0.5, @1.5, @3, @6, @10]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)([d doubleValue] * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                TryInstall();
                ForceAll();
            });
        }
    }
}
