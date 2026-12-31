#import "FYComicReaderVC.h"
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
}

- (id)initWithBookId:(NSString *)bid chapters:(NSArray *)chapters index:(NSInteger)idx
{
    self = [super init];
    if (self) {
        _bid = [bid copy];
        _chapters = [chapters copy];
        _idx = idx - 1;
        _fitWidth = YES;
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
    [self loadNextChapter];
}
- (void)back { [self.navigationController popViewControllerAnimated:YES]; }

- (void)loadNextChapter
{
    if (_loading || _idx + 1 >= (NSInteger)_chapters.count) return;
    _loading = YES;
    NSInteger ni = _idx + 1;
    NSInteger gen = ++_gen;
    NSString *iid = [[_chapters objectAtIndex:ni] objectForKey:@"iid"] ?: @"";
    [[FYLoadingView showInView:self.view text:@"正在加载下一话…"] setProgress:0.12];
    [FYNetwork comicImages:iid bookId:_bid success:^(NSArray *urls) {
        [FYLoadingView hideInView:self.view];
        if (gen != _gen) return;
        _loading = NO;
        if (!urls.count) { [FYToast showInView:self.view text:@"本章暂无图片"]; return; }
        _idx = ni;
        CGFloat vw = _scroll.bounds.size.width;
        for (NSString *u in urls) {
            // 用异步加载的 UIImageView，避免同步下载阻塞 4s 主线程
            UIImageView *iv = [[[UIImageView alloc] initWithFrame:CGRectMake(0, _y, vw, 360)] autorelease];
            iv.contentMode = _fitWidth ? UIViewContentModeScaleAspectFit : UIViewContentModeCenter;
            iv.backgroundColor = _night ? [UIColor blackColor] : [FYTheme canvas];
            iv.tag = 1;
            [_scroll addSubview:iv];
            [self loadImage:u into:iv width:vw gen:gen];
            _y += 360;
        }
        _scroll.contentSize = CGSizeMake(vw, _y + 48);
    } failure:^(NSError *e) {
        [FYLoadingView hideInView:self.view];
        if (gen != _gen) return;
        _loading = NO;
        [FYToast showInView:self.view text:@"漫画加载失败，请检查网络"];
    }];
}
// 异步拉图并按真实比例重排（保持后续图片不重叠）
- (void)loadImage:(NSString *)url into:(UIImageView *)iv width:(CGFloat)vw gen:(NSInteger)gen
{
    NSString *u = url;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:u]
                                                       cachePolicy:NSURLRequestReturnCacheDataElseLoad timeoutInterval:20];
        [FYNetwork asyncRequest:req completion:^(NSData *data, NSError *err) {
            UIImage *img = (err || !data) ? nil : [UIImage imageWithData:data];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (gen != _gen) return;
                if (!img) return;
                CGFloat h = _fitWidth ? (vw * img.size.height / MAX(1, img.size.width)) : img.size.height;
                if (h < 80) h = 80;
                CGRect f = iv.frame;
                CGFloat delta = h - f.size.height;
                f.size.height = h;
                iv.frame = f;
                iv.image = img;
                // 同章后续图片整体下移
                for (UIView *v in _scroll.subviews) {
                    if ([v isKindOfClass:[UIImageView class]] && v.frame.origin.y > f.origin.y) {
                        CGRect vf = v.frame; vf.origin.y += delta; v.frame = vf;
                    }
                }
                _y += delta;
                _scroll.contentSize = CGSizeMake(vw, _y + 48);
            });
        }];
    });
}
- (void)scrollViewDidScroll:(UIScrollView *)sv
{
    // 距底部 240px 自动无缝接下一章（fqapp joined scroll 风格）
    if (sv.contentSize.height - sv.contentOffset.y - sv.bounds.size.height < 240)
        [self loadNextChapter];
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
    for (UIView *v in [_scroll subviews]) if (v.tag == 1) [v removeFromSuperview];
    _y = 0;
    _idx = i - 1;
    _loading = NO;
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
    [super dealloc];
}
@end
