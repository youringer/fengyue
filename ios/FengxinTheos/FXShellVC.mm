#import "FXShellVC.h"
#import <QuartzCore/QuartzCore.h>
#import "FYTheme.h"
#import "FYIconView.h"
#import "FXTopBarView.h"

@implementation FXShellVC
{
    NSArray *_vcs;
    NSArray *_titles;
    NSInteger _sel;
    UIView *_dock;
    UIView *_pill;
    NSMutableArray *_items;
}

- (id)initWithControllers:(NSArray *)controllers titles:(NSArray *)titles
{
    self = [super init];
    if (self) {
        _vcs = [controllers copy];
        _titles = [titles copy];
        _sel = -1;
        _items = [[NSMutableArray alloc] init];
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [FYTheme canvas];
    self.view.tag = 7799;
    CGFloat vw = self.view.bounds.size.width, vh = self.view.bounds.size.height;
    CGFloat dockH = 52;
    _dock = [[UIView alloc] initWithFrame:CGRectMake(0, vh - dockH, vw, dockH)];
    _dock.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    _dock.backgroundColor = [FYTheme surface];
    UIView *tl = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, vw, 1)] autorelease];
    tl.backgroundColor = [FYTheme line];
    tl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [_dock addSubview:tl];

    NSInteger n = _vcs.count;
    CGFloat iw = vw / n;
    _pill = [[UIView alloc] initWithFrame:CGRectMake(0, dockH - 2, iw, 2)];
    _pill.backgroundColor = [FYTheme accent];
    [_dock addSubview:_pill];

    FYIconKind kinds[] = {FYIconComment, FYIconUser, FYIconSettings};
    for (int i = 0; i < n; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(i * iw, 0, iw, dockH);
        b.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        b.tag = i;
        [b setTitle:[_titles objectAtIndex:i] forState:UIControlStateNormal];
        [b setTitleColor:[FYTheme inkSub] forState:UIControlStateNormal];
        [b setTitleColor:[FYTheme accent] forState:UIControlStateSelected];
        b.titleLabel.font = [UIFont systemFontOfSize:11];
        [b setTitleEdgeInsets:UIEdgeInsetsMake(13, 0, 0, 0)];
        [b addTarget:self action:@selector(tapTab:) forControlEvents:UIControlEventTouchUpInside];
        FYIconView *ico = [FYIconView icon:kinds[i % 3] tint:[FYTheme inkSub] frame:CGRectMake(iw / 2 - 11, 5, 22, 22)];
        ico.tag = 99;
        ico.userInteractionEnabled = NO;
        [b addSubview:ico];
        [_dock addSubview:b];
        [_items addObject:b];
    }
    [self.view addSubview:_dock];
    [self selectTab:0];
}

- (NSArray *)viewControllers { return [[_vcs copy] autorelease]; }

- (void)tapTab:(UIButton *)b
{
    NSInteger i = b.tag;
    if (i == _sel) {
        UINavigationController *nc = [_vcs objectAtIndex:i];
        [nc popToRootViewControllerAnimated:NO];
        UIViewController *root = [nc.viewControllers objectAtIndex:0];
        if ([root respondsToSelector:@selector(tableView)])
            [[root performSelector:@selector(tableView)] setContentOffset:CGPointZero animated:YES];
        return;
    }
    [self selectTab:i];
}

- (void)selectTab:(NSInteger)index
{
    if (index < 0 || index >= (NSInteger)_vcs.count) return;
    _sel = index;
    for (int i = 0; i < (int)_vcs.count; i++) {
        UINavigationController *v = [_vcs objectAtIndex:i];
        if (i == index) {
            if (v.view.superview != self.view) {
                v.view.frame = CGRectMake(0, 0, self.view.bounds.size.width,
                                          self.view.bounds.size.height - 52);
                v.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                [self.view insertSubview:v.view belowSubview:_dock];
            }
            v.view.hidden = NO;
            [v.view setNeedsLayout];
            [FXTopBarView installOn:[v topViewController]];
            if ([FYTheme animationsEnabled]) {
                v.view.alpha = 0.25;
                [UIView beginAnimations:nil context:nil];
                [UIView setAnimationDuration:[FYTheme transitionDuration]];
                [UIView setAnimationCurve:UIViewAnimationCurveEaseOut];
                v.view.alpha = 1.0;
                [UIView commitAnimations];
            } else v.view.alpha = 1.0;
        } else if (v.view.superview == self.view) {
            v.view.hidden = YES;
        }
    }
    CGFloat iw = _dock.bounds.size.width / _vcs.count;
    [UIView beginAnimations:nil context:nil];
    [UIView setAnimationDuration:0.2];
    _pill.frame = CGRectMake(index * iw, _dock.bounds.size.height - 2, iw, 2);
    [UIView commitAnimations];
    for (int i = 0; i < (int)_items.count; i++) {
        UIButton *b = [_items objectAtIndex:i];
        [b setSelected:(i == index)];
        b.backgroundColor = (i == index) ? [UIColor colorWithRed:1 green:.404 blue:.145 alpha:.07] : [UIColor clearColor];
        FYIconView *ico = (FYIconView *)[b viewWithTag:99];
        if ([ico isKindOfClass:[FYIconView class]])
            [ico setTint:(i == index ? [FYTheme accent] : [FYTheme inkSub])];
    }
}

// 坐标系归一（iOS7+）：壳层钉到状态栏下方 20pt 并占满其余高度，避免底部 dock 被裁
- (void)pinBelowStatusBar
{
    if ([[[UIDevice currentDevice] systemVersion] floatValue] < 7.0) return;
    UIView *sv = self.view.superview;
    if (!sv) return;
    CGRect b = sv.bounds;
    if (b.size.height < 20) return;
    CGRect f = self.view.frame;
    if (fabs(f.origin.y - 20.0) > 0.5 || fabs(f.size.height - (b.size.height - 20.0)) > 0.5) {
        f.origin.y = 20.0;
        f.size.height = b.size.height - 20.0;
        self.view.frame = f;
    }
}
- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    [self pinBelowStatusBar];
    _dock.frame = CGRectMake(0, self.view.bounds.size.height - 52, self.view.bounds.size.width, 52);
}

- (void)navigationController:(UINavigationController *)nc willShowViewController:(UIViewController *)vc animated:(BOOL)animated
{
    [FXTopBarView installOn:vc];
    nc.view.frame = CGRectMake(0, 0, self.view.bounds.size.width, self.view.bounds.size.height - 52);
}
- (void)navigationController:(UINavigationController *)nc didShowViewController:(UIViewController *)vc animated:(BOOL)animated
{
    [FXTopBarView installOn:vc];
}
- (void)dealloc
{
    [_vcs release]; [_titles release]; [_dock release]; [_pill release]; [_items release];
    [super dealloc];
}
@end
