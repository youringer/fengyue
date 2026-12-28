#import <UIKit/UIKit.h>
#import "FXOnboardVC.h"
#import "FXShellVC.h"

@interface FXAppDelegate : UIResponder <UIApplicationDelegate, FXOnboardDelegate>
{
    UIWindow *_window;
    FXShellVC *_shell;
}
@property (nonatomic, retain) UIWindow *window;
@property (nonatomic, retain) FXShellVC *shell;
@end
