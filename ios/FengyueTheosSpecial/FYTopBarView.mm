#import "FYTopBarView.h"
#import "FYTheme.h"

#define kFYTopBarTag 8899
#define kFYStatusBgTag 8897
#define kFYShellHostTag 8898

@implementation FYTopBarView
{
    UIViewController *_owner;
}

+ (UIView *)shellHostFor:(UIViewController *)vc
{
    // 壳层根容器（tag=8898）：顶栏与状态栏底色都装在壳层上，
    // 作为悬浮层盖在所有页面与菜单之上，滚动内容不会穿过顶栏。
    UIView *h = vc.view;
    while (h && h.tag != kFYShellHostTag) h = h.superview;
    if (h) return h;
    return vc.view;
}

+ (void)installOn:(UIViewController *)vc
{
    if (!vc || !vc.isViewLoaded) return;
    UIView *host = [self shellHostFor:vc];
    if (!host) host = vc.view;
    vc.navigationController.navigationBarHidden = YES;
    UIView *ncv = vc.navigationController.view;
    BOOL aboveNav = (ncv && ncv.superview == host);

    // 状态栏底色（0..20）：避免页面滚动时内容从状态栏区域透出
    UIView *sbg = (UIView *)[host viewWithTag:kFYStatusBgTag];
    if (!sbg) {
        sbg = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, host.bounds.size.width, 20)] autorelease];
        sbg.tag = kFYStatusBgTag;
        sbg.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        sbg.backgroundColor = [FYTheme surface];
        if (aboveNav) [host insertSubview:sbg aboveSubview:ncv];
        else [host insertSubview:sbg atIndex:0];
    }

    FYTopBarView *bar = (FYTopBarView *)[host viewWithTag:kFYTopBarTag];
    if (!bar) {
        bar = [[[FYTopBarView alloc] initWithFrame:CGRectMake(0, 20, host.bounds.size.width, 44)] autorelease];
        bar.tag = kFYTopBarTag;
        bar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        bar.backgroundColor = [FYTheme surface];
        bar.opaque = YES;
        if (aboveNav) [host insertSubview:bar aboveSubview:ncv];
        else [host insertSubview:bar atIndex:0];
    }
    [bar configureFor:vc];
    // 顶栏永远位于壳层最上层（含 dock），保证悬浮不穿透
    [host bringSubviewToFront:sbg];
    [host bringSubviewToFront:bar];
}

- (void)configureFor:(UIViewController *)vc
{
    _owner = vc;
    NSString *cn = NSStringFromClass([vc class]);
    // 仅全屏沉浸页与自带独立导航的 AI 页隐藏通用顶栏；
    // 书城/书架/我的/搜索/设置/历史/音色等全部使用同一悬浮顶栏。
    BOOL standalone = [cn isEqualToString:@"FYReaderVC"] ||
                      [cn isEqualToString:@"FYComicReaderVC"] ||
                      [cn isEqualToString:@"FYDramaVC"] ||
                      [cn isEqualToString:@"FYAIVC"];
    self.hidden = standalone;
    for (UIView *v in [self.subviews copy]) [v removeFromSuperview];

    // 统一顶部安全区 64pt（状态栏 20 + 顶栏 44）；仅增大不缩小，
    // 保留页面自带头部所需的额外偏移，滚动内容不会穿进顶栏下方。
    if ([vc respondsToSelector:@selector(tableView)]) {
        UITableView *tv = [vc performSelector:@selector(tableView)];
        UIEdgeInsets in = tv.contentInset;
        CGFloat want = standalone ? 20 : 64;
        if (in.top < want) {
            in.top = want;
            tv.contentInset = in;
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
        back.frame = CGRectMake(0, 0, 80, 44);
        back.backgroundColor = [UIColor clearColor];
        [back setTitle:@"‹ 返回" forState:UIControlStateNormal];
        back.titleLabel.font = [FYTheme fontBody];
        [back setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
        [back setTitleColor:[FYTheme accentStrong] forState:UIControlStateHighlighted];
        [back addTarget:self action:@selector(goBack) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:back];
    } else {
        UILabel *logo = [[[UILabel alloc] initWithFrame:CGRectMake(12, 8, 140, 28)] autorelease];
        logo.text = @"洋柿子小说";
        logo.font = [FYTheme fontTitle];
        logo.textColor = [FYTheme accent];
        logo.backgroundColor = [UIColor clearColor];
        [self addSubview:logo];
    }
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
        CGFloat lx = canBack ? 80 : 152;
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
    [_owner.navigationController popViewControllerAnimated:YES];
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
