// 声临·QQ版 日志：同时打 NSLog 和文件
#import <Foundation/Foundation.h>

void SLLogWrite(NSString *line);
void SLLogMemAdd(NSString *line);
NSString *SLLogMemText(void);
void SLLogClearMem(void);

#define SLLog(fmt, ...) do { \
    NSString *__sl_m = [NSString stringWithFormat:(fmt), ##__VA_ARGS__]; \
    NSLog(@"SL-QQ: %@", __sl_m); \
    SLLogWrite(__sl_m); \
} while (0)

@interface SLLog : NSObject
+ (NSString *)filePath;
+ (NSString *)tailLines:(NSInteger)lines;
+ (void)clear;
+ (BOOL)fileReadable;
@end
