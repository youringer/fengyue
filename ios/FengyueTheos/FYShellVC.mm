#import "FYShellVC.h"
#import <QuartzCore/QuartzCore.h>
#import "FYTheme.h"
#import "FYTopBarView.h"

@implementation FYShellVC
{
    NSArray *_vcs;          // 4 个 UINavigationController
    NSArray *_titles;
    NSInteger _sel;
    UIView *_dock;          // 悬浮圆角底栏（手绘）
    UIView *_pill;          // 滑动高亮胶囊
    NSMutableArray *_items; // 4 个自定义 tab 按钮
    NSInteger _lastTapTab;
    NSDate *_lastTapTime;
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
    CGFloat vw = self.view.bounds.size.width;
    CGFloat vh = self.view.bounds.size.height;

    // 手绘悬浮 dock：距底 8px，左右 10px，高 54px，圆角 16
    CGFloat dockH = 54, margin = 10, bottom = 8;
    _dock = [[UIView alloc] initWithFrame:CGRectMake(margin, vh - dockH - bottom, vw - margin * 2, dockH)];
    _dock.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    _dock.backgroundColor = [FYTheme surface];
    _dock.layer.cornerRadius = 16;
    _dock.layer.borderWidth = 1;
    _dock.layer.borderColor = [[FYTheme line] CGColor];
    // iOS6 阴影用 layer（不依赖离屏渲染）
    _dock.layer.shadowColor = [[UIColor colorWithWhite:0 alpha:.18] CGColor];
    _dock.layer.shadowOffset = CGSizeMake(0, 2);
    _dock.layer.shadowOpacity = 1;
    _dock.layer.shadowRadius = 6;

    NSInteger n = _vcs.count;
    CGFloat iw = _dock.bounds.size.width / n;
    // 高亮胶囊（滑到选中项）
    _pill = [[UIView alloc] initWithFrame:CGRectMake(3, 4, iw - 6, dockH - 8)];
    _pill.backgroundColor = [FYTheme accent];
    _pill.layer.cornerRadius = 12;
    [_dock addSubview:_pill];

    for (int i = 0; i < (int)n; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(i * iw, 0, iw, dockH);
        b.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        b.titleLabel.font = [UIFont boldSystemFontOfSize:14];
        b.tag = i;
        [b setTitle:[_titles objectAtIndex:i] forState:UIControlStateNormal];
        [b setTitleColor:[FYTheme ink] forState:UIControlStateNormal];
        [b setTitleColor:[UIColor whiteColor] forState:UIControlStateSelected];
        [b addTarget:self action:@selector(tapTab:) forControlEvents:UIControlEventTouchUpInside];
        [_dock addSubview:b];
        [_items addObject:b];
    }

    [self.view addSubview:_dock];
    [self selectTab:0];
}

- (void)tapTab:(UIButton *)b
{
    NSInteger i = b.tag;
    // 重复点当前 tab 回顶部（对齐 fqapp 800ms 防抖）
    if (i == _sel) {
        NSDate *now = [NSDate date];
        if (!_lastTapTime || [now timeIntervalSinceDate:_lastTapTime] > 0.8) {
            _lastTapTime = [now retain];
            UINavigationController *nc = [_vcs objectAtIndex:i];
            if ([nc respondsToSelector:@selector(popToRootViewControllerAnimated:)])
                [nc popToRootViewControllerAnimated:YES];
            UIViewController *root = [nc.viewControllers objectAtIndex:0];
            if ([root respondsToSelector:@selector(tableView)]) {
                UITableView *tv = [root performSelector:@selector(tableView)];
                [tv setContentOffset:CGPointZero animated:YES];
            }
        }
        return;
    }
    [self selectTab:i];
}

- (void)selectTab:(NSInteger)index
{
    if (index < 0 || index >= (NSInteger)_vcs.count) return;
    _sel = index;
    UIViewController *vc = [_vcs objectAtIndex:index];
    // 只挂载当前 tab，避免 4 个页面同时占内存
    for (int i = 0; i < (int)_vcs.count; i++) {
        UIViewController *v = [_vcs objectAtIndex:i];
        if (i == index) {
            if (v.view.superview != self.view) {
                v.view.frame = CGRectMake(0, 0, self.view.bounds.size.width,
                                          self.view.bounds.size.height - 62);
                v.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                [self.view insertSubview:v.view belowSubview:_dock];
            }
        } else if (v.view.superview == self.view) {
            [v.view removeFromSuperview];
        }
    }
    // 胶囊滑动（弹簧观感）
    CGFloat iw = _dock.bounds.size.width / _vcs.count;
    [UIView beginAnimations:nil context:nil];
    [UIView setAnimationDuration:0.22];
    [UIView setAnimationCurve:UIViewAnimationCurveEaseOut];
    _pill.frame = CGRectMake(index * iw + 3, 4, iw - 6, _dock.bounds.size.height - 8);
    [UIView commitAnimations];
    for (int i = 0; i < (int)_items.count; i++) {
        [[_items objectAtIndex:i] setSelected:(i == index)];
    }
}

// push/pop 后自动给页面装手绘顶栏
- (void)navigationController:(UINavigationController *)nc didShowViewController:(UIViewController *)vc animated:(BOOL)animated
{
    [FYTopBarView installOn:vc];
}

- (void)dealloc
{
    [_vcs release]; [_titles release]; [_dock release]; [_pill release]; [_items release];
    [_lastTapTime release];
    [super dealloc];
}
@end
