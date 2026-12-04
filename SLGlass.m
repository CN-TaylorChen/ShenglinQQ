#import "SLGlass.h"

UIColor *SLGlassCellColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        return tc.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithWhite:1.0 alpha:0.06]
            : [UIColor colorWithWhite:1.0 alpha:0.34];
    }];
}

UIColor *SLGlassHairlineColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        return tc.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithWhite:1.0 alpha:0.16]
            : [UIColor colorWithWhite:1.0 alpha:0.55];
    }];
}

UIColor *SLGlassPillFillColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        return tc.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithWhite:1.0 alpha:0.14]
            : [UIColor colorWithWhite:1.0 alpha:0.60];
    }];
}

static UIVisualEffectView *SLMakePillShell(CGRect frame) {
    UIVisualEffectView *v = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial]];
    v.frame = frame;
    v.layer.cornerRadius = CGRectGetHeight(frame) / 2.0;
    v.layer.cornerCurve = kCACornerCurveContinuous;
    v.layer.masksToBounds = YES;
    v.layer.borderWidth = 0.8;
    v.layer.borderColor = SLGlassHairlineColor().CGColor;
    v.userInteractionEnabled = NO;
    return v;
}

static UIView *SLMakeFlatPill(CGRect frame) {
    UIView *v = [[UIView alloc] initWithFrame:frame];
    v.backgroundColor = SLGlassPillFillColor();
    v.layer.cornerRadius = CGRectGetHeight(frame) / 2.0;
    v.layer.cornerCurve = kCACornerCurveContinuous;
    v.layer.borderWidth = 0.8;
    v.layer.borderColor = SLGlassHairlineColor().CGColor;
    v.userInteractionEnabled = NO;
    return v;
}

void SLApplyGlassTable(UITableView *tv) {
    if (!tv) return;
    tv.backgroundColor = [UIColor clearColor];
    UIVisualEffectView *veil = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial]];
    tv.backgroundView = veil;
}

UIVisualEffectView *SLInstallGlassBackdrop(UIView *host) {
    if (!host) return nil;
    host.backgroundColor = [UIColor clearColor];
    UIVisualEffectView *veil = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial]];
    veil.frame = host.bounds;
    veil.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    veil.userInteractionEnabled = NO;
    [host insertSubview:veil atIndex:0];
    return veil;
}

static UIControl *SLMakePillHit(CGRect bounds, id target, SEL action) {
    UIControl *hit = [[UIControl alloc] initWithFrame:bounds];
    hit.backgroundColor = [UIColor clearColor];
    if (target && action) {
        [hit addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    }
    return hit;
}

UIBarButtonItem *SLPillBarItem(NSString *title, id target, SEL action) {
    CGFloat h = 32.0;
    UIFont *font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    CGSize ts = [title sizeWithAttributes:@{NSFontAttributeName: font}];
    CGFloat w = ceil(ts.width) + 26.0;

    UIView *box = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, h)];
    UIView *shell = SLMakeFlatPill(box.bounds);
    [box addSubview:shell];

    UILabel *lab = [[UILabel alloc] initWithFrame:shell.bounds];
    lab.text = title;
    lab.font = font;
    lab.textColor = [UIColor labelColor];
    lab.textAlignment = NSTextAlignmentCenter;
    [shell addSubview:lab];

    [box addSubview:SLMakePillHit(box.bounds, target, action)];
    return [[UIBarButtonItem alloc] initWithCustomView:box];
}

UIBarButtonItem *SLPillIconBarItem(NSString *_Nullable systemName,
                                   NSString *_Nullable fallbackTitle,
                                   id target, SEL action) {
    CGFloat h = 32.0;
    if (!systemName.length) return SLPillBarItem(fallbackTitle ?: @"返回", target, action);

    UIImage *icon = [UIImage systemImageNamed:systemName];
    if (!icon) icon = [UIImage systemImageNamed:@"chevron.left"];
    if (!icon) return SLPillBarItem(fallbackTitle ?: @"返回", target, action);

    CGFloat w = 40.0;
    UIView *box = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, h)];
    UIView *shell = SLMakeFlatPill(box.bounds);
    [box addSubview:shell];

    CGFloat side = 17.0;
    UIImageView *iv = [[UIImageView alloc] initWithImage:icon];
    iv.tintColor = [UIColor labelColor];
    iv.contentMode = UIViewContentModeScaleAspectFit;
    iv.frame = CGRectMake((w - side) / 2.0, (h - side) / 2.0, side, side);
    [shell addSubview:iv];

    [box addSubview:SLMakePillHit(box.bounds, target, action)];
    return [[UIBarButtonItem alloc] initWithCustomView:box];
}

UIView *SLPillTitleView(NSString *text) {
    UIFont *font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    CGSize ts = [text sizeWithAttributes:@{NSFontAttributeName: font}];
    CGFloat H = 32.0;
    CGFloat padX = 12.0;
    CGFloat tw = ceil(ts.width);
    CGFloat W = tw + padX * 2.0;

    UIView *box = [[UIView alloc] initWithFrame:CGRectMake(0, 0, W, H)];
    UIVisualEffectView *pill = SLMakePillShell(box.bounds);
    [box addSubview:pill];

    UILabel *lab = [[UILabel alloc] initWithFrame:CGRectMake(padX, (H - ceil(ts.height)) / 2.0, tw, ceil(ts.height))];
    lab.text = text;
    lab.font = font;
    lab.textColor = [UIColor labelColor];
    [pill.contentView addSubview:lab];
    return box;
}

@interface SLPopGestureKeeper : NSObject <UIGestureRecognizerDelegate>
@end

@implementation SLPopGestureKeeper
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    UIResponder *r = g.view;
    while (r && ![r isKindOfClass:[UINavigationController class]]) r = [r nextResponder];
    UINavigationController *nav = (UINavigationController *)r;
    if (![nav isKindOfClass:[UINavigationController class]]) return NO;
    return nav.viewControllers.count > 1;
}
@end

@interface UIViewController (SLPillBackTap)
- (void)sl_pillBackTap;
@end

@implementation UIViewController (SLPillBackTap)
- (void)sl_pillBackTap {
    UINavigationController *nav = self.navigationController;
    if (nav && nav.viewControllers.count > 1) {
        [nav popViewControllerAnimated:YES];
    } else {
        [self dismissViewControllerAnimated:YES completion:nil];
    }
}
@end

void SLInstallPillBack(UIViewController *vc) {
    if (!vc) return;
    if (vc.navigationItem.leftBarButtonItem) return;
    vc.navigationItem.hidesBackButton = YES;
    vc.navigationItem.leftBarButtonItem =
        SLPillIconBarItem(@"chevron.backward", @"返回", vc, @selector(sl_pillBackTap));
    __weak UIViewController *weakVC = vc;
    dispatch_async(dispatch_get_main_queue(), ^{
        UINavigationController *nav = weakVC.navigationController;
        UIGestureRecognizer *g = nav.interactivePopGestureRecognizer;
        if (!g) return;
        static SLPopGestureKeeper *keeper = nil;
        if (!keeper) keeper = [[SLPopGestureKeeper alloc] init];
        g.delegate = keeper;
    });
}
