// 口令入口：在 QQ 聊天输入框里打「#tts 文字」，停一下 → 弹试听窗 → 确认后自动发。
//
// 不碰 QQ 的发送层（那些类是运行期转发的假类，钩了会卡死）。
// 这里只做两件安全的事：
//   1. 读输入框文本 / 清空输入框（都是标准 UITextInput 接口）；
//   2. 把文字交给试听窗，由它调 SLTTS 合成 + 自动按住录音键。

#import "SLLog.h"
#import "SLQQAudition.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

void SLLogFlushNow(void);

NSString *SLQQCommandWord(void);
void SLQQSetCommandWord(NSString *v);
BOOL SLQQCommandEnabled(void);
void SLQQSetCommandEnabled(BOOL on);
void SLQQCommandInstall(void);
void SLQQClearDetectedInput(void);
BOOL SLQQHasDetectedInput(void);

static NSString *const kSLQCmdWordKey = @"SLQQCommandWord";
static NSString *const kSLQCmdOnKey = @"SLQQCommandAuto";
static __weak UIView *gSLInputView = nil;
static NSString *gSLCandidate = nil;
static NSString *gSLIgnoreText = nil;
static NSTimer *gSLDebounce = nil;
static BOOL gSLKeyboardUp = NO;
static BOOL gSLQuiet = NO;
static BOOL gSLLoggedInputClasses = NO;

NSString *SLQQCommandWord(void) {
    NSString *v = [[NSUserDefaults standardUserDefaults] stringForKey:kSLQCmdWordKey];
    v = [v stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return v.length ? v : @"#tts";
}

void SLQQSetCommandWord(NSString *v) {
    NSString *t = [v stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!t.length) t = @"#tts";
    [[NSUserDefaults standardUserDefaults] setObject:t forKey:kSLQCmdWordKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

BOOL SLQQCommandEnabled(void) {
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:kSLQCmdOnKey];
    return v ? [v boolValue] : YES;
}

void SLQQSetCommandEnabled(BOOL on) {
    [[NSUserDefaults standardUserDefaults] setBool:on forKey:kSLQCmdOnKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

#pragma mark - 读文本

static NSString *SLQQTextOfView(UIView *v) {
    if (!v) return nil;
    if ([v isKindOfClass:[UITextView class]]) {
        UITextView *tv = (UITextView *)v;
        if (!tv.isEditable) return nil;
        return tv.text;
    }
    if ([v isKindOfClass:[UITextField class]]) {
        return ((UITextField *)v).text;
    }
    if ([v conformsToProtocol:@protocol(UITextInput)]) {
        id<UITextInput> ti = (id<UITextInput>)v;
        @try {
            UITextRange *r = [ti textRangeFromPosition:ti.beginningOfDocument toPosition:ti.endOfDocument];
            if (!r) return nil;
            return [ti textInRange:r];
        } @catch (NSException *e) { return nil; }
    }
    return nil;
}

static void SLQQCollectInputs(UIView *root, NSMutableArray *out, NSInteger depth) {
    if (!root || depth > 12 || out.count > 60) return;
    if ([root isKindOfClass:[UITextView class]] || [root isKindOfClass:[UITextField class]] ||
        [root conformsToProtocol:@protocol(UITextInput)]) {
        if (!root.hidden && root.alpha > 0.01 && root.window) [out addObject:root];
    }
    for (UIView *sub in root.subviews) SLQQCollectInputs(sub, out, depth + 1);
}

static NSArray<UIView *> *SLQQAllInputs(void) {
    NSMutableArray *out = [NSMutableArray array];
    UIApplication *app = [UIApplication sharedApplication];
    NSMutableArray<UIWindow *> *ws = [NSMutableArray array];
    if (app.keyWindow) [ws addObject:app.keyWindow];
    for (UIWindow *w in app.windows) if (w != app.keyWindow) [ws addObject:w];
    for (UIWindow *w in ws) SLQQCollectInputs(w, out, 0);
    return out;
}

#pragma mark - 匹配

// 只有「口令 + 空格 + 内容」才认，避免把普通聊天里的 # 话题当成口令
static BOOL SLQQMatchText(NSString *raw, NSString **bodyOut) {
    NSString *t = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!t.length) return NO;
    NSString *cmd = SLQQCommandWord();
    if (t.length <= cmd.length) return NO;
    if ([t rangeOfString:cmd options:NSCaseInsensitiveSearch].location != 0) return NO;
    NSString *rest = [t substringFromIndex:cmd.length];
    NSCharacterSet *sep = [NSCharacterSet characterSetWithCharactersInString:@" \t\r\n:：,，"];
    rest = [rest stringByTrimmingCharactersInSet:sep];
    if (!rest.length) return NO;
    if (bodyOut) *bodyOut = rest;
    return YES;
}

#pragma mark - 触发

static void SLQQTrigger(UIView *view, NSString *body) {
    gSLInputView = view;
    gSLQuiet = YES;
    SLLog(@"口令命中：%@", body);
    SLLogFlushNow();
    __weak UIView *wv = view;
    SLQQAuditionShow(body, ^{
        gSLQuiet = NO;
        gSLIgnoreText = SLQQTextOfView(wv);
        SLLog(@"口令：试听窗关闭，忽略文本=%@", gSLIgnoreText.length ? @"同一条" : @"空");
    });
    // 兜底：窗口没弹出来（顶层控制器不可用）时解除静默，别把口令识别永久卡死
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!SLQQAuditionShowing()) gSLQuiet = NO;
    });
}

static void SLQQDebounceFire(NSTimer *t) {
    [t invalidate];
    gSLDebounce = nil;
    if (gSLQuiet) return;
    if (SLQQAuditionShowing()) return;
    NSString *const cand = gSLCandidate;
    if (!cand.length) return;

    for (UIView *v in SLQQAllInputs()) {
        NSString *now = SLQQTextOfView(v);
        NSString *body = nil;
        if (![now isEqualToString:cand]) continue;
        if (gSLIgnoreText.length && [now isEqualToString:gSLIgnoreText]) return;
        if (SLQQMatchText(now, &body)) {
            SLQQTrigger(v, body);
            return;
        }
    }
}

static void SLQQConsiderText(UIView *view, NSString *text) {
    if (!view || !text.length) return;
    if (gSLQuiet || SLQQAuditionShowing()) return;
    if (!SLQQCommandEnabled()) return;
    NSString *body = nil;
    if (!SLQQMatchText(text, &body)) {
        // 文本变了，解除「关闭后不重复触发」的抑制
        if (gSLIgnoreText.length && ![text isEqualToString:gSLIgnoreText]) gSLIgnoreText = nil;
        return;
    }
    if (gSLIgnoreText.length && [text isEqualToString:gSLIgnoreText]) return;
    if (gSLDebounce && [gSLCandidate isEqualToString:text]) return;   // 已经排上队了

    gSLInputView = view;
    gSLCandidate = [text copy];
    [gSLDebounce invalidate];
    gSLDebounce = [NSTimer scheduledTimerWithTimeInterval:0.9 repeats:NO block:^(NSTimer *t) {
        SLQQDebounceFire(t);
    }];
    SLLog(@"口令候选：等用户停手 0.9s");
}

#pragma mark - 监听

static void SLQQInspectView(UIView *view) {
    SLQQConsiderText(view, SLQQTextOfView(view));
}

static void SLQQScanAll(void) {
    if (gSLQuiet || SLQQAuditionShowing()) return;
    NSArray<UIView *> *all = SLQQAllInputs();
    if (!gSLLoggedInputClasses) {
        gSLLoggedInputClasses = all.count > 0;
        NSMutableArray *names = [NSMutableArray array];
        for (UIView *v in all) {
            [names addObject:NSStringFromClass([v class])];
            if (names.count >= 5) break;
        }
        SLLog(@"口令：发现输入控件 %lu 个：%@", (unsigned long)all.count, [names componentsJoinedByString:@", "]);
    }
    for (UIView *v in all) {
        NSString *t = SLQQTextOfView(v);
        if (t.length > 30) t = [t substringToIndex:30];
        if (t.length) SLQQConsiderText(v, SLQQTextOfView(v));
    }
}

#pragma mark - 清空

BOOL SLQQHasDetectedInput(void) { return gSLInputView != nil; }

void SLQQClearDetectedInput(void) {
    UIView *v = gSLInputView;
    if (!v) return;
    @try {
        if ([v isKindOfClass:[UITextView class]]) {
            ((UITextView *)v).text = @"";
        } else if ([v isKindOfClass:[UITextField class]]) {
            ((UITextField *)v).text = @"";
        } else if ([v conformsToProtocol:@protocol(UITextInput)]) {
            id<UITextInput> ti = (id<UITextInput>)v;
            UITextRange *r = [ti textRangeFromPosition:ti.beginningOfDocument toPosition:ti.endOfDocument];
            if (r) [ti replaceRange:r withText:@""];
        }
        SLLog(@"口令：已清空输入框，防止把口令本身当文字发出去");
    } @catch (NSException *e) { SLLog(@"清空输入框失败 %@", e.reason); }
}

#pragma mark - 装配

void SLQQCommandInstall(void) {
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserverForName:UITextViewTextDidChangeNotification object:nil queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *n) { if ([n.object isKindOfClass:[UIView class]]) SLQQInspectView(n.object); }];
    [nc addObserverForName:UITextFieldTextDidChangeNotification object:nil queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *n) { if ([n.object isKindOfClass:[UIView class]]) SLQQInspectView(n.object); }];
    [nc addObserverForName:UIKeyboardDidShowNotification object:nil queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *n) {
                    gSLKeyboardUp = YES;
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ SLQQScanAll(); });
                }];
    [nc addObserverForName:UIKeyboardDidHideNotification object:nil queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *n) { gSLKeyboardUp = NO; }];

    // 通知拿不到的自绘输入框：键盘在的时候每 1.2 秒扫一次兜底（只看得到文本，不碰发送）
    static dispatch_source_t ticker = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        ticker = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        dispatch_source_set_timer(ticker, DISPATCH_TIME_NOW, (uint64_t)(1.2 * NSEC_PER_SEC), (uint64_t)(0.2 * NSEC_PER_SEC));
        dispatch_source_set_event_handler(ticker, ^{
            if (!gSLKeyboardUp) return;
            SLQQScanAll();
        });
        dispatch_resume(ticker);
    });

    SLLog(@"口令已启用：%@", SLQQCommandWord());
}
