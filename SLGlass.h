// 声临 · QQ版 —— 玻璃材质基座（照搬快手版设置页那套观感）
//
// 快手版 v0.4.52 定的材质：超薄毛玻璃底 + 6% 白玻璃片单元格 + 0.8pt 发丝高光边。
// QQ 版这次把设置页从「系统灰页 + 默认单元格」换成同一套，二级页也共用。

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 玻璃片单元格底色（深色 6% 白 / 浅色 34% 白）
UIColor *SLGlassCellColor(void);

/// 发丝高光边（深色 16% 白 / 浅色 55% 白），0.8pt
UIColor *SLGlassHairlineColor(void);

/// 导航栏胶囊的底（深色 14% 白 / 浅色 60% 白）
UIColor *SLGlassPillFillColor(void);

void SLApplyGlassTable(UITableView *tv);

UIVisualEffectView *_Nullable SLInstallGlassBackdrop(UIView *host);

UIBarButtonItem *SLPillBarItem(NSString *title, id target, SEL action);
UIBarButtonItem *SLPillIconBarItem(NSString *_Nullable systemName,
                                   NSString *_Nullable fallbackTitle,
                                   id target, SEL action);
UIView *SLPillTitleView(NSString *text);
void SLInstallPillBack(UIViewController *vc);

NS_ASSUME_NONNULL_END
