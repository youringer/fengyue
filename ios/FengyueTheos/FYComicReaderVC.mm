#import "FYComicReaderVC.h"
#import <QuartzCore/QuartzCore.h>
#import "FYDialog.h"
#import "FYIconView.h"
#import "FYNetwork.h"
#import "FYTheme.h"
#import "FYExtraPages.h"

@interface FYComicReaderVC () <FYChapterPanelDelegate>
@end

@implementation FYComicReaderVC
{
    NSString *_bid;
    NSArray *_chapters;
    NSInteger _idx;       // 当前已加载到哪一章
    UIScrollView *_scroll;
    UIView *_bar;
    CGFloat _y;           // 下一张图排版 y
    BOOL _loading;
    BOOL _fitWidth;
    BOOL _night;
    NSInteger _gen;
    UIButton *_tipBtn;    // 贴在内容末尾的状态条（加载中 / 点击重试），绝不覆盖全屏拦截手势
    BOOL _tipRetry;
    NSMutableArray *_imgQueue;   // 待下载图片任务
    NSInteger _imgActive;        // 正在进行中的图片下载数
    NSInteger _imgDone, _imgTotal; // 当前话图片加载进度
    UIView *_tipTrack;           // 手绘加载条底板（不用原生 UIProgressView）
    UIView *_tipFill;            // 手绘加载条填充
    float _tipProgress;
    NSTimer *_progTimer;         // 拉取章节列表阶段的流动进度
    NSMutableArray *_imgViews;   // 按排版顺序保存所有已加入的图片视图
    NSInteger _prefetchIdx;      // 已预热下一话图片列表的章节下标
}

#define kFYComicMaxImgConcurrent 4

- (id)initWithBookId:(NSString *)bid chapters:(NSArray *)chapters index:(NSInteger)idx
{
    self = [super init];
    if (self) {
        _bid = [bid copy];
        _chapters = [chapters copy];
        _idx = idx - 1;
        _fitWidth = YES;
        _imgQueue = [[NSMutableArray alloc] init];
        _imgViews = [[NSMutableArray alloc] init];
        _prefetchIdx = -1;
    }
    return self;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [FYTheme canvas];
    CGFloat vw = self.view.bounds.size.width, vh = self.view.bounds.size.height;
    _scroll = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, vw, vh)];
    _scroll.delegate = self;
    _scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _scroll.backgroundColor = [FYTheme canvas];
    [self.view addSubview:_scroll];

    // 贴底手绘工具条（48px，与 dock 风格一致）
    _bar = [[UIView alloc] initWithFrame:CGRectMake(0, vh - 48, vw, 48)];
    _bar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    _bar.backgroundColor = [FYTheme surface];
    UIView *line = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, vw, 1)] autorelease];
    line.backgroundColor = [FYTheme line];
    [_bar addSubview:line];
    NSArray *ts = [NSArray arrayWithObjects:@"返回", @"上一章", @"目录", @"下一章", @"设置", nil];
    FYIconKind cKinds[] = {FYIconBack, FYIconSkipBack, FYIconList, FYIconSkipForward, FYIconSettings};
    SEL ss[] = {@selector(back), @selector(prevCh), @selector(openDir), @selector(nextCh), @selector(openComicSettings)};
    CGFloat bw = vw / 5;
    for (int i = 0; i < 5; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(i * bw, 1, bw, 47);
        b.backgroundColor = [UIColor clearColor];
        UIColor *cc = (i == 2 || i == 4 ? [FYTheme accent] : [FYTheme ink]);
        [b setTitle:[ts objectAtIndex:i] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:10];
        [b setTitleColor:cc forState:UIControlStateNormal];
        [b setTitleEdgeInsets:UIEdgeInsetsMake(24, 0, 0, 0)];
        [b addSubview:[FYIconView icon:cKinds[i] tint:cc frame:CGRectMake(bw / 2 - 9, 4, 18, 18)]];
        [b addTarget:self action:ss[i] forControlEvents:UIControlEventTouchUpInside];
        [_bar addSubview:b];
    }
    [self.view addSubview:_bar];

    // 贴底工具条上方的非模态状态条：一直可见、不拦截画面触摸，失败时可直接点它重试
    // 进度条完全手绘（与全站手绘风格一致），不再使用原生 UIProgressView
    _tipBtn = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _tipBtn.frame = CGRectMake(0, vh - 100, vw, 52);
    _tipBtn.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    _tipBtn.backgroundColor = [UIColor clearColor];
    _tipBtn.titleLabel.font = [FYTheme fontSub];
    _tipBtn.hidden = YES;
    _tipBtn.enabled = NO;
    [_tipBtn addTarget:self action:@selector(retryTapped) forControlEvents:UIControlEventTouchUpInside];
    UIView *tipBg = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, vw, 52)] autorelease];
    tipBg.backgroundColor = [FYTheme surface];
    tipBg.userInteractionEnabled = NO;
    tipBg.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    UIView *tipLine = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, vw, 1)] autorelease];
    tipLine.backgroundColor = [FYTheme line];
    tipLine.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [tipBg addSubview:tipLine];
    [_tipBtn addSubview:tipBg];
    _tipBtn.titleEdgeInsets = UIEdgeInsetsMake(0, 0, 10, 0);
    UIView *track = [[[UIView alloc] initWithFrame:CGRectMake(14, 40, vw - 28, 5)] autorelease];
    track.backgroundColor = [UIColor colorWithRed:0xE2/255.0 green:0xDE/255.0 blue:0xD6/255.0 alpha:1];
    track.layer.cornerRadius = 2.5;
    track.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    track.userInteractionEnabled = NO;
    [_tipBtn addSubview:track];
    _tipTrack = [track retain];
    UIView *fill = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, 8, 5)] autorelease];
    fill.backgroundColor = [FYTheme accent];
    fill.layer.cornerRadius = 2.5;
    [track addSubview:fill];
    _tipFill = [fill retain];
    [self.view addSubview:_tipBtn];

    [self loadNextChapter];
}
- (void)back { [self.navigationController popViewControllerAnimated:YES]; }

- (void)setTipProgress:(float)p
{
    _tipProgress = MAX(0.0f, MIN(1.0f, p));
    CGFloat tw = _tipTrack.bounds.size.width;
    _tipFill.frame = CGRectMake(0, 0, MAX(4.0f, MIN(tw, tw * _tipProgress)), _tipTrack.bounds.size.height);
}
- (void)startProgAnim
{
    [_progTimer invalidate]; _progTimer = nil;
    [self setTipProgress:0.06];
    _progTimer = [NSTimer scheduledTimerWithTimeInterval:0.25 target:self selector:@selector(progTick:) userInfo:nil repeats:YES];
}
- (void)progTick:(NSTimer *)t
{
    float p = _tipProgress + 0.035;
    [self setTipProgress:(p > 0.88 ? 0.12 : p)];
}
- (void)stopProgAnim
{
    [_progTimer invalidate]; _progTimer = nil;
}
- (void)showTip:(NSString *)text retry:(BOOL)retry
{
    _tipRetry = retry;
    _tipBtn.hidden = NO;
    _tipBtn.enabled = retry;
    [_tipBtn setTitle:text forState:UIControlStateNormal];
    [_tipBtn setTitleColor:(retry ? [FYTheme accent] : [FYTheme inkSub]) forState:UIControlStateNormal];
    [_tipTrack setHidden:retry];  // 加载中显示手绘进度条；失败时隐藏并提示点击重试
    if (retry) [self stopProgAnim];
    [self.view bringSubviewToFront:_tipBtn];
    [self refreshContentSize];
}
- (void)hideTip
{
    [self stopProgAnim];
    _tipRetry = NO;
    _tipBtn.hidden = YES;
    [self refreshContentSize];
}
- (void)refreshTipProgress
{
    if (_imgTotal <= 0 || _tipBtn.hidden) return;
    NSInteger done = MIN(_imgDone, _imgTotal);
    [self setTipProgress:(float)done / (float)_imgTotal];
    [_tipBtn setTitle:[NSString stringWithFormat:@"正在加载图片 %ld/%ld…", (long)done, (long)_imgTotal]
               forState:UIControlStateNormal];
    if (_imgDone >= _imgTotal && !_loading) [self hideTip];
}
- (void)refreshContentSize
{
    CGFloat vw = _scroll.bounds.size.width;
    _scroll.contentSize = CGSizeMake(vw, _y + 48);
}
- (void)retryTapped
{
    if (!_tipRetry || _loading) return;
    [self hideTip];
    [self loadNextChapter];
}

// 自动/手动加载下一话：不在屏幕上盖模态 loading（原实现用 FYLoadingView 铺满全屏，加载期间
// 所有触摸都被挡住，服务端解密稍慢就表现为「卡在加载下一章」），只在内容末尾显示状态条。
- (void)loadNextChapter
{
    if (_loading || _idx + 1 >= (NSInteger)_chapters.count) return;
    _loading = YES;
    NSInteger ni = _idx + 1;
    NSInteger gen = _gen;
    NSString *iid = [[_chapters objectAtIndex:ni] objectForKey:@"iid"] ?: @"";
    _imgDone = 0; _imgTotal = 0;
    [self startProgAnim];
    [self showTip:@"正在加载下一话…" retry:NO];
    FYComicReaderVC *me = self;
    [FYNetwork comicImages:iid bookId:_bid success:^(NSArray *urls) {
        if (gen != me->_gen) return;
        me->_loading = NO;
        if (!urls.count) { [me showTip:@"图片获取失败，点击重试" retry:YES]; return; }
        CGFloat startY = me->_y;
        BOOL nearBottom = (me->_scroll.contentSize.height - me->_scroll.contentOffset.y -
                           me->_scroll.bounds.size.height < 600);
        me->_idx = ni;
        me->_imgDone = 0;
        me->_imgTotal = (NSInteger)urls.count;
        [me stopProgAnim];   // 停止流动进度，改显示真实图片下载进度
        [me showTip:[NSString stringWithFormat:@"正在加载图片 0/%lu…", (unsigned long)urls.count] retry:NO];
        [me setTipProgress:0.05];
        [me prefetchChapterListAfter:ni];
        CGFloat vw = me->_scroll.bounds.size.width;
        for (NSString *u in urls) {
            // 用异步加载的 UIImageView，避免同步下载阻塞主线程
            UIImageView *iv = [[[UIImageView alloc] initWithFrame:CGRectMake(0, me->_y, vw, 360)] autorelease];
            iv.contentMode = me->_fitWidth ? UIViewContentModeScaleAspectFit : UIViewContentModeCenter;
            iv.backgroundColor = me->_night ? [UIColor blackColor] : [FYTheme canvas];
            iv.tag = 1;
            iv.userInteractionEnabled = NO;
            [me->_scroll addSubview:iv];
            [me->_imgViews addObject:iv];
            me->_y += 360;
            [me enqueueImage:u into:iv width:vw gen:gen];
        }
        [me refreshContentSize];
        // 加载完立刻滚进新接上的下一话，避免进度条消失后画面「没反应」
        if (nearBottom) [me->_scroll setContentOffset:CGPointMake(0, startY) animated:YES];
    } failure:^(NSError *e) {
        if (gen != me->_gen) return;
        me->_loading = NO;
        [me showTip:@"加载失败，点击重试" retry:YES];
    }];
    // 兜底超时：无论底层回调是否异常，45 秒后一定解除加载态并允许重试
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (gen != me->_gen || !me->_loading) return;
        me->_loading = NO;
        [me showTip:@"加载超时，点击重试" retry:YES];
    });
}

// 当前章出来后顺手预热下一话的图片列表（服务端会缓存该章解密结果），
// 用户滚到底时直接秒开，不再等 8~20 秒的整章解密。
- (void)prefetchChapterListAfter:(NSInteger)loadedIdx
{
    NSInteger next = loadedIdx + 1;
    if (next >= (NSInteger)_chapters.count) return;
    if (_prefetchIdx == next) return;
    _prefetchIdx = next;
    NSString *iid = [[_chapters objectAtIndex:next] objectForKey:@"iid"] ?: @"";
    if (!iid.length) return;
    [FYNetwork comicImages:iid bookId:_bid success:^(NSArray *urls) { } failure:^(NSError *e) { }];
}

// ===== 图片下载：限制并发（原先 100+ 张同时发请求会把连接池和内存拖垮），失败自动重试一次 =====
- (void)enqueueImage:(NSString *)url into:(UIImageView *)iv width:(CGFloat)vw gen:(NSInteger)gen
{
    [self enqueueImage:url into:iv width:vw gen:gen attempt:0];
}
- (void)enqueueImage:(NSString *)url into:(UIImageView *)iv width:(CGFloat)vw gen:(NSInteger)gen attempt:(NSInteger)attempt
{
    if (!url.length || !iv || ![NSURL URLWithString:url]) {
        // 未占用并发槽位，只记进度不调用 finishImageJob
        [self markImageFailed:iv];
        _imgDone++;
        [self refreshTipProgress];
        return;
    }
    if (!_imgQueue) _imgQueue = [[NSMutableArray alloc] init];
    [_imgQueue addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                          url, @"url", iv, @"iv", [NSNumber numberWithFloat:vw], @"vw",
                          [NSNumber numberWithInteger:gen], @"gen", [NSNumber numberWithInteger:attempt], @"try", nil]];
    [self pumpImages];
}
- (void)pumpImages
{
    while (_imgActive < kFYComicMaxImgConcurrent && _imgQueue.count) {
        NSDictionary *job = [[_imgQueue objectAtIndex:0] retain];
        [_imgQueue removeObjectAtIndex:0];
        _imgActive++;
        [self startImageJob:job];
        [job release];
    }
}
- (void)finishImageJob
{
    _imgActive = MAX(0, _imgActive - 1);
    [self pumpImages];
}
- (void)startImageJob:(NSDictionary *)job
{
    NSString *url = [job objectForKey:@"url"];
    UIImageView *iv = [job objectForKey:@"iv"];
    CGFloat vw = [[job objectForKey:@"vw"] floatValue];
    NSInteger gen = [[job objectForKey:@"gen"] integerValue];
    NSInteger attempt = [[job objectForKey:@"try"] integerValue];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]
                                                       cachePolicy:NSURLRequestReturnCacheDataElseLoad timeoutInterval:25];
    FYComicReaderVC *me = self;
    [FYNetwork asyncRequest:req completion:^(NSData *data, NSError *err) {
        UIImage *img = (err || !data) ? nil : [UIImage imageWithData:data];
        void (^done)(void) = ^{
            if (gen != me->_gen) { [me finishImageJob]; return; }
            if (!img) {
                if (attempt < 1) {
                    // 失败重试一次（同一图片）
                    [me finishImageJob];
                    [me enqueueImage:url into:iv width:vw gen:gen attempt:attempt + 1];
                    return;
                }
                [me markImageFailed:iv];
                me->_imgDone++;
                [me refreshTipProgress];
                [me finishImageJob];
                return;
            }
            [me applyImage:img toView:iv width:vw];
            me->_imgDone++;
            [me refreshTipProgress];
            [me finishImageJob];
        };
        if ([NSThread isMainThread]) done();
        else dispatch_async(dispatch_get_main_queue(), done);
    }];
}
// 按真实比例整体重排：原实现用增量 delta 顺移后续视图，乱序完成与负 delta 会累积错位，
// 表现为「加载完但漫画不显示/图片互相压住」。这里每次按已加载高度重新计算全部 y 坐标。
- (void)applyImage:(UIImage *)img toView:(UIImageView *)iv width:(CGFloat)vw
{
    if (!img || !iv) return;
    iv.image = img;
    CGFloat y = 0;
    for (UIImageView *v in _imgViews) {
        CGFloat h = 360;
        if (v.image) {
            h = _fitWidth ? (vw * v.image.size.height / MAX(1.0, v.image.size.width)) : v.image.size.height;
            if (h < 80) h = 80;
            if (h > vw * 6) h = vw * 6;
        }
        v.frame = CGRectMake(0, y, vw, h);
        y += h;
    }
    _y = y;
    [self refreshContentSize];
    [self refreshTipProgress];
}
- (void)markImageFailed:(UIImageView *)iv
{
    if (!iv) return;
    iv.backgroundColor = _night ? [UIColor colorWithWhite:0.12 alpha:1] : [FYTheme canvas];
    if ([iv viewWithTag:3]) return;
    UILabel *l = [[[UILabel alloc] initWithFrame:CGRectMake(0, 160, iv.bounds.size.width, 20)] autorelease];
    l.tag = 3;
    l.text = @"图片加载失败";
    l.textAlignment = NSTextAlignmentCenter;
    l.font = [FYTheme fontSub];
    l.textColor = [FYTheme inkSub];
    l.backgroundColor = [UIColor clearColor];
    l.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    [iv addSubview:l];
    [self refreshTipProgress];
}

- (void)scrollViewDidScroll:(UIScrollView *)sv
{
    if (_loading || !_tipBtn.hidden) return;   // 正在加载或停在重试提示时不重复触发
    // 距底部 240px 自动无缝接下一章（fqapp joined scroll 风格）
    if (sv.contentSize.height - sv.contentOffset.y - sv.bounds.size.height < 240) {
        if (_idx + 1 >= (NSInteger)_chapters.count) {
            [self showTip:@"已是最新一话" retry:NO];
            return;
        }
        [self loadNextChapter];
    }
}
- (void)prevCh
{
    if (_idx <= 0) return;
    [self loadChapterAtIndex:_idx - 1];
}
- (void)nextCh
{
    if (_idx + 1 >= (NSInteger)_chapters.count) return;
    [self loadChapterAtIndex:_idx + 1];
}
- (void)loadChapterAtIndex:(NSInteger)i
{
    _gen++;
    [_imgQueue removeAllObjects];
    [_imgViews removeAllObjects];
    _imgActive = 0;
    for (UIView *v in [_scroll subviews]) if (v.tag == 1) [v removeFromSuperview];
    _y = 0;
    _idx = i - 1;
    _loading = NO;
    _prefetchIdx = -1;
    _imgDone = 0; _imgTotal = 0;
    [self hideTip];
    [_scroll setContentOffset:CGPointZero animated:NO];
    [self loadNextChapter];
}
- (void)openDir
{
    if (!_chapters.count) return;
    FYChapterPanelVC *vc = [[FYChapterPanelVC alloc] initWithChapters:_chapters
                                                             current:MAX(0, _idx + 1) delegate:self];
    [self.navigationController pushViewController:vc animated:YES];
    [vc release];
}
- (void)chapterPanelDidPick:(NSInteger)index
{
    [self loadChapterAtIndex:index];
}
- (void)openComicSettings
{
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"漫画阅读设置" delegate:self
        cancelButtonTitle:@"取消" destructiveButtonTitle:nil
        otherButtonTitles:(_fitWidth ? @"切换为原图比例" : @"切换为适应宽度"),
                          (_night ? @"切换为纸白背景" : @"切换为夜间背景"), nil];
    s.tag = 51; [s showInView:self.view]; [s release];
}
- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)b
{
    if (s.tag == 51) {
        if (b == 0) {
            _fitWidth = !_fitWidth;
            [FYToast showInView:self.view text:(_fitWidth ? @"适应宽度" : @"原图比例")];
            [self loadChapterAtIndex:MAX(0, _idx + 1)];
        } else if (b == 1) {
            _night = !_night;
            self.view.backgroundColor = _night ? [UIColor blackColor] : [FYTheme canvas];
            _scroll.backgroundColor = self.view.backgroundColor;
            [FYToast showInView:self.view text:(_night ? @"夜间背景" : @"纸白背景")];
        }
        return;
    }
    if (s.tag == 50 && b < (NSInteger)_chapters.count) [self loadChapterAtIndex:b];
}
- (void)dealloc
{
    [_bid release]; [_chapters release]; [_scroll release]; [_bar release];
    [self stopProgAnim];
    [_tipBtn release]; [_tipTrack release]; [_tipFill release]; [_imgQueue release]; [_imgViews release];
    [super dealloc];
}
@end
