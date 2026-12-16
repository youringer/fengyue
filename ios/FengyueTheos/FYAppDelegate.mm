#import "FYAppDelegate.h"
#import "FYViewControllers.h"

@implementation FYAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions
{
    self.window = [[[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]] autorelease];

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
