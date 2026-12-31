#import "AppDelegate.h"
#import "QQNetwork.h"
#import "QQContactVC.h"
#import "QQChatVC.h"
#import "QQLoginVC.h"

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions
{
    // 窗口铺满全屏（iOS7+ 用 applicationFrame 会把根视图撑出屏幕底部 20pt）
    self.window = [[[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]] autorelease];
    self.window.backgroundColor = [UIColor whiteColor];

    // 主界面（登录成功后切换）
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

    // 默认先显示登录页
    QQLoginVC *login = [[[QQLoginVC alloc] init] autorelease];
    UINavigationController *nav = [[[UINavigationController alloc] initWithRootViewController:login] autorelease];
    self.window.rootViewController = nav;

    // 修复：注册 WebSocket 消息事件回调，把收到的事件转成通知分发给聊天页。
    // 原代码从未注册 onMessage，导致 _msgBlock 永远为 nil，收不到任何消息。
    QQNetwork *net = [QQNetwork shared];
    [net onMessage:^(NSDictionary *event) {
        [[NSNotificationCenter defaultCenter] postNotificationName:@"QQEventReceived"
                                                            object:nil
                                                          userInfo:event];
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
