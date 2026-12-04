#import "SLQQAudition.h"
#import "SLGlass.h"
#import "SLLog.h"
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>

void SLLogFlushNow(void);
void SLTTSSynthesize(NSString *text, BOOL play, void (^done)(BOOL ok, NSString *err));
void SLTTSPrepareSendFromMP3(NSString *text, void (^done)(BOOL ok, NSString *err));
void SLTTSSendNow(void (^done)(BOOL ok, NSString *msg));
NSString *SLTTSFile(NSString *name);
void SLTTSCancelPending(void);
void SLQQClearDetectedInput(void);

static NSString *SLQTimeText(double t) {
    if (t < 0 || !isfinite(t)) t = 0;
    int m = (int)(t / 60.0);
    int s = (int)(t + 0.5) - m * 60;
    if (s >= 60) { s = 0; m++; }
    return [NSString stringWithFormat:@"%d:%02d", m, s];
}

#pragma mark - 声波条

@interface SLQWaveBars : UIView
@property (nonatomic, assign) CGFloat progress;
@end

@implementation SLQWaveBars {
    NSMutableArray<UIView *> *_bars;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _bars = [NSMutableArray array];
        self.userInteractionEnabled = NO;
        self.backgroundColor = [UIColor clearColor];
        for (NSInteger i = 0; i < 30; i++) {
            UIView *b = [[UIView alloc] initWithFrame:CGRectZero];
            b.backgroundColor = [UIColor colorWithWhite:0.78 alpha:1];
            [_bars addObject:b];
            [self addSubview:b];
        }
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    NSUInteger n = _bars.count;
    if (n == 0 || w < 4 || h < 4) return;
    CGFloat gap = 2.0;
    CGFloat bw = MAX(0.8, (w - gap * (CGFloat)(n - 1)) / (CGFloat)n);
    for (NSUInteger i = 0; i < n; i++) {
        double a = sin((double)i * 0.62) * 0.32 + sin((double)i * 1.37 + 1.1) * 0.22;
        double ratio = 0.5 + a;
        if (ratio < 0.14) ratio = 0.14;
        if (ratio > 1.0) ratio = 1.0;
        CGFloat bh = MAX(3.0, (CGFloat)ratio * h);
        UIView *b = _bars[i];
        b.frame = CGRectMake((CGFloat)i * (bw + gap), (h - bh) / 2.0, bw, bh);
        b.layer.cornerRadius = MIN(bw, 4.0) / 2.0;
    }
    [self sl_recolor];
}

- (void)setProgress:(CGFloat)progress {
    _progress = progress;
    [self sl_recolor];
}

- (void)sl_recolor {
    CGFloat p = MAX(0.0, MIN(1.0, _progress));
    UIColor *on = [UIColor systemTealColor];
    UIColor *off = [UIColor colorWithWhite:0.78 alpha:1];
    NSUInteger n = _bars.count;
    for (NSUInteger i = 0; i < n; i++) {
        double edge = ((double)i + 0.5) / (double)n;
        _bars[i].backgroundColor = edge <= p ? on : off;
    }
}
@end

#pragma mark - 试听页

@interface SLQQAuditionVC : UIViewController <AVAudioPlayerDelegate>
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) void (^onClose)(void);
@property (nonatomic, strong) AVAudioPlayer *player;
@property (nonatomic, strong) NSTimer *ticker;
@property (nonatomic, strong) SLQWaveBars *wave;
@property (nonatomic, weak) UILabel *hint;
@property (nonatomic, weak) UILabel *cur;
@property (nonatomic, weak) UILabel *total;
@property (nonatomic, weak) UIButton *playButton;
@property (nonatomic, weak) UIButton *sendButton;
@property (nonatomic, assign) double duration;
@property (nonatomic, assign) BOOL ready;
@property (nonatomic, assign) BOOL sending;
@end

@implementation SLQQAuditionVC

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.42];
    UIColor *tint = [UIColor systemTealColor];

    CGFloat cardW = MIN(310.0, self.view.bounds.size.width - 36.0);
    CGFloat cardH = 356.0;
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake((self.view.bounds.size.width - cardW) / 2.0,
                                                          (self.view.bounds.size.height - cardH) / 2.0,
                                                          cardW, cardH)];
    card.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin |
                            UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    card.layer.cornerRadius = 26.0;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.shadowColor = [UIColor blackColor].CGColor;
    card.layer.shadowOpacity = 0.3;
    card.layer.shadowRadius = 30.0;
    card.layer.shadowOffset = CGSizeMake(0, 14);
    [self.view addSubview:card];

    UIVisualEffectView *glass = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
    glass.frame = card.bounds;
    glass.layer.cornerRadius = 26.0;
    glass.layer.cornerCurve = kCACornerCurveContinuous;
    glass.clipsToBounds = YES;
    [card addSubview:glass];

    CGFloat ix = 18.0;
    CGFloat cw = cardW - ix * 2.0;

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(ix, 18, cw, 20)];
    title.text = @"试听 · AI 语音";
    title.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightSemibold];
    [card addSubview:title];

    UILabel *body = [[UILabel alloc] initWithFrame:CGRectMake(ix, 42, cw, 36)];
    body.numberOfLines = 2;
    NSString *t = self.text.length > 48 ? [[self.text substringToIndex:48] stringByAppendingString:@"…"] : self.text;
    body.text = t.length ? t : @"没有文字内容";
    body.font = [UIFont systemFontOfSize:12];
    body.textColor = [UIColor secondaryLabelColor];
    [card addSubview:body];

    UIView *playerBox = [[UIView alloc] initWithFrame:CGRectMake(ix, 86, cw, 74)];
    playerBox.backgroundColor = [UIColor colorWithWhite:0.5 alpha:0.08];
    playerBox.layer.cornerRadius = 16.0;
    playerBox.layer.cornerCurve = kCACornerCurveContinuous;
    [card addSubview:playerBox];

    UIButton *play = [UIButton buttonWithType:UIButtonTypeCustom];
    play.frame = CGRectMake(12, 14, 46, 46);
    play.backgroundColor = tint;
    play.tintColor = [UIColor whiteColor];
    play.layer.cornerRadius = 23.0;
    play.layer.cornerCurve = kCACornerCurveContinuous;
    [play setImage:[UIImage systemImageNamed:@"play.fill"] forState:UIControlStateNormal];
    play.imageView.contentMode = UIViewContentModeScaleAspectFit;
    [play addTarget:self action:@selector(sl_tap) forControlEvents:UIControlEventTouchUpInside];
    [playerBox addSubview:play];
    self.playButton = play;

    CGFloat waveX = 70.0;
    CGFloat waveW = cw - waveX - 14.0;
    SLQWaveBars *wave = [[SLQWaveBars alloc] initWithFrame:CGRectMake(waveX, 15, waveW, 26)];
    [playerBox addSubview:wave];
    self.wave = wave;

    UILabel *cur = [[UILabel alloc] initWithFrame:CGRectMake(waveX, 44, 56, 14)];
    cur.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightMedium];
    cur.textColor = [UIColor secondaryLabelColor];
    cur.text = @"0:00";
    [playerBox addSubview:cur];
    self.cur = cur;

    UILabel *total = [[UILabel alloc] initWithFrame:CGRectMake(waveX + waveW - 64, 44, 64, 14)];
    total.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightMedium];
    total.textColor = [UIColor secondaryLabelColor];
    total.textAlignment = NSTextAlignmentRight;
    total.text = @"0:00";
    [playerBox addSubview:total];
    self.total = total;

    UILabel *hint = [[UILabel alloc] initWithFrame:CGRectMake(ix, 168, cw, 32)];
    hint.numberOfLines = 2;
    hint.font = [UIFont systemFontOfSize:11.5];
    hint.textColor = [UIColor systemOrangeColor];
    hint.text = @"合成中…";
    [card addSubview:hint];
    self.hint = hint;

    UIButton *send = [UIButton buttonWithType:UIButtonTypeCustom];
    send.frame = CGRectMake(ix, 208, cw, 48);
    [send setTitle:@"发送语音" forState:UIControlStateNormal];
    send.titleLabel.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightSemibold];
    send.backgroundColor = [UIColor colorWithRed:0.2 green:0.78 blue:0.46 alpha:1.0];
    [send setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    send.layer.cornerRadius = 15.0;
    send.layer.cornerCurve = kCACornerCurveContinuous;
    send.enabled = NO;
    send.alpha = 0.5;
    [send addTarget:self action:@selector(sl_send) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:send];
    self.sendButton = send;

    CGFloat halfW = (cw - 10.0) / 2.0;
    UIButton *retry = [UIButton buttonWithType:UIButtonTypeCustom];
    retry.frame = CGRectMake(ix, 266, halfW, 42);
    [retry setTitle:@"重新合成" forState:UIControlStateNormal];
    retry.titleLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightMedium];
    [retry setTitleColor:tint forState:UIControlStateNormal];
    retry.backgroundColor = [tint colorWithAlphaComponent:0.13];
    retry.layer.cornerRadius = 12.0;
    [retry addTarget:self action:@selector(sl_retry) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:retry];

    UIButton *cancel = [UIButton buttonWithType:UIButtonTypeCustom];
    cancel.frame = CGRectMake(ix + halfW + 10.0, 266, halfW, 42);
    [cancel setTitle:@"取消" forState:UIControlStateNormal];
    cancel.titleLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightMedium];
    [cancel setTitleColor:[UIColor secondaryLabelColor] forState:UIControlStateNormal];
    cancel.backgroundColor = [UIColor colorWithWhite:0.5 alpha:0.13];
    cancel.layer.cornerRadius = 12.0;
    [cancel addTarget:self action:@selector(sl_cancel) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:cancel];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self sl_synth];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.ticker invalidate];
    self.ticker = nil;
    [self.player stop];
    self.player = nil;
}

#pragma mark - 合成

- (void)sl_synth {
    self.ready = NO;
    self.sendButton.enabled = NO;
    self.sendButton.alpha = 0.5;
    self.hint.hidden = NO;
    self.hint.text = @"合成中…";
    self.total.text = @"0:00";
    __weak typeof(self) ws = self;
    SLTTSSynthesize(self.text, NO, ^(BOOL ok, NSString *err) {
        __strong typeof(ws) s = ws;
        if (!s) return;
        if (!ok) {
            s.hint.text = [NSString stringWithFormat:@"合成失败：%@", err ?: @"看日志"];
            SLLog(@"AUDITION 合成失败 %@", err);
            return;
        }
        s.hint.hidden = YES;
        NSString *p = SLTTSFile(@"tts_src.mp3");
        s.player = [[AVAudioPlayer alloc] initWithContentsOfURL:[NSURL fileURLWithPath:p] error:nil];
        s.player.delegate = s;
        [s.player prepareToPlay];
        s.duration = s.player.duration;
        s.total.text = SLQTimeText(s.duration);
        s.ready = YES;
        s.sendButton.enabled = YES;
        s.sendButton.alpha = 1.0;
        SLLog(@"AUDITION ready %.2fs", s.duration);
        [s sl_play];
    });
}

- (void)sl_play {
    if (!self.player) return;
    AVAudioSession *s = [AVAudioSession sharedInstance];
    [s setCategory:AVAudioSessionCategoryPlayback withOptions:AVAudioSessionCategoryOptionDuckOthers error:nil];
    [s setActive:YES error:nil];
    if (self.player.currentTime >= self.player.duration - 0.05) self.player.currentTime = 0;
    if (![self.player play]) return;
    [self.playButton setImage:[UIImage systemImageNamed:@"pause.fill"] forState:UIControlStateNormal];
    [self.ticker invalidate];
    __weak typeof(self) ws = self;
    self.ticker = [NSTimer scheduledTimerWithTimeInterval:0.05 repeats:YES block:^(NSTimer *tt) {
        __strong typeof(ws) s = ws;
        if (!s.player) { [tt invalidate]; return; }
        double d = s.player.duration > 0 ? s.player.duration : 1.0;
        s.wave.progress = s.player.currentTime / d;
        s.cur.text = SLQTimeText(s.player.currentTime);
    }];
}

- (void)sl_tap {
    if (!self.ready) return;
    if (self.player.isPlaying) {
        [self.player pause];
        [self.ticker invalidate];
        [self.playButton setImage:[UIImage systemImageNamed:@"play.fill"] forState:UIControlStateNormal];
        return;
    }
    [self sl_play];
}

- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)player successfully:(BOOL)flag {
    [self.ticker invalidate];
    self.ticker = nil;
    self.wave.progress = 0;
    self.cur.text = @"0:00";
    [self.playButton setImage:[UIImage systemImageNamed:@"play.fill"] forState:UIControlStateNormal];
}

#pragma mark - 发送 / 重试 / 取消

- (void)sl_send {
    if (!self.ready || self.sending) return;
    self.sending = YES;
    self.sendButton.enabled = NO;
    self.sendButton.alpha = 0.5;
    [self.sendButton setTitle:@"编码中…" forState:UIControlStateNormal];
    self.hint.hidden = NO;
    self.hint.text = @"正在转成 QQ 的语音格式…";
    [self.player stop];
    [self.ticker invalidate];

    __weak typeof(self) ws = self;
    SLTTSPrepareSendFromMP3(self.text, ^(BOOL ok, NSString *err) {
        __strong typeof(ws) s = ws;
        if (!s) return;
        if (!ok) {
            s.sending = NO;
            s.sendButton.enabled = YES;
            s.sendButton.alpha = 1.0;
            [s.sendButton setTitle:@"发送语音" forState:UIControlStateNormal];
            s.hint.text = [NSString stringWithFormat:@"编码失败：%@", err ?: @"看日志"];
            return;
        }
        s.hint.text = @"已就绪，正在交给 QQ 发送…";
        // 先把输入框里的口令清掉，避免万一 QQ 把「#tts 文字」当普通消息发出去
        SLQQClearDetectedInput();
        void (^close)(void) = s.onClose;
        [s dismissViewControllerAnimated:YES completion:^{
            if (close) close();
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                SLTTSSendNow(^(BOOL ok2, NSString *msg) {
                    SLLog(@"AUDITION 发送结果 ok=%d %@", (int)ok2, msg);
                    SLLogFlushNow();
                    if (!ok2) {
                        SLQQToast(msg ?: @"没发出去");
                    } else {
                        SLQQToast(msg ?: @"已发送");
                    }
                });
            });
        }];
    });
}

- (void)sl_retry {
    if (self.sending) return;
    [self.player stop];
    [self sl_synth];
}

- (void)sl_cancel {
    if (self.sending) return;
    void (^close)(void) = self.onClose;
    [self dismissViewControllerAnimated:YES completion:^{ if (close) close(); }];
}

@end

#pragma mark - 单例 / 入口

static SLQQAuditionVC *gSLQAudition = nil;

BOOL SLQQAuditionShowing(void) { return gSLQAudition != nil && gSLQAudition.presentingViewController != nil; }

void SLQQAuditionStop(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        SLQQAuditionVC *vc = gSLQAudition;
        if (!vc || !vc.presentingViewController) return;
        [vc dismissViewControllerAnimated:YES completion:nil];
        gSLQAudition = nil;
    });
}

static UIViewController *SLQTopVC(void) {
    UIWindow *w = [UIApplication sharedApplication].keyWindow;
    if (!w) {
        for (UIWindow *x in [UIApplication sharedApplication].windows) { if (x.isKeyWindow) { w = x; break; } }
    }
    UIViewController *t = w.rootViewController;
    while (t.presentedViewController) t = t.presentedViewController;
    return t;
}

void SLQQAuditionShow(NSString *text, void (^onClose)(void)) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (SLQQAuditionShowing()) return;
        UIViewController *top = SLQTopVC();
        if (!top) return;
        SLQQAuditionVC *vc = [[SLQQAuditionVC alloc] init];
        vc.text = text;
        vc.onClose = onClose;
        vc.modalPresentationStyle = UIModalPresentationOverFullScreen;
        vc.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
        gSLQAudition = vc;
        [top presentViewController:vc animated:YES completion:nil];
        SLLog(@"AUDITION 弹出试听 %lu 字", (unsigned long)text.length);
    });
}

#pragma mark - 轻提示

void SLQQToast(NSString *msg) {
    if (!msg.length) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *w = [UIApplication sharedApplication].keyWindow;
        if (!w) return;
        UILabel *lab = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, w.bounds.size.width - 64, 40)];
        lab.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.78];
        lab.textColor = [UIColor whiteColor];
        lab.font = [UIFont systemFontOfSize:13.5];
        lab.textAlignment = NSTextAlignmentCenter;
        lab.numberOfLines = 2;
        lab.text = msg;
        lab.layer.cornerRadius = 12.0;
        lab.layer.cornerCurve = kCACornerCurveContinuous;
        lab.clipsToBounds = YES;
        lab.center = CGPointMake(w.bounds.size.width / 2.0, w.bounds.size.height - 140);
        lab.alpha = 0.0;
        [w addSubview:lab];
        [UIView animateWithDuration:0.2 animations:^{ lab.alpha = 1.0; } completion:^(BOOL f) {
            [UIView animateWithDuration:0.3 delay:2.0 options:0 animations:^{ lab.alpha = 0.0; } completion:^(BOOL f2) {
                [lab removeFromSuperview];
            }];
        }];
    });
}
