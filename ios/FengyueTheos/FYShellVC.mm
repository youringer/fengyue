#import "FYShellVC.h"
#import <QuartzCore/QuartzCore.h>
#import "FYTheme.h"
#import "FYTopBarView.h"
#import "FYMorePages.h"
#import "FYViewControllers.h"

#define FY_RAIL_W 88.0
#define FY_CONTENT_MAX_W 720.0

// 手绘 Lucide 风格线框图标（对齐 fqapp minimal dock / desktop NavigationRail）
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
    CGContextSaveGState(c);
    CGContextScaleCTM(c, r.size.width / 24.0, r.size.height / 24.0);
    CGContextSetLineWidth(c, _on ? 2.0 : 1.7);
    CGContextSetLineCap(c, kCGLineCapRound);
    CGContextSetLineJoin(c, kCGLineJoinRound);
    UIColor *col = _on ? [FYTheme accent] : [FYTheme inkSub];
    CGContextSetStrokeColorWithColor(c, [col CGColor]);
    CGContextSetFillColorWithColor(c, [col CGColor]);
    if (_kind == 0) {
        // 书城：摊开的书（此前误画成房子）
        CGContextMoveToPoint(c, 12, 6.5);
        CGContextAddCurveToPoint(c, 9.5, 5, 5.5, 5, 3.5, 6);
        CGContextAddLineToPoint(c, 3.5, 18.5);
        CGContextAddCurveToPoint(c, 5.5, 17.5, 9.5, 17.5, 12, 19);
        CGContextAddCurveToPoint(c, 14.5, 17.5, 18.5, 17.5, 20.5, 18.5);
        CGContextAddLineToPoint(c, 20.5, 6);
        CGContextAddCurveToPoint(c, 18.5, 5, 14.5, 5, 12, 6.5);
        CGContextStrokePath(c);
        CGContextMoveToPoint(c, 12, 6.5);
        CGContextAddLineToPoint(c, 12, 19);
        CGContextStrokePath(c);
    } else if (_kind == 1) {
        // 短剧：胶片播放框 + 播放三角
        CGContextStrokeRect(c, CGRectMake(3, 5, 18, 14));
        CGContextMoveToPoint(c, 10, 8.8);
        CGContextAddLineToPoint(c, 15.5, 12);
        CGContextAddLineToPoint(c, 10, 15.2);
        CGContextClosePath(c);
        CGContextFillPath(c);
    } else if (_kind == 2) {
        // 书架：三本书竖排
        CGContextStrokeRect(c, CGRectMake(3.5, 4, 4.2, 16));
        CGContextStrokeRect(c, CGRectMake(9.4, 4, 4.2, 16));
        CGContextMoveToPoint(c, 16.2, 5.2);
        CGContextAddLineToPoint(c, 20, 4.4);
        CGContextAddLineToPoint(c, 21, 18.2);
        CGContextAddLineToPoint(c, 17.3, 19);
        CGContextAddLineToPoint(c, 16.2, 5.2);
        CGContextStrokePath(c);
    } else {
        CGContextStrokeEllipseInRect(c, CGRectMake(5.5, 3.5, 12, 12));
        CGContextMoveToPoint(c, 3.2, 20);
        CGContextAddCurveToPoint(c, 3.2, 16, 19.8, 16, 19.8, 20);
        CGContextStrokePath(c);
    }
    CGContextRestoreGState(c);
    (void)r;
}
@end

@implementation FYShellVC
{
    NSArray *_vcs;          // 4 个 UINavigationController
    NSArray *_titles;
    NSInteger _sel;
    UIView *_dock;          // 手机端底部 dock
    UIView *_pill;
    NSMutableArray *_items; // 4 个自定义 tab 按钮
    NSInteger _lastTapTab;
    NSDate *_lastTapTime;
    UIView *_rail;          // iPad 桌面版左侧 NavigationRail（参考 fqapp DesktopAppFrame）
    NSMutableArray *_railItems;
    UIView *_railPill;
}

+ (BOOL)isPadLayout
{
    return UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad;
}

- (id)initWithControllers:(NSArray *)controllers titles:(NSArray *)titles
{
    self = [super init];
    if (self) {
        _vcs = [controllers copy];
        _titles = [titles copy];
        _sel = -1;
        _items = [[NSMutableArray alloc] init];
        _railItems = [[NSMutableArray alloc] init];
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

    // 贴底手绘 dock（手机端：对齐 fqapp MinimalShellDock）
    CGFloat dockH = 52;
    _dock = [[UIView alloc] initWithFrame:CGRectMake(0, vh - dockH, vw, dockH)];
    _dock.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    _dock.backgroundColor = [FYTheme surface];
    UIView *topLine = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, vw, 1)] autorelease];
    topLine.backgroundColor = [FYTheme line];
    topLine.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [_dock addSubview:topLine];

    NSInteger n = _vcs.count;
    CGFloat iw = vw / n;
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

    // iPad：左侧 NavigationRail（logo + 四个导航项 + 底部设置，对齐 fqapp desktop_app_frame）
    _rail = [[UIView alloc] initWithFrame:CGRectMake(0, 0, FY_RAIL_W, vh)];
    _rail.autoresizingMask = UIViewAutoresizingFlexibleHeight;
    _rail.backgroundColor = [FYTheme surface];
    UIView *railLine = [[[UIView alloc] initWithFrame:CGRectMake(FY_RAIL_W - 1, 0, 1, vh)] autorelease];
    railLine.autoresizingMask = UIViewAutoresizingFlexibleHeight;
    railLine.backgroundColor = [FYTheme line];
    [_rail addSubview:railLine];

    UIView *logoPlate = [[[UIView alloc] initWithFrame:CGRectMake((FY_RAIL_W - 44) / 2, 16, 44, 44)] autorelease];
    logoPlate.backgroundColor = [FYTheme accent];
    logoPlate.layer.cornerRadius = 8;
    UILabel *logoL = [[[UILabel alloc] initWithFrame:logoPlate.bounds] autorelease];
    logoL.text = @"枫";
    logoL.font = [UIFont boldSystemFontOfSize:22];
    logoL.textColor = [UIColor whiteColor];
    logoL.textAlignment = NSTextAlignmentCenter;
    logoL.backgroundColor = [UIColor clearColor];
    [logoPlate addSubview:logoL];
    [_rail addSubview:logoPlate];

    _railPill = [[UIView alloc] initWithFrame:CGRectMake(0, 90, 3, 44)];
    _railPill.backgroundColor = [FYTheme accent];
    _railPill.hidden = YES;
    [_rail addSubview:_railPill];

    for (int i = 0; i < (int)n; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(0, 90 + i * 72, FY_RAIL_W, 72);
        b.autoresizingMask = UIViewAutoresizingFlexibleTopMargin;
        b.tag = i;
        [b setTitle:[_titles objectAtIndex:i] forState:UIControlStateNormal];
        [b setTitleColor:[FYTheme inkSub] forState:UIControlStateNormal];
        [b setTitleColor:[FYTheme accent] forState:UIControlStateSelected];
        b.titleLabel.font = [UIFont systemFontOfSize:11];
        FYDockIconView *ico = [[[FYDockIconView alloc] initWithKind:i] autorelease];
        ico.frame = CGRectMake((FY_RAIL_W - 22) / 2, 12, 22, 22);
        ico.tag = 99;
        ico.userInteractionEnabled = NO;
        [b addSubview:ico];
        [b setTitleEdgeInsets:UIEdgeInsetsMake(34, 0, 0, 0)];
        [b addTarget:self action:@selector(tapTab:) forControlEvents:UIControlEventTouchUpInside];
        [_rail addSubview:b];
        [_railItems addObject:b];
    }

    UIButton *settingB = [UIButton buttonWithType:UIButtonTypeCustom];
    settingB.frame = CGRectMake(0, vh - 72, FY_RAIL_W, 60);
    settingB.autoresizingMask = UIViewAutoresizingFlexibleTopMargin;
    [settingB setTitle:@"设置" forState:UIControlStateNormal];
    [settingB setTitleColor:[FYTheme inkSub] forState:UIControlStateNormal];
    settingB.titleLabel.font = [UIFont systemFontOfSize:11];
    FYDockIconView *setIco = [[[FYDockIconView alloc] initWithKind:3] autorelease];
    setIco.frame = CGRectMake((FY_RAIL_W - 22) / 2, 4, 22, 22);
    setIco.userInteractionEnabled = NO;
    [settingB addSubview:setIco];
    [settingB setTitleEdgeInsets:UIEdgeInsetsMake(30, 0, 0, 0)];
    [settingB addTarget:self action:@selector(openPadSettings) forControlEvents:UIControlEventTouchUpInside];
    [_rail addSubview:settingB];

    _rail.hidden = ![FYShellVC isPadLayout];
    [self.view addSubview:_rail];
    [self selectTab:0];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(goHomeTab)
                                                 name:@"FYGoHomeTab" object:nil];
}

// iPad：内容区居中最大宽度，避免 768/1024 宽屏把手机排版拉伸
- (CGRect)contentFrameForImmersive:(BOOL)full
{
    BOOL pad = [FYShellVC isPadLayout];
    CGFloat vw = self.view.bounds.size.width;
    CGFloat vh = self.view.bounds.size.height;
    CGFloat rail = pad ? FY_RAIL_W : 0;
    CGFloat avail = vw - rail;
    CGFloat cw = pad ? MIN(avail - 48, FY_CONTENT_MAX_W) : avail;
    if (cw < 240) cw = avail;
    CGFloat cx = rail + (avail - cw) / 2;
    CGFloat ch = (pad || full) ? vh : vh - 52;
    return CGRectMake(cx, 0, cw, ch);
}

// 坐标系归一（iOS7+）：壳层钉到状态栏下方 20pt 并占满其余高度，
// 让全站页面在 iOS6 / iOS7+ 共用「y=0 即内容区顶部」的布局约定，底部 dock 不再被裁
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
    BOOL pad = [FYShellVC isPadLayout];
    CGFloat vw = self.view.bounds.size.width, vh = self.view.bounds.size.height;
    _dock.frame = CGRectMake(0, vh - 52, vw, 52);
    _rail.frame = CGRectMake(0, 0, FY_RAIL_W, vh);
    _rail.hidden = !pad;
    _dock.hidden = pad || [self immersiveFor:[(UINavigationController *)[_vcs objectAtIndex:MAX(0, _sel)] topViewController]];
    if (_sel >= 0 && _sel < (NSInteger)_vcs.count) {
        UINavigationController *nc = [_vcs objectAtIndex:_sel];
        UIViewController *top = [nc topViewController];
        nc.view.frame = [self contentFrameForImmersive:[self immersiveFor:top]];
        [FYTopBarView installOn:top];
        FYHideFixedHeadsNotOwnedBy(nc, top);
    }
    [self layoutTabIndicators];
}

- (void)layoutTabIndicators
{
    BOOL pad = [FYShellVC isPadLayout];
    NSInteger n = MAX(1, _vcs.count);
    CGFloat iw = _dock.bounds.size.width / n;
    _pill.frame = CGRectMake(_sel * iw, _dock.bounds.size.height - 2, iw, 2);
    _railPill.hidden = !pad;
    _railPill.frame = CGRectMake(0, 90 + _sel * 72 + 14, 3, 44);
    for (int i = 0; i < (int)_items.count; i++) {
        UIButton *b = [_items objectAtIndex:i];
        b.frame = CGRectMake(i * iw, 0, iw, 52);
        FYDockIconView *ico = (FYDockIconView *)[b viewWithTag:99];
        ico.frame = CGRectMake(iw / 2 - 11, 5, 22, 22);
    }
    for (int i = 0; i < (int)_railItems.count; i++) {
        UIButton *b = [_railItems objectAtIndex:i];
        b.frame = CGRectMake(0, 90 + i * 72, FY_RAIL_W, 72);
    }
}

- (void)openPadSettings
{
    UINavigationController *nc = _sel >= 0 && _sel < (NSInteger)_vcs.count ? [_vcs objectAtIndex:_sel] : nil;
    if (!nc) return;
    FYSettingsVC *sv = [[FYSettingsVC alloc] init];
    [nc pushViewController:sv animated:YES];
    [sv release];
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
                [nc popToRootViewControllerAnimated:NO];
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

- (void)animateIcon:(UIView *)ico selected:(BOOL)sel
{
    if (!ico) return;
    if (![FYTheme animationsEnabled]) {
        ico.transform = sel ? CGAffineTransformMakeScale(1.08, 1.08) : CGAffineTransformIdentity;
        return;
    }
    CAKeyframeAnimation *pop = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
    if (sel) {
        pop.values = [NSArray arrayWithObjects:
            [NSNumber numberWithFloat:1.0], [NSNumber numberWithFloat:1.28],
            [NSNumber numberWithFloat:0.94], [NSNumber numberWithFloat:1.12],
            [NSNumber numberWithFloat:1.06], nil];
        pop.duration = 0.42;
    } else {
        pop.values = [NSArray arrayWithObjects:
            [NSNumber numberWithFloat:1.06], [NSNumber numberWithFloat:0.92],
            [NSNumber numberWithFloat:1.0], nil];
        pop.duration = 0.24;
    }
    pop.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    pop.removedOnCompletion = NO;
    pop.fillMode = kCAFillModeForwards;
    [ico.layer addAnimation:pop forKey:@"fyDockPop"];
    ico.transform = sel ? CGAffineTransformMakeScale(1.06, 1.06) : CGAffineTransformIdentity;
}

- (void)selectTab:(NSInteger)index
{
    if (index < 0 || index >= (NSInteger)_vcs.count) return;
    NSInteger oldSel = _sel;
    BOOL slide = (oldSel >= 0 && oldSel != index && [FYTheme animationsEnabled]);
    _sel = index;
    BOOL pad = [FYShellVC isPadLayout];
    for (int i = 0; i < (int)_vcs.count; i++) {
        UINavigationController *v = [_vcs objectAtIndex:i];
        if (i == index) {
            BOOL full = [self immersiveFor:[v topViewController]];
            if (v.view.superview != self.view) {
                v.view.frame = [self contentFrameForImmersive:full];
                v.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                [self.view insertSubview:v.view belowSubview:_rail];
            }
            v.view.hidden = NO;
            v.view.frame = [self contentFrameForImmersive:full];
            _dock.hidden = pad || full;
            _rail.hidden = !pad;
            [v.view setNeedsLayout];
            UIViewController *top = [v topViewController];
            [FYTopBarView installOn:top];
            FYHideFixedHeadsNotOwnedBy(v, top);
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
    // 先算出指示条目标位置，再让旧位置缓动滑到新位置
    CGFloat iw = _dock.bounds.size.width / MAX(1, (int)_vcs.count);
    CGRect targetPill = CGRectMake(index * iw, _dock.bounds.size.height - 2, iw, 2);
    CGRect oldPill = CGRectMake((oldSel >= 0 ? oldSel : index) * iw, _dock.bounds.size.height - 2, iw, 2);
    CGRect targetRail = CGRectMake(0, 90 + index * 72 + 14, 3, 44);
    CGRect oldRail = CGRectMake(0, 90 + (oldSel >= 0 ? oldSel : index) * 72 + 14, 3, 44);
    [self layoutTabIndicators];
    if (slide) {
        _pill.frame = oldPill;
        _railPill.frame = oldRail;
        [UIView animateWithDuration:0.32 delay:0 options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            _pill.frame = targetPill;
            _railPill.frame = targetRail;
        } completion:nil];
    }
    for (int i = 0; i < (int)_items.count; i++) {
        UIButton *b = [_items objectAtIndex:i];
        BOOL on = (i == index);
        [b setSelected:on];
        UIColor *bg = on ? [UIColor colorWithRed:1 green:.404 blue:.145 alpha:.07] : [UIColor clearColor];
        [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
            b.backgroundColor = bg;
        } completion:nil];
        FYDockIconView *ico = (FYDockIconView *)[b viewWithTag:99];
        if ([ico isKindOfClass:[FYDockIconView class]]) {
            [ico setSelectedIcon:on];
            [self animateIcon:ico selected:on];
        }
        if (i < (int)_railItems.count) {
            UIButton *rb = [_railItems objectAtIndex:i];
            [rb setSelected:on];
            rb.backgroundColor = on ? [UIColor colorWithRed:1 green:.404 blue:.145 alpha:.09] : [UIColor clearColor];
            FYDockIconView *rico = (FYDockIconView *)[rb viewWithTag:99];
            if ([rico isKindOfClass:[FYDockIconView class]]) {
                [rico setSelectedIcon:on];
                [self animateIcon:rico selected:on];
            }
        }
    }
}

- (BOOL)immersiveFor:(UIViewController *)vc
{
    NSString *cn = NSStringFromClass([vc class]);
    return [cn isEqualToString:@"FYReaderVC"] || [cn isEqualToString:@"FYComicReaderVC"] ||
           [cn isEqualToString:@"FYDramaVC"] || [cn isEqualToString:@"FYAIVC"] ||
           [cn isEqualToString:@"FYAudioPlayerVC"];
}

// push/pop 过渡开始前就同步顶栏与底栏，避免动画期间出现空白或短暂重合
- (void)syncShellFor:(UINavigationController *)nc viewController:(UIViewController *)vc
{
    [FYTopBarView installOn:vc];
    // 固定头（书城搜索头+分类条 / 搜索头 / 书架头 / 继续阅读条）只属于各自根页面，
    // 切到其他页面时统一隐藏，根除「详情页/阅读页上面还压着书城顶栏」的双层顶栏
    FYHideFixedHeadsNotOwnedBy(nc, vc);
    BOOL full = [self immersiveFor:vc];
    BOOL pad = [FYShellVC isPadLayout];
    _dock.hidden = pad || full;
    _rail.hidden = !pad;
    nc.view.frame = [self contentFrameForImmersive:full];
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
    [_rail release]; [_railItems release]; [_railPill release];
    [_lastTapTime release];
    [super dealloc];
}
@end
