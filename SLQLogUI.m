#import "SLQLogUI.h"
#import "SLLog.h"
#import <objc/runtime.h>

#pragma clang diagnostic ignored "-Wdeprecated-declarations"

static NSString *const kSLQBallCenterKey = @"SLQBallCenter";
static const NSInteger kSLQBallTag = 0x5B1A01;
static __weak UIButton *gSLQBall = nil;

void SLProbeRun(void);
void SLQQSettingsOpen(void);
void SLQShowLog(void);

#pragma mark - 日志页

@interface SLQLogVC : UIViewController
@end

@interface SLQLogVC () {
    UITextView *_tv;
    UILabel *_head;
    NSTimer *_tick;
}
@end

@implementation SLQLogVC

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithWhite:0.09 alpha:1.0];
    CGRect b = self.view.bounds;
    CGFloat w = b.size.width, h = b.size.height;

    _head = [[UILabel alloc] initWithFrame:CGRectMake(12, 44, w - 24, 34)];
    _head.numberOfLines = 3;
    _head.font = [UIFont systemFontOfSize:9];
    _head.textColor = [UIColor colorWithWhite:0.72 alpha:1.0];
    [self.view addSubview:_head];

    _tv = [[UITextView alloc] initWithFrame:CGRectMake(8, 84, w - 16, h - 84 - 96)];
    _tv.editable = NO;
    _tv.backgroundColor = [UIColor colorWithWhite:0.05 alpha:1.0];
    _tv.textColor = [UIColor colorWithRed:0.58 green:0.95 blue:0.68 alpha:1.0];
    _tv.font = [UIFont fontWithName:@"Menlo" size:9] ?: [UIFont systemFontOfSize:9];
    [self.view addSubview:_tv];

    NSArray<NSString *> *titles = @[@"复制全部", @"重新Dump", @"清空", @"关闭"];
    CGFloat bw = (w - 16 - 24) / 4.0;
    for (NSInteger i = 0; i < 4; i++) {
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
        btn.frame = CGRectMake(8 + i * (bw + 8), h - 76, bw, 40);
        btn.backgroundColor = [UIColor colorWithWhite:0.22 alpha:1.0];
        btn.titleLabel.font = [UIFont systemFontOfSize:12];
        [btn setTitle:titles[(NSUInteger)i] forState:UIControlStateNormal];
        [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        btn.tag = i;
        btn.layer.cornerRadius = 8;
        [btn addTarget:self action:@selector(tap:) forControlEvents:UIControlEventTouchUpInside];
        [self.view addSubview:btn];
    }
    [self reload];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reload];
    if (!_tick) {
        _tick = [NSTimer scheduledTimerWithTimeInterval:1.5 target:self selector:@selector(tickFired:) userInfo:nil repeats:YES];
    }
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [_tick invalidate];
    _tick = nil;
}

- (void)tickFired:(NSTimer *)t {
    if (_tv.isDragging || _tv.isTracking) return;
    [self reload];
}

- (void)reload {
    NSString *mem = SLLogMemText();
    NSString *file = [SLLog tailLines:2000];
    NSString *body = nil;
    if (mem.length && file.length) {
        body = [mem stringByAppendingFormat:@"\n==== 文件尾部 ====\n%@", file];
    } else if (mem.length) {
        body = mem;
    } else if (file.length) {
        body = file;
    } else {
        body = @"(还没有日志：tweak 没起来，或这条路径不可写)";
    }
    CGPoint off = _tv.contentOffset;
    _tv.text = body;
    if (off.y > 0) _tv.contentOffset = off;

    NSString *path = [SLLog filePath];
    _head.text = [NSString stringWithFormat:@"%@\n路径可写:%@  文件可读:%@  内存行:%lu",
                  path.length ? path : @"(无路径)",
                  [[NSFileManager defaultManager] isWritableFileAtPath:path] ? @"Y" : @"N",
                  [SLLog fileReadable] ? @"Y" : @"N",
                  (unsigned long)[mem componentsSeparatedByString:@"\n"].count];
}

- (void)tap:(UIButton *)b {
    switch (b.tag) {
        case 0: {
            [UIPasteboard generalPasteboard].string = _tv.text;
            [b setTitle:@"已复制" forState:UIControlStateNormal];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [b setTitle:@"复制全部" forState:UIControlStateNormal];
            });
            break;
        }
        case 1: {
            [b setTitle:@"Dump中" forState:UIControlStateNormal];
            dispatch_async(dispatch_get_global_queue(0, 0), ^{
                SLProbeRun();
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{ [self reload]; });
            });
            break;
        }
        case 2:
            [SLLog clear];
            SLLogClearMem();
            [self reload];
            break;
        default:
            [self dismissViewControllerAnimated:YES completion:nil];
            break;
    }
}

@end

#pragma mark - 球

@interface SLQBall : UIButton
@end

@implementation SLQBall

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor colorWithWhite:0.16 alpha:0.8];
        self.layer.cornerRadius = frame.size.width / 2.0;
        self.clipsToBounds = YES;
        self.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
        self.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.35].CGColor;
        [self setTitle:@"声" forState:UIControlStateNormal];
        self.titleLabel.font = [UIFont boldSystemFontOfSize:16];
        [self setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        [self addTarget:self action:@selector(onTap) forControlEvents:UIControlEventTouchUpInside];
        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(onPan:)];
        [self addGestureRecognizer:pan];
        UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(onLong:)];
        lp.minimumPressDuration = 0.5;
        [self addGestureRecognizer:lp];
    }
    return self;
}

- (void)onLong:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    SLQShowLog();
}

- (void)onTap {
    SLQQSettingsOpen();
}

void SLQShowLog(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *w = [UIApplication sharedApplication].keyWindow;
        UIViewController *top = w.rootViewController;
        while (top.presentedViewController) top = top.presentedViewController;
        if (!top) return;
        if ([top isKindOfClass:[SLQLogVC class]]) return;
        SLQLogVC *vc = [[SLQLogVC alloc] init];
        vc.modalPresentationStyle = UIModalPresentationFullScreen;
        [top presentViewController:vc animated:YES completion:nil];
    });
}

- (void)onPan:(UIPanGestureRecognizer *)g {
    UIView *host = self.superview;
    if (!host) return;
    CGPoint t = [g translationInView:host];
    CGPoint c = self.center;
    CGFloat half = self.bounds.size.width / 2.0;
    c.x += t.x;
    c.y += t.y;
    c.x = MAX(half + 4, MIN(host.bounds.size.width - half - 4, c.x));
    c.y = MAX(half + 8, MIN(host.bounds.size.height - half - 8, c.y));
    self.center = c;
    [g setTranslation:CGPointZero inView:host];
    if (g.state == UIGestureRecognizerStateEnded) {
        [[NSUserDefaults standardUserDefaults] setObject:@{@"x": @(c.x), @"y": @(c.y)}
                                                 forKey:kSLQBallCenterKey];
    }
}

@end

#pragma mark - 挂载

static UIWindow *SLQCurrentWindow(void) {
    UIApplication *app = [UIApplication sharedApplication];
    UIWindow *w = app.keyWindow;
    if (!w) {
        for (UIWindow *x in app.windows) { if (x.isKeyWindow) { w = x; break; } }
    }
    if (!w) {
        for (UIWindow *x in app.windows) {
            if (x.windowLevel == UIWindowLevelNormal && !x.hidden) { w = x; break; }
        }
    }
    return w;
}

void SLQAttachBall(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIApplication *app = [UIApplication sharedApplication];
        UIWindow *w = SLQCurrentWindow();
        if (!w) {
            for (UIWindow *x in app.windows) {
                if (x.windowLevel == UIWindowLevelNormal || x.isKeyWindow) { w = x; break; }
            }
        }
        if (!w) return;

        // 已经在某个窗口里就不再动（拖动中也不能重置位置）
        UIButton *existing = (UIButton *)gSLQBall;
        if (existing) {
            if (existing.superview) {
                if (existing.superview != w) [w bringSubviewToFront:existing];
                return;
            }
        }
        if ([w viewWithTag:kSLQBallTag]) { gSLQBall = (UIButton *)[w viewWithTag:kSLQBallTag]; return; }

        CGFloat size = 46;
        CGPoint c = CGPointMake(w.bounds.size.width - 34, w.bounds.size.height * 0.55);
        NSDictionary *saved = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kSLQBallCenterKey];
        if (saved[@"x"] && saved[@"y"]) {
            c = CGPointMake([saved[@"x"] doubleValue], [saved[@"y"] doubleValue]);
        }
        SLQBall *ball = [[SLQBall alloc] initWithFrame:CGRectMake(0, 0, size, size)];
        ball.tag = kSLQBallTag;
        ball.center = c;
        [w addSubview:ball];
        [w bringSubviewToFront:ball];
        gSLQBall = ball;
        SLLog(@"QQ 球已挂载：window=%@ level=%.0f frame=%@", NSStringFromClass([w class]), w.windowLevel, NSStringFromCGRect(w.bounds));
    });
}

void SLQRequestDump(void) {
    dispatch_async(dispatch_get_global_queue(0, 0), ^{ SLProbeRun(); });
}

void SLQInstall(void) {
    // 每次 key window 出现都补一次，QQ 切页/换 window 时球不会丢
    Class wc = [UIWindow class];
    SEL sel = @selector(makeKeyAndVisible);
    Method m = class_getInstanceMethod(wc, sel);
    if (m) {
        IMP orig = method_getImplementation(m);
        method_setImplementation(m, imp_implementationWithBlock(^(id self_) {
            ((void (*)(id, SEL))orig)(self_, sel);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ SLQAttachBall(); });
        }));
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ SLQAttachBall(); });

    // QQ 登录页和主界面不是同一个 window，球会跟着旧 window 一起消失。
    // 这里每 2 秒检查一次：球不在任何窗口里就重新挂到当前 key window。
    static dispatch_source_t ticker = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        ticker = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        dispatch_source_set_timer(ticker, DISPATCH_TIME_NOW, (uint64_t)(2 * NSEC_PER_SEC), (uint64_t)(0.3 * NSEC_PER_SEC));
        dispatch_source_set_event_handler(ticker, ^{
            UIButton *b = (UIButton *)gSLQBall;
            if (b && b.superview) return;
            if ([[UIApplication sharedApplication].windows count] == 0) return;
            SLQAttachBall();
        });
        dispatch_resume(ticker);
    });
}
