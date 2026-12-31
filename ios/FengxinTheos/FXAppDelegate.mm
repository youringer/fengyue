#import "FXAppDelegate.h"
#import "FXGroupVC.h"
#import "FXChatsVC.h"
#import "FXContactsVC.h"
#import "FXSettingsVC.h"
#import "FXNetwork.h"
#import "FXStore.h"
#import "FXTopBarView.h"

@implementation FXAppDelegate
@synthesize window = _window, shell = _shell;

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions
{
    self.window = [[[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] applicationFrame]] autorelease];

    UIViewController *root0 = [FXStore registered]
        ? (UIViewController *)[[[FXGroupVC alloc] init] autorelease]
        : (UIViewController *)[[[FXOnboardVC alloc] initWithDelegate:self] autorelease];
    UINavigationController *n1 = [[[UINavigationController alloc] initWithRootViewController:root0] autorelease];
    UINavigationController *n2 = [[[UINavigationController alloc] initWithRootViewController:
                                   [[[FXContactsVC alloc] init] autorelease]] autorelease];
    UINavigationController *n3 = [[[UINavigationController alloc] initWithRootViewController:
                                   [[[FXSettingsVC alloc] init] autorelease]] autorelease];
    self.shell = [[[FXShellVC alloc] initWithControllers:
                   [NSArray arrayWithObjects:n1, n2, n3, nil]
                                                 titles:[NSArray arrayWithObjects:@"消息", @"联系人", @"设置", nil]] autorelease];
    for (UINavigationController *nc in [NSArray arrayWithObjects:n1, n2, n3, nil]) {
        nc.navigationBarHidden = YES;
        nc.delegate = self.shell;
    }
    self.window.rootViewController = self.shell;
    [self.window makeKeyAndVisible];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(needOnboard)
                                                 name:@"FXNeedOnboard" object:nil];
    [FXNetwork configWithCompletion:^(NSDictionary *json, NSError *err) {
        if (err) return;
        if (![FXStore botQQ].length && [[json objectForKey:@"bot_qq"] length])
            [FXStore setBotQQ:[json objectForKey:@"bot_qq"]];
        if (![FXStore groupQQ].length && [[json objectForKey:@"group_qq"] length])
            [FXStore setGroupQQ:[json objectForKey:@"group_qq"]];
    }];
    return YES;
}

- (void)onboardDidRegister
{
    UINavigationController *n1 = [self.shell.viewControllers objectAtIndex:0];
    [n1 setViewControllers:[NSArray arrayWithObject:[[[FXGroupVC alloc] init] autorelease]] animated:NO];
    [self.shell selectTab:0];
}

- (void)needOnboard
{
    UINavigationController *n1 = [self.shell.viewControllers objectAtIndex:0];
    [n1 setViewControllers:[NSArray arrayWithObject:[[[FXOnboardVC alloc] initWithDelegate:self] autorelease]] animated:NO];
    [self.shell selectTab:0];
}

- (void)applicationDidBecomeActive:(UIApplication *)application
{
    if ([FXStore registered]) [FXTopBarView installOn:[[self.shell.viewControllers objectAtIndex:0] topViewController]];
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    self.window = nil;
    self.shell = nil;
    [super dealloc];
}
@end
