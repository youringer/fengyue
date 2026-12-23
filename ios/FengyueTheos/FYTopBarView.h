#import <UIKit/UIKit.h>

// 手绘顶栏（替代原生 UINavigationBar）：自动悬浮在 tableView 顶部、自带返回按钮。
@interface FYTopBarView : UIView
+ (void)installOn:(UIViewController *)vc;
@end
