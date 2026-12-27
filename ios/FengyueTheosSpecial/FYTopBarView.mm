#import "FYTopBarView.h"
#import "FYTheme.h"

#define kFYTopBarTag 8899
#define kFYShellHostTag 8898

@implementation FYTopBarView
{
    UIViewController *_owner;
    UIScrollView *_observed;
}

+ (UIView *)shellHostFor:(UIViewController *)vc
{
    // 优先返回 UINavigationController 的根容器（tag=8898），避免把头部
    // 添加到 navigationController.view 导致页面跳转时残留/重叠/空白。
    UIView *h = vc.view;
    while (h && h.tag != kFYShellHostTag) h = h.superview;
    if (h) return h;
    // 兜底：当前 vc 的 view 本身作为容器，确保头部随页面一起进入/离开
    return vc.view;
}

+ (void)installOn:(UIViewController *)vc
{
    if (!vc || !vc.isViewLoaded) return;
    UIView *host = [self shellHostFor:vc];
    if (!host) host = vc.view;
    vc.navigationController.navigationBarHidden = YES;
    FYTopBarView *bar = (FYTopBarView *)[host viewWithTag:kFYTopBarTag];
    if (!bar) {
        bar = [[[FYTopBarView alloc] initWithFrame:CGRectMake(0, 20, host.bounds.size.width, 44)] autorelease];
        bar.tag = kFYTopBarTag;
        bar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        bar.backgroundColor = [FYTheme surface];
        UIView *ncv = vc.navigationController.view;
        // 顶栏必须位于导航容器之上：否则会被不透明页面背景盖住，表现为「没置顶 / 与控件重合」
        if (ncv && ncv.superview == host) [host insertSubview:bar aboveSubview:ncv];
        else [host insertSubview:bar atIndex:0];
    }
    [bar configureFor:vc];
    [host bringSubviewToFront:bar];
}

- (void)configureFor:(UIViewController *)vc
{
    _owner = vc;
    NSString *cn = NSStringFromClass([vc class]);
    BOOL standalone = [cn isEqualToString:@"FYBookStoreVC"] || [cn isEqualToString:@"FYDramaVC"] ||
                      [cn isEqualToString:@"FYSearchVC"] || [cn isEqualToString:@"FYReaderVC"] ||
                      [cn isEqualToString:@"FYComicReaderVC"] || [cn isEqualToString:@"FYProfileVC"] ||
                      [cn isEqualToString:@"FYAIVC"];
    self.hidden = standalone;
    for (UIView *v in [self.subviews copy]) [v removeFromSuperview];
    // 统一预留顶部安全区：非独立页 64pt（状态栏20+顶栏44），独立页 20pt（仅状态栏）
    // 必须在 return 之前设置，避免音色/历史/评论等页面内容滚到顶栏下面（穿模）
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
    CGFloat top = 20;
    if ([vc respondsToSelector:@selector(tableView)]) {
        UITableView *tv = [vc performSelector:@selector(tableView)];
        UIEdgeInsets in = tv.contentInset;
        if (in.top < top + 44) {
            in.top = top + 44;
            tv.contentInset = in;
        }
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
