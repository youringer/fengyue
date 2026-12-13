#import <UIKit/UIKit.h>

@interface FengyueAppDelegate : UIResponder <UIApplicationDelegate, UIWebViewDelegate>
@property (nonatomic, retain) UIWindow *window;
@property (nonatomic, retain) UIWebView *webView;
@end

@implementation FengyueAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions
{
    self.window = [[[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]] autorelease];

    self.webView = [[[UIWebView alloc] initWithFrame:self.window.bounds] autorelease];
    self.webView.delegate = self;
    self.webView.scalesPageToFit = NO;
    self.webView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.webView.backgroundColor = [UIColor colorWithRed:0.957 green:0.953 blue:0.933 alpha:1.0]; // #F4F3EF
    [self.window addSubview:self.webView];

    // 枫阅服务地址（可在 Info.plist 的 FYBaseURL 覆盖）
    NSString *urlStr = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"FYBaseURL"];
    if (!urlStr || urlStr.length == 0) {
        urlStr = @"http://novel.148368.xyz/";
    }
    NSURLRequest *req = [NSURLRequest requestWithURL:[NSURL URLWithString:urlStr]];
    [self.webView loadRequest:req];

    [self.window makeKeyAndVisible];
    return YES;
}

// 网络失败时显示本地兜底页
- (void)webView:(UIWebView *)webView didFailLoadWithError:(NSError *)error
{
    NSString *html = @"<html><head><meta name='viewport' content='width=device-width,initial-scale=1'>"
        "<style>body{background:#F4F3EF;color:#262522;font-family:Helvetica;text-align:center;padding-top:80px;}"
        "h1{color:#EF5038;font-size:24px;}p{color:#8a7668;font-size:15px;line-height:1.8;}</style></head>"
        "<body><h1>枫阅</h1><p>当前无法连接服务器<br>请检查网络后重新打开<br><br> novels 阅读 · 听书 · 离线缓存</p></body></html>";
    [webView loadHTMLString:html baseURL:nil];
}

- (void)dealloc
{
    self.webView = nil;
    self.window = nil;
    [super dealloc];
}

@end
