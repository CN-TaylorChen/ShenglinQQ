// 分区标题 / footer 的统一左基线盒子（与快手版同一个实现）
#import <UIKit/UIKit.h>

@interface SLAlignBox : UIView
@property (nonatomic, assign) CGFloat targetLeading;
@end

UIView *SLAlignHeader(NSString *text, CGFloat targetLeading, CGFloat width);
UIView *SLAlignFooter(NSString *text, CGFloat targetLeading, CGFloat width);
