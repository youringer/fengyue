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
    if (!vc || !vc.isViewLoaded) return;
    UIView *host = [self shellHostFor:vc];
    if (!host) host = vc.view;
    vc.navigationController.navigationBarHidden = YES;
    UIView *ncv = vc.navigationController.view;
    BOOL aboveNav = (ncv && ncv.superview == host);
    NSString *cn = NSStringFromClass([vc class]);
    BOOL profile = [cn isEqualToString:@"FYProfileVC"];

    // 状态栏底色 0..20：与顶栏同色，避免视觉断层；「我的」页与头部卡片同色
    UIView *sbg = (UIView *)[host viewWithTag:kFYStatusBgTag];
    if (!sbg) {
        sbg = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, host.bounds.size.width, 20)] autorelease];
        sbg.tag = kFYStatusBgTag;
        sbg.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        if (aboveNav) [host insertSubview:sbg aboveSubview:ncv];
        else [host insertSubview:sbg atIndex:0];
    }
    sbg.backgroundColor = profile ? [FYTheme accent] : [FYTheme surface];
    BOOL immersive = [cn isEqualToString:@"FYReaderVC"] ||
                     [cn isEqualToString:@"FYComicReaderVC"] ||
                     [cn isEqualToString:@"FYDramaVC"] ||
                     [cn isEqualToString:@"FYAIVC"];
    sbg.hidden = immersive || [cn isEqualToString:@"FYBookStoreVC"];

    // 通用顶栏 20..64，只服务需要「返回 + 标题」的二级页面
    // 主 Tab 页（书城/我的/短剧）与自带独立导航的页各自精确绘制顶部，不套通用顶栏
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
    [host bringSubviewToFront:sbg];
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
                      [cn isEqualToString:@"FYProfileVC"];
    self.hidden = standalone;
    self.userInteractionEnabled = !standalone;
    for (UIView *v in [self.subviews copy]) [v removeFromSuperview];

    if ([vc respondsToSelector:@selector(tableView)]) {
        UITableView *tv = [vc performSelector:@selector(tableView)];
        if (tv) {
            UIEdgeInsets in = tv.contentInset;
            if (standalone) {
                // 独立固定头的页面各自精确设置 inset，只保证不小于固定头高度，绝不覆盖为 20
                CGFloat minTop = [cn isEqualToString:@"FYBookStoreVC"] ? 104 :
                                 ([cn isEqualToString:@"FYComicVC"] ? 72 :
                                  ([cn isEqualToString:@"FYSearchVC"] ? 64 : 20));
                if (in.top < minTop) {
                    in.top = minTop;
                    tv.contentInset = in;
                }
            } else {
                in.top = 64;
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
        CGFloat lx = canBack ? 72 : 152;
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
