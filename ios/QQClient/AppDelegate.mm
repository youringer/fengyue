#import "AppDelegate.h"
#import "QQNetwork.h"
#import "QQContactVC.h"
#import "QQChatVC.h"

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions
{
    self.window = [[[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]] autorelease];
    self.window.backgroundColor = [UIColor whiteColor];

    QQContactVC *contact = [[[QQContactVC alloc] init] autorelease];
    QQChatVC *chat = [[[QQChatVC alloc] init] autorelease];

    UINavigationController *n1 = [[[UINavigationController alloc] initWithRootViewController:contact] autorelease];
    UINavigationController *n2 = [[[UINavigationController alloc] initWithRootViewController:chat] autorelease];

    UITabBarItem *item1 = [[[UITabBarItem alloc] initWithTitle:@"联系人" image:nil tag:0] autorelease];
    UITabBarItem *item2 = [[[UITabBarItem alloc] initWithTitle:@"消息" image:nil tag:1] autorelease];
    contact.tabBarItem = item1;
    chat.tabBarItem = item2;

    self.tabBar = [[[UITabBarController alloc] init] autorelease];
    self.tabBar.viewControllers = [NSArray arrayWithObjects:n1, n2, nil];
    self.window.rootViewController = self.tabBar;

    // 启动 OneBot WebSocket 连接
    [[QQNetwork shared] connect];
    [[QQNetwork shared] onMessage:^(NSDictionary *event) {
        // 收到事件后由 QQContactVC/QQChatVC 自行处理
        [[NSNotificationCenter defaultCenter] postNotificationName:@"QQEventReceived" object:nil userInfo:event];
    }];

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
