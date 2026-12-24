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
    // API 写死官方直连；仅在用户开启「体验优化」时启用转发
    if ([FYOfflineStore optimizationEnabled]) [FYNetwork setBaseURL:@"http://novel.148368.xyz"];
    else [FYNetwork setBaseURL:@"https://api.fqnovel.com"];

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
    [self autoSyncCloud];
    return YES;
}

- (void)applicationDidBecomeActive:(UIApplication *)application
{
    [self autoSyncCloud];
}

- (void)autoSyncCloud
{
    if (![FYOfflineStore accountEnabled]) return;
    NSString *u = [FYOfflineStore userName];
    if (!u.length) return;
    [FYNetwork fetchSync:u success:^(NSArray *shelf, NSDictionary *progress) {
        [FYOfflineStore mergeCloudShelf:shelf];
        [FYOfflineStore mergeCloudProgress:progress];
    } failure:^(NSError *e) {}];
}

- (void)dealloc
{
    self.window = nil;
    self.shell = nil;
    [super dealloc];
}
@end
