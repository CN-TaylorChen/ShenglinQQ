#import "SLLog.h"
#import <UIKit/UIKit.h>

// v0.3.1 设置面板 —— 跟快手版同一套骨架：分组表 + 玻璃卡片 + 二级页填 Key / 选音色 / 试听。

void SLQQSettingsOpen(void);
void SLQShowLog(void);
NSString *SLTTSKeyValue(void);
void SLTTSSetKey(NSString *v);
NSString *SLTTSVoiceValue(void);
void SLTTSSetVoice(NSString *v);
NSString *SLTTSModelValue(void);
void SLTTSSetModel(NSString *m);
void SLTTSFetchVoices(void (^done)(NSArray *items, NSString *err));
NSArray *SLTTSVoiceCache(void);
void SLTTSSynthesize(NSString *text, BOOL play, void (^done)(BOOL ok, NSString *err));
void SLTTSPrepareSend(NSString *text, void (^done)(BOOL ok, NSString *err));
void SLTTSRunSilkSelfTest(void);
BOOL SLTTSHasPending(void);
BOOL SLTTSBusy(void);
NSString *SLTTSFile(NSString *name);

static UIColor *SLQQBG(void) { return [UIColor colorWithRed:0.07 green:0.07 blue:0.08 alpha:1.0]; }
static UIColor *SLQQCard(void) { return [UIColor colorWithWhite:0.16 alpha:1.0]; }
static UIColor *SLQQSub(void) { return [UIColor colorWithWhite:0.62 alpha:1.0]; }
static UIColor *SLQQValue(void) { return [UIColor colorWithWhite:0.72 alpha:1.0]; }

NSString *SLQQVer(void) {
#ifdef SL_VERSION_STR
    return SL_VERSION_STR;
#else
    return @"?";
#endif
}

#pragma mark - 通用

static UITableViewCell *SLQQCell(NSString *title, NSString *value, BOOL chevron) {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    c.backgroundColor = SLQQCard();
    c.textLabel.text = title;
    c.textLabel.textColor = [UIColor whiteColor];
    c.textLabel.font = [UIFont systemFontOfSize:15];
    c.detailTextLabel.text = value;
    c.detailTextLabel.textColor = SLQQValue();
    c.detailTextLabel.font = [UIFont systemFontOfSize:13];
    c.tintColor = SLQQSub();
    c.accessoryType = chevron ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    c.selectionStyle = UITableViewCellSelectionStyleDefault;
    UIView *sel = [[UIView alloc] init];
    sel.backgroundColor = [UIColor colorWithWhite:0.28 alpha:1.0];
    c.selectedBackgroundView = sel;
    return c;
}

static UIViewController *SLQQTop(void) {
    UIWindow *w = [UIApplication sharedApplication].keyWindow;
    UIViewController *t = w.rootViewController;
    while (t.presentedViewController) t = t.presentedViewController;
    return t;
}

#pragma mark - Key 输入页

@interface SLQQKeyVC : UIViewController <UITextFieldDelegate>
@property (nonatomic, strong) UITextField *tf;
@property (nonatomic, copy) void (^onDone)(void);
@end

@implementation SLQQKeyVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Fish API Key";
    self.view.backgroundColor = SLQQBG();
    UITextView *box = [[UITextView alloc] initWithFrame:CGRectMake(16, 84, self.view.bounds.size.width - 32, 120)];
    box.backgroundColor = SLQQCard();
    box.textColor = [UIColor whiteColor];
    box.font = [UIFont fontWithName:@"Menlo" size:12];
    box.layer.cornerRadius = 10;
    box.text = SLTTSKeyValue();
    box.tag = 99;
    [self.view addSubview:box];

    UILabel *hint = [[UILabel alloc] initWithFrame:CGRectMake(18, 210, self.view.bounds.size.width - 36, 60)];
    hint.numberOfLines = 0;
    hint.text = @"fish.audio → Developers → API Key。只存本机 NSUserDefaults（AWECFishAPIKey），不进代码。";
    hint.font = [UIFont systemFontOfSize:11];
    hint.textColor = SLQQSub();
    [self.view addSubview:hint];

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"保存"
                                                                             style:UIBarButtonItemStyleDone
                                                                            target:self action:@selector(save)];
}

- (void)save {
    UITextView *box = [self.view viewWithTag:99];
    SLTTSSetKey([box.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]);
    SLLog(@"Fish Key 已保存，长度 %lu", (unsigned long)SLTTSKeyValue().length);
    if (self.onDone) self.onDone();
    [self.navigationController popViewControllerAnimated:YES];
}
@end

#pragma mark - 音色选择页

@interface SLQQVoiceVC : UITableViewController
@property (nonatomic, strong) NSArray *items;
@property (nonatomic, strong) NSString *status;
@property (nonatomic, strong) NSString *manual;
@property (nonatomic, copy) void (^onDone)(void);
@end

@implementation SLQQVoiceVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"音色";
    self.tableView.backgroundColor = SLQQBG();
    self.tableView.separatorColor = [UIColor colorWithWhite:0.1 alpha:1];
    self.tableView.tableFooterView = [UIView new];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"手动输入"
                                                                             style:UIBarButtonItemStylePlain
                                                                            target:self action:@selector(manualInput)];
    [self reload];
}

- (void)reload {
    self.status = @"拉取中…";
    [self.tableView reloadData];
    __weak typeof(self) weakSelf = self;
    SLTTSFetchVoices(^(NSArray *items, NSString *err) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        s.items = items ?: @[];
        s.status = items.count ? [NSString stringWithFormat:@"%lu 个（Fish 我的音色）", (unsigned long)items.count] : (err ?: @"空");
        [s.tableView reloadData];
    });
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 2; }

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)sec {
    if (sec == 0) return @"我的音色";
    return @"说明";
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)sec {
    if (sec == 0) return MAX(1, (NSInteger)self.items.count);
    return 1;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section == 1) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        c.backgroundColor = SLQQCard();
        c.textLabel.text = self.status ?: @"—";
        c.textLabel.font = [UIFont systemFontOfSize:12];
        c.textLabel.textColor = SLQQSub();
        c.textLabel.numberOfLines = 0;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    if (!self.items.count) {
        UITableViewCell *c = SLQQCell(@"没有音色", @"点右上手动输入 reference_id", NO);
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    NSDictionary *it = self.items[(NSUInteger)ip.row];
    NSString *cur = SLTTSVoiceValue();
    BOOL on = [it[@"id"] isEqualToString:cur];
    UITableViewCell *c = SLQQCell(it[@"title"], on ? @"已选" : @"", NO);
    c.detailTextLabel.textColor = on ? [UIColor colorWithRed:0.35 green:0.85 blue:0.5 alpha:1] : SLQQValue();
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section != 0 || !self.items.count) return;
    NSDictionary *it = self.items[(NSUInteger)ip.row];
    SLTTSSetVoice(it[@"id"]);
    SLLog(@"音色已选 %@", it[@"title"]);
    if (self.onDone) self.onDone();
    [tv reloadData];
}

- (void)manualInput {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"reference_id"
                                                              message:@"Fish 音色的 ID（S_ 开头或模型 _id）"
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.text = SLTTSVoiceValue(); tf.placeholder = @"reference_id"; }];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [a addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSString *v = [a.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        SLTTSSetVoice(v);
        if (weakSelf.onDone) weakSelf.onDone();
        [weakSelf.tableView reloadData];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}
@end

#pragma mark - 文本输入页

@interface SLQQTextVC : UIViewController
@property (nonatomic, copy) void (^onOk)(NSString *text, BOOL send);
@property (nonatomic, assign) BOOL sendMode;
@end

@implementation SLQQTextVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = SLQQBG();
    self.title = self.sendMode ? @"合成并等待发送" : @"合成并试听";
    UITextView *box = [[UITextView alloc] initWithFrame:CGRectMake(16, 84, self.view.bounds.size.width - 32, 140)];
    box.backgroundColor = SLQQCard();
    box.textColor = [UIColor whiteColor];
    box.font = [UIFont systemFontOfSize:15];
    box.layer.cornerRadius = 10;
    box.tag = 77;
    box.text = @"这是声临的语音测试，听得到就说明链路通了。";
    [self.view addSubview:box];

    UILabel *hint = [[UILabel alloc] initWithFrame:CGRectMake(18, 232, self.view.bounds.size.width - 36, 60)];
    hint.numberOfLines = 0;
    hint.font = [UIFont systemFontOfSize:11];
    hint.textColor = SLQQSub();
    hint.text = self.sendMode ? @"生成后回到 QQ 聊天，长按录音键 0.3 秒松手，QQ 会发出一条语音气泡。" : @"合成完会自动播放，先听效果再决定要不要发。";
    [self.view addSubview:hint];

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"开始"
                                                                             style:UIBarButtonItemStyleDone
                                                                            target:self action:@selector(go)];
}

- (void)go {
    UITextView *box = [self.view viewWithTag:77];
    NSString *t = box.text;
    if (!t.length) return;
    if (self.onOk) self.onOk(t, self.sendMode);
    [self.navigationController popViewControllerAnimated:YES];
}
@end

#pragma mark - 设置主面板

@interface SLQQSettingsVC : UITableViewController
@property (nonatomic, strong) NSString *status;
@end

@implementation SLQQSettingsVC

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"声临 · QQ版";
    self.tableView.backgroundColor = SLQQBG();
    self.tableView.separatorColor = [UIColor colorWithWhite:0.1 alpha:1];
    self.tableView.tableFooterView = [UIView new];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"关闭"
                                                                             style:UIBarButtonItemStylePlain
                                                                            target:self action:@selector(close)];
}

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 4; }

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)sec {
    switch (sec) {
        case 0: return @"接口";
        case 1: return @"音色";
        case 2: return @"合成";
        default: return @"其它";
    }
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)sec {
    if (sec == 2) return @"合成后长按 QQ 录音键 0.3 秒松手，用生成的语音顶掉录音再发出去（QQ 的发送接口没有可安全挂钩的入口）。";
    if (sec == 0) return @"Key 只存在本机，不进代码不进包。";
    return nil;
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)sec {
    switch (sec) {
        case 0: return 2;
        case 1: return 1;
        case 2: return 3;
        default: return 3;
    }
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    NSString *k = SLTTSKeyValue();
    if (ip.section == 0 && ip.row == 0) {
        NSString *v = k.length ? [NSString stringWithFormat:@"已填 …%@", [k substringFromIndex:MAX(0, (NSInteger)k.length - 6)]] : @"未填";
        return SLQQCell(@"Fish API Key", v, YES);
    }
    if (ip.section == 0 && ip.row == 1) return SLQQCell(@"模型", SLTTSModelValue(), YES);
    if (ip.section == 1) {
        NSString *vo = SLTTSVoiceValue();
        return SLQQCell(@"当前音色", vo.length ? vo : @"未选", YES);
    }
    if (ip.section == 2 && ip.row == 0) return SLQQCell(@"合成并试听", @"", YES);
    if (ip.section == 2 && ip.row == 1) {
        UITableViewCell *c = SLQQCell(@"● 生成并准备发送", SLTTSHasPending() ? @"已就绪" : @"", YES);
        c.textLabel.textColor = [UIColor colorWithRed:0.35 green:0.85 blue:0.5 alpha:1];
        c.detailTextLabel.textColor = [UIColor colorWithRed:0.35 green:0.85 blue:0.5 alpha:1];
        return c;
    }
    if (ip.section == 2 && ip.row == 2) {
        return SLQQCell(@"自测：mp3 → silk", SLTTSHasPending() ? @"待发送" : @"看日志", YES);
    }
    if (ip.section == 3 && ip.row == 0) return SLQQCell(@"查看日志", @"", YES);
    if (ip.section == 3 && ip.row == 1) return SLQQCell(@"版本", SLQQVer(), NO);
    return SLQQCell(@"清空已生成的语音", @"", NO);
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    __weak typeof(self) weakSelf = self;

    if (ip.section == 0 && ip.row == 0) {
        SLQQKeyVC *vc = [[SLQQKeyVC alloc] init];
        vc.onDone = ^{ [weakSelf.tableView reloadData]; };
        [self.navigationController pushViewController:vc animated:YES];
        return;
    }
    if (ip.section == 0 && ip.row == 1) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Fish 模型" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
        for (NSString *m in @[@"s2.1-pro-free", @"s2.1-pro", @"s1"]) {
            NSString *mm = m;
            [a addAction:[UIAlertAction actionWithTitle:mm style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
                SLTTSSetModel(mm);
                [weakSelf.tableView reloadData];
            }]];
        }
        [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    if (ip.section == 1) {
        SLQQVoiceVC *vc = [[SLQQVoiceVC alloc] init];
        vc.onDone = ^{ [weakSelf.tableView reloadData]; };
        [self.navigationController pushViewController:vc animated:YES];
        return;
    }
    if (ip.section == 2 && ip.row == 2) { SLTTSRunSilkSelfTest(); return; }
    if (ip.section == 2) {
        SLQQTextVC *vc = [[SLQQTextVC alloc] init];
        vc.sendMode = (ip.row == 1);
        vc.onOk = ^(NSString *text, BOOL send) {
            __strong typeof(weakSelf) s = weakSelf;
            if (send) {
                SLTTSPrepareSend(text, ^(BOOL ok, NSString *err) {
                    s.status = ok ? @"已就绪：去长按录音键" : (err ?: @"失败");
                    [s.tableView reloadData];
                });
            } else {
                SLTTSSynthesize(text, YES, ^(BOOL ok, NSString *err) {
                    s.status = ok ? @"已试听" : (err ?: @"失败");
                    [s.tableView reloadData];
                });
            }
        };
        [self.navigationController pushViewController:vc animated:YES];
        return;
    }
    if (ip.section == 3 && ip.row == 0) { SLQShowLog(); return; }
    if (ip.section == 3 && ip.row == 2) {
        [[NSFileManager defaultManager] removeItemAtPath:SLTTSFile(@"tts.slk") error:nil];
        [[NSFileManager defaultManager] removeItemAtPath:SLTTSFile(@"tts_src.mp3") error:nil];
        SLLog(@"已清空播放缓存");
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
        SLQQSettingsVC *root = [[SLQQSettingsVC alloc] initWithStyle:UITableViewStyleInsetGrouped];
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:root];
        nav.navigationBar.barStyle = UIBarStyleBlack;
        nav.navigationBar.tintColor = [UIColor whiteColor];
        nav.modalPresentationStyle = UIModalPresentationFullScreen;
        [top presentViewController:nav animated:YES completion:nil];
    });
}
