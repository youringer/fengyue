#import "FYComicReaderVC.h"
#import "FYDialog.h"
#import "FYIconView.h"
#import "FYNetwork.h"
#import "FYTheme.h"

@implementation FYComicReaderVC
{
    NSString *_bid;
    NSArray *_chapters;
    NSInteger _idx;       // 当前已加载到哪一章
    UIScrollView *_scroll;
    UIView *_bar;
    CGFloat _y;           // 下一张图排版 y
    BOOL _loading;
}

- (id)initWithBookId:(NSString *)bid chapters:(NSArray *)chapters index:(NSInteger)idx
{
    self = [super init];
    if (self) {
        _bid = [bid copy];
        _chapters = [chapters copy];
        _idx = idx - 1;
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
    NSArray *ts = [NSArray arrayWithObjects:@"返回", @"上一章", @"目录", @"下一章", nil];
    FYIconKind cKinds[] = {FYIconBack, FYIconSkipBack, FYIconList, FYIconSkipForward};
    SEL ss[] = {@selector(back), @selector(prevCh), @selector(openDir), @selector(nextCh)};
    CGFloat bw = vw / 4;
    for (int i = 0; i < 4; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(i * bw, 1, bw, 47);
        b.backgroundColor = [UIColor clearColor];
        UIColor *cc = (i == 2 ? [FYTheme accent] : [FYTheme ink]);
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
    NSString *iid = [[_chapters objectAtIndex:ni] objectForKey:@"iid"] ?: @"";
    [[FYLoadingView showInView:self.view text:@"正在加载下一话…"] setProgress:0.12];
    [FYNetwork comicImages:iid bookId:_bid success:^(NSArray *urls) {
        [FYLoadingView hideInView:self.view];
        _loading = NO;
        if (!urls.count) return;
        _idx = ni;
        CGFloat vw = _scroll.bounds.size.width;
        for (NSString *u in urls) {
            // 用异步加载的 UIImageView，避免同步下载阻塞 4s 主线程
            UIImageView *iv = [[[UIImageView alloc] initWithFrame:CGRectMake(0, _y, vw, 360)] autorelease];
            iv.contentMode = UIViewContentModeScaleAspectFit;
            iv.backgroundColor = [FYTheme canvas];
            iv.tag = 1;
            [_scroll addSubview:iv];
            [self loadImage:u into:iv width:vw];
            _y += 360;
        }
        _scroll.contentSize = CGSizeMake(vw, _y + 48);
    } failure:^(NSError *e) { [FYLoadingView hideInView:self.view]; _loading = NO; }];
}
// 异步拉图并按真实比例重排（保持后续图片不重叠）
- (void)loadImage:(NSString *)url into:(UIImageView *)iv width:(CGFloat)vw
{
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSData *data = [NSData dataWithContentsOfURL:[NSURL URLWithString:url]];
        UIImage *img = data ? [UIImage imageWithData:data] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!img) return;
            CGFloat h = vw * img.size.height / MAX(1, img.size.width);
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
    for (UIView *v in [_scroll subviews]) if (v.tag == 1) [v removeFromSuperview];
    _y = 0;
    _idx = i - 1;
    _loading = NO;
    [_scroll setContentOffset:CGPointZero animated:NO];
    [self loadNextChapter];
}
- (void)openDir
{
    NSInteger n = MIN((NSInteger)_chapters.count, 24);
    if (!n) return;
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"漫画目录（前24话）" delegate:self
                                        cancelButtonTitle:@"取消" destructiveButtonTitle:nil otherButtonTitles:nil];
    for (int i = 0; i < (int)n; i++) {
        [s addButtonWithTitle:[NSString stringWithFormat:@"%d. %@", i + 1,
                               [[_chapters objectAtIndex:i] objectForKey:@"title"] ?: @"漫画"]];
    }
    s.tag = 50;
    [s showInView:self.view];
    [s release];
}
- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)b
{
    if (s.tag == 50 && b < (NSInteger)_chapters.count) [self loadChapterAtIndex:b];
}
- (void)dealloc
{
    [_bid release]; [_chapters release]; [_scroll release]; [_bar release];
    [super dealloc];
}
@end
