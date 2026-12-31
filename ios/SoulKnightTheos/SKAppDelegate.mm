#import "SKAppDelegate.h"
#import "SKGameVC.h"

@implementation SKAppDelegate
@synthesize window=_window;

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions
{
    // 窗口铺满全屏，游戏画布由 SKGameVC 自己避开状态栏（iOS6/7+ 统一 20..H 区域）
    self.window = [[[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]] autorelease];
    self.window.backgroundColor = [UIColor blackColor];
    SKGameVC *vc = [[[SKGameVC alloc] init] autorelease];
    UINavigationController *nav = [[[UINavigationController alloc] initWithRootViewController:vc] autorelease];
    nav.navigationBarHidden = YES;
    self.window.rootViewController = nav;
    [self.window makeKeyAndVisible];
    return YES;
}
- (void)dealloc { [_window release]; [super dealloc]; }
@end
