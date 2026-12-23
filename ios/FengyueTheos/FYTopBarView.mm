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
    // 短剧页自带沉浸式顶栏，不覆盖
    if ([NSStringFromClass([vc class]) isEqualToString:@"FYDramaVC"]) return;

    vc.navigationController.navigationBarHidden = YES;
    CGFloat vw = vc.view.bounds.size.width;
    FYTopBarView *bar = [[[FYTopBarView alloc] initWithFrame:CGRectMake(0, 0, vw, 44)] autorelease];
    bar->_owner = vc;
    bar.tag = kFYTopBarTag;
    bar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    bar.backgroundColor = [FYTheme canvas];

    // 底部 1px 分隔线（手绘，无系统阴影）
    UIView *line = [[[UIView alloc] initWithFrame:CGRectMake(0, 43, vw, 1)] autorelease];
    line.backgroundColor = [FYTheme line];
    line.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [bar addSubview:line];

    BOOL canBack = vc.navigationController.viewControllers.count > 1;
    if (canBack) {
        UIButton *back = [UIButton buttonWithType:UIButtonTypeCustom];
        back.frame = CGRectMake(6, 6, 68, 32);
        [back setTitle:@"‹ 返回" forState:UIControlStateNormal];
        back.titleLabel.font = [UIFont systemFontOfSize:15];
        [back setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
        [back addTarget:bar action:@selector(goBack) forControlEvents:UIControlEventTouchUpInside];
        [bar addSubview:back];
    } else {
        UILabel *logo = [[[UILabel alloc] initWithFrame:CGRectMake(12, 8, 100, 28)] autorelease];
        logo.text = @"枫阅";
        logo.font = [UIFont boldSystemFontOfSize:18];
        logo.textColor = [FYTheme accent];
        logo.backgroundColor = [UIColor clearColor];
        [bar addSubview:logo];
    }
    // 标题（居中，避免与左侧按钮重叠）
    if (vc.title.length && canBack) {
        UILabel *t = [[[UILabel alloc] initWithFrame:CGRectMake(80, 8, vw - 160, 28)] autorelease];
        t.text = vc.title;
        t.font = [UIFont boldSystemFontOfSize:16];
        t.textColor = [FYTheme ink];
        t.textAlignment = NSTextAlignmentCenter;
        t.backgroundColor = [UIColor clearColor];
        [bar addSubview:t];
    }
    [vc.view addSubview:bar];

    // 让 tableView 内容从顶栏下方开始，并用 KVO 固定顶栏位置（滚动不跟着走）
    if ([vc respondsToSelector:@selector(tableView)]) {
        UITableView *tv = [vc performSelector:@selector(tableView)];
        UIEdgeInsets in = tv.contentInset;
        if (in.top < 44) {
            in.top = 44;
            tv.contentInset = in;
        }
        bar->_observed = tv;
        [tv addObserver:bar forKeyPath:@"contentOffset" options:NSKeyValueObservingOptionNew context:NULL];
    }
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context
{
    if ([keyPath isEqualToString:@"contentOffset"] && _observed) {
        // 顶栏始终贴合可视区域顶部
        CGRect f = self.frame;
        f.origin.y = _observed.contentOffset.y;
        self.frame = f;
    }
}

- (void)goBack
{
    [_owner.navigationController popViewControllerAnimated:YES];
}

- (void)dealloc
{
    if (_observed) [_observed removeObserver:self forKeyPath:@"contentOffset"];
    _owner = nil; _observed = nil;
    [super dealloc];
}
@end
