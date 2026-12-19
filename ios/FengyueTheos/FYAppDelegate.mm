#import "FYAppDelegate.h"
#import "FYViewControllers.h"
#import "FYTheme.h"

@implementation FYAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions
{
    self.window = [[[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]] autorelease];

    // ===== 全局外观统一（对齐 fqapp：橙色主色 + 米白纸张底）=====
    // iOS6 兼容： tintColor 自 iOS5 起可用；iOS6 下 UIBarButtonItem 的 tintColor 用 UIAppearance
    UIColor *accent = [FYTheme accent];
    [[UITabBar appearance] setTintColor:accent];
    [[UINavigationBar appearance] setTintColor:accent];
    if ([[UINavigationBar appearance] respondsToSelector:@selector(setBarTintColor:)]) {
        [[UINavigationBar appearance] setBarTintColor:[FYTheme canvas]];
    }
    if ([[UITabBar appearance] respondsToSelector:@selector(setBarTintColor:)]) {
        [[UITabBar appearance] setBarTintColor:[FYTheme surface]];
    }

    // fqapp 风格底部主导航：书城 / 排行 / 书架 / 我的（搜索作为书城内 push）
    FYBookStoreVC *store = [[[FYBookStoreVC alloc] init] autorelease];
    FYRanksVC *ranks = [[[FYRanksVC alloc] init] autorelease];
    FYShelfVC *shelf = [[[FYShelfVC alloc] init] autorelease];
    FYProfileVC *profile = [[[FYProfileVC alloc] init] autorelease];

    UINavigationController *n1 = [[[UINavigationController alloc] initWithRootViewController:store] autorelease];
    UINavigationController *n2 = [[[UINavigationController alloc] initWithRootViewController:ranks] autorelease];
    UINavigationController *n3 = [[[UINavigationController alloc] initWithRootViewController:shelf] autorelease];
    UINavigationController *n4 = [[[UINavigationController alloc] initWithRootViewController:profile] autorelease];

    self.tabBar = [[[UITabBarController alloc] init] autorelease];
    self.tabBar.viewControllers = [NSArray arrayWithObjects:n1, n2, n3, n4, nil];
    self.tabBar.delegate = self;
    self.window.rootViewController = self.tabBar;
    [self.window makeKeyAndVisible];
    return YES;
}

- (void)dealloc
{
    self.window = nil;
    self.tabBar = nil;
    [super dealloc];
}

@end
