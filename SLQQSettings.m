// 声临 · QQ版 设置页 —— 排版与开关沿用快手版（v0.4.52 那套玻璃分组表）
#import "SLGlass.h"
#import "SLAlignBox.h"
#import "SLQQAudition.h"
#import "SLLog.h"
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>

void SLQQSettingsOpen(void);
void SLQShowLog(void);
NSString *SLTTSKeyValue(void);
void SLTTSSetKey(NSString *v);
NSString *SLTTSVoiceValue(void);
void SLTTSSetVoice(NSString *v);
NSString *SLTTSVoiceName(void);
void SLTTSSetVoiceName(NSString *v);
NSString *SLTTSModelValue(void);
void SLTTSSetModel(NSString *m);
void SLTTSFetchVoices(void (^done)(NSArray *items, NSString *err));
void SLTTSSynthesize(NSString *text, BOOL play, void (^done)(BOOL ok, NSString *err));
void SLTTSRunSilkSelfTest(void);
void SLTTSCancelPending(void);
NSString *SLTTSFile(NSString *name);

NSString *SLQQCommandWord(void);
void SLQQSetCommandWord(NSString *v);
BOOL SLQQCommandEnabled(void);
void SLQQSetCommandEnabled(BOOL on);

#ifndef SL_VERSION_STR
#define SL_VERSION_STR @"?"
#endif

#pragma mark - 品牌图标（四根竖条，与快手版同一视觉语言）

static UIImage *SLQQBrandIcon(CGFloat side) {
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        (void)ctx;
        CGFloat w = side / 8.0;
        CGFloat gap = (side - w * 4.0) / 3.0;
        NSArray *hs = @[@0.56, @0.92, @0.72, @0.44];
        for (NSInteger i = 0; i < 4; i++) {
            CGFloat h = side * [hs[(NSUInteger)i] doubleValue];
            CGRect rc = CGRectMake(i * (w + gap), (side - h) / 2.0, w, h);
            UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:rc cornerRadius:w / 2.0];
            [[UIColor systemTealColor] setFill];
            [p fill];
        }
    }];
}

#pragma mark - 通用

static UIViewController *SLQQTop(void) {
    UIWindow *w = [UIApplication sharedApplication].keyWindow;
    if (!w) {
        for (UIWindow *x in [UIApplication sharedApplication].windows) { if (x.isKeyWindow) { w = x; break; } }
    }
    UIViewController *t = w.rootViewController;
    while (t.presentedViewController) t = t.presentedViewController;
    return t;
}

static UIColor *SLQQAccent(void) { return [UIColor systemTealColor]; }
static UIColor *SLQQGreen(void) { return [UIColor colorWithRed:0.2 green:0.78 blue:0.46 alpha:1.0]; }

static UITableViewCell *SLQQCell(NSString *title, NSString *value, BOOL chevron) {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    c.backgroundColor = SLGlassCellColor();
    c.textLabel.text = title;
    c.textLabel.textColor = [UIColor labelColor];
    c.textLabel.font = [UIFont systemFontOfSize:16];
    c.detailTextLabel.text = value;
    c.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    c.detailTextLabel.font = [UIFont systemFontOfSize:15];
    c.detailTextLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    c.detailTextLabel.textAlignment = NSTextAlignmentRight;
    c.accessoryType = chevron ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    c.selectionStyle = chevron ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    UIView *sel = [[UIView alloc] init];
    sel.backgroundColor = [UIColor colorWithWhite:0.6 alpha:0.12];
    c.selectedBackgroundView = sel;
    return c;
}

#pragma mark - 文本输入页

@interface SLQQTextVC : UIViewController
@property (nonatomic, copy) void (^onOk)(NSString *text);
@property (nonatomic, copy) NSString *headTitle;
@property (nonatomic, copy) NSString *hintText;
@end

@implementation SLQQTextVC

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.headTitle ?: @"合成";
    SLInstallPillBack(self);
    self.view.backgroundColor = [UIColor clearColor];
    SLInstallGlassBackdrop(self.view);
    CGFloat w = self.view.bounds.size.width;

    UILabel *cap = [[UILabel alloc] initWithFrame:CGRectMake(20, 12, w - 40, 18)];
    cap.text = @"要说的话";
    cap.font = [UIFont systemFontOfSize:12];
    cap.textColor = [UIColor secondaryLabelColor];
    [self.view addSubview:cap];

    UITextView *box = [[UITextView alloc] initWithFrame:CGRectMake(16, 38, w - 32, 150)];
    box.backgroundColor = SLGlassCellColor();
    box.textColor = [UIColor labelColor];
    box.font = [UIFont systemFontOfSize:16];
    box.layer.cornerRadius = 14;
    box.layer.cornerCurve = kCACornerCurveContinuous;
    box.layer.borderWidth = 0.8;
    box.layer.borderColor = SLGlassHairlineColor().CGColor;
    box.textContainerInset = UIEdgeInsetsMake(12, 10, 12, 10);
    box.tag = 77;
    box.text = @"这是声临的语音测试，听得到就说明链路通了。";
    [self.view addSubview:box];

    UILabel *hint = [[UILabel alloc] initWithFrame:CGRectMake(20, 198, w - 40, 56)];
    hint.numberOfLines = 0;
    hint.font = [UIFont systemFontOfSize:12];
    hint.textColor = [UIColor secondaryLabelColor];
    hint.text = self.hintText ?: @"合成后先试听，确认了才发。";
    [self.view addSubview:hint];

    UIButton *go = [UIButton buttonWithType:UIButtonTypeCustom];
    go.frame = CGRectMake(16, 264, w - 32, 50);
    [go setTitle:@"开始合成" forState:UIControlStateNormal];
    go.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    go.backgroundColor = SLQQAccent();
    [go setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    go.layer.cornerRadius = 15.0;
    go.layer.cornerCurve = kCACornerCurveContinuous;
    [go addTarget:self action:@selector(sl_go) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:go];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [box becomeFirstResponder];
    });
}

- (void)sl_go {
    UITextView *box = [self.view viewWithTag:77];
    NSString *t = [box.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!t.length) { SLQQToast(@"先写点文字"); return; }
    void (^cb)(NSString *) = self.onOk;
    [self.navigationController popViewControllerAnimated:YES];
    if (cb) cb(t);
}

@end

#pragma mark - Key 页

@interface SLQQKeyVC : UIViewController
@property (nonatomic, copy) void (^onDone)(void);
@end

@implementation SLQQKeyVC

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Fish API Key";
    SLInstallPillBack(self);
    self.view.backgroundColor = [UIColor clearColor];
    SLInstallGlassBackdrop(self.view);
    CGFloat w = self.view.bounds.size.width;

    UITextView *box = [[UITextView alloc] initWithFrame:CGRectMake(16, 30, w - 32, 118)];
    box.backgroundColor = SLGlassCellColor();
    box.textColor = [UIColor labelColor];
    box.font = [UIFont fontWithName:@"Menlo" size:12] ?: [UIFont systemFontOfSize:12];
    box.layer.cornerRadius = 14;
    box.layer.cornerCurve = kCACornerCurveContinuous;
    box.layer.borderWidth = 0.8;
    box.layer.borderColor = SLGlassHairlineColor().CGColor;
    box.textContainerInset = UIEdgeInsetsMake(10, 8, 10, 8);
    box.text = SLTTSKeyValue();
    box.tag = 99;
    [self.view addSubview:box];

    UILabel *hint = [[UILabel alloc] initWithFrame:CGRectMake(20, 158, w - 40, 60)];
    hint.numberOfLines = 0;
    hint.text = @"fish.audio → Developers → API Key。只存在本机，不进代码、不进包。";
    hint.font = [UIFont systemFontOfSize:12];
    hint.textColor = [UIColor secondaryLabelColor];
    [self.view addSubview:hint];

    self.navigationItem.rightBarButtonItem = SLPillBarItem(@"保存", self, @selector(sl_save));
}

- (void)sl_save {
    UITextView *box = [self.view viewWithTag:99];
    SLTTSSetKey([box.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]);
    SLLog(@"Fish Key 已保存，长度 %lu", (unsigned long)SLTTSKeyValue().length);
    if (self.onDone) self.onDone();
    [self.navigationController popViewControllerAnimated:YES];
}

@end

#pragma mark - 音色页

@interface SLQQVoiceVC : UITableViewController
@property (nonatomic, strong) NSArray *items;
@property (nonatomic, strong) NSString *status;
@property (nonatomic, copy) void (^onDone)(void);
@end

@implementation SLQQVoiceVC

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"音色";
    SLInstallPillBack(self);
    SLApplyGlassTable(self.tableView);
    self.tableView.separatorColor = [UIColor colorWithWhite:0.4 alpha:0.18];
    self.tableView.tableFooterView = [UIView new];
    self.navigationItem.rightBarButtonItem = SLPillBarItem(@"手动填 ID", self, @selector(sl_manual));
    [self sl_reload];
}

- (void)sl_reload {
    self.status = @"拉取中…";
    [self.tableView reloadData];
    __weak typeof(self) ws = self;
    SLTTSFetchVoices(^(NSArray *items, NSString *err) {
        __strong typeof(ws) s = ws;
        if (!s) return;
        s.items = items ?: @[];
        s.status = items.count ? [NSString stringWithFormat:@"%lu 个（Fish 我的音色）", (unsigned long)items.count] : (err ?: @"没有音色");
        [s.tableView reloadData];
    });
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { (void)tv; return 2; }

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)sec {
    (void)tv;
    return sec == 0 ? @"我的音色" : @"状态";
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)sec {
    (void)tv;
    if (sec == 0) return MAX(1, (NSInteger)self.items.count);
    return 1;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    (void)tv;
    if (ip.section == 1) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        c.backgroundColor = SLGlassCellColor();
        c.textLabel.text = self.status ?: @"—";
        c.textLabel.font = [UIFont systemFontOfSize:13];
        c.textLabel.textColor = [UIColor secondaryLabelColor];
        c.textLabel.numberOfLines = 0;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    if (!self.items.count) {
        return SLQQCell(@"还没拉到音色", @"点右上手动填 ID", NO);
    }
    NSDictionary *it = self.items[(NSUInteger)ip.row];
    NSString *cur = SLTTSVoiceValue();
    BOOL on = [it[@"id"] isEqualToString:cur];
    UITableViewCell *c = SLQQCell(it[@"title"], on ? @"已选" : @"", NO);
    c.detailTextLabel.textColor = on ? SLQQGreen() : [UIColor secondaryLabelColor];
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section != 0 || !self.items.count) return;
    NSDictionary *it = self.items[(NSUInteger)ip.row];
    SLTTSSetVoice(it[@"id"]);
    SLTTSSetVoiceName(it[@"title"]);
    SLLog(@"音色已选 %@", it[@"title"]);
    SLQQToast([NSString stringWithFormat:@"音色：%@", it[@"title"]]);
    if (self.onDone) self.onDone();
    [tv reloadData];
}

- (void)sl_manual {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"reference_id"
                                                              message:@"Fish 音色的 ID（S_ 开头或模型 _id）"
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.text = SLTTSVoiceValue(); tf.placeholder = @"reference_id"; }];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) ws = self;
    [a addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSString *v = [a.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        SLTTSSetVoice(v);
        SLTTSSetVoiceName(@"");
        __strong typeof(ws) s = ws;
        if (s.onDone) s.onDone();
        [s.tableView reloadData];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

@end

#pragma mark - 设置主页

@interface SLQQSettingsVC : UITableViewController
@property (nonatomic, assign) CGFloat slLeading;
@end

@implementation SLQQSettingsVC

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (UIView *)sl_titleView {
    CGFloat H = 32.0;
    UIView *box = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 100, H)];

    UIImageView *icon = [[UIImageView alloc] initWithImage:SLQQBrandIcon(24)];
    icon.frame = CGRectMake(0, (H - 24) / 2.0, 24, 24);
    icon.contentMode = UIViewContentModeScaleAspectFit;
    [box addSubview:icon];

    UIFont *nameFont = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    UIFont *verFont = [UIFont systemFontOfSize:11];
    NSString *verStr = [NSString stringWithFormat:@"v%@", SL_VERSION_STR];
    CGSize ns = [@"声临 · QQ版" sizeWithAttributes:@{NSFontAttributeName: nameFont}];
    CGSize vs = [verStr sizeWithAttributes:@{NSFontAttributeName: verFont}];

    CGFloat padX = 10.0, gap = 5.0;
    CGFloat pillW = ceil(ns.width) + gap + ceil(vs.width) + padX * 2.0;
    CGFloat pillX = 30.0;
    UIVisualEffectView *pill = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial]];
    pill.frame = CGRectMake(pillX, 0, pillW, H);
    pill.layer.cornerRadius = H / 2.0;
    pill.layer.cornerCurve = kCACornerCurveContinuous;
    pill.layer.masksToBounds = YES;
    pill.layer.borderWidth = 0.8;
    pill.layer.borderColor = SLGlassHairlineColor().CGColor;
    [box addSubview:pill];

    UILabel *name = [[UILabel alloc] initWithFrame:CGRectMake(padX, (H - ceil(ns.height)) / 2.0, ceil(ns.width), ceil(ns.height))];
    name.text = @"声临 · QQ版";
    name.font = nameFont;
    name.textColor = [UIColor labelColor];
    [pill.contentView addSubview:name];

    UILabel *ver = [[UILabel alloc] initWithFrame:CGRectMake(padX + ceil(ns.width) + gap, (H - ceil(vs.height)) / 2.0, ceil(vs.width), ceil(vs.height))];
    ver.text = verStr;
    ver.font = verFont;
    ver.textColor = [UIColor secondaryLabelColor];
    [pill.contentView addSubview:ver];

    box.frame = CGRectMake(0, 0, pillX + pillW, H);
    return box;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"设置";
    self.navigationItem.titleView = [self sl_titleView];
    self.navigationItem.rightBarButtonItem = SLPillBarItem(@"完成", self, @selector(sl_close));
    SLApplyGlassTable(self.tableView);
    self.tableView.separatorColor = [UIColor colorWithWhite:0.4 alpha:0.18];
    self.tableView.tableFooterView = [UIView new];
    self.tableView.estimatedSectionFooterHeight = 20;
    self.tableView.estimatedSectionHeaderHeight = 22;
}

- (void)sl_close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

- (CGFloat)sl_leading:(UITableView *)tv {
    if (self.slLeading <= 0) {
        for (UITableViewCell *c in tv.visibleCells) {
            UILabel *lab = c.textLabel;
            if (!lab || lab.hidden || !lab.text.length) continue;
            CGFloat x = CGRectGetMinX(c.frame) + CGRectGetMinX(lab.frame);
            if (x > 0) { self.slLeading = x; break; }
        }
        if (self.slLeading <= 0) self.slLeading = 36;
    }
    return self.slLeading;
}

#pragma mark 数据

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { (void)tv; return 3; }

- (NSString *)sl_header:(NSInteger)sec {
    return @[@"合成", @"接口", @"其它"][sec];
}

- (UIView *)tableView:(UITableView *)tv viewForHeaderInSection:(NSInteger)sec {
    return SLAlignHeader([self sl_header:sec], [self sl_leading:tv], tv.bounds.size.width);
}

- (CGFloat)tableView:(UITableView *)tv heightForHeaderInSection:(NSInteger)sec {
    (void)tv;
    return sec == 0 ? 26 : 22;
}

- (NSString *)sl_footer:(NSInteger)sec {
    if (sec == 0) {
        return [NSString stringWithFormat:@"聊天框输入「%@ 文字」，停一下弹试听窗，听完点发送即可。口令只在本机识别。", SLQQCommandWord()];
    }
    if (sec == 1) return @"Key 只存本机，不进代码不进包。";
    return nil;
}

- (UIView *)tableView:(UITableView *)tv viewForFooterInSection:(NSInteger)sec {
    NSString *t = [self sl_footer:sec];
    if (!t.length) return nil;
    return SLAlignFooter(t, [self sl_leading:tv], tv.bounds.size.width);
}

- (CGFloat)tableView:(UITableView *)tv heightForFooterInSection:(NSInteger)sec {
    NSString *t = [self sl_footer:sec];
    if (!t.length) return 14.0;
    CGFloat w = tv.bounds.size.width - 68;
    CGRect r = [t boundingRectWithSize:CGSizeMake(w, CGFLOAT_MAX)
                                options:NSStringDrawingUsesLineFragmentOrigin
                             attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:12]}
                                context:nil];
    return ceil(r.size.height) + 14;
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)sec {
    (void)tv;
    if (sec == 0) return 5;
    if (sec == 1) return 2;
    return 4;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    (void)tv;
    if (ip.section == 0) {
        if (ip.row == 0) return SLQQCell(@"合成口令", SLQQCommandWord(), YES);
        if (ip.row == 1) {
            UITableViewCell *c = SLQQCell(@"聊天框识别口令", SLQQCommandEnabled() ? @"开" : @"关", NO);
            UISwitch *sw = [[UISwitch alloc] initWithFrame:CGRectZero];
            sw.on = SLQQCommandEnabled();
            [sw addTarget:self action:@selector(sl_cmdSwitch:) forControlEvents:UIControlEventValueChanged];
            c.accessoryView = sw;
            return c;
        }
        if (ip.row == 2) {
            NSString *name = SLTTSVoiceName();
            NSString *vid = SLTTSVoiceValue();
            NSString *v = name.length ? name : (vid.length ? vid : @"未选");
            return SLQQCell(@"音色", v, YES);
        }
        if (ip.row == 3) {
            UITableViewCell *c = SLQQCell(@"合成并发送", @"", YES);
            c.textLabel.textColor = SLQQGreen();
            return c;
        }
        return SLQQCell(@"只合成试听", @"先听，不发", YES);
    }
    if (ip.section == 1) {
        if (ip.row == 0) {
            NSString *k = SLTTSKeyValue();
            NSString *v = k.length ? [NSString stringWithFormat:@"已填 …%@", [k substringFromIndex:MAX(0, (NSInteger)k.length - 6)]] : @"未填";
            return SLQQCell(@"Fish API Key", v, YES);
        }
        return SLQQCell(@"模型", SLTTSModelValue(), YES);
    }
    if (ip.row == 0) return SLQQCell(@"运行日志", @"", YES);
    if (ip.row == 1) return SLQQCell(@"自测：mp3 → silk", @"看日志", YES);
    if (ip.row == 2) return SLQQCell(@"版本", SL_VERSION_STR, NO);
    return SLQQCell(@"清空缓存", @"", NO);
}

- (void)sl_cmdSwitch:(UISwitch *)sw {
    SLQQSetCommandEnabled(sw.on);
    SLLog(@"口令识别 %@", sw.on ? @"开" : @"关");
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    __weak typeof(self) ws = self;

    if (ip.section == 0 && ip.row == 0) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"合成口令" message:@"默认 #tts，可改成任意前缀" preferredStyle:UIAlertControllerStyleAlert];
        [a addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.text = SLQQCommandWord(); }];
        [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [a addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
            SLQQSetCommandWord(a.textFields.firstObject.text);
            __strong typeof(ws) s = ws;
            [s.tableView reloadData];
        }]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    if (ip.section == 0 && ip.row == 2) {
        SLQQVoiceVC *vc = [[SLQQVoiceVC alloc] init];
        vc.onDone = ^{ [ws.tableView reloadData]; };
        [self.navigationController pushViewController:vc animated:YES];
        return;
    }
    if (ip.section == 0 && (ip.row == 3 || ip.row == 4)) {
        BOOL send = (ip.row == 3);
        SLQQTextVC *vc = [[SLQQTextVC alloc] init];
        vc.headTitle = send ? @"合成 · 发送" : @"合成 · 试听";
        vc.hintText = send ? @"合成后弹试听窗，确认后由 QQ 自己发出语音气泡。" : @"合成完自动播放，只试听不发出去。";
        vc.onOk = ^(NSString *text) {
            if (send) {
                SLQQAuditionShow(text, nil);
            } else {
                SLTTSSynthesize(text, YES, ^(BOOL ok, NSString *err) {
                    SLQQToast(ok ? @"已试听" : (err ?: @"合成失败"));
                });
            }
        };
        [self.navigationController pushViewController:vc animated:YES];
        return;
    }
    if (ip.section == 1 && ip.row == 0) {
        SLQQKeyVC *vc = [[SLQQKeyVC alloc] init];
        vc.onDone = ^{ [ws.tableView reloadData]; };
        [self.navigationController pushViewController:vc animated:YES];
        return;
    }
    if (ip.section == 1 && ip.row == 1) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Fish 模型" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
        for (NSString *m in @[@"s2.1-pro-free", @"s2.1-pro", @"s1"]) {
            [a addAction:[UIAlertAction actionWithTitle:m style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
                SLTTSSetModel(m);
                __strong typeof(ws) s = ws;
                [s.tableView reloadData];
            }]];
        }
        [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    if (ip.section == 2 && ip.row == 0) { SLQShowLog(); return; }
    if (ip.section == 2 && ip.row == 1) {
        SLTTSRunSilkSelfTest();
        SLQQToast(@"开始自测，结果看运行日志");
        return;
    }
    if (ip.section == 2 && ip.row == 3) {
        SLTTSCancelPending();
        [[NSFileManager defaultManager] removeItemAtPath:SLTTSFile(@"tts.slk") error:nil];
        [[NSFileManager defaultManager] removeItemAtPath:SLTTSFile(@"tts_src.mp3") error:nil];
        SLQQToast(@"已清空缓存");
        return;
    }
}

@end

void SLQQSettingsOpen(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *top = SLQQTop();
        if (!top) return;
        if ([top isKindOfClass:[UINavigationController class]]) {
            UIViewController *r = ((UINavigationController *)top).viewControllers.firstObject;
            if ([r isKindOfClass:[SLQQSettingsVC class]]) return;
        }
        SLQQSettingsVC *root = [[SLQQSettingsVC alloc] init];
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:root];
        UINavigationBarAppearance *ap = [[UINavigationBarAppearance alloc] init];
        [ap configureWithTransparentBackground];
        ap.titleTextAttributes = @{NSForegroundColorAttributeName: [UIColor labelColor]};
        nav.navigationBar.standardAppearance = ap;
        nav.navigationBar.scrollEdgeAppearance = ap;
        nav.navigationBar.tintColor = [UIColor labelColor];
        nav.modalPresentationStyle = UIModalPresentationFullScreen;
        [top presentViewController:nav animated:YES completion:nil];
    });
}
