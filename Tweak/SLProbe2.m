#import "SLProbe2.h"
#import "SLLog.h"
#import <objc/runtime.h>
#include <string.h>

#pragma clang diagnostic ignored "-Wdeprecated-declarations"

static id gLastAttrs = nil;
static id gLastAudio = nil;
static id gLastPlaceholder = nil;

id SLProbe2LastMsgAttributeInfos(void) { return gLastAttrs; }
id SLProbe2LastAudioModel(void) { return gLastAudio; }

static NSString *SL2Clip(NSString *s, NSUInteger n) {
    if (![s isKindOfClass:[NSString class]]) return @"";
    return s.length > n ? [[s substringToIndex:n] stringByAppendingString:@"…"] : s;
}

static Class SL2Class(NSString *name) {
    static NSMutableDictionary *cache = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
    Class hit = cache[name];
    if (hit) return hit;
    int n = objc_getClassList(NULL, 0);
    if (n <= 0) return Nil;
    Class *all = (Class *)calloc(sizeof(Class), (size_t)n);
    n = objc_getClassList(all, n);
    Class found = Nil;
    for (int i = 0; i < n; i++) {
        if (!all[i]) continue;
        if ([NSStringFromClass(all[i]) isEqualToString:name]) { found = all[i]; break; }
    }
    free(all);
    if (found) cache[name] = found;
    return found;
}

static void SL2DumpObj(NSString *tag, id o) {
    if (!o) { SLLog(@"P2 %@ = nil", tag); return; }
    NSString *desc = @"";
    @try { desc = [o description]; } @catch (NSException *e) { desc = @"<description 抛异常>"; }
    SLLog(@"P2 %@ class=%@ desc=%@", tag, NSStringFromClass(object_getClass(o)), SL2Clip(desc, 700));

    Class c = object_getClass(o);
    for (NSInteger lvl = 0; lvl < 2 && c; lvl++) {
        unsigned int ic = 0;
        Ivar *iv = class_copyIvarList(c, &ic);
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        for (unsigned int i = 0; i < ic && parts.count < 40; i++) {
            const char *tn = ivar_getTypeEncoding(iv[i]);
            if (!tn || tn[0] != '@') continue;
            NSString *nm = [NSString stringWithUTF8String:ivar_getName(iv[i])];
            if (!nm.length) continue;
            id v = nil;
            @try { v = [o valueForKey:nm]; } @catch (NSException *e) { v = nil; }
            if (!v) continue;
            if ([v isKindOfClass:[NSString class]] || [v isKindOfClass:[NSNumber class]]) {
                [parts addObject:[NSString stringWithFormat:@"%@=%@", nm, SL2Clip([v description], 120)]];
            } else {
                [parts addObject:[NSString stringWithFormat:@"%@:<%@>", nm, NSStringFromClass([v class])]];
            }
        }
        if (iv) free(iv);
        if (parts.count) {
            SLLog(@"P2 %@ ivars[%@]: %@", tag, NSStringFromClass(c), SL2Clip([parts componentsJoinedByString:@", "], 1600));
        }
        c = class_getSuperclass(c);
    }
}

static void SL2DumpSig(NSString *className) {
    Class c = SL2Class(className);
    if (!c) { SLLog(@"P2 签名：类不存在 %@", className); return; }
    unsigned int n = 0;
    Method *ms = class_copyMethodList(c, &n);
    NSMutableArray<NSString *> *a = [NSMutableArray array];
    for (unsigned int i = 0; i < n && i < 200; i++) {
        const char *t = method_getTypeEncoding(ms[i]);
        [a addObject:[NSString stringWithFormat:@"%@ | %s", NSStringFromSelector(method_getName(ms[i])), t ?: "?"]];
    }
    if (ms) free(ms);
    SLLog(@"P2 签名 %@：%@", className, SL2Clip([a componentsJoinedByString:@", "], 2000));
}

// 按真实类型编码数「类型个数」：返回值 + self + 每个参数。
// 之前用「数 @ 的个数」判断，block 类型 @? 会被漏算，导致真正要挂的方法全被跳过。
static NSInteger SL2TypeCount(const char *t) {
    if (!t) return -1;
    NSInteger n = 0;
    const char *p = t;
    while (*p) {
        while (*p && strchr("rnNoORV", *p)) p++;   // 限定符
        if (!*p) break;
        char c = *p++;
        if (c == ':') { while (*p && (*p == '-' || (*p >= '0' && *p <= '9'))) p++; continue; }
        n++;
        if (c == '@') {
            if (*p == '?') { p++; }
            else if (*p == '"') { p++; while (*p && *p != '"') p++; if (*p == '"') p++; }
        } else if (c == '^') {
            while (*p && strchr("rnNoORV", *p)) p++;
            if (*p) p++;
        } else if (c == '{' || c == '[' || c == '(') {
            char close = (c == '{') ? '}' : (c == '[' ? ']' : ')');
            while (*p && *p != close) p++;
            if (*p) p++;
        }
        while (*p && (*p == '-' || (*p >= '0' && *p <= '9'))) p++;  // 偏移
    }
    return n;
}

// 只挂「没有任何结构体/数组参数」且类型个数严格对得上的方法，避免寄存器错位闪退
static BOOL SL2Safe(Method m, NSUInteger argc) {
    const char *t = method_getTypeEncoding(m);
    if (!t) return NO;
    if (strchr(t, '{') || strchr(t, '[')) return NO;
    NSInteger cnt = SL2TypeCount(t);
    return cnt == (NSInteger)argc + 2;
}

static BOOL SL2Install(NSString *className, NSString *selName, IMP newImp, IMP *outOrig, NSUInteger argc) {
    NSUInteger realArgc = 0;
    for (NSUInteger i = 0; i < selName.length; i++) {
        if ([selName characterAtIndex:i] == ':') realArgc++;
    }
    if (realArgc != argc) {
        SLLog(@"P2 参数个数对不上（传 %lu 实际 %lu）：%@", (unsigned long)argc, (unsigned long)realArgc, selName);
    }
    Class c = SL2Class(className);
    if (!c) { SLLog(@"P2 类缺失：%@", className); return NO; }
    SEL sel = NSSelectorFromString(selName);
    Method m = class_getInstanceMethod(c, sel);
    if (!m) { SLLog(@"P2 方法缺失：%@ %@", className, selName); return NO; }
    if (!SL2Safe(m, argc)) {
        SLLog(@"P2 跳过（签名不安全）：%@ %@ type=%s", className, selName, method_getTypeEncoding(m));
        return NO;
    }
    *outOrig = method_getImplementation(m);
    method_setImplementation(m, newImp);
    SLLog(@"P2 已挂钩：%@ %@ type=%s", className, selName, method_getTypeEncoding(m));
    return YES;
}

#pragma mark - 钩子

typedef id (*SL2Fn5)(id, SEL, id, id, id, id, id);
static SL2Fn5 gOrigSendPtt = NULL;

static id SL2HookSendPtt(id s, SEL sel, id audio, id ph, id attrs, id save, id send) {
    @autoreleasepool {
        gLastAudio = audio;
        gLastAttrs = attrs;
        gLastPlaceholder = ph;
        SLLog(@"P2 ===== 抓到手动发语音 =====");
        SL2DumpObj(@"audioModel", audio);
        SL2DumpObj(@"placeholderMsgInfo", ph);
        SL2DumpObj(@"msgAttributeInfos", attrs);
        SLLog(@"P2 参数已缓存，口令可以直接复用这套 msgAttributeInfos");
    }
    if (!gOrigSendPtt) return nil;
    return gOrigSendPtt(s, sel, audio, ph, attrs, save, send);
}

typedef id (*SL2Fn3s)(id, SEL, id, id);
static SL2Fn3s gOrigSendAudioPlaceholder = NULL;

static id SL2HookSendAudioPlaceholder(id s, SEL sel, id attrs, id audio, id send) {
    @autoreleasepool {
        SLLog(@"P2 ===== 抓到 sendAudioPlaceholderMsg =====");
        SL2DumpObj(@"audioModel", audio);
        SL2DumpObj(@"msgAttributeInfos", attrs);
    }
    if (!gOrigSendAudioPlaceholder) return nil;
    return gOrigSendAudioPlaceholder(s, sel, attrs, audio);
}

typedef id (*SL2Fn7)(id, SEL, id, id, id, id, id, id);
static SL2Fn7 gOrigSendAiVoice = NULL;

static id SL2HookSendAiVoice(id s, SEL sel, id groupCode, id voiceType, id timbre, id text, id attrs, id blk) {
    @autoreleasepool {
        SLLog(@"P2 ===== 抓到 AI 语音发送 =====");
        SL2DumpObj(@"groupCode", groupCode);
        SL2DumpObj(@"voiceType", voiceType);
        SL2DumpObj(@"voiceTimbreID", timbre);
        SL2DumpObj(@"text", text);
        SL2DumpObj(@"msgAttributeInfos", attrs);
    }
    if (!gOrigSendAiVoice) return nil;
    return gOrigSendAiVoice(s, sel, groupCode, voiceType, timbre, text, attrs, blk);
}

typedef id (*SL2Fn3)(id, SEL, id, id);
static SL2Fn3 gOrigCreatePttModel = NULL;

static id SL2HookCreatePttModel(id s, SEL sel, id a, id b) {
    id r = nil;
    @autoreleasepool {
        SLLog(@"P2 ===== createPttAudioInfoModel 入参 =====");
        SL2DumpObj(@"param1", a);
        SL2DumpObj(@"author", b);
        if (gOrigCreatePttModel) {
            r = gOrigCreatePttModel(s, sel, a, b);
            SLLog(@"P2 ===== createPttAudioInfoModel 返回 =====");
            SL2DumpObj(@"result", r);
        }
    }
    return r;
}


typedef id (*SL2Fn4b)(id, SEL, id, id, id, id);
static SL2Fn4b gOrigSendMsg = NULL;

static id SL2HookSendMsg(id s, SEL sel, id msgId, id elements, id attrs, id blk) {
    @autoreleasepool {
        SLLog(@"P2 ===== 抓到 sendMsgWithMsgId =====");
        SL2DumpObj(@"msgId", msgId);
        SL2DumpObj(@"elements", elements);
        SL2DumpObj(@"msgAttributeInfos", attrs);
    }
    if (!gOrigSendMsg) return nil;
    return gOrigSendMsg(s, sel, msgId, elements, attrs, blk);
}

typedef id (*SL2Fn2)(id, SEL, id, id);
static SL2Fn2 gOrigCollectPttModel = NULL;

static id SL2HookCollectCreate(id s, SEL sel, id a, id author) {
    id r = nil;
    @autoreleasepool {
        SLLog(@"P2 ===== NTAIOMenuCollectPttModel createPttAudioInfoModel 入参 =====");
        SL2DumpObj(@"param1", a);
        SL2DumpObj(@"author", author);
        if (gOrigCollectPttModel) {
            r = gOrigCollectPttModel(s, sel, a, author);
            SL2DumpObj(@"result", r);
        }
    }
    return r;
}

void SLProbe2Install(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SLLog(@"P2 ==== 第二段探针开始 ====");
        SL2DumpSig(@"SilkTool.SilkEncoder");
        SL2DumpSig(@"QQVoiceInputKit.SilkEncoder");
        SL2DumpSig(@"VoiceInputSilkCodecService");
        SL2DumpSig(@"AudioLib.SilkRecorder");
        SL2DumpSig(@"QQSilkCodec");
        SL2DumpSig(@"QQSilkFile");
        SL2DumpSig(@"SilkSaver");

        NSString *handler = @"MsgManager.MsgSenderHandler";
        SL2Install(handler, @"sendPttMsgWithAudioModel:placeholderMsgInfo:msgAttributeInfos:saveDataToKernelResultBlock:sendMsgResultBlock:",
                   imp_implementationWithBlock(^(id s, id audio, id ph, id attrs, id save, id send) {
                       return SL2HookSendPtt(s, NSSelectorFromString(@"sendPttMsgWithAudioModel:placeholderMsgInfo:msgAttributeInfos:saveDataToKernelResultBlock:sendMsgResultBlock:"), audio, ph, attrs, save, send);
                   }), (IMP *)&gOrigSendPtt, 5);

        SL2Install(handler, @"sendAudioPlacehodlerMsgWithMsgAttributeInfos:audioModel:",
                   imp_implementationWithBlock(^(id s, id attrs, id audio) {
                       return SL2HookSendAudioPlaceholder(s, NSSelectorFromString(@"sendAudioPlacehodlerMsgWithMsgAttributeInfos:audioModel:"), attrs, audio, nil);
                   }), (IMP *)&gOrigSendAudioPlaceholder, 2);

        SL2Install(handler, @"createPttAudioInfoModel:author:",
                   imp_implementationWithBlock(^(id s, id a, id b) {
                       return SL2HookCreatePttModel(s, NSSelectorFromString(@"createPttAudioInfoModel:author:"), a, b);
                   }), (IMP *)&gOrigCreatePttModel, 2);

        SL2Install(handler, @"sendAiVoiceMsgWithGroupCode:voiceType:voiceTimbreID:text:msgAttributeInfos:sendMsgResultBlock:",
                   imp_implementationWithBlock(^(id s, id g, id vt, id tb, id txt, id attrs, id blk) {
                       return SL2HookSendAiVoice(s, NSSelectorFromString(@"sendAiVoiceMsgWithGroupCode:voiceType:voiceTimbreID:text:msgAttributeInfos:sendMsgResultBlock:"), g, vt, tb, txt, attrs, blk);
                   }), (IMP *)&gOrigSendAiVoice, 6);

        SL2Install(handler, @"sendMsgWithMsgId:elements:msgAttributeInfos:sendMsgResultBlock:",
                   imp_implementationWithBlock(^(id s, id msgId, id elems, id attrs, id blk) {
                       return SL2HookSendMsg(s, NSSelectorFromString(@"sendMsgWithMsgId:elements:msgAttributeInfos:sendMsgResultBlock:"), msgId, elems, attrs, blk);
                   }), (IMP *)&gOrigSendMsg, 4);

        SL2Install(@"NTAIOMenuCollectPttModel", @"createPttAudioInfoModel:author:",
                   imp_implementationWithBlock(^(id s, id a, id author) {
                       return SL2HookCollectCreate(s, NSSelectorFromString(@"createPttAudioInfoModel:author:"), a, author);
                   }), (IMP *)&gOrigCollectPttModel, 2);

        SLLog(@"P2 ==== 第二段探针装完，等你在 QQ 里手动发一条语音 ====");
    });
}
