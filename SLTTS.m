#import "SLLog.h"
#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

// v0.3.1 —— 文字 → AI 语音 → silk → 顶掉 QQ 录音文件，让 QQ 自己发 PTT 气泡。
// 不钩任何发送方法：QQ 的消息发送是运行期转发的，没有可安全挂钩的真实 IMP。

static NSData *gPendingSilk = nil;
static NSInteger gPendingFrames = 0;
static NSString *gPendingText = nil;
static BOOL gBusy = NO;
static AVAudioPlayer *gPlayer = nil;
static NSMutableArray *gVoiceCache = nil;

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
    if (gBusy) { if (done) done(NO, @"上一次还在合成"); return; }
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

static NSData *SLTTSSilkFromMP3(NSString *mp3, NSInteger *outFrames) {
    NSError *err = nil;
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:mp3]
                                            options:@{AVURLAssetPreferPreciseDurationAndTimingKey: @YES}];
    AVAssetTrack *track = [[asset tracksWithMediaType:AVMediaTypeAudio] firstObject];
    if (!track) { SLLog(@"mp3 无音轨"); return nil; }
    AVAssetReader *reader = [[AVAssetReader alloc] initWithAsset:asset error:&err];
    NSDictionary *st = @{
        AVFormatIDKey: @(kAudioFormatLinearPCM),
        AVSampleRateKey: @24000,
        AVNumberOfChannelsKey: @1,
        AVLinearPCMBitDepthKey: @16,
        AVLinearPCMIsNonInterleaved: @NO,
        AVLinearPCMIsFloatKey: @NO,
        AVLinearPCMIsBigEndianKey: @NO
    };
    AVAssetReaderTrackOutput *out = [[AVAssetReaderTrackOutput alloc] initWithTrack:track outputSettings:st];
    out.alwaysCopiesSampleData = YES;
    if (![reader canAddOutput:out]) { SLLog(@"reader 不接受该格式"); return nil; }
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
    SLLog(@"PCM %lu 字节（%.1f 秒）", (unsigned long)pcm.length, pcm.length / 48000.0);
    if (pcm.length < 960) return nil;

    Class codecC = NSClassFromString(@"QQSilkCodec");
    Class fileC = NSClassFromString(@"QQSilkFile");
    if (!codecC || !fileC) { SLLog(@"找不到 QQSilkCodec/QQSilkFile"); return nil; }

    SLLog(@"S0 codec alloc");
    id codec = [[codecC alloc] init];
    @try { SLLog(@"S1 codec init ok %@", codec); } @catch (NSException *e) { SLLog(@"S1 init 异常"); return nil; }

    SEL setRate = NSSelectorFromString(@"setSilkSampleRate:");
    if ([codec respondsToSelector:setRate]) {
        ((void (*)(id, SEL, unsigned long))[codec methodForSelector:setRate])(codec, setRate, 24000UL);
        SLLog(@"S2 rate=24000 ok");
    } else SLLog(@"S2 没有 setSilkSampleRate:");

    SEL setParam = NSSelectorFromString(@"setEncodeParam");
    if ([codec respondsToSelector:setParam]) {
        ((void (*)(id, SEL))[codec methodForSelector:setParam])(codec, setParam);
        SLLog(@"S3 setEncodeParam ok");
    } else SLLog(@"S3 没有 setEncodeParam");

    SEL allocBuf = NSSelectorFromString(@"allocEncodeBuffer");
    if ([codec respondsToSelector:allocBuf]) {
        BOOL b = ((BOOL (*)(id, SEL))[codec methodForSelector:allocBuf])(codec, allocBuf);
        SLLog(@"S4 allocEncodeBuffer=%d", (int)b);
    }

    NSInteger per = 480;
    SEL getF = NSSelectorFromString(@"silkSamplesPerFrame");
    if ([codec respondsToSelector:getF]) {
        unsigned long v = ((unsigned long (*)(id, SEL))[codec methodForSelector:getF])(codec, getF);
        SLLog(@"S5 codec 帧长默认=%lu", v);
        if (v >= 120 && v <= 1200) per = (NSInteger)v;
    }
    SEL setPer = NSSelectorFromString(@"setSilkSamplesPerFrame:");
    if (per != 480 && [codec respondsToSelector:setPer]) {
        ((void (*)(id, SEL, unsigned long))[codec methodForSelector:setPer])(codec, setPer, 480UL);
        if ([codec respondsToSelector:setParam]) ((void (*)(id, SEL))[codec methodForSelector:setParam])(codec, setParam);
        per = 480;
        SLLog(@"S6 强制 480 后重新 setEncodeParam");
    }

    SEL enc = NSSelectorFromString(@"encode:withSamplesCount:");
    SEL encOne = NSSelectorFromString(@"encodeOneFrame:length:withSamplesCount:");
    if (![codec respondsToSelector:enc] && ![codec respondsToSelector:encOne]) {
        SLLog(@"S7 两种 encode 都没有"); return nil;
    }

    NSString *path = SLTTSFile(@"tts.slk");
    [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
    SEL initS = NSSelectorFromString(@"initWithFilePath:usage:");
    id silkFile = [fileC alloc];
    silkFile = ((id (*)(id, SEL, id, int))[silkFile methodForSelector:initS])(silkFile, initS, path, 0);
    SLLog(@"S8 silkFile init <%@>", NSStringFromClass(object_getClass(silkFile)));
    SEL openS = NSSelectorFromString(@"openFile");
    if ([silkFile respondsToSelector:openS]) {
        BOOL b = ((BOOL (*)(id, SEL))[silkFile methodForSelector:openS])(silkFile, openS);
        SLLog(@"S9 openFile=%d", (int)b);
    }
    SEL hdr = NSSelectorFromString(@"writeSilkHeader");
    if ([silkFile respondsToSelector:hdr]) {
        BOOL b = ((BOOL (*)(id, SEL))[silkFile methodForSelector:hdr])(silkFile, hdr);
        SLLog(@"S10 writeSilkHeader=%d", (int)b);
    }

    const short *p = (const short *)pcm.bytes;
    NSInteger total = (NSInteger)(pcm.length / 2);
    NSInteger frames = 0, firstLen = 0;
    SEL wf = NSSelectorFromString(@"writeFrame:");
    NSInteger cap = 3000;
    for (NSInteger off = 0; off + per <= total && frames < cap; off += per) {
        @autoreleasepool {
            NSData *d = nil;
            if ([codec respondsToSelector:enc]) {
                d = ((id (*)(id, SEL, short *, unsigned long))[codec methodForSelector:enc])(codec, enc, (short *)(p + off), (unsigned long)per);
            }
            if (![d isKindOfClass:[NSData class]] || !d.length) {
                if ([codec respondsToSelector:encOne]) {
                    NSData *d2 = ((id (*)(id, SEL, void *, unsigned int, unsigned int))[codec methodForSelector:encOne])(codec, encOne, (void *)(p + off), (unsigned int)(per * 2), (unsigned int)per);
                    if ([d2 isKindOfClass:[NSData class]] && d2.length) d = d2;
                }
            }
            if (!d.length) {
                if (frames == 0) SLLog(@"S11 第一帧就编不出来，停");
                break;
            }
            if (frames == 0) {
                firstLen = (NSInteger)d.length;
                SLLog(@"S11 首帧 %ld 字节", (long)firstLen);
            }
            if ([silkFile respondsToSelector:wf]) ((BOOL (*)(id, SEL, id))[silkFile methodForSelector:wf])(silkFile, wf, d);
            frames++;
        }
        if (frames % 100 == 0 && frames) SLLog(@"S12 进度 %ld/%ld", (long)frames, (long)(total / per));
    }
    SLLog(@"S13 循环结束 帧=%ld", (long)frames);

    NSData *slk = [NSData dataWithContentsOfFile:path];
    double dur = 0;
    SEL gd = NSSelectorFromString(@"getDuration");
    if ([silkFile respondsToSelector:gd]) dur = ((double (*)(id, SEL))[silkFile methodForSelector:gd])(silkFile, gd);
    SLLog(@"S14 silk 帧=%ld 帧长=%ld 文件=%lu 字节 时长=%.2fs", (long)frames, (long)firstLen, (unsigned long)slk.length, dur);
    if (outFrames) *outFrames = frames;
    return slk.length ? slk : nil;
}

void SLTTSPrepareSend(NSString *text, void (^done)(BOOL ok, NSString *err)) {
    SLTTSSynthesize(text, NO, ^(BOOL ok, NSString *err) {
        if (!ok) { if (done) done(NO, err); return; }
        // 解码 + 逐帧编码必须离开主线程：上一版在主线程里跑整段，面板直接卡死
        dispatch_async(dispatch_get_global_queue(0, 0), ^{
            @autoreleasepool {
                SLLog(@"开始编码 silk");
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    if (!gPendingSilk) SLLog(@"警告：15 秒还没编完，卡在最后一条 S 日志那一步");
                });
                NSInteger frames = 0;
                NSData *slk = SLTTSSilkFromMP3(SLTTSFile(@"tts_src.mp3"), &frames);
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!slk) { if (done) done(NO, @"silk 生成失败（看日志）"); return; }
                    gPendingSilk = slk;
                    gPendingFrames = frames;
                    gPendingText = text;
                    SLLog(@"就绪：长按 QQ 录音键 0.3 秒松手即发出");
                    if (done) done(YES, nil);
                });
            }
        });
    });
}

#pragma mark - 录音文件替换

static BOOL gSwapped = NO;

static void SLTTSSwap(id recorder) {
    if (!gPendingSilk || gSwapped) return;
    NSString *path = nil;
    @try { path = [recorder valueForKey:@"outputFilePath"]; } @catch (NSException *e) { path = nil; }
    if (![path isKindOfClass:[NSString class]] || !path.length) {
        @try { id f = [recorder valueForKey:@"silkFile"]; path = [f valueForKey:@"filePath"]; } @catch (NSException *e) { path = nil; }
    }
    if (![path isKindOfClass:[NSString class]] || !path.length) { SLLog(@"换文件失败：拿不到路径"); return; }
    BOOL ok = [gPendingSilk writeToFile:path atomically:YES];
    gSwapped = YES;
    SLLog(@"已顶掉录音文件 %@ ok=%d 帧=%ld", path, ok, (long)gPendingFrames);
    gPendingSilk = nil;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ gSwapped = NO; });
}

static void SLTTSInstall(const char *cls, const char *sel) {
    Class c = objc_getClass(cls);
    if (!c) { SLLog(@"换文件：类不存在 %s", cls); return; }
    SEL s = sel_getUid(sel);
    Method m = class_getInstanceMethod(c, s);
    if (!m) { SLLog(@"换文件：方法不存在 %s", sel); return; }
    IMP orig = method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(id self_) {
        @try { SLTTSSwap(self_); } @catch (NSException *e) { SLLog(@"换文件异常 %@", e.reason); }
        ((void (*)(id, SEL))orig)(self_, s);
    }));
    SLLog(@"换文件已挂钩 %s %s", cls, sel);
}

void SLTTSInstallHooks(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SLTTSInstall("QQSilkRecorder", "onRecordStop");
        SLTTSInstall("QQSilkRecorder", "stop");
        SLLog(@"声临 TTS 就绪 key=%@ voice=%@ model=%@",
              SLTTSKeyValue().length ? @"有" : @"无",
              SLTTSVoiceValue().length ? @"有" : @"无",
              SLTTSModelValue());
    });
}
