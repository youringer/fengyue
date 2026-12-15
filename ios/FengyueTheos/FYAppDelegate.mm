#import "FYAppDelegate.h"
#import "FYViewControllers.h"

@implementation FYAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions
{
    self.window = [[[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]] autorelease];

    FYBookStoreVC *store = [[[FYBookStoreVC alloc] init] autorelease];
    FYSearchVC *search = [[[FYSearchVC alloc] init] autorelease];
    FYShelfVC *shelf = [[[FYShelfVC alloc] init] autorelease];
    FYProfileVC *profile = [[[FYProfileVC alloc] init] autorelease];
    FYRanksVC *ranks = [[[FYRanksVC alloc] init] autorelease];

    UINavigationController *n1 = [[[UINavigationController alloc] initWithRootViewController:store] autorelease];
    UINavigationController *n2 = [[[UINavigationController alloc] initWithRootViewController:search] autorelease];
    UINavigationController *n3 = [[[UINavigationController alloc] initWithRootViewController:shelf] autorelease];
    UINavigationController *n4 = [[[UINavigationController alloc] initWithRootViewController:profile] autorelease];
    UINavigationController *n5 = [[[UINavigationController alloc] initWithRootViewController:ranks] autorelease];

    self.tabBar = [[[UITabBarController alloc] init] autorelease];
    self.tabBar.viewControllers = [NSArray arrayWithObjects:n1, n2, n3, n4, n5, nil];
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
