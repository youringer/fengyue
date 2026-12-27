#import "FYAppDelegate.h"
#import "FYViewControllers.h"
#import "FYDramaVC.h"
#import "FYTheme.h"
#import "FYOfflineStore.h"
#import "FYNetwork.h"
#import "FYShellVC.h"
#import "FYTopBarView.h"

@implementation FYAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions
{
    self.window = [[[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]] autorelease];
    // 特供版：书架与阅读记录仅存本机；默认直连官方 API 保证书城/搜索/听书正常加载
    // 体验优化仅控制体验改善，不切断内容源，关闭开关不会导致空白
    [FYOfflineStore setAccountEnabled:NO];
    if (![[NSUserDefaults standardUserDefaults] objectForKey:@"fy_opt_set"]) {
        [FYOfflineStore setOptimizationEnabled:YES];
    }
    [FYNetwork setBaseURL:@"https://lyfl.148368.xyz:9394"];

    // 手绘壳层：悬浮 dock + 手绘顶栏，完全不用原生 UITabBar / UINavigationBar
    FYBookStoreVC *store = [[[FYBookStoreVC alloc] init] autorelease];
    FYDramaVC *drama = [[[FYDramaVC alloc] init] autorelease];
    FYShelfVC *shelf = [[[FYShelfVC alloc] init] autorelease];
    FYProfileVC *profile = [[[FYProfileVC alloc] init] autorelease];

    UINavigationController *n1 = [[[UINavigationController alloc] initWithRootViewController:store] autorelease];
    UINavigationController *n2 = [[[UINavigationController alloc] initWithRootViewController:drama] autorelease];
    UINavigationController *n3 = [[[UINavigationController alloc] initWithRootViewController:shelf] autorelease];
    UINavigationController *n4 = [[[UINavigationController alloc] initWithRootViewController:profile] autorelease];

    self.shell = [[[FYShellVC alloc] initWithControllers:
                   [NSArray arrayWithObjects:n1, n2, n3, n4, nil]
                                                 titles:[NSArray arrayWithObjects:@"书城", @"短剧", @"书架", @"我的", nil]] autorelease];
    for (UINavigationController *nc in [NSArray arrayWithObjects:n1, n2, n3, n4, nil]) {
        nc.navigationBarHidden = YES;
        nc.delegate = self.shell;   // push/pop 后自动装手绘顶栏
    }
    self.window.rootViewController = self.shell;
    [self.window makeKeyAndVisible];
    return YES;
}

- (void)applicationDidBecomeActive:(UIApplication *)application
{
}

- (void)dealloc
{
    self.window = nil;
    self.shell = nil;
    [super dealloc];
}
@end
