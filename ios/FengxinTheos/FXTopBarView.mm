#import "FXTopBarView.h"
#import "FYTheme.h"
#import "FYIconView.h"

#define FX_SHELL_TAG 7799
#define FX_BAR_TAG 7797

@implementation FXTopBarView
{
    UIViewController *_owner;
}

+ (UIView *)shellHostFor:(UIViewController *)vc
{
    UIView *h = vc.view;
    while (h && h.tag != FX_SHELL_TAG) h = h.superview;
    return h ?: vc.view;
}

+ (void)installOn:(UIViewController *)vc
{
    if (!vc) return;
    [vc view];  // 强制加载根视图，避免启动/首次切页时顶栏未安装导致顶部空白
    UIView *host = [self shellHostFor:vc];
    if (!host) host = vc.view;
    vc.navigationController.navigationBarHidden = YES;

    // 顶栏必须直接挂在壳层一级子视图上并置顶（push 早期 vc.view 还没挂进 nav 时，
    // 旧实现会把顶栏插进 vc.view 的 index 0 被表格盖住，导致二级页顶部空白、没有返回与标题）
    FXTopBarView *bar = nil;
    for (UIView *v in host.subviews) {
        if (v.tag == FX_BAR_TAG && [v isKindOfClass:[FXTopBarView class]]) { bar = (FXTopBarView *)v; break; }
    }
    if (!bar) {
        UIView *stale = [host viewWithTag:FX_BAR_TAG];
        if (stale) [stale removeFromSuperview];
        bar = [[[FXTopBarView alloc] initWithFrame:CGRectMake(0, 0, host.bounds.size.width, 44)] autorelease];
        bar.tag = FX_BAR_TAG;
        bar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [host addSubview:bar];
    }
    if (bar.superview != host) {
        [bar removeFromSuperview];
        [host addSubview:bar];
    }
    bar.frame = CGRectMake(0, 0, host.bounds.size.width, 44);
    [bar configureFor:vc];
    [host bringSubviewToFront:bar];
}

- (void)configureFor:(UIViewController *)vc
{
    _owner = vc;
    self.backgroundColor = [FYTheme surface];
    self.opaque = YES;
    for (UIView *v in [self.subviews copy]) [v removeFromSuperview];

    CGFloat vw = self.bounds.size.width;
    UIView *line = [[[UIView alloc] initWithFrame:CGRectMake(0, 43, vw, 1)] autorelease];
    line.backgroundColor = [FYTheme line];
    line.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self addSubview:line];

    BOOL canBack = vc.navigationController.viewControllers.count > 1;
    if (canBack) {
        UIButton *back = [UIButton buttonWithType:UIButtonTypeCustom];
        back.frame = CGRectMake(0, 0, 72, 44);
        back.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        back.titleEdgeInsets = UIEdgeInsetsMake(0, 30, 0, 0);
        [back setTitle:@"返回" forState:UIControlStateNormal];
        [back.titleLabel setFont:[FYTheme fontBody]];
        [back setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
        [back addSubview:[FYIconView icon:FYIconBack tint:[FYTheme accent] frame:CGRectMake(8, 12, 18, 18)]];
        [back addTarget:self action:@selector(goBack) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:back];
    } else {
        UILabel *logo = [[[UILabel alloc] initWithFrame:CGRectMake(12, 8, 80, 28)] autorelease];
        logo.text = @"枫信";
        logo.font = [FYTheme fontTitle];
        logo.textColor = [FYTheme accent];
        logo.backgroundColor = [UIColor clearColor];
        [self addSubview:logo];
    }
    BOOL hasRight = [vc respondsToSelector:@selector(topRightTitle)];
    NSString *rt = hasRight ? [vc performSelector:@selector(topRightTitle)] : nil;
    if (rt.length) {
        UIButton *rb = [UIButton buttonWithType:UIButtonTypeCustom];
        rb.frame = CGRectMake(vw - 64, 0, 64, 44);
        [rb setTitle:rt forState:UIControlStateNormal];
        rb.titleLabel.font = [FYTheme fontSub];
        [rb setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
        [rb addTarget:self action:@selector(tapRight) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:rb];
    }
    if (vc.title.length) {
        CGFloat lx = canBack ? 72 : 96;
        CGFloat rx = rt.length ? 64 : 12;
        UILabel *t = [[[UILabel alloc] initWithFrame:CGRectMake(lx, 8, vw - lx - rx, 28)] autorelease];
        t.text = vc.title;
        t.font = [FYTheme fontTitle];
        t.textColor = [FYTheme ink];
        t.textAlignment = NSTextAlignmentCenter;
        t.lineBreakMode = NSLineBreakByTruncatingTail;
        t.backgroundColor = [UIColor clearColor];
        [self addSubview:t];
    }
    if ([vc respondsToSelector:@selector(tableView)]) {
        UITableView *tv = [vc performSelector:@selector(tableView)];
        if (tv) {
            UIEdgeInsets in = tv.contentInset;
            if (in.top < 44) { in.top = 44; tv.contentInset = in; }
        }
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
- (void)dealloc { _owner = nil; [super dealloc]; }
@end
