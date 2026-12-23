#import <UIKit/UIKit.h>

// 手绘壳层（替代原生 UITabBarController）：
// 悬浮圆角 dock + 弹簧高亮胶囊，对齐 fqapp 的 shell_dock 观感；4s 内存友好。
@interface FYShellVC : UIViewController <UINavigationControllerDelegate>
- (id)initWithControllers:(NSArray *)controllers titles:(NSArray *)titles;
- (void)selectTab:(NSInteger)index;
@end
