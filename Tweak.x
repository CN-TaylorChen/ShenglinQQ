// 声临 · QQ 版
// QQ 9.3.90 (com.tencent.mqq)：文字 → Fish 合成 → silk → 顶掉 QQ 录音文件。
// 界面完全沿用快手版那套（悬浮球 / 设置页 / 试听卡片 / 音色库），只换通道。

#import "SLEntry.h"
#import "SLSettingsPanel.h"
#import "SLVoicePack.h"
#import "SLVoicePackController.h"
#import "SLAuditionPanel.h"
#import "SLPipeline.h"
#import "SLLog.h"
#import "SLPrefs.h"
#import "SLBallCommand.h"
#import "SLQQChannel.h"
#import "AWECAAudioReplacer.h"
#import "AWECATTSManager.h"
#import "AWECAUtils.h"
#import <UIKit/UIKit.h>

static void SLQuickTTSCore(NSString *text, void (^onFail)(void));

void SLQuickTTSFromText(NSString *text) {
    if (!text.length) return;
    SLQuickTTSCore(text, nil);
}

void SLQuickTTSFromTextWithRestore(NSString *text, void (^onFail)(void)) {
    if (!text.length) { if (onFail) onFail(); return; }
    SLQuickTTSCore(text, onFail);
}

static void SLQQFail(NSString *msg, void (^onFail)(void)) {
    SLFloatSetState(SLFloatStateIdle);
    if (onFail) onFail();
    else [AWECAUtils showToast:(msg.length ? msg : @"合成失败")];
}

static void SLQQAutoSendWithToast(void) {
    SLQQAutoSend(^(BOOL ok, NSString *msg) {
        [AWECAUtils showToast:msg];
        if (ok) {
            [SLVoicePack disarmArmedAudio];
            SLFloatSetState(SLFloatStateIdle);
        } else {
            SLFloatSetState(SLFloatStateReady);   // 还装着，可以再点一次
        }
    });
}

static void SLQuickTTSCore(NSString *text, void (^onFail)(void)) {
    SLFloatSetState(SLFloatStateSynthesizing);
    SLLog(@"CMD tts begin len=%lu", (unsigned long)text.length);
    [[SLPipeline shared] synthesizeMessageText:text completion:^(BOOL ok, NSString *outPath, double dur, NSString *message) {
        if (!ok || !outPath.length) { SLLog(@"CMD tts fail: %@", message ?: @"?"); SLQQFail(message, onFail); return; }
        if (!SLQQArmAudioFile(outPath)) { SLLog(@"CMD tts 编码失败"); SLQQFail(@"语音编码失败", onFail); return; }
        AWECAAudioReplacer *r = [AWECAAudioReplacer shared];
        r.replacementAudioPath = outPath;
        r.ttsAudioPath = outPath;
        r.enabled = YES;
        [r saveState];
        [SLVoicePack setOneShotPending:YES];
        [SLVoicePack setArmedSource:SLArmedSourceAI];
        SLFloatSetState(SLFloatStateReady);
        SLLog(@"CMD tts ok %@ %.2fs", outPath.lastPathComponent, dur);
        [SLAuditionPanel presentWithAudioPath:outPath duration:dur text:text
                                        onUse:^{ SLQQAutoSendWithToast(); }
                                     onCancel:^{ SLClearArmedAudio(); SLFloatSetState(SLFloatStateIdle); }
                                      onRetry:^{ SLQuickTTSCore(text, nil); }];
    }];
}

BOOL SLQuickAuditionArmed(void) {
    AWECAAudioReplacer *r = [AWECAAudioReplacer shared];
    NSString *p = r.replacementAudioPath;
    if (!r.enabled || !p.length) { [AWECAUtils showToast:@"槽位是空的，先合成或选一条语音包"]; return NO; }
    double dur = [AWECAUtils audioDurationAtPath:p];
    SLQQArmAudioFile(p);
    [SLAuditionPanel presentWithAudioPath:p duration:dur text:@"当前槽位里的语音"
                                    onUse:^{ SLQQAutoSendWithToast(); }
                                 onCancel:^{}
                                  onRetry:^{}];
    return YES;
}

#pragma mark - 设置页 ↔ 槽位

BOOL SLTTSPageIsEnabled(void) {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    return [d objectForKey:@"SLEnhanceEnabled"] ? [d boolForKey:@"SLEnhanceEnabled"] : YES;
}

BOOL SLTTSPageArm(NSString *audioPath, double duration, NSData *pcm16k, NSString *text) {
    (void)duration; (void)pcm16k;
    if (!audioPath.length) return NO;
    if (!SLQQArmAudioFile(audioPath)) return NO;
    AWECAAudioReplacer *r = [AWECAAudioReplacer shared];
    r.replacementAudioPath = audioPath;
    r.ttsAudioPath = audioPath;
    r.enabled = YES;
    [r saveState];
    [SLVoicePack setOneShotPending:YES];
    [SLVoicePack setArmedSource:SLArmedSourceAI];
    SLFloatSetState(SLFloatStateReady);
    SLLog(@"TTS-PAGE armed %@", audioPath.lastPathComponent);
    return YES;
}

void SLClearArmedAudio(void) {
    AWECAAudioReplacer *r = [AWECAAudioReplacer shared];
    [r consumeReplacement];
    SLTTSCancelPending();
    [SLVoicePack disarmArmedAudio];
    SLFloatSetState(SLFloatStateIdle);
}

// 其它模块引用的旧入口
void SLFloatPush(SLFloatState st) { SLFloatSetState(st); }
void SLPackPrewarm(void) {}

%ctor {
    @autoreleasepool {
        @try { SLPrefsInstall(); } @catch (NSException *e) { }
        SLLog(@"==== 声临·QQ版 v0.5.0 loading into %@ ====", [[NSBundle mainBundle] bundleIdentifier] ?: @"(nil)");
        @try { SLStartEntryWatcher(); } @catch (NSException *e) { SLLog(@"悬浮球装配失败: %@", e); }
        @try { [AWECAUtils ensureDirectoriesExist]; } @catch (NSException *e) { }
        @try { [AWECAAudioReplacer shared]; } @catch (NSException *e) { }
        @try { SLQQInstallHooks(); } @catch (NSException *e) { SLLog(@"钩子装配失败: %@", e); }
        SLLog(@"log file = %@", [SLLog filePath] ?: @"(不可写)");
        @try { SLBallCommandStart(); } @catch (NSException *e) { SLLog(@"口令装配失败: %@", e); }
    }
}
