// 声临 · QQ版 —— v0.1.0 探针
//
// 目标：一次性拿到三样东西，别的什么都不做
//   1. -sendPttMsgWithAudioModel:placeholderMsgInfo:msgAttributeInfos:saveDataToKernelResultBlock:sendMsgResultBlock:
//      挂在哪个类上、那个类还有哪些同类方法（发语音消息的完整入参）
//   2. silk 编码/落盘相关类（QQSilkCodec / QQSilkFile / SilkSaver / QQVoiceInputKit.SilkEncoder）的方法表
//   3. 带 Ptt 的类清单，方便下一版直接挑
// 全部只读，不改任何行为；dump 只在打开聊天窗口时触发一次，落在日志末尾。

#import "SLLog.h"
#import "SLQLogUI.h"
#import "SLProbe2.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

static NSInteger gSLDumpBudget = 800;
static BOOL gSLDumped = NO;

static NSString *SLClip(NSString *s, NSUInteger max) {
    if (![s isKindOfClass:[NSString class]]) return @"";
    return s.length > max ? [[s substringToIndex:max] stringByAppendingString:@"…"] : s;
}

static NSString *SLMethodsOf(Class c, BOOL meta) {
    Class k = meta ? object_getClass(c) : c;
    unsigned int n = 0;
    Method *ms = class_copyMethodList(k, &n);
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (unsigned int i = 0; i < n && i < 400; i++) {
        NSString *s = NSStringFromSelector(method_getName(ms[i]));
        if (s.length) [out addObject:s];
    }
    if (ms) free(ms);
    return [out componentsJoinedByString:@", "];
}

static void SLDumpClassByName(NSString *name, NSUInteger clip) {
    Class c = objc_getClass(name.UTF8String);
    if (!c) { SLLog(@"QQ 跳过 %@：类不存在", name); return; }
    NSString *inst = SLMethodsOf(c, NO);
    NSString *clsm = SLMethodsOf(c, YES);
    SLLog(@"QQ 类 %@ 实例：%@", name, SLClip(inst, clip));
    if (clsm.length) SLLog(@"QQ 类 %@ 类：%@", name, SLClip(clsm, clip));
}

// 全类表里找实现某个 selector 的类，找到就把它的方法全打出来（这就是我们要的发送入口）
static BOOL SLFindClassImplementing(NSString *selName, NSUInteger clip) {
    SEL sel = NSSelectorFromString(selName);
    int count = objc_getClassList(NULL, 0);
    if (count <= 0) return NO;
    Class *all = (Class *)calloc(sizeof(Class), (size_t)count);
    count = objc_getClassList(all, count);
    BOOL hit = NO;
    for (int i = 0; i < count; i++) {
        Class c = all[i];
        if (!c) continue;
        Method m = class_getInstanceMethod(c, sel);
        Method cm = class_getClassMethod(c, sel);
        if (!m && !cm) continue;
        NSString *cn = NSStringFromClass(c);
        SLLog(@"QQ 命中 %@ -> %@", cn, selName);
        SLLog(@"QQ 命中 %@ 实例：%@", cn, SLClip(SLMethodsOf(c, NO), clip));
        SLLog(@"QQ 命中 %@ 类：%@", cn, SLClip(SLMethodsOf(c, YES), clip));
        hit = YES;
    }
    free(all);
    if (!hit) SLLog(@"QQ 没找到实现 %@ 的类", selName);
    return hit;
}

static void SLDumpPttClasses(void) {
    int count = objc_getClassList(NULL, 0);
    if (count <= 0) return;
    Class *all = (Class *)calloc(sizeof(Class), (size_t)count);
    count = objc_getClassList(all, count);
    NSMutableArray<NSString *> *ptt = [NSMutableArray array];
    NSMutableArray<NSString *> *silk = [NSMutableArray array];
    for (int i = 0; i < count; i++) {
        NSString *cn = NSStringFromClass(all[i]);
        if (!cn.length) continue;
        if ([cn rangeOfString:@"Ptt" options:NSCaseInsensitiveSearch].location != NSNotFound) {
            [ptt addObject:cn];
        }
        if ([cn rangeOfString:@"Silk" options:NSCaseInsensitiveSearch].location != NSNotFound) {
            [silk addObject:cn];
        }
    }
    free(all);
    SLLog(@"QQ 带 Ptt 的类 %lu 个：%@", (unsigned long)ptt.count, SLClip([ptt componentsJoinedByString:@", "], 2200));
    SLLog(@"QQ 带 Silk 的类 %lu 个：%@", (unsigned long)silk.count, SLClip([silk componentsJoinedByString:@", "], 1500));
}

void SLProbeRun(void) {
    if (gSLDumped) return;
    gSLDumped = YES;
    @autoreleasepool {
        SLLog(@"==== QQ 探针开始 ====");
        SLDumpPttClasses();

        NSArray<NSString *> *whitelist = @[
            @"QQSilkCodec", @"QQSilkFile", @"SilkSaver", @"QQSilkRecorder",
            @"ChatRecordRichPtt", @"QQPttRecordBtn", @"MsgSenderThroughTcp", @"MsgSenderThroughHttp",
            @"MsgManager", @"NTPttRecordService", @"QQPttMsgConverShareDataHandle"
        ];
        for (NSString *w in whitelist) {
            if (gSLDumpBudget <= 0) break;
            gSLDumpBudget--;
            SLDumpClassByName(w, 1600);
        }

        // Swift 侧：名字里带 Silk / VoiceInput / Ptt 的 mangled 类，只打方法不逐个点名
        int count = objc_getClassList(NULL, 0);
        if (count > 0) {
            Class *all = (Class *)calloc(sizeof(Class), (size_t)count);
            count = objc_getClassList(all, count);
            NSInteger printed = 0;
            for (int i = 0; i < count && printed < 40; i++) {
                NSString *cn = NSStringFromClass(all[i]);
                if (![cn hasPrefix:@"_TtC"]) continue;
                if ([cn rangeOfString:@"Silk"].location == NSNotFound &&
                    [cn rangeOfString:@"Ptt"].location == NSNotFound &&
                    [cn rangeOfString:@"VoiceInput"].location == NSNotFound) continue;
                NSString *inst = SLMethodsOf(all[i], NO);
                if (!inst.length) continue;
                printed++;
                SLLog(@"QQ Swift %@：%@", cn, SLClip(inst, 1200));
            }
            free(all);
            SLLog(@"QQ Swift 相关类打了 %ld 个", (long)printed);
        }

        // 最关键：发语音消息的入口挂在哪个类
        SLFindClassImplementing(@"sendPttMsgWithAudioModel:placeholderMsgInfo:msgAttributeInfos:saveDataToKernelResultBlock:sendMsgResultBlock:", 1800);
        SLFindClassImplementing(@"createPttAudioInfoModel:author:", 1200);
        SLFindClassImplementing(@"qch_createPttData:", 1200);

        SLLog(@"==== QQ 探针结束 ====");
    }
}

static void SLInstallChatProbe(void) {
    Class vc = [UIViewController class];
    SEL sel = @selector(viewDidAppear:);
    Method m = class_getInstanceMethod(vc, sel);
    if (!m) { SLLog(@"QQ 探针：没找到 viewDidAppear:"); return; }
    IMP orig = method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(id self_, BOOL animated) {
        ((void (*)(id, SEL, BOOL))orig)(self_, sel, animated);
        @try {
            SLQAttachBall();
            NSString *cn = NSStringFromClass([self_ class]);
            if (gSLDumped) return;
            if ([cn rangeOfString:@"Chat" options:NSCaseInsensitiveSearch].location == NSNotFound &&
                [cn rangeOfString:@"AIO"].location == NSNotFound &&
                [cn rangeOfString:@"MsgList"].location == NSNotFound) return;
            SLLog(@"QQ 界面出现 %@", cn);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ SLProbeRun(); });
        } @catch (NSException *e) { SLLog(@"QQ 探针异常 %@", e); }
    }));
}

%ctor {
    @autoreleasepool {
        SLLog(@"==== 声临·QQ版 v0.2.3 loading into %@ ====", [[NSBundle mainBundle] bundleIdentifier]);
        SLLog(@"QQ 日志路径 = %@", [SLLog filePath] ?: @"(不可写)");
        @try { SLInstallChatProbe(); } @catch (NSException *e) { SLLog(@"QQ 探针装配失败 %@", e); }
        @try { SLQInstall(); } @catch (NSException *e) { SLLog(@"QQ 球装配失败 %@", e); }
        @try { SLProbe2Install(); } @catch (NSException *e) { SLLog(@"QQ 二段探针失败 %@", e); }
        // 兜底：万一没识别到聊天页，25 秒后也 dump 一次，保证日志里有东西
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(25 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ SLProbeRun(); });
    }
}
