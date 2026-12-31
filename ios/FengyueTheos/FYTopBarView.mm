#import "FYTopBarView.h"
#import "FYTheme.h"
#import "FYIconView.h"

#define kFYTopBarTag 8899
#define kFYStatusBgTag 8897
#define kFYShellHostTag 8898

@implementation FYTopBarView
{
    UIViewController *_owner;
}

+ (UIView *)shellHostFor:(UIViewController *)vc
{
    UIView *h = vc.view;
    while (h && h.tag != kFYShellHostTag) h = h.superview;
    if (h) return h;
    return vc.view;
}

+ (UIView *)topBarInHost:(UIView *)host
{
    return [host viewWithTag:kFYTopBarTag];
}

+ (void)installOn:(UIViewController *)vc
{
    if (!vc) return;
    [vc view];  // 强制加载 root view，避免首次安装顶栏时 isViewLoaded=NO 直接返回导致顶部空白
    UIView *host = [self shellHostFor:vc];
    if (!host) host = vc.view;
    vc.navigationController.navigationBarHidden = YES;
    UIView *ncv = vc.navigationController.view;
    BOOL aboveNav = (ncv && ncv.superview == host);
    NSString *cn = NSStringFromClass([vc class]);

    // iOS 6 坐标规则：navigationController.view 与 rootViewController.view 的 y=0
    // 已在 20pt 状态栏下方，绝不能再为「状态栏底色」画 20pt 视图或把顶栏下移 20pt，
    // 否则状态栏与内容之间会多出一根隐形条、二级页顶部多出 20/64pt 空白。
    // 通用顶栏 0..44，只服务需要「返回 + 标题」的二级页面
    // 主 Tab 页（书城/我的/短剧）与自带独立导航的页各自精确绘制顶部，不套通用顶栏
    FYTopBarView *bar = (FYTopBarView *)[host viewWithTag:kFYTopBarTag];
    if (!bar) {
        bar = [[[FYTopBarView alloc] initWithFrame:CGRectMake(0, 0, host.bounds.size.width, 44)] autorelease];
        bar.tag = kFYTopBarTag;
        bar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        bar.backgroundColor = [FYTheme surface];
        bar.opaque = YES;
        if (aboveNav) [host insertSubview:bar aboveSubview:ncv];
        else [host insertSubview:bar atIndex:0];
    }
    // 对齐 FYShellVC 内容列：iPad 为 88pt 侧栏 + 720pt 居中，手机为全宽
    CGFloat hw = host.bounds.size.width;
    BOOL pad = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad);
    CGFloat rail = pad ? 88 : 0;
    CGFloat avail = hw - rail;
    CGFloat cw = pad ? MIN(avail - 48, 720) : avail;
    if (cw < 240) cw = avail;
    CGFloat cx = rail + (avail - cw) / 2;
    bar.frame = CGRectMake(cx, 0, cw, 44);
    bar.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    [bar configureFor:vc];
    [host bringSubviewToFront:bar];
}

- (void)configureFor:(UIViewController *)vc
{
    _owner = vc;
    NSString *cn = NSStringFromClass([vc class]);
    // 主 Tab 页与沉浸页不使用通用顶栏：
    // 书城/搜索自绘一体化顶栏与固定分类栏；我的页直达状态栏；阅读/漫画/短剧/AI 独立导航
    BOOL standalone = [cn isEqualToString:@"FYReaderVC"] ||
                      [cn isEqualToString:@"FYComicReaderVC"] ||
                      [cn isEqualToString:@"FYDramaVC"] ||
                      [cn isEqualToString:@"FYAIVC"] ||
                      [cn isEqualToString:@"FYBookStoreVC"] ||
                      [cn isEqualToString:@"FYSearchVC"] ||
                      [cn isEqualToString:@"FYComicVC"] ||
                      [cn isEqualToString:@"FYProfileVC"] ||
                      [cn isEqualToString:@"FYShelfVC"] ||
                      [cn isEqualToString:@"FYAuthVC"];
    self.hidden = standalone;
    self.userInteractionEnabled = !standalone;
    for (UIView *v in [self.subviews copy]) [v removeFromSuperview];

    if ([vc respondsToSelector:@selector(tableView)]) {
        UITableView *tv = [vc performSelector:@selector(tableView)];
        if (tv) {
            UIEdgeInsets in = tv.contentInset;
            if (standalone) {
                // 独立固定头的页面各自精确设置 inset；iOS 6 下顶栏从 y=0 起排，不额外加状态栏 20pt
                CGFloat minTop = ([cn isEqualToString:@"FYBookStoreVC"] || [cn isEqualToString:@"FYShelfVC"]) ? 84 :
                                 ([cn isEqualToString:@"FYComicVC"] ? 52 :
                                  ([cn isEqualToString:@"FYSearchVC"] ? 44 : 0));
                if (in.top < minTop) {
                    in.top = minTop;
                    tv.contentInset = in;
                }
            } else {
                in.top = 44;
                tv.contentInset = in;
            }
        }
    }
    if (standalone) return;

    CGFloat vw = self.bounds.size.width;
    UIView *line = [[[UIView alloc] initWithFrame:CGRectMake(0, 43, vw, 1)] autorelease];
    line.backgroundColor = [FYTheme line];
    line.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self addSubview:line];

    BOOL canBack = vc.navigationController.viewControllers.count > 1;
    if (canBack) {
        UIButton *back = [UIButton buttonWithType:UIButtonTypeCustom];
        back.frame = CGRectMake(0, 0, 72, 44);
        back.backgroundColor = [UIColor clearColor];
        [back setTitle:@"返回" forState:UIControlStateNormal];
        back.titleLabel.font = [FYTheme fontBody];
        back.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        back.titleEdgeInsets = UIEdgeInsetsMake(0, 32, 0, 0);
        [back setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
        [back setTitleColor:[FYTheme accentStrong] forState:UIControlStateHighlighted];
        [back addSubview:[FYIconView icon:FYIconBack tint:[FYTheme accent] frame:CGRectMake(8, 12, 20, 20)]];
        [back addTarget:self action:@selector(goBack) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:back];
    }
    // 主 Tab 根页（如书架）不画重复的品牌 logo，避免与页标题、右上按钮三者挤在一起
    BOOL hasRight = [vc respondsToSelector:@selector(topRightTitle)];
    NSString *rt = hasRight ? [vc performSelector:@selector(topRightTitle)] : nil;
    if (hasRight && [rt isKindOfClass:[NSString class]] && rt.length) {
        UIButton *rb = [UIButton buttonWithType:UIButtonTypeCustom];
        rb.frame = CGRectMake(vw - 76, 0, 76, 44);
        rb.backgroundColor = [UIColor clearColor];
        [rb setTitle:rt forState:UIControlStateNormal];
        rb.titleLabel.font = [FYTheme fontSub];
        [rb setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
        [rb addTarget:self action:@selector(tapRight) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:rb];
    }
    if (vc.title.length) {
        CGFloat lx = canBack ? 72 : 12;
        CGFloat rx = (hasRight && rt.length) ? 76 : 12;
        UILabel *t = [[[UILabel alloc] initWithFrame:CGRectMake(lx, 8, vw - lx - rx, 28)] autorelease];
        t.text = vc.title;
        t.font = [FYTheme fontTitle];
        t.textColor = [FYTheme ink];
        t.textAlignment = NSTextAlignmentCenter;
        t.lineBreakMode = NSLineBreakByTruncatingTail;
        t.backgroundColor = [UIColor clearColor];
        [self addSubview:t];
    }
}

- (void)goBack
{
    [_owner.navigationController popViewControllerAnimated:NO];
}

- (void)tapRight
{
    if ([_owner respondsToSelector:@selector(topRightAction)]) [_owner performSelector:@selector(topRightAction)];
}

- (void)dealloc
{
    _owner = nil;
    [super dealloc];
}
@end
