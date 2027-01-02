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
#import <QuartzCore/QuartzCore.h>

// 启动过场：与 Default.png 启动图同构的纸页动画（进度条展开→淡出），
// 消除启动瞬间黑屏与启动图切到首页的跳变；不挂任何导航栏，不产生双层顶栏。
@interface FYSplashOverlay : UIView
{
    UIView *_line;
    UIView *_book;
}
- (void)play;
@end

@implementation FYSplashOverlay
- (id)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [FYTheme canvas];
        self.userInteractionEnabled = NO;
        CGFloat cx = frame.size.width / 2, cy = frame.size.height * 0.38;
        UIView *halo = [[[UIView alloc] initWithFrame:CGRectMake(cx - 74, cy - 74, 148, 148)] autorelease];
        halo.backgroundColor = [UIColor colorWithRed:0xFA/255.0 green:0xE6/255.0 blue:0xDF/255.0 alpha:1];
        halo.layer.cornerRadius = 74;
        [self addSubview:halo];
        UIView *book = [[[UIView alloc] initWithFrame:CGRectMake(cx - 42, cy - 52, 84, 104)] autorelease];
        book.backgroundColor = [FYTheme accent];
        book.layer.cornerRadius = 9;
        [self addSubview:book];
        UIView *spine = [[[UIView alloc] initWithFrame:CGRectMake(12, 0, 6, 104)] autorelease];
        spine.backgroundColor = [FYTheme accentStrong];
        [book addSubview:spine];
        for (int i = 0; i < 3; i++) {
            UIView *ln = [[[UIView alloc] initWithFrame:CGRectMake(26, 34 + i * 16, 46, 5)] autorelease];
            ln.backgroundColor = [UIColor colorWithRed:1 green:0.94 blue:0.92 alpha:1];
            ln.layer.cornerRadius = 2;
            [book addSubview:ln];
        }
        _book = [book retain];
        NSString *appName = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: @"枫阅";
        UILabel *nameL = [[[UILabel alloc] initWithFrame:CGRectMake(0, cy + 70, frame.size.width, 38)] autorelease];
        nameL.text = appName;
        nameL.textAlignment = NSTextAlignmentCenter;
        nameL.font = [UIFont boldSystemFontOfSize:30];
        nameL.textColor = [FYTheme ink];
        nameL.backgroundColor = [UIColor clearColor];
        [self addSubview:nameL];
        UIView *track = [[[UIView alloc] initWithFrame:CGRectMake(cx - 60, frame.size.height - 64, 120, 4)] autorelease];
        track.backgroundColor = [UIColor colorWithRed:0xE2/255.0 green:0xDE/255.0 blue:0xD6/255.0 alpha:1];
        track.layer.cornerRadius = 2;
        [self addSubview:track];
        _line = [[UIView alloc] initWithFrame:CGRectMake(cx - 60, frame.size.height - 64, 8, 4)];
        _line.backgroundColor = [FYTheme accent];
        _line.layer.cornerRadius = 2;
        [self addSubview:_line];
    }
    return self;
}
- (void)play
{
    CGRect full = _line.frame;
    _line.frame = CGRectMake(full.origin.x, full.origin.y, 8, full.size.height);
    _book.transform = CGAffineTransformMakeScale(0.92, 0.92);
    [UIView animateWithDuration:0.42 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        _line.frame = CGRectMake(full.origin.x, full.origin.y, full.size.width, full.size.height);
        _book.transform = CGAffineTransformIdentity;
    } completion:^(BOOL finished) {
        [UIView animateWithDuration:0.26 delay:0.06 options:UIViewAnimationOptionCurveEaseInOut animations:^{
            self.alpha = 0;
        } completion:^(BOOL finished) {
            [self removeFromSuperview];
        }];
    }];
}
- (void)dealloc { [_line release]; [_book release]; [super dealloc]; }
@end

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
    [FYNetwork refreshHotfixIfNeeded];  // 启动时拉取服务端小更新（开关/参数/落地地址）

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
    FYSplashOverlay *splash = [[[FYSplashOverlay alloc] initWithFrame:self.window.bounds] autorelease];
    [self.window addSubview:splash];
    [splash play];
    return YES;
}

// 锁屏 / 耳机线控：转发给常驻听书引擎，后台播放时可继续切章与暂停
- (void)remoteControlReceivedWithEvent:(UIEvent *)event
{
    [[FYAudioManager shared] handleRemoteEvent:event];
}

- (void)applicationDidBecomeActive:(UIApplication *)application
{
    [FYNetwork refreshHotfixIfNeeded];  // 回到前台自动检查服务端小更新
}

- (void)dealloc
{
    self.window = nil;
    self.shell = nil;
    [super dealloc];
}
@end
