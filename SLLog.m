#import "SLLog.h"

// 内存环形缓冲：文件写不进去（沙盒/权限）时，日志页仍要看得到内容
#define SL_MEM_MAX 4000
static NSMutableArray<NSString *> *gSLMem = nil;
static dispatch_once_t gSLMemOnce;

static NSMutableArray *SLMem(void) {
    dispatch_once(&gSLMemOnce, ^{ gSLMem = [NSMutableArray array]; });
    return gSLMem;
}

void SLLogMemAdd(NSString *line) {
    if (!line.length) return;
    @synchronized (SLMem()) {
        [gSLMem addObject:line];
        if (gSLMem.count > SL_MEM_MAX) [gSLMem removeObjectsInRange:NSMakeRange(0, gSLMem.count - SL_MEM_MAX)];
    }
}

void SLLogClearMem(void) {
    @synchronized (SLMem()) { [gSLMem removeAllObjects]; }
}

NSString *SLLogMemText(void) {
    @synchronized (SLMem()) { return [gSLMem componentsJoinedByString:@"\n"]; }
}


#define SL_LOG_MAX_BYTES  (1024 * 1024)
#define SL_LOG_KEEP_BYTES (512 * 1024)

static NSString *SLLogPath(void) {
    static NSString *p = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        NSArray<NSString *> *cands = @[
            @"/var/mobile/Documents/ShenglinQQ/slmomo.log",
            @"/var/jb/var/mobile/Documents/ShenglinQQ/slmomo.log"
        ];
        p = @"";
        for (NSString *c in cands) {
            NSString *dir = [c stringByDeletingLastPathComponent];
            if (![fm fileExistsAtPath:dir]) {
                [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
            }
            if (![fm fileExistsAtPath:c]) {
                [fm createFileAtPath:c contents:nil attributes:nil];
            }
            if ([fm isWritableFileAtPath:c]) { p = c; break; }
        }
        if (!p.length) {
            NSString *doc = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
            NSString *fb = [[doc stringByAppendingPathComponent:@"ShenglinQQ"] stringByAppendingPathComponent:@"slmomo.log"];
            [[NSFileManager defaultManager] createDirectoryAtPath:[fb stringByDeletingLastPathComponent]
                                      withIntermediateDirectories:YES attributes:nil error:nil];
            if ([@"" writeToFile:fb atomically:YES encoding:NSUTF8StringEncoding error:nil]) p = fb;
        }
    });
    return p;
}

static NSString *SLTimestamp(void) {
    static NSDateFormatter *fmt = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fmt = [[NSDateFormatter alloc] init];
        fmt.dateFormat = @"MM-dd HH:mm:ss";
        fmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    });
    return [fmt stringFromDate:[NSDate date]];
}

static void SLLogFlush(NSMutableData *md) {
    NSString *path = SLLogPath();
    if (!path.length || !md.length) return;
    @try {
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
        if (!fh) {
            NSData *old = [NSData dataWithContentsOfFile:path];
            NSMutableData *all = old ? [old mutableCopy] : [NSMutableData data];
            [all appendData:md];
            [all writeToFile:path atomically:YES];
            return;
        }
        [fh seekToEndOfFile];
        [fh writeData:md];
        unsigned long long end = [fh offsetInFile];
        [fh synchronizeFile];
        [fh closeFile];
        if (end <= SL_LOG_MAX_BYTES) return;
        NSData *d = [NSData dataWithContentsOfFile:path];
        if (d.length <= SL_LOG_MAX_BYTES) return;
        NSData *tail = [d subdataWithRange:NSMakeRange(d.length - SL_LOG_KEEP_BYTES, SL_LOG_KEEP_BYTES)];
        // 截断不能落半个中文字上，否则整份文件不是合法 UTF-8，日志页会全空
        const uint8_t *b = (const uint8_t *)tail.bytes;
        NSUInteger start = 0;
        for (NSUInteger i = 0; i < tail.length && i < 8192; i++) {
            if (b[i] == '\n') { start = i + 1; break; }
        }
        if (start < tail.length) {
            [[tail subdataWithRange:NSMakeRange(start, tail.length - start)] writeToFile:path atomically:YES];
        }
    } @catch (NSException *e) { }
}

static dispatch_queue_t gSLQ = NULL;
static NSMutableData *gSLBuf = nil;
static dispatch_once_t gSLOnce;

static void SLLogSetup(void) {
    dispatch_once(&gSLOnce, ^{
        gSLQ = dispatch_queue_create("com.shenglin.qq.log", DISPATCH_QUEUE_SERIAL);
        dispatch_queue_set_specific(gSLQ, "com.shenglin.qq.log", (void *)1, NULL);
        gSLBuf = [NSMutableData data];
        dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, gSLQ);
        dispatch_source_set_timer(t, DISPATCH_TIME_NOW, (uint64_t)(0.4 * NSEC_PER_SEC), (uint64_t)(0.1 * NSEC_PER_SEC));
        dispatch_source_set_event_handler(t, ^{
            NSMutableData *now = nil;
            @synchronized (gSLBuf) {
                if (gSLBuf.length) { now = [gSLBuf mutableCopy]; [gSLBuf setLength:0]; }
            }
            if (now) SLLogFlush(now);
        });
        dispatch_resume(t);
    });
}

// 关键日志要马上落盘：拷日志时不会丢最后几条
void SLLogFlushNow(void) {
    SLLogSetup();
    if (dispatch_get_specific("com.shenglin.qq.log") != NULL) return;
    dispatch_sync(gSLQ, ^{
        NSMutableData *now = nil;
        @synchronized (gSLBuf) {
            if (gSLBuf.length) { now = [gSLBuf mutableCopy]; [gSLBuf setLength:0]; }
        }
        if (now) SLLogFlush(now);
    });
}

void SLLogWrite(NSString *line) {
    if (!line.length) return;
    SLLogSetup();
    NSString *full = [NSString stringWithFormat:@"%@ %@", SLTimestamp(), line];
    SLLogMemAdd(full);
    NSData *d = [[full stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
    if (!d) return;
    @synchronized (gSLBuf) { [gSLBuf appendData:d]; }
}

@implementation SLLog

+ (NSString *)filePath { return SLLogPath(); }

+ (NSString *)tailLines:(NSInteger)lines {
    NSData *d = [NSData dataWithContentsOfFile:SLLogPath()];
    NSString *s = d.length ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : @"";
    if (!s) {
        const uint8_t *b = (const uint8_t *)d.bytes;
        NSUInteger start = 0;
        for (NSUInteger i = 0; i < d.length && i < 16384; i++) {
            if (b[i] == '\n') { start = i + 1; break; }
        }
        NSData *rest = (start > 0 && start < d.length)
            ? [d subdataWithRange:NSMakeRange(start, d.length - start)] : [NSData data];
        s = [[NSString alloc] initWithData:rest encoding:NSUTF8StringEncoding] ?: @"";
    }
    NSArray<NSString *> *all = [s componentsSeparatedByString:@"\n"];
    NSInteger n = (NSInteger)all.count;
    NSInteger st = n > lines ? n - lines : 0;
    return [[all subarrayWithRange:NSMakeRange((NSUInteger)st, (NSUInteger)(n - st))] componentsJoinedByString:@"\n"];
}

+ (BOOL)fileReadable {
    NSData *d = [NSData dataWithContentsOfFile:SLLogPath()];
    if (!d.length) return YES;
    return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] != nil;
}

+ (void)clear {
    [@"" writeToFile:SLLogPath() atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

@end
