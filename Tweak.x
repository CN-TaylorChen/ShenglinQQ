// 声临 · QQ版 v0.4.0 —— 口令 / 试听 / 自动发送
//
// 只装四样东西：
//   1. 悬浮球（单击设置、长按日志）
//   2. silk 替换钩子（QQSilkRecorder，两条停止 + 两条路径参数）
//   3. 口令监听（聊天框里的「#tts 文字」）
//   4. 试听窗（口令命中后弹，确认后自动按住录音键）
// 探针扫描整段删掉，日志只留结果行。

#import "SLLog.h"
#import "SLQLogUI.h"
#import "SLProbe2.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

void SLTTSInstallHooks(void);
void SLQQSettingsOpen(void);
void SLQQCommandInstall(void);

void SLProbeRun(void) {
    SLLog(@"探针已在 v0.4.0 停用（发送层不可钩，只保留 silk 替换）");
}

static void SLInstallChatWatcher(void) {
    Class vc = [UIViewController class];
    SEL sel = @selector(viewDidAppear:);
    Method m = class_getInstanceMethod(vc, sel);
    if (!m) return;
    IMP orig = method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(id self_, BOOL animated) {
        ((void (*)(id, SEL, BOOL))orig)(self_, sel, animated);
        @try {
            SLQAttachBall();
        } @catch (NSException *e) { SLLog(@"球挂载异常 %@", e.reason); }
    }));
}

%ctor {
    @autoreleasepool {
        SLLog(@"==== 声临·QQ版 v0.4.0 loading into %@ ====", [[NSBundle mainBundle] bundleIdentifier]);
        SLLog(@"QQ 日志路径 = %@", [SLLog filePath] ?: @"(不可写)");
        @try { SLInstallChatWatcher(); } @catch (NSException *e) { SLLog(@"聊天页监听失败 %@", e); }
        @try { SLQInstall(); } @catch (NSException *e) { SLLog(@"QQ 球装配失败 %@", e); }
        @try { SLTTSInstallHooks(); } @catch (NSException *e) { SLLog(@"声临 TTS 装配失败 %@", e); }
        @try { SLQQCommandInstall(); } @catch (NSException *e) { SLLog(@"口令装配失败 %@", e); }
    }
}
