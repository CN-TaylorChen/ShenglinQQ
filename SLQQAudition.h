// 试听窗：合成完先听，确认后才交给 QQ 发出去（和陌陌版同一种交互）
#import <UIKit/UIKit.h>

void SLQQAuditionShow(NSString *text, void (^onClose)(void));
void SLQQAuditionStop(void);
BOOL SLQQAuditionShowing(void);
void SLQQToast(NSString *msg);
