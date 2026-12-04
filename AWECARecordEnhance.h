#import <Foundation/Foundation.h>
// QQ 版：QQ 的录音缓冲完全由 QQSilkRecorder 自己管，这里只保留设置页要用的开关状态。
@interface AWECARecordEnhance : NSObject
+ (instancetype)shared;
@property (nonatomic, assign) BOOL enhanceEnabled;
@end
