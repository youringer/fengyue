#import <UIKit/UIKit.h>

@interface AppDelegate : UIResponder <UIApplicationDelegate>

@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) UITabBarController *tabBar;
@property (nonatomic, copy) NSString *qqNumber;   // 当前登录的 QQ 帐号

@end
