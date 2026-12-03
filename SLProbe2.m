#import "SLProbe2.h"
#import "SLLog.h"
#import <objc/runtime.h>

// v0.2.5 —— 只钩真实类。假类（MsgManager.MsgSenderHandler / QQFriendModel 等）所有方法共用一个
// resolveInstanceMethod 转发 thunk，上一版 method_setImplementation 换掉的是整块 thunk，
// QQ 之后每个发送调用都进我们的 block，于是松手发送直接卡死。

static id gA = nil, gB = nil, gC = nil;
id SLProbe2LastMsgAttributeInfos(void) { return gC; }
id SLProbe2LastAudioModel(void) { return gA; }

static NSString *CL(id v, NSUInteger n) {
    if (!v) return @"nil";
    NSString *s = [v isKindOfClass:[NSString class]] ? (NSString *)v : [v description];
    if (![s isKindOfClass:[NSString class]]) return @"?";
    return s.length > n ? [s substringToIndex:n] : s;
}

static Class CK(NSString *nm) {
    int n = objc_getClassList(NULL, 0);
    if (n <= 0) return Nil;
    Class *a = (Class *)calloc(sizeof(Class), (size_t)n);
    n = objc_getClassList(a, n);
    Class f = Nil;
    for (int i = 0; i < n; i++) { if (a[i] && [NSStringFromClass(a[i]) isEqualToString:nm]) { f = a[i]; break; } }
    free(a);
    return f;
}

static void DMP(id o, NSString *tag, NSInteger d) {
    if (!o) { SLLog(@"P2 %@ nil", tag); return; }
    SLLog(@"P2 %@ <%@> %@", tag, NSStringFromClass(object_getClass(o)), CL(o, 600));
    SEL s = NSSelectorFromString(@"_ivarDescription");
    if ([o respondsToSelector:s]) {
        IMP f = [o methodForSelector:s];
        if (f) SLLog(@"P2 %@ _iv=%@", tag, CL(((id (*)(id, SEL))f)(o, s), 2400));
    }
    Class c = object_getClass(o);
    for (NSInteger l = 0; l < 2 && c; l++) {
        unsigned int ic = 0;
        Ivar *iv = class_copyIvarList(c, &ic);
        NSMutableArray *os = [NSMutableArray array], *ss = [NSMutableArray array];
        for (unsigned int i = 0; i < ic && (os.count + ss.count) < 50; i++) {
            const char *t = ivar_getTypeEncoding(iv[i]);
            NSString *nm = [NSString stringWithUTF8String:ivar_getName(iv[i])];
            if (!nm.length) continue;
            if (t && t[0] == '@') {
                id v = nil;
                @try { v = [o valueForKey:nm]; } @catch (NSException *e) { v = nil; }
                if ([v isKindOfClass:[NSString class]] || [v isKindOfClass:[NSNumber class]]) {
                    [ss addObject:[NSString stringWithFormat:@"%@=%@", nm, CL(v, 160)]];
                } else if (v) {
                    [os addObject:[NSString stringWithFormat:@"%@::%@", nm, NSStringFromClass(object_getClass(v))]];
                }
            } else {
                [ss addObject:[NSString stringWithFormat:@"%@(%s)", nm, t ?: "?"]];
            }
        }
        if (iv) free(iv);
        if (ss.count) SLLog(@"P2 %@ iv[%@] %@", tag, NSStringFromClass(c), CL([ss componentsJoinedByString:@", "], 1500));
        if (os.count) SLLog(@"P2 %@ ob[%@] %@", tag, NSStringFromClass(c), CL([os componentsJoinedByString:@", "], 600));
        if (d > 1 && l == 0) {
            for (NSString *p in os) {
                NSRange r = [p rangeOfString:@"::"];
                if (r.location == NSNotFound) continue;
                NSString *nm = [p substringToIndex:r.location];
                id v = nil;
                @try { v = [o valueForKey:nm]; } @catch (NSException *e) { v = nil; }
                if (v) DMP(v, [NSString stringWithFormat:@"%@.%@", tag, nm], d - 1);
            }
        }
        c = class_getSuperclass(c);
    }
}

// 一个 IMP 被同类多个方法共用 → 动态转发 thunk，钩它等于钩全部
static BOOL SHARED(Class c, Method m) {
    unsigned int n = 0;
    Method *ms = class_copyMethodList(c, &n);
    IMP im = method_getImplementation(m);
    NSInteger same = 0;
    for (unsigned int i = 0; i < n; i++) if (method_getImplementation(ms[i]) == im) same++;
    if (ms) free(ms);
    return (n > 3 && same > 1);
}

static BOOL INST(NSString *cn, NSString *sn, IMP ni, IMP *oo) {
    Class c = CK(cn);
    if (!c) { SLLog(@"P2 无类 %@", cn); return NO; }
    SEL sel = NSSelectorFromString(sn);
    Method m = class_getInstanceMethod(c, sel);
    if (!m) { SLLog(@"P2 无方法 %@", sn); return NO; }
    if (SHARED(c, m)) { SLLog(@"P2 拒绝 %@：共享 thunk", cn); return NO; }
    *oo = method_getImplementation(m);
    method_setImplementation(m, ni);
    SLLog(@"P2 挂钩 %@ type=%s", cn, method_getTypeEncoding(m));
    return YES;
}

typedef id (*F5)(id, SEL, id, id, id, id, id);
static F5 gO = NULL;

static id HK(id s, SEL sel, id a, id b, id c, id d, id e) {
    gA = a; gB = b; gC = c;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_global_queue(0, 0), ^{
        @autoreleasepool {
            @try {
                SLLog(@"P2 ==== 抓到手动发语音 ====");
                DMP(s, @"handler", 2);
                DMP(a, @"audioModel", 3);
                DMP(b, @"placeholder", 2);
                DMP(c, @"attrs", 3);
                SLLog(@"P2 ==== 解析完 ====");
            } @catch (NSException *ex) { SLLog(@"P2 异常 %@", ex.reason); }
        }
    });
    if (!gO) return nil;
    return gO(s, sel, a, b, c, d, e);
}

void SLProbe2Install(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SLLog(@"P2 v0.2.5 真实类钩子");
        INST(@"IBootAIOChat.NTIBootAIOMsgSenderHandler",
             @"sendPttMsgWithAudioModel:placeholderMsgInfo:msgAttributeInfos:saveDataToKernelResultBlock:sendMsgResultBlock:",
             imp_implementationWithBlock(^(id s, id a, id b, id c, id d, id e) {
                 return HK(s, NSSelectorFromString(@"sendPttMsgWithAudioModel:placeholderMsgInfo:msgAttributeInfos:saveDataToKernelResultBlock:sendMsgResultBlock:"), a, b, c, d, e);
             }), (IMP *)&gO);
        SLLog(@"P2 装完，发一条语音");
    });
}
