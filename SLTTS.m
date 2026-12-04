#import "SLLog.h"
void SLLogFlushNow(void);
#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#include <setjmp.h>
#include <signal.h>

// v0.4.0 —— 文字 → AI 语音 → silk → 顶掉 QQ 录音文件，让 QQ 自己发 PTT 气泡。
// 不钩任何发送方法：QQ 的消息发送是运行期转发的，没有可安全挂钩的真实 IMP。
//
// 本轮三件事：
//   1. 气泡时长对齐合成音：写完文件后把 recorder.recordTime 改成 silk 的真实时长；
//   2. 发完即清空：第一次成功顶掉后立刻消费掉 pending，延迟补写用局部副本；
//   3. 自动发送：程序化按住 QQPttRecordBtn（touchBegin → 等录音真正起来 → 按音频时长 → touchEnd）。

static NSData *gPendingSilk = nil;
static NSInteger gPendingFrames = 0;
static double gPendingDuration = 0;
static NSString *gPendingText = nil;
static BOOL gBusy = NO;
static AVAudioPlayer *gPlayer = nil;
static NSMutableArray *gVoiceCache = nil;
static CFAbsoluteTime gSLLastRecordAt = 0;      // openSilkFile: 触发时刻（录音真正开始）
static NSInteger gSLSendCount = 0;

#pragma mark - 配置存取

static NSString *SLTTSStr(NSString *key) {
    NSString *v = [[NSUserDefaults standardUserDefaults] stringForKey:key];
    return [v isKindOfClass:[NSString class]] ? [v stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"";
}

NSString *SLTTSFile(NSString *name) {
    NSString *doc = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
    NSString *dir = [doc stringByAppendingPathComponent:@"ShenglinQQ"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir stringByAppendingPathComponent:name];
}

static NSString *SLTTSFirstLine(NSString *path) {
    NSString *s = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    if (!s.length) return @"";
    for (NSString *l in [s componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        NSString *t = [l stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (t.length) return t;
    }
    return @"";
}

NSString *SLTTSKeyValue(void) {
    NSString *k = SLTTSStr(@"AWECFishAPIKey");
    if (!k.length) k = SLTTSFirstLine(SLTTSFile(@"fish_key.txt"));
    return k;
}

void SLTTSSetKey(NSString *v) {
    [[NSUserDefaults standardUserDefaults] setObject:(v ?: @"") forKey:@"AWECFishAPIKey"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

NSString *SLTTSVoiceValue(void) {
    NSString *v = SLTTSStr(@"AWECFishVoiceType");
    if (!v.length) v = SLTTSFirstLine(SLTTSFile(@"fish_voice.txt"));
    return v;
}

void SLTTSSetVoice(NSString *v) {
    [[NSUserDefaults standardUserDefaults] setObject:(v ?: @"") forKey:@"AWECFishVoiceType"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

NSString *SLTTSVoiceName(void) { return SLTTSStr(@"AWECFishVoiceName"); }

void SLTTSSetVoiceName(NSString *v) {
    [[NSUserDefaults standardUserDefaults] setObject:(v ?: @"") forKey:@"AWECFishVoiceName"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

NSString *SLTTSModelValue(void) {
    NSString *m = SLTTSStr(@"AWECFishModel");
    return m.length ? m : @"s2.1-pro-free";
}

void SLTTSSetModel(NSString *m) {
    [[NSUserDefaults standardUserDefaults] setObject:(m ?: @"s2.1-pro-free") forKey:@"AWECFishModel"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

BOOL SLTTSHasPending(void) { return gPendingSilk.length > 0; }
BOOL SLTTSBusy(void) { return gBusy; }
double SLTTSPendingDuration(void) { return gPendingDuration; }
NSString *SLTTSPendingText(void) { return gPendingText; }
NSInteger SLTTSSendCount(void) { return gSLSendCount; }

void SLTTSCancelPending(void) {
    gPendingSilk = nil;
    gPendingFrames = 0;
    gPendingDuration = 0;
    gPendingText = nil;
}

#pragma mark - 音色列表

void SLTTSFetchVoices(void (^done)(NSArray *items, NSString *err)) {
    NSString *key = SLTTSKeyValue();
    if (!key.length) { if (done) done(nil, @"还没填 API Key"); return; }
    NSString *url = @"https://api.fish.audio/model?page_size=100&self=true";
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
    req.timeoutInterval = 30;
    [req setValue:[@"Bearer " stringByAppendingString:key] forHTTPHeaderField:@"Authorization"];
    [[[NSURLSession sharedSession] dataTaskWithRequest:[req copy] completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        NSMutableArray *out = [NSMutableArray array];
        NSString *msg = nil;
        if (err) msg = err.localizedDescription;
        else {
            id json = [NSJSONSerialization JSONObjectWithData:data ?: [NSData data] options:0 error:nil];
            NSArray *items = nil;
            if ([json isKindOfClass:[NSArray class]]) items = json;
            else if ([json isKindOfClass:[NSDictionary class]]) items = json[@"items"] ?: json[@"data"];
            for (id it in items) {
                if (![it isKindOfClass:[NSDictionary class]]) continue;
                NSString *vid = it[@"_id"] ?: it[@"id"];
                NSString *title = it[@"title"] ?: it[@"name"];
                if (![vid isKindOfClass:[NSString class]] || !vid.length) continue;
                [out addObject:@{@"id": vid, @"title": ([title isKindOfClass:[NSString class]] && title.length) ? title : vid}];
            }
            if (!out.count && !msg) msg = [NSString stringWithFormat:@"没拉到音色（HTTP %ld）", (long)((NSHTTPURLResponse *)resp).statusCode];
        }
        gVoiceCache = out;
        dispatch_async(dispatch_get_main_queue(), ^{ if (done) done(out, msg); });
    }] resume];
}

NSArray *SLTTSVoiceCache(void) { return gVoiceCache; }

#pragma mark - Fish 合成

void SLTTSSynthesize(NSString *text, BOOL play, void (^done)(BOOL ok, NSString *err)) {
    SLLog(@"TTS 路径=%@", play ? @"试听" : @"准备发送");
    SLLogFlushNow();
    if (gBusy) {
        SLLog(@"TTS 被 busy 拦住（上一次还在合成）");
        SLLogFlushNow();
        if (done) done(NO, @"上一次还在合成");
        return;
    }
    NSString *key = SLTTSKeyValue();
    NSString *ref = SLTTSVoiceValue();
    if (!key.length) { if (done) done(NO, @"先填 Fish API Key"); return; }
    if (!ref.length) { if (done) done(NO, @"先选音色"); return; }
    NSString *s = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!s.length) { if (done) done(NO, @"没有文字"); return; }
    gBusy = YES;
    SLLog(@"TTS 开始：%@", s);

    NSMutableDictionary *body = [@{
        @"text": s,
        @"reference_id": ref,
        @"format": @"mp3",
        @"mp3_bitrate": @128,
        @"chunk_length": @200,
    } mutableCopy];
    NSData *json = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://api.fish.audio/v1/tts"]];
    req.HTTPMethod = @"POST";
    req.HTTPBody = json;
    req.timeoutInterval = 60;
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [req setValue:[@"Bearer " stringByAppendingString:key] forHTTPHeaderField:@"Authorization"];
    [req setValue:SLTTSModelValue() forHTTPHeaderField:@"model"];

    [[[NSURLSession sharedSession] dataTaskWithRequest:[req copy] completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        NSString *fail = nil;
        if (err) fail = err.localizedDescription;
        else {
            NSHTTPURLResponse *h = (NSHTTPURLResponse *)resp;
            if (h.statusCode != 200 || data.length < 100) {
                fail = [NSString stringWithFormat:@"HTTP %ld len=%lu", (long)h.statusCode, (unsigned long)data.length];
                NSDictionary *j = [NSJSONSerialization JSONObjectWithData:data ?: [NSData data] options:0 error:nil];
                if ([j isKindOfClass:[NSDictionary class]]) {
                    NSString *m = j[@"message"] ?: j[@"detail"];
                    if ([m isKindOfClass:[NSString class]] && m.length) fail = m;
                }
            }
        }
        if (fail) {
            SLLog(@"TTS 失败 %@", fail);
            dispatch_async(dispatch_get_main_queue(), ^{ gBusy = NO; if (done) done(NO, fail); });
            return;
        }
        NSString *p = SLTTSFile(@"tts_src.mp3");
        [[NSFileManager defaultManager] removeItemAtPath:p error:nil];
        [data writeToFile:p atomically:YES];
        SLLog(@"TTS 拿到 mp3 %lu 字节", (unsigned long)data.length);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (play) {
                AVAudioSession *as = [AVAudioSession sharedInstance];
                [as setCategory:AVAudioSessionCategoryPlayback error:nil];
                [as setActive:YES error:nil];
                gPlayer = [[AVAudioPlayer alloc] initWithContentsOfURL:[NSURL fileURLWithPath:p] error:nil];
                [gPlayer play];
            }
            gBusy = NO;
            if (done) done(YES, nil);
        });
    }] resume];
}

#pragma mark - silk

static NSData *SLDecodePCM(NSString *mp3, NSInteger rate) {
    NSError *err = nil;
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:mp3]
                                            options:@{AVURLAssetPreferPreciseDurationAndTimingKey: @YES}];
    AVAssetTrack *track = [[asset tracksWithMediaType:AVMediaTypeAudio] firstObject];
    if (!track) { SLLog(@"mp3 无音轨"); return nil; }
    AVAssetReader *reader = [[AVAssetReader alloc] initWithAsset:asset error:&err];
    if (!reader) { SLLog(@"reader 建不起来"); return nil; }
    NSDictionary *st = @{
        AVFormatIDKey: @(kAudioFormatLinearPCM),
        AVSampleRateKey: @(rate),
        AVNumberOfChannelsKey: @1,
        AVLinearPCMBitDepthKey: @16,
        AVLinearPCMIsNonInterleaved: @NO,
        AVLinearPCMIsFloatKey: @NO,
        AVLinearPCMIsBigEndianKey: @NO
    };
    AVAssetReaderTrackOutput *out = [[AVAssetReaderTrackOutput alloc] initWithTrack:track outputSettings:st];
    out.alwaysCopiesSampleData = YES;
    if (![reader canAddOutput:out]) { SLLog(@"reader 不接受 %ld Hz", (long)rate); return nil; }
    [reader addOutput:out];
    [reader startReading];
    NSMutableData *pcm = [NSMutableData data];
    while (reader.status == AVAssetReaderStatusReading) {
        CMSampleBufferRef sb = [out copyNextSampleBuffer];
        if (!sb) break;
        CMBlockBufferRef bb = CMSampleBufferGetDataBuffer(sb);
        if (bb) {
            size_t len = CMBlockBufferGetDataLength(bb);
            NSMutableData *chunk = [NSMutableData dataWithLength:len];
            if (CMBlockBufferCopyDataBytes(bb, 0, len, chunk.mutableBytes) == kCMBlockBufferNoErr) [pcm appendData:chunk];
        }
        CFRelease(sb);
    }
    return pcm.length ? pcm : nil;
}

// ---------- 崩溃护栏：任何一步崩了只记日志，不让 QQ 直接死 ----------
static sigjmp_buf gSLJmp;
static volatile int gSLGuard = 0;
static volatile int gSLSig = 0;
static NSData *gSLEnc = nil;

static void SLSignalTrap(int sig) {
    if (gSLGuard) {
        gSLGuard = 0;
        gSLSig = sig;
        siglongjmp(gSLJmp, 1);
    }
    signal(sig, SIG_DFL);
    raise(sig);
}

static void SLInstallTrap(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        int sigs[5] = {SIGSEGV, SIGBUS, SIGILL, SIGABRT, SIGFPE};
        for (int i = 0; i < 5; i++) signal(sigs[i], SLSignalTrap);
    });
}

// kind: 0=无参, 1=unsigned long, 2=BOOL
static BOOL SLStep(id obj, SEL sel, int kind, unsigned long v, NSInteger *sigOut) {
    if (!obj || ![obj respondsToSelector:sel]) return NO;
    SLInstallTrap();
    if (sigsetjmp(gSLJmp, 1) == 0) {
        gSLGuard = 1;
        IMP imp = [obj methodForSelector:sel];
        if (kind == 0) ((void (*)(id, SEL))imp)(obj, sel);
        else if (kind == 1) ((void (*)(id, SEL, unsigned long))imp)(obj, sel, v);
        else if (kind == 2) ((void (*)(id, SEL, BOOL))imp)(obj, sel, (BOOL)(v != 0));
        else ((void (*)(id, SEL, id))imp)(obj, sel, (__bridge id)(void *)(uintptr_t)v);
        gSLGuard = 0;
        return YES;
    }
    if (sigOut) *sigOut = gSLSig;
    return NO;
}

static NSData *SLEncodeOne(id codec, SEL sel, BOOL oneFrame, short *p, NSInteger per) {
    @try {
        if (oneFrame) {
            id r = ((id (*)(id, SEL, void *, unsigned int, unsigned int))[codec methodForSelector:sel])(codec, sel, (void *)p, (unsigned int)(per * 2), (unsigned int)per);
            if ([r isKindOfClass:[NSData class]] && [r length]) return r;
            return nil;
        }
        id r = ((id (*)(id, SEL, short *, unsigned long))[codec methodForSelector:sel])(codec, sel, p, (unsigned long)per);
        if ([r isKindOfClass:[NSData class]] && [r length]) return r;
    } @catch (NSException *e) { }
    return nil;
}

static NSData *SLEncodeGuarded(id codec, SEL sel, BOOL oneFrame, short *p, NSInteger per, NSInteger *sigOut) {
    SLInstallTrap();
    gSLEnc = nil;
    if (sigsetjmp(gSLJmp, 1) == 0) {
        gSLGuard = 1;
        gSLEnc = SLEncodeOne(codec, sel, oneFrame, p, per);
        gSLGuard = 0;
    } else if (sigOut) *sigOut = gSLSig;
    return gSLEnc;
}

// 按 silk v3 容器自己拼（0x02 + "#!SILK_V3" + 每帧[长度16LE][payload] + FFFF）
static NSData *SLSilkAssemble(NSArray *frames) {
    NSMutableData *d = [NSMutableData data];
    unsigned char hdr[10] = {0x02, '#', '!', 'S', 'I', 'L', 'K', '_', 'V', '3'};
    [d appendBytes:hdr length:10];
    for (NSData *f in frames) {
        unsigned short L = (unsigned short)f.length;
        [d appendBytes:&L length:2];
        [d appendData:f];
    }
    unsigned short end = 0xFFFF;
    [d appendBytes:&end length:2];
    return d;
}

// 一组参数：设置 → AGC/NSX → setEncodeParam → allocEncodeBuffer → 编首帧
static id SLTryConfig(long rate, unsigned long per, NSData *pcm, BOOL withAgc,
                      NSData **firstOut, SEL *selOut, BOOL *oneOut) {
    Class codecC = NSClassFromString(@"QQSilkCodec");
    if (!codecC) return nil;
    NSInteger sig = 0;
    NSString *stage = @"codec init";
    SLLog(@"配置 %ld/帧%lu AGC%d → %@", rate, per, (int)withAgc, stage);
    id c = [[codecC alloc] init];

    stage = @"setSilkSampleRate";
    if (!SLStep(c, NSSelectorFromString(@"setSilkSampleRate:"), 1, (unsigned long)rate, &sig)) {
        SLLog(@"  %@ 崩/无 sig=%ld", stage, (long)sig); return nil;
    }
    stage = @"setSilkSamplesPerFrame";
    if (!SLStep(c, NSSelectorFromString(@"setSilkSamplesPerFrame:"), 1, per, &sig)) {
        SLLog(@"  %@ 崩/无 sig=%ld", stage, (long)sig); return nil;
    }
    stage = @"setSilkBitRate";
    SLStep(c, NSSelectorFromString(@"setSilkBitRate:"), 1, 25000UL, &sig);
    stage = @"setSilkDurationPreFrame";
    SLStep(c, NSSelectorFromString(@"setSilkDurationPreFrame:"), 1, 20UL, &sig);

    if (withAgc) {
        stage = @"initAgc";
        if (!SLStep(c, NSSelectorFromString(@"initAgc"), 0, 0, &sig)) { SLLog(@"  %@ 崩/无 sig=%ld", stage, (long)sig); return nil; }
        stage = @"initNsx";
        if (!SLStep(c, NSSelectorFromString(@"initNsx"), 0, 0, &sig)) { SLLog(@"  %@ 崩/无 sig=%ld", stage, (long)sig); return nil; }
    } else {
        SLStep(c, NSSelectorFromString(@"setEncodeEnableAgc:"), 2, 0, &sig);
        SLStep(c, NSSelectorFromString(@"setEncodeEnableNsx:"), 2, 0, &sig);
    }

    stage = @"setEncodeParam";
    if (!SLStep(c, NSSelectorFromString(@"setEncodeParam"), 0, 0, &sig)) {
        SLLog(@"  setEncodeParam 崩 sig=%ld", (long)sig); return nil;
    }

    stage = @"allocEncodeBuffer";
    if (!SLStep(c, NSSelectorFromString(@"allocEncodeBuffer"), 0, 0, &sig)) {
        SLLog(@"  %@ 崩 sig=%ld", stage, (long)sig); return nil;
    }

    NSInteger esig = 0;
    NSData *f = SLEncodeGuarded(c, NSSelectorFromString(@"encode:withSamplesCount:"), NO, (short *)pcm.bytes, (NSInteger)per, &esig);
    if (!f.length) {
        SLLog(@"  encode:withSamplesCount: 空 崩=%ld", (long)esig);
        SEL one = NSSelectorFromString(@"encodeOneFrame:length:withSamplesCount:");
        NSInteger s2 = 0;
        f = SLEncodeGuarded(c, one, YES, (short *)pcm.bytes, (NSInteger)per, &s2);
        if (f.length && selOut) { *selOut = one; if (oneOut) *oneOut = YES; }
        else SLLog(@"  encodeOneFrame 也空 崩=%ld", (long)s2);
    }
    if (!f.length) return nil;
    if (firstOut) *firstOut = f;
    return c;
}

static NSData *SLTTSSilkFromMP3(NSString *mp3, NSInteger *outFrames, double *outDuration) {
    Class codecC = NSClassFromString(@"QQSilkCodec");
    Class fileC = NSClassFromString(@"QQSilkFile");
    if (!codecC || !fileC) { SLLog(@"找不到 QQSilkCodec/QQSilkFile"); return nil; }
    SLInstallTrap();

    long rates[3] = {24000, 16000, 8000};
    unsigned long pers[3] = {480, 320, 160};

    id winner = nil;
    NSData *winnerPCM = nil;
    SEL winnerSel = NSSelectorFromString(@"encode:withSamplesCount:");
    BOOL winnerOne = NO;
    unsigned long winnerPer = 0;
    long winnerRate = 0;
    NSData *firstFrame = nil;

    for (int i = 0; i < 3 && !winner; i++) {
        @autoreleasepool {
            NSData *pcm = SLDecodePCM(mp3, rates[i]);
            if (pcm.length < (NSUInteger)(pers[i] * 2 * 4)) { SLLog(@"V%ld PCM 不足 %lu", rates[i], (unsigned long)pcm.length); continue; }
            SLLog(@"V%ld PCM %lu 字节（%.1f 秒）", rates[i], (unsigned long)pcm.length, pcm.length / (double)(rates[i] * 2));
            SLLogFlushNow();
            for (int k = 0; k < 2 && !winner; k++) {
                NSData *f = nil; SEL sel = winnerSel; BOOL one = NO;
                id c = SLTryConfig(rates[i], pers[i], pcm, (k == 0), &f, &sel, &one);
                if (c && f.length) {
                    SLLog(@"V%ld AGC%d 编出首帧 %lu 字节", rates[i], (k == 0), (unsigned long)f.length);
                    winner = c; winnerPCM = pcm; winnerPer = pers[i]; winnerRate = rates[i];
                    winnerSel = sel; winnerOne = one; firstFrame = f;
                    break;
                }
            }
        }
    }

    if (!winner) { SLLog(@"所有参数组合都编不出帧"); SLLogFlushNow(); return nil; }

    NSMutableArray *framesArr = [NSMutableArray array];
    [framesArr addObject:firstFrame];
    const short *p = (const short *)winnerPCM.bytes;
    NSInteger total = (NSInteger)(winnerPCM.length / 2);
    NSInteger cap = 6000;
    NSInteger crashAt = 0;
    NSInteger esig = 0;
    for (NSInteger off = (NSInteger)winnerPer; off + (NSInteger)winnerPer <= total && (NSInteger)framesArr.count < cap; off += (NSInteger)winnerPer) {
        @autoreleasepool {
            esig = 0;
            NSData *d = SLEncodeGuarded(winner, winnerSel, winnerOne, (short *)(p + off), (NSInteger)winnerPer, &esig);
            if (!d.length) { SLLog(@"编码在第 %ld 帧断掉 崩=%ld", (long)framesArr.count, (long)esig); crashAt = (long)framesArr.count; break; }
            [framesArr addObject:d];
        }
    }
    NSInteger frames = (NSInteger)framesArr.count;
    double quantum = (double)winnerPer / (double)winnerRate;
    double theoretical = frames * quantum;
    SLLog(@"编码结束 帧=%ld 采样率=%ld 帧长=%lu 崩点=%ld 时长=%.2fs", (long)frames, winnerRate, winnerPer, (long)crashAt, theoretical);
    SLLogFlushNow();

    NSString *path = SLTTSFile(@"tts.slk");
    [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
    id sf = nil;
    @try {
        SEL initS = NSSelectorFromString(@"initWithFilePath:usage:");
        sf = [fileC alloc];
        sf = ((id (*)(id, SEL, id, int))[sf methodForSelector:initS])(sf, initS, path, 0);
        NSInteger s1 = 0;
        SLStep(sf, NSSelectorFromString(@"setSilkSampleRate:"), 1, (unsigned long)winnerRate, &s1);
        SLStep(sf, NSSelectorFromString(@"setSilkSamplesPerFrame:"), 1, winnerPer, &s1);
        SLStep(sf, NSSelectorFromString(@"setSilkDurationPreFrame:"), 1, 20UL, &s1);
        SLStep(sf, NSSelectorFromString(@"openFile"), 0, 0, &s1);
        SLStep(sf, NSSelectorFromString(@"writeSilkHeader"), 0, 0, &s1);
        SEL wf = NSSelectorFromString(@"writeFrame:");
        for (NSData *f in framesArr) {
            NSInteger s2 = 0;
            if (!SLStep(sf, wf, 3, (unsigned long)(uintptr_t)(__bridge void *)f, &s2)) {
                SLLog(@"writeFrame 崩 sig=%ld（改用自己拼容器）", (long)s2);
                sf = nil; break;
            }
        }
    } @catch (NSException *e) { SLLog(@"silkFile 异常 %@", e.reason); sf = nil; }

    NSData *slk = sf ? [NSData dataWithContentsOfFile:path] : nil;
    if (!slk.length) {
        SLLog(@"silkFile 写出空文件，自己拼容器");
        slk = SLSilkAssemble(framesArr);
        [slk writeToFile:path atomically:YES];
    }
    double dur = 0;
    @try {
        SEL gd = NSSelectorFromString(@"getDurationInData:");
        if ([fileC respondsToSelector:gd]) dur = ((double (*)(id, SEL, id))[fileC methodForSelector:gd])(fileC, gd, slk);
    } @catch (NSException *e) { }
    BOOL okSilk = NO;
    @try {
        SEL isS = NSSelectorFromString(@"isSilkInData:");
        if ([fileC respondsToSelector:isS]) okSilk = ((BOOL (*)(id, SEL, id))[fileC methodForSelector:isS])(fileC, isS, slk);
    } @catch (NSException *e) { }
    SLLog(@"S14 silk 帧=%ld 文件=%lu 字节 QQ识别=%d 时长=%.2fs 理论=%.2fs",
          (long)frames, (unsigned long)slk.length, (int)okSilk, dur, theoretical);
    SLLogFlushNow();
    if (outFrames) *outFrames = frames;
    if (outDuration) *outDuration = dur > 0 ? dur : theoretical;
    return slk.length ? slk : nil;
}

void SLTTSRunSilkSelfTest(void) {
    NSString *mp3 = SLTTSFile(@"tts_src.mp3");
    if (![[NSFileManager defaultManager] fileExistsAtPath:mp3]) {
        SLLog(@"自测：还没有 tts_src.mp3，先合成一次");
        SLLogFlushNow();
        return;
    }
    SLLog(@"自测开始（用现有 mp3 跑编码）");
    SLLogFlushNow();
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        @autoreleasepool {
            NSInteger frames = 0;
            double dur = 0;
            NSData *slk = SLTTSSilkFromMP3(mp3, &frames, &dur);
            if (slk.length) {
                gPendingSilk = slk;
                gPendingFrames = frames;
                gPendingDuration = dur;
                SLLog(@"自测成功：已放入待发送（%ld 帧，%.2f 秒）", (long)frames, dur);
            } else {
                SLLog(@"自测失败：没能生成 silk");
            }
            SLLogFlushNow();
        }
    });
}

void SLTTSPrepareSendFromMP3(NSString *text, void (^done)(BOOL ok, NSString *err)) {
    SLLog(@"准备发送：开始编码现有 mp3");
    SLLogFlushNow();
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        @autoreleasepool {
            NSInteger frames = 0;
            double dur = 0;
            NSData *slk = SLTTSSilkFromMP3(SLTTSFile(@"tts_src.mp3"), &frames, &dur);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!slk) { if (done) done(NO, @"silk 生成失败（看日志）"); return; }
                gPendingSilk = slk;
                gPendingFrames = frames;
                gPendingDuration = dur;
                gPendingText = text;
                SLLog(@"就绪：%ld 帧 / %.2f 秒", (long)frames, dur);
                SLLogFlushNow();
                if (done) done(YES, nil);
            });
        }
    });
}

void SLTTSPrepareSend(NSString *text, void (^done)(BOOL ok, NSString *err)) {
    SLTTSSynthesize(text, NO, ^(BOOL ok, NSString *err) {
        if (!ok) { if (done) done(NO, err); return; }
        SLTTSPrepareSendFromMP3(text, done);
    });
}

#pragma mark - 录音文件替换

static NSString *gSLCurPath = nil;

// 气泡时长以 AI 合成音为准：QQ 用的是 recorder.recordTime，不是文件头里的时长。
// 所以在顶掉文件的同时把 recordTime 改成 silk 的真实时长，气泡和音频就一致了。
static void SLTTSSetRecordDuration(id recorder, double want) {
    if (want <= 0 || !recorder) return;
    @try {
        id old = [recorder valueForKey:@"recordTime"];
        [recorder setValue:@(want) forKey:@"recordTime"];
        SLLog(@"时长校准：recordTime %@ → %.2fs", old, want);
    } @catch (NSException *e) {
        SLLog(@"时长校准失败 %@", e.reason);
    }
}

static void SLTTSSwapWrite(id recorder) {
    NSData *d = gPendingSilk;
    SLLog(@"钩子进入 %@", NSStringFromClass([recorder class]));
    SLLogFlushNow();
    if (!d.length) { SLLog(@"换文件跳过：没有已生成的 silk"); return; }
    NSString *path = nil;
    @try { path = [recorder valueForKey:@"outputFilePath"]; } @catch (NSException *e) { path = nil; }
    if (![path isKindOfClass:[NSString class]] || !path.length) {
        @try { id f = [recorder valueForKey:@"silkFile"]; path = [f valueForKey:@"filePath"]; } @catch (NSException *e) { path = nil; }
    }
    if (![path isKindOfClass:[NSString class]] || !path.length) path = gSLCurPath;
    if (![path isKindOfClass:[NSString class]] || !path.length) { SLLog(@"换文件失败：拿不到路径"); return; }
    NSDictionary *a = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil];
    unsigned long long before = a ? [a fileSize] : 0;
    double want = gPendingDuration;
    long frames = (long)gPendingFrames;

    SLTTSSetRecordDuration(recorder, want);
    BOOL ok = [d writeToFile:path atomically:YES];
    SLLog(@"已顶掉录音文件 %@ 原=%llu 字节 写入=%lu 字节 ok=%d 帧=%ld 时长=%.2fs",
          path, before, (unsigned long)d.length, ok, frames, want);
    SLLogFlushNow();
    if (!ok) return;

    gSLSendCount++;

    // 发完即清空：马上消费掉 pending，后面补写用的是局部副本
    NSData *snapshot = [d copy];
    SLTTSCancelPending();

    for (NSNumber *tn in @[@0.15, @0.4, @0.9, @1.6]) {
        double t = tn.doubleValue;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(t * NSEC_PER_SEC)), dispatch_get_global_queue(0, 0), ^{
            BOOL w = [snapshot writeToFile:path atomically:YES];
            if (t >= 0.9) {
                NSData *now = [NSData dataWithContentsOfFile:path];
                unsigned char hdr[10] = {0x02, '#', '!', 'S', 'I', 'L', 'K', '_', 'V', '3'};
                BOOL isOurs = now.length >= 10 && memcmp(now.bytes, hdr, 10) == 0;
                SLLog(@"复核 %.1fs 后 写入=%d 大小=%lu 是silk头=%d", t, (int)w, (unsigned long)now.length, (int)isOurs);
                SLLogFlushNow();
            }
        });
    }
}

#pragma mark - 自动发送（程序化按住 QQPttRecordBtn）

static UIView *SLFindClassIn(UIView *root, NSString *cls, NSInteger depth) {
    if (!root || depth > 12) return nil;
    if ([NSStringFromClass([root class]) isEqualToString:cls]) return root;
    for (UIView *sub in root.subviews) {
        UIView *r = SLFindClassIn(sub, cls, depth + 1);
        if (r) return r;
    }
    return nil;
}

static UIView *SLFindPttButtonLike(UIView *root) {
    if (!root) return nil;
    if ([NSStringFromClass([root class]) rangeOfString:@"PttRecordBtn"].location != NSNotFound) return root;
    for (UIView *sub in root.subviews) {
        UIView *r = SLFindPttButtonLike(sub);
        if (r) return r;
    }
    return nil;
}

static UIView *SLFindPttButton(void) {
    UIApplication *app = [UIApplication sharedApplication];
    NSMutableArray<UIWindow *> *ws = [NSMutableArray array];
    if (app.keyWindow) [ws addObject:app.keyWindow];
    for (UIWindow *w in app.windows) if (w != app.keyWindow) [ws addObject:w];
    for (UIWindow *w in ws) {
        UIView *v = SLFindClassIn(w, @"QQPttRecordBtn", 0);
        if (v) return v;
    }
    for (UIWindow *w in ws) {
        UIView *v = SLFindPttButtonLike(w);
        if (v) return v;
    }
    return nil;
}

void SLTTSSendNow(void (^done)(BOOL ok, NSString *msg)) {
    if (!gPendingSilk.length) { if (done) done(NO, @"没有待发送语音"); return; }
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *btn = SLFindPttButton();
        if (!btn) {
            SLLog(@"自动发送：没找到 QQPttRecordBtn");
            if (done) done(NO, @"没找到 QQ 录音按钮，长按录音键手动发");
            return;
        }
        SEL tb = NSSelectorFromString(@"touchBegin");
        SEL te = NSSelectorFromString(@"touchEnd");
        if (![btn respondsToSelector:tb] || ![btn respondsToSelector:te]) {
            SLLog(@"自动发送：按钮没有 touchBegin/touchEnd");
            if (done) done(NO, @"录音按钮接口不对，长按录音键手动发");
            return;
        }
        double dur = gPendingDuration > 0 ? gPendingDuration : 1.5;
        double hold = MAX(1.25, dur + 0.05);
        SLLog(@"自动发送：找到 %@，音频 %.2fs，按住 %.2fs", NSStringFromClass([btn class]), dur, hold);

        CFAbsoluteTime begin = CFAbsoluteTimeGetCurrent();
        NSInteger beforeCount = gSLSendCount;
        gSLLastRecordAt = 0;
        @try { ((void (*)(id, SEL))[btn methodForSelector:tb])(btn, tb); }
        @catch (NSException *e) { SLLog(@"touchBegin 异常 %@", e.reason); }

        __block NSInteger ticks = 0;
        __block BOOL stopped = NO;
        NSTimer *watch = [NSTimer scheduledTimerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *tt) {
            ticks++;
            if (stopped) { [tt invalidate]; return; }
            if (gSLLastRecordAt >= begin) {
                [tt invalidate];
                stopped = YES;
                SLLog(@"自动发送：录音已启动，%.2fs 后松手", hold);
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(hold * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    @try { ((void (*)(id, SEL))[btn methodForSelector:te])(btn, te); }
                    @catch (NSException *e) { SLLog(@"touchEnd 异常 %@", e.reason); }
                    SLLog(@"自动发送：已松手，等 QQ 自己把气泡发出去");
                    SLLogFlushNow();
                    // 2.2 秒后看替换钩子有没有再次跑：跑过说明 QQ 真的发出去了
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        if (gSLSendCount > beforeCount) {
                            if (done) done(YES, [NSString stringWithFormat:@"已发出（%.1f 秒）", dur]);
                        } else {
                            SLLog(@"自动发送：2.2s 内没有顶文件，判断 QQ 取消了这次录音");
                            if (done) done(NO, @"QQ 取消了这次录音，请长按录音键手动发");
                        }
                    });
                });
                return;
            }
            if (ticks > 30) {
                [tt invalidate];
                stopped = YES;
                @try { ((void (*)(id, SEL))[btn methodForSelector:te])(btn, te); }
                @catch (NSException *e) { }
                SLLog(@"自动发送：3 秒没等到录音启动，回退手动");
                if (done) done(NO, @"自动录音没起来，请长按录音键 0.3 秒手动发");
            }
        }];
        if (!watch) {
            @try { ((void (*)(id, SEL))[btn methodForSelector:te])(btn, te); }
            @catch (NSException *e) { }
            if (done) done(NO, @"计时器建不起来");
        }
    });
}

#pragma mark - 挂钩

static void SLTTSInstall(const char *cls, const char *sel) {
    Class c = objc_getClass(cls);
    if (!c) { SLLog(@"换文件：类不存在 %s", cls); return; }
    SEL s = sel_getUid(sel);
    Method m = class_getInstanceMethod(c, s);
    if (!m) { SLLog(@"换文件：方法不存在 %s", sel); return; }
    IMP orig = method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(id self_) {
        ((void (*)(id, SEL))orig)(self_, s);
        @try { SLTTSSwapWrite(self_); } @catch (NSException *e) { SLLog(@"换文件异常 %@", e.reason); }
    }));
    SLLog(@"换文件已挂钩 %s %s", cls, sel);
}

static void SLTTSInstallArg1(const char *cls, const char *sel) {
    Class c = objc_getClass(cls);
    if (!c) { SLLog(@"参数钩子：类不存在 %s", cls); return; }
    SEL s = sel_getUid(sel);
    Method m = class_getInstanceMethod(c, s);
    if (!m) { SLLog(@"参数钩子：方法不存在 %s", sel); return; }
    IMP orig = method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(id self_, id arg) {
        if ([arg isKindOfClass:[NSString class]] && [(NSString *)arg length]) {
            gSLCurPath = [(NSString *)arg copy];
            gSLLastRecordAt = CFAbsoluteTimeGetCurrent();
        }
        ((void (*)(id, SEL, id))orig)(self_, s, arg);
    }));
    SLLog(@"参数钩子已挂 %s %s", cls, sel);
}

void SLTTSInstallHooks(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SLTTSInstall("QQSilkRecorder", "onRecordStop");
        SLTTSInstall("QQSilkRecorder", "stop");
        SLTTSInstallArg1("QQSilkRecorder", "openSilkFile:");
        SLTTSInstallArg1("QQSilkRecorder", "reOpenSilkFile:");
        SLLog(@"声临 TTS 就绪 key=%@ voice=%@ model=%@ pending=%d",
              SLTTSKeyValue().length ? @"有" : @"无",
              SLTTSVoiceValue().length ? @"有" : @"无",
              SLTTSModelValue(), (int)SLTTSHasPending());
    });
}
