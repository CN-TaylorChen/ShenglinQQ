#import "SLLog.h"
#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

// v0.3.0 —— 文字 → AI 语音 → silk → 顶掉 QQ 录音文件，让 QQ 自己发 PTT 气泡。
// 不钩任何发送方法：QQ 的消息发送是运行期转发的，没有可安全挂钩的真实 IMP，
// 上次冻结就是钩转发 thunk 造成的。这里只钩录音收尾（QQSilkRecorder，真实类，方法各自独立）。

static NSData *gPendingSilk = nil;
static NSInteger gPendingFrames = 0;
static NSString *gPendingText = nil;
static BOOL gBusy = NO;

void SLTTSCompose(void);

#pragma mark - 配置

static NSString *SLTTSStr(NSString *key) {
    NSString *v = [[NSUserDefaults standardUserDefaults] stringForKey:key];
    return [v isKindOfClass:[NSString class]] ? [v stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"";
}

static NSString *SLTTSFile(NSString *name) {
    NSString *doc = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
    NSString *dir = [doc stringByAppendingPathComponent:@"ShenglinQQ"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir stringByAppendingPathComponent:name];
}

static NSString *SLTTSFirstLine(NSString *path) {
    NSString *s = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    if (!s.length) return @"";
    NSArray *lines = [s componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    for (NSString *l in lines) {
        NSString *t = [l stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (t.length) return t;
    }
    return @"";
}

static NSString *SLTTSKey(void) {
    NSString *k = SLTTSStr(@"AWECFishAPIKey");
    if (!k.length) k = SLTTSStr(@"SLFishKey");
    if (!k.length) k = SLTTSFirstLine(SLTTSFile(@"fish_key.txt"));
    return k;
}

static NSString *SLTTSVoice(void) {
    NSString *v = SLTTSStr(@"AWECFishVoiceType");
    if (!v.length) v = SLTTSStr(@"SLFishVoice");
    if (!v.length) v = SLTTSFirstLine(SLTTSFile(@"fish_voice.txt"));
    return v;
}

#pragma mark - Fish 合成

static void SLTTSFish(NSString *text, void (^done)(NSString *mp3Path, NSString *err)) {
    NSString *key = SLTTSKey();
    NSString *ref = SLTTSVoice();
    if (!key.length) { done(nil, @"没配 Fish Key（写 /Documents/ShenglinQQ/fish_key.txt 或 NSUserDefaults AWECFishAPIKey）"); return; }
    if (!ref.length) { done(nil, @"没配音色（fish_voice.txt 或 AWECFishVoiceType）"); return; }

    NSMutableDictionary *body = [@{
        @"text": text,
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
    [req setValue:@"s2.1-pro-free" forHTTPHeaderField:@"model"];

    [[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        if (err) { SLLog(@"TTS 网络错误 %@", err.localizedDescription); done(nil, err.localizedDescription); return; }
        NSHTTPURLResponse *h = (NSHTTPURLResponse *)resp;
        if (h.statusCode != 200 || data.length < 100) {
            NSString *msg = [NSString stringWithFormat:@"HTTP %ld len=%lu", (long)h.statusCode, (unsigned long)data.length];
            NSDictionary *j = [NSJSONSerialization JSONObjectWithData:data ?: [NSData data] options:0 error:nil];
            if ([j isKindOfClass:[NSDictionary class]] && j[@"message"]) msg = j[@"message"];
            SLLog(@"TTS 失败 %@", msg);
            done(nil, msg);
            return;
        }
        NSString *p = SLTTSFile(@"tts_src.mp3");
        [[NSFileManager defaultManager] removeItemAtPath:p error:nil];
        [data writeToFile:p atomically:YES];
        SLLog(@"TTS 拿到 mp3 %lu 字节", (unsigned long)data.length);
        done(p, nil);
    }] resume];
}

#pragma mark - mp3 → PCM 24k int16

static void SLTTSPCM(NSString *mp3, void (^done)(NSData *pcm, NSString *err)) {
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        NSError *err = nil;
        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:mp3]
                                                 options:@{AVURLAssetPreferPreciseDurationAndTimingKey: @YES}];
        AVAssetTrack *track = [[asset tracksWithMediaType:AVMediaTypeAudio] firstObject];
        if (!track) { dispatch_async(dispatch_get_main_queue(), ^{ done(nil, @"mp3 无音轨"); }); return; }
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
        if (![reader canAddOutput:out]) { dispatch_async(dispatch_get_main_queue(), ^{ done(nil, @"reader 不接受该格式"); }); return; }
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
        dispatch_async(dispatch_get_main_queue(), ^{
            if (pcm.length < 480) done(nil, @"PCM 太短");
            else done(pcm, nil);
        });
    });
}

#pragma mark - PCM → silk

typedef id (*FEnc)(id, SEL, short *, unsigned long);

static NSData *SLTTSSilk(NSData *pcm, NSInteger *outFrames) {
    Class codecC = NSClassFromString(@"QQSilkCodec");
    Class fileC = NSClassFromString(@"QQSilkFile");
    if (!codecC || !fileC) { SLLog(@"没有 QQSilkCodec/QQSilkFile"); return nil; }

    id codec = [[codecC alloc] init];
    SEL setRate = NSSelectorFromString(@"setSilkSampleRate:");
    if ([codec respondsToSelector:setRate]) ((void (*)(id, SEL, unsigned long))[codec methodForSelector:setRate])(codec, setRate, 24000UL);
    SEL setFrame = NSSelectorFromString(@"setSilkSamplesPerFrame:");
    NSInteger per = 480;
    if ([codec respondsToSelector:setFrame]) {
        // 先读默认帧长
        SEL getF = NSSelectorFromString(@"silkSamplesPerFrame");
        if ([codec respondsToSelector:getF]) {
            unsigned long v = ((unsigned long (*)(id, SEL))[codec methodForSelector:getF])(codec, getF);
            if (v >= 120 && v <= 1200) per = (NSInteger)v;
        }
    }
    SEL setParam = NSSelectorFromString(@"setEncodeParam");
    if ([codec respondsToSelector:setParam]) ((void (*)(id, SEL))[codec methodForSelector:setParam])(codec, setParam);

    SEL enc = NSSelectorFromString(@"encode:withSamplesCount:");
    if (![codec respondsToSelector:enc]) { SLLog(@"QQSilkCodec 没有 encode:withSamplesCount:"); return nil; }
    FEnc fn = (FEnc)[codec methodForSelector:enc];

    NSString *path = SLTTSFile(@"tts.slk");
    [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
    SEL initS = NSSelectorFromString(@"initWithFilePath:usage:");
    id silkFile = [fileC alloc];
    silkFile = ((id (*)(id, SEL, id, int))[silkFile methodForSelector:initS])(silkFile, initS, path, 0);
    SEL openS = NSSelectorFromString(@"openFile");
    if ([silkFile respondsToSelector:openS]) ((BOOL (*)(id, SEL))[silkFile methodForSelector:openS])(silkFile, openS);
    SEL hdr = NSSelectorFromString(@"writeSilkHeader");
    if ([silkFile respondsToSelector:hdr]) ((BOOL (*)(id, SEL))[silkFile methodForSelector:hdr])(silkFile, hdr);

    const short *p = (const short *)pcm.bytes;
    NSInteger total = (NSInteger)(pcm.length / 2);
    NSInteger frames = 0;
    NSInteger firstLen = 0;
    for (NSInteger off = 0; off + per <= total; off += per) {
        NSData *d = fn(codec, enc, (short *)(p + off), (unsigned long)per);
        if (!d.length) break;
        if (!frames) firstLen = (NSInteger)d.length;
        SEL wf = NSSelectorFromString(@"writeFrame:");
        if ([silkFile respondsToSelector:wf]) ((BOOL (*)(id, SEL, id))[silkFile methodForSelector:wf])(silkFile, wf, d);
        frames++;
    }
    SEL closeS = NSSelectorFromString(@"closeFile");
    if ([silkFile respondsToSelector:closeS]) ((BOOL (*)(id, SEL))[silkFile methodForSelector:closeS])(silkFile, closeS);

    NSData *slk = [NSData dataWithContentsOfFile:path];
    double dur = 0;
    SEL gd = NSSelectorFromString(@"getDuration");
    if ([silkFile respondsToSelector:gd]) dur = ((double (*)(id, SEL))[silkFile methodForSelector:gd])(silkFile, gd);
    SLLog(@"silk 帧=%ld 帧长=%ld 文件=%lu 字节 时长=%.2fs", (long)frames, (long)firstLen, (unsigned long)slk.length, dur);
    if (outFrames) *outFrames = frames;
    return slk.length ? slk : nil;
}

#pragma mark - 试听

static AVAudioPlayer *gPlayer = nil;

static void SLTTSPlay(NSString *path) {
    AVAudioSession *as = [AVAudioSession sharedInstance];
    [as setCategory:AVAudioSessionCategoryPlayback error:nil];
    [as setActive:YES error:nil];
    gPlayer = [[AVAudioPlayer alloc] initWithContentsOfURL:[NSURL fileURLWithPath:path] error:nil];
    [gPlayer prepareToPlay];
    [gPlayer play];
}

#pragma mark - 主流程

static void SLTTSRun(NSString *text) {
    if (gBusy) { SLLog(@"上一次还在合成"); return; }
    gBusy = YES;
    SLLog(@"TTS 开始：%@", text);
    SLTTSFish(text, ^(NSString *mp3, NSString *err) {
        if (!mp3) { gBusy = NO; SLLog(@"TTS 中止：%@", err ?: @"?"); return; }
        SLTTSPlay(mp3);
        SLTTSPCM(mp3, ^(NSData *pcm, NSString *e2) {
            if (!pcm) { gBusy = NO; SLLog(@"PCM 失败：%@", e2 ?: @"?"); return; }
            NSInteger frames = 0;
            NSData *slk = SLTTSSilk(pcm, &frames);
            if (!slk) { gBusy = NO; SLLog(@"silk 生成失败"); return; }
            gPendingSilk = slk;
            gPendingFrames = frames;
            gPendingText = text;
            gBusy = NO;
            SLLog(@"就绪：长按 QQ 录音键 0.3 秒松手即发出");
        });
    });
}

#pragma mark - 输入面板

@interface SLTTSVC : UIViewController
@property (nonatomic, strong) UITextField *tf;
@end

@implementation SLTTSVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithWhite:0.08 alpha:1];
    UILabel *t = [[UILabel alloc] initWithFrame:CGRectMake(20, 90, self.view.bounds.size.width - 40, 30)];
    t.text = @"#tts 文字";
    t.textColor = [UIColor whiteColor];
    t.font = [UIFont boldSystemFontOfSize:16];
    [self.view addSubview:t];

    _tf = [[UITextField alloc] initWithFrame:CGRectMake(20, 130, self.view.bounds.size.width - 40, 46)];
    _tf.backgroundColor = [UIColor colorWithWhite:0.2 alpha:1];
    _tf.textColor = [UIColor whiteColor];
    _tf.layer.cornerRadius = 8;
    _tf.placeholder = @"要发的内容";
    [self.view addSubview:_tf];

    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.frame = CGRectMake(20, 196, self.view.bounds.size.width - 40, 44);
    b.backgroundColor = [UIColor colorWithWhite:0.26 alpha:1];
    b.layer.cornerRadius = 8;
    [b setTitle:@"合成并试听" forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [b addTarget:self action:@selector(go) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:b];

    UIButton *x = [UIButton buttonWithType:UIButtonTypeSystem];
    x.frame = CGRectMake(20, 252, self.view.bounds.size.width - 40, 44);
    [x setTitle:@"关闭" forState:UIControlStateNormal];
    [x setTitleColor:[UIColor lightGrayColor] forState:UIControlStateNormal];
    [x addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:x];
    [_tf becomeFirstResponder];
}
- (void)go {
    NSString *s = [_tf.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([s hasPrefix:@"#tts"]) s = [[s substringFromIndex:4] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!s.length) { [_tf becomeFirstResponder]; return; }
    SLTTSRun(s);
}
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
@end

void SLTTSCompose(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *w = [UIApplication sharedApplication].keyWindow;
        UIViewController *top = w.rootViewController;
        while (top.presentedViewController) top = top.presentedViewController;
        if (!top) return;
        SLTTSVC *vc = [[SLTTSVC alloc] init];
        vc.modalPresentationStyle = UIModalPresentationFullScreen;
        [top presentViewController:vc animated:YES completion:nil];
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
        SLLog(@"声临 TTS 就绪（长按球 → 输入 → 合成 → 长按录音键松手发送） key=%@ voice=%@",
              SLTTSKey().length ? @"有" : @"无", SLTTSVoice().length ? @"有" : @"无");
    });
}
