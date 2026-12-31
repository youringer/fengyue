#import "FYAppDelegate.h"
#import "FYViewControllers.h"
#import "FYDramaVC.h"
#import "FYTheme.h"
#import "FYOfflineStore.h"
#import "FYNetwork.h"
#import "FYShellVC.h"
#import "FYTopBarView.h"
#import "FYAudioCapsule.h"
#import "FYAudioManager.h"

@implementation FYAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions
{
    // 坐标系归一：窗口铺满全屏，避免 iOS7+ 用 applicationFrame 时根视图高出 20pt 导致底部 dock 被裁；
    // iOS6 根视图自动位于状态栏下方，iOS7+ 由 FYShellVC 钉到状态栏下方 20pt，全站统一「y=0 即内容区顶部」
    self.window = [[[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]] autorelease];
    self.window.backgroundColor = [FYTheme canvas];
    // 特供版：书架与阅读记录仅存本机；默认直连番茄免费小说官方 API
    // 开启体验优化后切换到代理 API（307 落地域名动态跟随，不写死）
    [FYOfflineStore setAccountEnabled:NO];
    // iOS6 无法稳定直连官方 API：默认开启体验优化，直连 lyfl:9394 无 307 跳转
    if (![[NSUserDefaults standardUserDefaults] objectForKey:@"fy_opt_init"]) {
        [FYOfflineStore setOptimizationEnabled:YES];
        [[NSUserDefaults standardUserDefaults] setBool:YES forKey:@"fy_opt_init"];
        [[NSUserDefaults standardUserDefaults] synchronize];
    }
    [FYNetwork setBaseURL:@""];  // 走 novel.148368.xyz 307 跳转 + 落地缓存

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
    [FYAudioCapsule installInWindow:self.window];
    return YES;
}

// 锁屏 / 耳机线控：转发给常驻听书引擎，后台播放时可继续切章与暂停
- (void)remoteControlReceivedWithEvent:(UIEvent *)event
{
    [[FYAudioManager shared] handleRemoteEvent:event];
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
