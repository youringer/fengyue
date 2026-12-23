#import "FYTopBarView.h"
#import "FYTheme.h"

#define kFYTopBarTag 8899

@implementation FYTopBarView
{
    UIViewController *_owner;
    UIScrollView *_observed;
}

+ (void)installOn:(UIViewController *)vc
{
    if (!vc || !vc.isViewLoaded) return;
    if ([vc.view viewWithTag:kFYTopBarTag]) return;
    // 短剧页/搜索页自带顶栏，不覆盖
    NSString *cn = NSStringFromClass([vc class]);
    if ([cn isEqualToString:@"FYDramaVC"] || [cn isEqualToString:@"FYSearchVC"]) return;

    vc.navigationController.navigationBarHidden = YES;
    CGFloat vw = vc.view.bounds.size.width;
    CGFloat top = ([[[UIDevice currentDevice] systemVersion] floatValue] >= 7.0) ? 20 : 0;
    FYTopBarView *bar = [[[FYTopBarView alloc] initWithFrame:CGRectMake(0, top, vw, 44)] autorelease];
    bar->_owner = vc;
    bar.tag = kFYTopBarTag;
    bar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    bar.backgroundColor = [FYTheme surface];

    UIView *line = [[[UIView alloc] initWithFrame:CGRectMake(0, 43, vw, 1)] autorelease];
    line.backgroundColor = [FYTheme line];
    line.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [bar addSubview:line];

    BOOL canBack = vc.navigationController.viewControllers.count > 1;
    if (canBack) {
        UIButton *back = [UIButton buttonWithType:UIButtonTypeCustom];
        back.frame = CGRectMake(0, 0, 80, 44);
        back.backgroundColor = [UIColor clearColor];
        [back setTitle:@"‹ 返回" forState:UIControlStateNormal];
        back.titleLabel.font = [FYTheme fontBody];
        [back setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
        [back setTitleColor:[FYTheme accentStrong] forState:UIControlStateHighlighted];
        [back addTarget:bar action:@selector(goBack) forControlEvents:UIControlEventTouchUpInside];
        [bar addSubview:back];
    } else {
        UILabel *logo = [[[UILabel alloc] initWithFrame:CGRectMake(12, 8, 100, 28)] autorelease];
        logo.text = @"枫阅";
        logo.font = [FYTheme fontTitle];
        logo.textColor = [FYTheme accent];
        logo.backgroundColor = [UIColor clearColor];
        [bar addSubview:logo];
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
        [rb addTarget:bar action:@selector(tapRight) forControlEvents:UIControlEventTouchUpInside];
        [bar addSubview:rb];
    }
    if (vc.title.length) {
        CGFloat lx = canBack ? 80 : 12;
        CGFloat rx = (hasRight && rt.length) ? 76 : 12;
        UILabel *t = [[[UILabel alloc] initWithFrame:CGRectMake(lx, 8, vw - lx - rx, 28)] autorelease];
        t.text = vc.title;
        t.font = [FYTheme fontTitle];
        t.textColor = [FYTheme ink];
        t.textAlignment = NSTextAlignmentCenter;
        t.lineBreakMode = NSLineBreakByTruncatingTail;
        t.backgroundColor = [UIColor clearColor];
        [bar addSubview:t];
    }
    // 必须加到 nav 容器的 view 上（vc.view 常是 UITableView，加在里面会随滚动漂移）
    UIView *host = vc.view.superview ?: vc.view;
    [host addSubview:bar];

    // 顶栏固定在 vc.view 顶部，不随 tableView 滚动；只需把内容下推到顶栏下方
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
