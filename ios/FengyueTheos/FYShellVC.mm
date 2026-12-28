#import "FYShellVC.h"
#import <QuartzCore/QuartzCore.h>
#import "FYTheme.h"
#import "FYTopBarView.h"

// 手绘 Lucide 风格线框图标（对齐 fqapp minimal dock：house / clapperboard / library / user）
@interface FYDockIconView : UIView
{
    NSInteger _kind;
    BOOL _on;
}
- (id)initWithKind:(NSInteger)kind;
- (void)setSelectedIcon:(BOOL)on;
@end
@implementation FYDockIconView
- (id)initWithKind:(NSInteger)kind
{
    self = [super initWithFrame:CGRectMake(0, 0, 22, 22)];
    if (self) { _kind = kind; self.backgroundColor = [UIColor clearColor]; }
    return self;
}
- (void)setSelectedIcon:(BOOL)on
{
    _on = on;
    [self setNeedsDisplay];
}
- (void)drawRect:(CGRect)r
{
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGContextSetLineWidth(c, 1.7);
    CGContextSetLineCap(c, kCGLineCapRound);
    CGContextSetLineJoin(c, kCGLineJoinRound);
    UIColor *col = _on ? [FYTheme accent] : [FYTheme inkSub];
    CGContextSetStrokeColorWithColor(c, [col CGColor]);
    if (_kind == 0) {
        CGContextMoveToPoint(c, 3, 11); CGContextAddLineToPoint(c, 11, 4); CGContextAddLineToPoint(c, 19, 11);
        CGContextStrokePath(c);
        CGContextMoveToPoint(c, 5.5, 9.5); CGContextAddLineToPoint(c, 5.5, 18.5);
        CGContextAddLineToPoint(c, 16.5, 18.5); CGContextAddLineToPoint(c, 16.5, 9.5);
        CGContextStrokePath(c);
        CGContextStrokeRect(c, CGRectMake(9, 13, 4, 5.5));
    } else if (_kind == 1) {
        CGContextStrokeRect(c, CGRectMake(3, 8, 16, 12));
        CGContextMoveToPoint(c, 3, 8); CGContextAddLineToPoint(c, 19, 5.5); CGContextAddLineToPoint(c, 18, 3); CGContextAddLineToPoint(c, 2, 5.5); CGContextClosePath(c);
        CGContextStrokePath(c);
        CGContextMoveToPoint(c, 7, 7); CGContextAddLineToPoint(c, 9, 3.5);
        CGContextMoveToPoint(c, 12, 6.5); CGContextAddLineToPoint(c, 14, 3);
        CGContextStrokePath(c);
    } else if (_kind == 2) {
        CGContextStrokeRect(c, CGRectMake(3, 4, 4.5, 15));
        CGContextStrokeRect(c, CGRectMake(8.8, 4, 4.5, 15));
        CGContextMoveToPoint(c, 16, 5); CGContextAddLineToPoint(c, 19, 5.5); CGContextAddLineToPoint(c, 18, 19); CGContextAddLineToPoint(c, 15, 18.5);
        CGContextClosePath(c); CGContextStrokePath(c);
    } else {
        CGContextStrokeEllipseInRect(c, CGRectMake(3, 3, 16, 16));
        CGContextStrokeEllipseInRect(c, CGRectMake(8, 6.5, 6, 6));
        CGContextMoveToPoint(c, 6.5, 18); CGContextAddArc(c, 11, 18, 4.5, M_PI, 0, 0);
        CGContextStrokePath(c);
    }
}
@end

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
    self.view.tag = 8898;
    CGFloat vw = self.view.bounds.size.width;
    CGFloat vh = self.view.bounds.size.height;

    // 贴底手绘 dock（对齐 fqapp MinimalShellDock：顶部细线 + 图标/文字上下排，不浮空）
    CGFloat dockH = 52;
    _dock = [[UIView alloc] initWithFrame:CGRectMake(0, vh - dockH, vw, dockH)];
    _dock.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    _dock.backgroundColor = [FYTheme surface];
    UIView *topLine = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, vw, 1)] autorelease];
    topLine.backgroundColor = [FYTheme line];
    topLine.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [_dock addSubview:topLine];

    NSInteger n = _vcs.count;
    CGFloat iw = _dock.bounds.size.width / n;
    _pill = [[UIView alloc] initWithFrame:CGRectMake(0, dockH - 2, iw, 2)];
    _pill.backgroundColor = [FYTheme accent];
    [_dock addSubview:_pill];

    for (int i = 0; i < (int)n; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(i * iw, 0, iw, dockH);
        b.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        b.tag = i;
        [b setTitle:[_titles objectAtIndex:i] forState:UIControlStateNormal];
        [b setTitleColor:[FYTheme inkSub] forState:UIControlStateNormal];
        [b setTitleColor:[FYTheme accent] forState:UIControlStateSelected];
        b.titleLabel.font = [UIFont systemFontOfSize:11];
        // 整块矩形热区 + 手绘线框图标不拦截触摸（图标在上、文字在下）
        b.backgroundColor = [UIColor clearColor];
        FYDockIconView *ico = [[[FYDockIconView alloc] initWithKind:i] autorelease];
        ico.frame = CGRectMake(iw / 2 - 11, 5, 22, 22);
        ico.tag = 99;
        ico.userInteractionEnabled = NO;
        [b addSubview:ico];
        [b setTitleEdgeInsets:UIEdgeInsetsMake(13, 0, 0, 0)];
        [b addTarget:self action:@selector(tapTab:) forControlEvents:UIControlEventTouchUpInside];
        [_dock addSubview:b];
        [_items addObject:b];
    }

    [self.view addSubview:_dock];
    [self selectTab:0];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(goHomeTab)
                                                 name:@"FYGoHomeTab" object:nil];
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
        UINavigationController *v = [_vcs objectAtIndex:i];
        if (i == index) {
            if (v.view.superview != self.view) {
                v.view.frame = CGRectMake(0, 0, self.view.bounds.size.width,
                                          self.view.bounds.size.height - 52);
                v.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                [self.view insertSubview:v.view belowSubview:_dock];
            }
            v.view.hidden = NO;
            v.view.frame = CGRectMake(0, 0, self.view.bounds.size.width,
                                      self.view.bounds.size.height - ([self immersiveFor:[v topViewController]] ? 0 : 52));
            _dock.hidden = [self immersiveFor:[v topViewController]];
            [v.view setNeedsLayout];
            [FYTopBarView installOn:[v topViewController]];
            // Tab 切换淡入过渡（对齐 fqapp，省电模式关闭动画）
            if ([FYTheme animationsEnabled]) {
                v.view.alpha = 0.25;
                [UIView beginAnimations:nil context:nil];
                [UIView setAnimationDuration:[FYTheme transitionDuration]];
                [UIView setAnimationCurve:UIViewAnimationCurveEaseOut];
                v.view.alpha = 1.0;
                [UIView commitAnimations];
            } else {
                v.view.alpha = 1.0;
            }
        } else if (v.view.superview == self.view) {
            v.view.hidden = YES;
        }
    }
    // 胶囊滑动（弹簧观感）
    CGFloat iw = _dock.bounds.size.width / _vcs.count;
    [UIView beginAnimations:nil context:nil];
    [UIView setAnimationDuration:0.22];
    [UIView setAnimationCurve:UIViewAnimationCurveEaseOut];
    _pill.frame = CGRectMake(index * iw, _dock.bounds.size.height - 2, iw, 2);
    [UIView commitAnimations];
    for (int i = 0; i < (int)_items.count; i++) {
        UIButton *b = [_items objectAtIndex:i];
        [b setSelected:(i == index)];
        b.backgroundColor = (i == index) ? [UIColor colorWithRed:1 green:.404 blue:.145 alpha:.07] : [UIColor clearColor];
        FYDockIconView *ico = (FYDockIconView *)[b viewWithTag:99];
        if ([ico isKindOfClass:[FYDockIconView class]]) [ico setSelectedIcon:(i == index)];
    }
}

- (BOOL)immersiveFor:(UIViewController *)vc
{
    NSString *cn = NSStringFromClass([vc class]);
    return [cn isEqualToString:@"FYReaderVC"] || [cn isEqualToString:@"FYComicReaderVC"] ||
           [cn isEqualToString:@"FYDramaVC"] || [cn isEqualToString:@"FYAIVC"];
}

// push/pop 过渡开始前就同步顶栏与底栏，避免动画期间出现空白或短暂重合
- (void)syncShellFor:(UINavigationController *)nc viewController:(UIViewController *)vc
{
    [FYTopBarView installOn:vc];
    BOOL full = [self immersiveFor:vc];
    _dock.hidden = full;
    nc.view.frame = CGRectMake(0, 0, self.view.bounds.size.width,
                               self.view.bounds.size.height - (full ? 0 : 52));
}
- (void)navigationController:(UINavigationController *)nc willShowViewController:(UIViewController *)vc animated:(BOOL)animated
{
    [self syncShellFor:nc viewController:vc];
}
- (void)navigationController:(UINavigationController *)nc didShowViewController:(UIViewController *)vc animated:(BOOL)animated
{
    [self syncShellFor:nc viewController:vc];
}

- (void)goHomeTab { [self selectTab:0]; }
- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_vcs release]; [_titles release]; [_dock release]; [_pill release]; [_items release];
    [_lastTapTime release];
    [super dealloc];
}
@end
