#import "CBAppDelegate.h"
#import "CBChatVC.h"
#import "CBTheme.h"

@implementation CBAppDelegate
@synthesize window = _window;

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions
{
    // 坐标系归一：窗口铺满全屏，iOS6 根视图自动位于状态栏下方，iOS7+ 由页面自身 top=20 避让状态栏
    self.window = [[[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]] autorelease];
    self.window.backgroundColor = [CBTheme bg];
    CBChatVC *vc = [[[CBChatVC alloc] init] autorelease];
    UINavigationController *nav = [[[UINavigationController alloc] initWithRootViewController:vc] autorelease];
    nav.navigationBarHidden = YES;
    self.window.rootViewController = nav;
    [self.window makeKeyAndVisible];
    return YES;
}

- (void)dealloc { [_window release]; [super dealloc]; }
@end
