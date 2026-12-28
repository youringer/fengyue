#import <UIKit/UIKit.h>

@interface FXShellVC : UIViewController <UINavigationControllerDelegate>
- (id)initWithControllers:(NSArray *)controllers titles:(NSArray *)titles;
- (void)selectTab:(NSInteger)index;
- (NSArray *)viewControllers;
@end
