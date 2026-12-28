#import "FYReaderVC.h"
#import "FYDialog.h"
#import <QuartzCore/QuartzCore.h>
#import "FYViewControllers.h"
#import "FYOfflineStore.h"
#import "FYNetwork.h"
#import "FYTheme.h"
#import "FYIconView.h"

static NSString *kPageModeKey = @"fy_page_mode_v1";

@protocol FYChapterListDelegate <NSObject>
- (void)chapterListDidPick:(NSInteger)idx;
@end

@interface FYChapterListVC : UIViewController <UITableViewDataSource, UITableViewDelegate>
{
    NSArray *_chs;
    NSInteger _cur;
    id<FYChapterListDelegate> _del;
}
- (id)initWithChapters:(NSArray *)chs current:(NSInteger)cur delegate:(id<FYChapterListDelegate>)del;
@end

@implementation FYChapterListVC
- (id)initWithChapters:(NSArray *)chs current:(NSInteger)cur delegate:(id<FYChapterListDelegate>)del
{
    self = [super init];
    if (self) { _chs = [chs copy]; _cur = cur; _del = del; self.title = @"目录"; }
    return self;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [FYTheme canvas];
    CGFloat top = 0;
    // 顶栏返回（iOS6 无导航栏时自绘）
    UIButton *backB = [UIButton buttonWithType:UIButtonTypeCustom];
    backB.frame = CGRectMake(8, top + 6, 56, 32);
    backB.backgroundColor = [UIColor clearColor];
    [backB setTitle:@"‹ 返回" forState:UIControlStateNormal];
    backB.titleLabel.font = [FYTheme fontBody];
    [backB setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
    [backB addTarget:self action:@selector(backTap) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:backB];
    UILabel *tlbl = [[[UILabel alloc] initWithFrame:CGRectMake(70, top + 6, self.view.bounds.size.width - 80, 32)] autorelease];
    tlbl.backgroundColor = [UIColor clearColor];
    tlbl.text = @"目录";
    tlbl.font = [FYTheme fontBody];
    tlbl.textColor = [FYTheme ink];
    [self.view addSubview:tlbl];
    UIView *line = [[[UIView alloc] initWithFrame:CGRectMake(0, top + 38, self.view.bounds.size.width, 1)] autorelease];
    line.backgroundColor = [FYTheme line];
    [self.view addSubview:line];
    UITableView *tv = [[[UITableView alloc] initWithFrame:CGRectMake(0, top + 40, self.view.bounds.size.width,
                                                                    self.view.bounds.size.height - top - 40)
                                                     style:UITableViewStylePlain] autorelease];
    tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    tv.dataSource = self; tv.delegate = self;
    tv.backgroundColor = [FYTheme surface];
    [self.view addSubview:tv];
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)_chs.count; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"chapcell";
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    NSDictionary *ch = [_chs objectAtIndex:ip.row];
    c.textLabel.text = [NSString stringWithFormat:@"%ld. %@", (long)(ip.row + 1),
                        [ch objectForKey:@"title"] ?: @"正文"];
    c.textLabel.font = [UIFont systemFontOfSize:14];
    c.textLabel.textColor = ip.row == _cur ? [FYTheme accent] : [FYTheme ink];
    c.accessoryType = ip.row == _cur ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryDisclosureIndicator;
    c.backgroundColor = [FYTheme surface];
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    if ([_del respondsToSelector:@selector(chapterListDidPick:)]) [_del chapterListDidPick:ip.row];
    [self.navigationController popViewControllerAnimated:YES];
}
- (void)dealloc { [_chs release]; _del = nil; [super dealloc]; }
@end

@interface FYReaderVC () <FYChapterListDelegate>
- (void)renderPage;
- (void)applyPageModeLayout;
- (NSString *)contentOfChapterAtIndex:(NSInteger)i;
@end

@implementation FYReaderVC
{
    NSString *_bid;
    NSMutableArray *_chapters;   // 在线模式只保留滑动窗口内的正文，避免整本书常驻内存
    NSInteger _idx;
    BOOL _offline;
    UITextView *_text;
    UILabel *_pageInfo;
    NSInteger _fontSize;
    CGFloat _lineSpacing;
    BOOL _night;
    NSArray *_paragraphs;
    NSInteger _page;
    NSInteger _pagesCount;
    UIView *_settingsPanel;
    FYAlertView *_progressAlert;
    NSString *_pageMode;   // @"scroll" @"page" @"book"
    NSInteger _paraNo;     // 当前段评的段落号
    NSString *_bookIntro;  // 书籍简介（对齐 fqapp 阅读页）
    NSInteger _joinedNext; // 无缝滚动已拼接到的章节下标（-1=未启用）
    BOOL _loadingNext;     // 防止重复触发下一章加载
    NSTimer *_autoTimer;   // 自动滚动定时器
    NSDate *_enterTime;    // 阅读计时起点
    NSTimer *_loadTimer;   // 单章加载文字进度
    NSInteger _loadPct;
    UIView *_topChrome;
    UIView *_bottomChrome;
    BOOL _chromeShown;
    BOOL _exitArmed;
}
- (void)toggleChrome
{
    _chromeShown = !_chromeShown;
    _topChrome.hidden = NO; _bottomChrome.hidden = NO; _pageInfo.hidden = !_chromeShown;
    [UIView beginAnimations:nil context:nil];
    [UIView setAnimationDuration:0.22];
    [UIView setAnimationCurve:UIViewAnimationCurveEaseOut];
    _topChrome.alpha = _chromeShown ? 1 : 0;
    _bottomChrome.alpha = _chromeShown ? 1 : 0;
    [UIView commitAnimations];
    if (!_chromeShown) _exitArmed = NO;
}
- (void)loadTick
{
    _loadPct = MIN(95, _loadPct + 6);
    FYLoadingView *lv = (FYLoadingView *)[self.view viewWithTag:8891];
    if ([lv isKindOfClass:[FYLoadingView class]]) [lv setProgress:(CGFloat)_loadPct / 100.0];
}
- (NSString *)loadBarText
{
    NSMutableString *bar = [NSMutableString stringWithString:@"正在加载本章…\n["];
    int filled = (int)(_loadPct / 5);
    for (int i = 0; i < 20; i++) [bar appendString:(i < filled ? @"█" : @"░")];
    [bar appendFormat:@"] %ld%%", (long)_loadPct];
    return bar;
}

// 省电模式强制纯白黑字；否则用 4 主题（纸白/夜间/sepia/绿色，对齐网页版）
- (UIColor *)pageBackground { return [FYTheme readBackground]; }
- (UIColor *)pageForeground { return [FYTheme readForeground]; }

- (id)initWithBookId:(NSString *)bid chapters:(NSArray *)chapters index:(NSInteger)idx offline:(BOOL)offline forceIndex:(BOOL)force
{
    return [self initWithBookId:bid chapters:chapters index:idx offline:offline];
}

- (id)initWithBookId:(NSString *)bid chapters:(NSArray *)chapters index:(NSInteger)idx offline:(BOOL)offline
{
    self = [super init];
    if (self) {
        _bid = [bid copy];
        _chapters = [[NSMutableArray alloc] initWithArray:chapters];
        // 续读：未指定目标章时自动跳到上次/云端保存的章节（目录指定章不覆盖）
        if (idx == 0) {
            NSString *last = [FYOfflineStore lastChapterOfBook:bid];
            if (last.length) {
                for (int i = 0; i < (int)chapters.count; i++) {
                    if ([[[chapters objectAtIndex:i] objectForKey:@"iid"] isEqual:last]) { idx = i; break; }
                }
            }
        }
        _idx = idx;
        _offline = offline;
        // 在线模式裁剪正文：只留当前章前后 2 章，其余仅留 iid/title（长篇不 OOM）
        if (!offline) {
            for (NSInteger i = 0; i < (NSInteger)_chapters.count; i++) {
                NSInteger d = i - idx;
                if (d < -2 || d > 2) {
                    NSDictionary *c = [_chapters objectAtIndex:i];
                    NSMutableDictionary *m = [NSMutableDictionary dictionaryWithDictionary:c];
                    [m removeObjectForKey:@"content"];
                    [_chapters replaceObjectAtIndex:i withObject:m];
                }
            }
        }
        _fontSize = MAX(14, MIN(40, [FYTheme fontSize]));
        _joinedNext = -1;
        _lineSpacing = [FYTheme lineSpacing];
        _night = [FYTheme nightMode];
        _page = 0;
        // fqapp 风格默认覆盖翻页：左右点击翻页，可切仿真/滚动
        _pageMode = [[NSUserDefaults standardUserDefaults] stringForKey:kPageModeKey];
        if (!_pageMode.length) _pageMode = @"page";
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [self pageBackground];
    CGFloat top = 0;
    if ([[[UIDevice currentDevice] systemVersion] floatValue] >= 7.0) { top = 20; }
    CGFloat vh = self.view.bounds.size.height;
    CGFloat vw = self.view.bounds.size.width;

    // 正文全屏：无顶栏、无底栏占位（fqapp 沉浸阅读）
    _text = [[UITextView alloc] initWithFrame:CGRectMake(12, top + 6, vw - 24, vh - top - 18)];
    _text.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _text.delegate = self;
    _text.backgroundColor = [UIColor clearColor];
    _text.editable = NO;
    _text.font = [UIFont systemFontOfSize:_fontSize];
    [self.view addSubview:_text];

    // 点屏幕中央唤出的顶部浮层
    _topChrome = [[UIView alloc] initWithFrame:CGRectMake(0, top, vw, 44)];
    _topChrome.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _topChrome.backgroundColor = [FYTheme surface];
    _topChrome.alpha = 0;
    _topChrome.hidden = YES;
    UIView *tl = [[[UIView alloc] initWithFrame:CGRectMake(0, 43, vw, 1)] autorelease];
    tl.backgroundColor = [FYTheme line];
    [_topChrome addSubview:tl];
    UIButton *rback = [UIButton buttonWithType:UIButtonTypeCustom];
    rback.frame = CGRectMake(0, 0, 78, 44);
    rback.backgroundColor = [UIColor clearColor];
    [rback setTitle:@"返回" forState:UIControlStateNormal];
    [rback.titleLabel setFont:[FYTheme fontBody]];
    rback.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    rback.titleEdgeInsets = UIEdgeInsetsMake(0, 28, 0, 0);
    [rback setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
    [rback addSubview:[FYIconView icon:FYIconBack tint:[FYTheme accent] frame:CGRectMake(6, 13, 18, 18)]];
    [rback addTarget:self action:@selector(back) forControlEvents:UIControlEventTouchUpInside];
    [_topChrome addSubview:rback];
    UIButton *rtoc = [UIButton buttonWithType:UIButtonTypeCustom];
    rtoc.frame = CGRectMake(vw - 68, 0, 68, 44);
    rtoc.backgroundColor = [UIColor clearColor];
    [rtoc setTitle:@"目录" forState:UIControlStateNormal];
    [rtoc.titleLabel setFont:[FYTheme fontBody]];
    rtoc.contentHorizontalAlignment = UIControlContentHorizontalAlignmentRight;
    rtoc.titleEdgeInsets = UIEdgeInsetsMake(0, 0, 0, 24);
    [rtoc setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
    [rtoc addSubview:[FYIconView icon:FYIconList tint:[FYTheme accent] frame:CGRectMake(46, 13, 18, 18)]];
    [rtoc addTarget:self action:@selector(openTOC) forControlEvents:UIControlEventTouchUpInside];
    [_topChrome addSubview:rtoc];
    UILabel *titleL = [[[UILabel alloc] initWithFrame:CGRectMake(78, 8, vw - 146, 28)] autorelease];
    titleL.text = _chapters.count ? ([[_chapters objectAtIndex:_idx] objectForKey:@"title"] ?: @"正文") : @"正在加载目录…";
    titleL.font = [FYTheme fontBody];
    titleL.textAlignment = NSTextAlignmentCenter;
    titleL.lineBreakMode = NSLineBreakByTruncatingTail;
    titleL.backgroundColor = [UIColor clearColor];
    titleL.textColor = [FYTheme ink];
    titleL.tag = 10;
    [_topChrome addSubview:titleL];
    [self.view addSubview:_topChrome];

    _pageInfo = [[[UILabel alloc] initWithFrame:CGRectMake(vw - 92, top + vh - 70, 80, 16)] autorelease];
    _pageInfo.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleTopMargin;
    _pageInfo.font = [FYTheme fontCaption];
    _pageInfo.textAlignment = NSTextAlignmentRight;
    _pageInfo.backgroundColor = [UIColor clearColor];
    _pageInfo.textColor = [FYTheme inkSub];
    _pageInfo.hidden = YES;
    [self.view addSubview:_pageInfo];

    // 应用翻页模式布局
    [self applyPageModeLayout];

    // 左右翻页点击（仅分页模式下生效；滚动模式由滚动条滚动）
    UITapGestureRecognizer *tap = [[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tap:)] autorelease];
    tap.delegate = self;
    [self.view addGestureRecognizer:tap];
    // fqapp 段落长按三级菜单（复制/朗读/划线/书签/搜索/段评/分享）
    UILongPressGestureRecognizer *lp = [[[UILongPressGestureRecognizer alloc] initWithTarget:self
                                          action:@selector(longPressPara:)] autorelease];
    lp.minimumPressDuration = 0.6;
    [_text addGestureRecognizer:lp];
    // 左右滑动
    UISwipeGestureRecognizer *swipeL = [[[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swipeLeft:)] autorelease];
    swipeL.direction = UISwipeGestureRecognizerDirectionLeft;
    [self.view addGestureRecognizer:swipeL];
    UISwipeGestureRecognizer *swipeR = [[[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swipeRight:)] autorelease];
    swipeR.direction = UISwipeGestureRecognizerDirectionRight;
    [self.view addGestureRecognizer:swipeR];

    // 底部浮层工具条（默认隐藏，点屏幕中央唤出）
    CGFloat barH = 52;
    _bottomChrome = [[UIView alloc] initWithFrame:CGRectMake(0, vh - barH, vw, barH)];
    _bottomChrome.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    _bottomChrome.backgroundColor = [FYTheme surface];
    _bottomChrome.alpha = 0;
    _bottomChrome.hidden = YES;
    UIView *topLine = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, vw, 1)] autorelease];
    topLine.backgroundColor = [FYTheme line];
    topLine.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [_bottomChrome addSubview:topLine];
    NSArray *titles = [NSArray arrayWithObjects:@"返回", @"目录", @"上一章", @"下一章", @"设置", nil];
    FYIconKind bKinds[] = {FYIconBack, FYIconList, FYIconSkipBack, FYIconSkipForward, FYIconSettings};
    SEL sels[] = {@selector(back), @selector(openTOC), @selector(prevChapter), @selector(nextChapter), @selector(showSettings)};
    CGFloat bw = _bottomChrome.bounds.size.width / 5;
    for (int i = 0; i < 5; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(i * bw, 1, bw, barH - 1);
        b.backgroundColor = [UIColor clearColor];
        b.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        UIColor *bc = (i == 4 || i == 0) ? [FYTheme accent] : [FYTheme ink];
        [b setTitle:[titles objectAtIndex:i] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:10];
        [b setTitleColor:bc forState:UIControlStateNormal];
        [b setTitleEdgeInsets:UIEdgeInsetsMake(24, 0, 0, 0)];
        [b addSubview:[FYIconView icon:bKinds[i] tint:bc frame:CGRectMake(bw / 2 - 9, 5, 18, 18)]];
        [b addTarget:self action:sels[i] forControlEvents:UIControlEventTouchUpInside];
        if (i == 0) b.tag = 777;
        [_bottomChrome addSubview:b];
        if (i > 0) {
            UIView *sep = [[[UIView alloc] initWithFrame:CGRectMake(i * bw, 10, 1, barH - 20)] autorelease];
            sep.backgroundColor = [FYTheme line];
            [_bottomChrome addSubview:sep];
        }
    }
    [self.view addSubview:_bottomChrome];

    // 准备段落（按需读取：离线时只把当前章正文读入内存，避免整本书常驻）
    NSString *content = [self contentOfChapterAtIndex:_idx];
    NSMutableArray *ps = [NSMutableArray array];
    for (NSString *line in [content componentsSeparatedByString:@"\n"]) {
        NSString *t = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (t.length) [ps addObject:t];
    }
    [_paragraphs release];
    _paragraphs = [ps copy];

    // 记录进度 + 阅读历史
    NSString *ct = _chapters.count ? ([[_chapters objectAtIndex:_idx] objectForKey:@"iid"] ?: @"") : @"";
    NSString *ctitle = _chapters.count ? ([[_chapters objectAtIndex:_idx] objectForKey:@"title"] ?: @"正文") : @"正文";
    if (ct.length) [FYOfflineStore setProgress:ct forBook:_bid chapterTitle:ctitle];
    if (!content.length) _text.text = @"正在加载目录…";
    NSString *bname = [FYOfflineStore favoriteInfo:_bid] ? [[FYOfflineStore favoriteInfo:_bid] objectForKey:@"name"] : nil;
    if (!bname.length) bname = [FYOfflineStore titleOfBook:_bid];
    [FYOfflineStore addHistory:_bid name:bname ?: @"未知书" chapter:ctitle];

    if (!_offline && !content.length) {
        [self loadChapterAtIndex:_idx];
    } else {
        [self renderPage];
    }
    // 书籍简介（对齐 fqapp 阅读页，点「更多 → 书籍简介」查看）
    [FYNetwork bookDetail:_bid success:^(NSDictionary *info) {
        [_bookIntro release];
        _bookIntro = [[info objectForKey:@"abstract"] ?: [info objectForKey:@"description"] ?: @"" copy];
    } failure:^(NSError *e) { }];
    // 自动同步：先拉云端进度并合并（按时间戳取较新），再跳转，最后才上传，避免旧本地进度覆盖云端
    NSString *u = [FYOfflineStore userName];
    if (u.length) {
        FYReaderVC *me = self;
        [FYNetwork fetchSync:u success:^(NSArray *shelf, NSDictionary *prog) {
            [FYOfflineStore mergeCloudShelf:shelf];
            [FYOfflineStore mergeCloudProgress:prog];
            NSDictionary *cp = [prog objectForKey:_bid];
            NSString *ciid = [cp objectForKey:@"iid"] ?: @"";
            if (ciid.length && ![ciid isEqualToString:ct]) {
                for (int i = 0; i < (int)_chapters.count; i++) {
                    if ([[[_chapters objectAtIndex:i] objectForKey:@"iid"] isEqual:ciid]) {
                        if (i != me->_idx) { me->_idx = i; me->_page = 0; [me loadChapterAtIndex:i]; }
                        [me uploadCurrentProgress];
                        return;
                    }
                }
            }
            [me uploadCurrentProgress];
        } failure:^(NSError *e) { [me uploadCurrentProgress]; }];
    }
}

- (void)uploadCurrentProgress
{
    NSString *u = [FYOfflineStore userName];
    if (!u.length || _idx < 0 || _idx >= (NSInteger)_chapters.count) return;
    NSDictionary *c = [_chapters objectAtIndex:_idx];
    NSString *iid = [c objectForKey:@"iid"] ?: @"";
    NSString *title = [c objectForKey:@"title"] ?: @"正文";
    if (!iid.length) return;
    [FYOfflineStore setProgress:iid forBook:_bid chapterTitle:title];
    [FYNetwork uploadSync:u shelf:[FYOfflineStore favoritesForCloud]
                 progress:@[@{@"bid": _bid, @"iid": iid, @"para": @0, @"title": title,
                              @"ts": @((long long)[[NSDate date] timeIntervalSince1970])}]
                  success:^{} failure:^(NSError *e) {}];
}

- (void)updateChapters:(NSArray *)chapters index:(NSInteger)idx
{
    if (!chapters.count) return;
    BOOL firstLoad = (_chapters.count == 0);
    [_chapters release];
    _chapters = [[NSMutableArray alloc] initWithArray:chapters];
    _idx = MAX(0, MIN(idx, (NSInteger)_chapters.count - 1));
    _page = 0;
    ((UILabel *)[self.view viewWithTag:10]).text = [[_chapters objectAtIndex:_idx] objectForKey:@"title"] ?: @"正文";
    [self loadChapterAtIndex:_idx];
    if (!firstLoad) return;
    NSString *ct = [[_chapters objectAtIndex:_idx] objectForKey:@"iid"] ?: @"";
    NSString *ctitle = [[_chapters objectAtIndex:_idx] objectForKey:@"title"] ?: @"正文";
    if (ct.length) {
        [FYOfflineStore setProgress:ct forBook:_bid chapterTitle:ctitle];
        [self uploadCurrentProgress];
    }
}

- (void)applyPageModeLayout
{
    // 滚动模式：全文可滚动，不分页
    // 分页/仿真书模式：不可滚动，按字符分页（iOS6 UITextView 不支持多列，book 模式退化为分页）
    if ([_pageMode isEqualToString:@"scroll"]) {
        _text.scrollEnabled = YES;
        _text.userInteractionEnabled = YES;
        _pageInfo.hidden = YES;
    } else {
        _text.scrollEnabled = NO;
        _text.userInteractionEnabled = NO;
        _pageInfo.hidden = NO;
    }
}

// 精确分页：按渲染行高逐行累加，保证文字撑满整页且不被裁切（iOS 6 兼容）
- (NSArray *)pageStartsForAll:(NSString *)all
{
    NSMutableArray *starts = [NSMutableArray array];
    if (!all.length) { [starts addObject:[NSNumber numberWithInteger:0]]; return starts; }
    CGFloat w = MAX(80, _text.frame.size.width - 16);   // UITextView 左右各 8pt 内边距
    CGFloat h = MAX(120, _text.frame.size.height - 10); // 留出底部余量，避免末行裁切
    UIFont *font = [UIFont systemFontOfSize:_fontSize];
    CGFloat extra = (_lineSpacing - 1.0) * _fontSize;
    NSInteger len = (NSInteger)all.length;
    NSInteger cur = 0;
    while (cur < len) {
        [starts addObject:[NSNumber numberWithInteger:cur]];
        NSInteger usedEnd = cur;
        CGFloat used = 0;
        while (usedEnd < len) {
            NSRange nl = [all rangeOfString:@"\n" options:NSLiteralSearch range:NSMakeRange(usedEnd, len - usedEnd)];
            NSInteger segEnd = (nl.location == NSNotFound) ? len : (NSInteger)nl.location + 1;
            NSString *line = [all substringWithRange:NSMakeRange(usedEnd, segEnd - usedEnd)];
            CGFloat lh = [line sizeWithFont:font
                         constrainedToSize:CGSizeMake(w, 10000)
                             lineBreakMode:NSLineBreakByWordWrapping].height + extra;
            // 第一段即使超高一页也至少放一行，避免死循环
            if (used + lh > h && usedEnd > cur) break;
            used += lh;
            usedEnd = segEnd;
        }
        if (usedEnd <= cur) usedEnd = MIN(len, cur + 1);
        cur = usedEnd;
    }
    return starts;
}

- (void)renderPage
{
    // 滚动模式：直接显示全章内容，可滚动阅读
    if ([_pageMode isEqualToString:@"scroll"]) {
        NSString *all = [_paragraphs componentsJoinedByString:@"\n"] ?: @"";
        NSMutableParagraphStyle *ps = [[[NSMutableParagraphStyle alloc] init] autorelease];
        ps.lineSpacing = (_lineSpacing - 1.0) * _fontSize;
        ps.alignment = ([FYTheme textAlignment] == 0) ? NSTextAlignmentLeft : NSTextAlignmentJustified;
        UIColor *fg = [self pageForeground];
        NSDictionary *attrs = [NSDictionary dictionaryWithObjectsAndKeys:
                               [UIFont systemFontOfSize:_fontSize], UITextAttributeFont,
                               fg, UITextAttributeTextColor, ps, NSParagraphStyleAttributeName, nil];
        _text.font = [UIFont systemFontOfSize:_fontSize];
        [_text setAttributedText:[[[NSAttributedString alloc] initWithString:all attributes:attrs] autorelease]];
        _pageInfo.text = @"";
        return;
    }

    // 分页 / 仿真书模式：按真实渲染行高精确分页，文字撑满一页
    NSString *all = [_paragraphs componentsJoinedByString:@"\n"] ?: @"";
    NSArray *starts = [self pageStartsForAll:all];
    if (_page < 0 || _page >= (NSInteger)starts.count) _page = 0;
    NSInteger start = [[starts objectAtIndex:_page] integerValue];
    NSInteger end = (_page + 1 < (NSInteger)starts.count) ? [[starts objectAtIndex:_page + 1] integerValue] : (NSInteger)all.length;
    NSString *seg = (start < end && end <= (NSInteger)all.length) ? [all substringWithRange:NSMakeRange(start, end - start)] : @"";
    if ([FYTheme textAlignment] == 1 && seg.length) seg = [@"\u3000\u3000" stringByAppendingString:seg];

    NSMutableParagraphStyle *ps = [[[NSMutableParagraphStyle alloc] init] autorelease];
    ps.lineSpacing = (_lineSpacing - 1.0) * _fontSize;
    ps.firstLineHeadIndent = ([FYTheme textAlignment] == 1) ? _fontSize * 1.5 : 0;
    ps.alignment = ([FYTheme textAlignment] == 0) ? NSTextAlignmentLeft : NSTextAlignmentJustified;
    UIColor *fg = [self pageForeground];
    NSDictionary *attrs = [NSDictionary dictionaryWithObjectsAndKeys:
                           [UIFont systemFontOfSize:_fontSize], UITextAttributeFont,
                           fg, UITextAttributeTextColor, ps, NSParagraphStyleAttributeName, nil];
    _text.font = [UIFont systemFontOfSize:_fontSize];
    [_text setAttributedText:[[[NSAttributedString alloc] initWithString:seg attributes:attrs] autorelease]];
    _pagesCount = MAX(1, (NSInteger)starts.count);
    _pageInfo.text = [NSString stringWithFormat:@"%d/%d 页", (int)_page + 1, (int)_pagesCount];
}

- (void)tap:(UITapGestureRecognizer *)g
{
    CGPoint p = [g locationInView:self.view];
    CGFloat w = self.view.bounds.size.width;
    if (_chromeShown) { [self toggleChrome]; return; }
    if (p.x < w * 0.28) {
        if (![_pageMode isEqualToString:@"scroll"]) [self prevPage];
    } else if (p.x > w * 0.72) {
        if (![_pageMode isEqualToString:@"scroll"]) [self nextPage];
    } else {
        [self toggleChrome];
    }
}
- (void)disarmExit
{
    _exitArmed = NO;
    UIButton *eb = (UIButton *)[_bottomChrome viewWithTag:777];
    [eb setTitle:@"返回" forState:UIControlStateNormal];
}
- (void)swipeLeft:(id)s { if (![_pageMode isEqualToString:@"scroll"]) [self nextPage]; }
- (void)swipeRight:(id)s { if (![_pageMode isEqualToString:@"scroll"]) [self prevPage]; }
// ===== 无缝滚动（fqapp joined scroll）：滚到底部阈值内自动接下一章 =====
- (void)scrollViewDidScroll:(UIScrollView *)sv
{
    if (![_pageMode isEqualToString:@"scroll"] || _loadingNext) return;
    CGFloat threshold = 120;  // 距底部 120px 开始预加载，做到无极滚动
    if (sv.contentSize.height - sv.contentOffset.y - sv.bounds.size.height > threshold) return;
    if (_idx + 1 >= (NSInteger)_chapters.count) return;
    _loadingNext = YES;
    NSInteger ni = _idx + 1;
    NSString *iid = [[_chapters objectAtIndex:ni] objectForKey:@"iid"] ?: @"";
    NSString *ct = [[_chapters objectAtIndex:ni] objectForKey:@"title"] ?: @"正文";
    if (_offline) {
        NSString *cv = [[FYOfflineStore chapterOfBook:_bid iid:iid] objectForKey:@"content"] ?: @"";
        [self appendChapter:cv title:ct at:ni];
        return;
    }
    [FYNetwork getData:@"/api/v1/chapters/full" params:@{@"book_id": _bid, @"item_ids": iid}
               success:^(id d) {
        NSDictionary *body = [d isKindOfClass:[NSDictionary class]] ? d : @{};
        NSDictionary *wrapped = [body objectForKey:@"data"];
        if ([wrapped isKindOfClass:[NSDictionary class]]) body = wrapped;
        NSDictionary *infos = [body objectForKey:@"item_infos"] ?: @{};
        NSString *cv = [[infos objectForKey:iid] objectForKey:@"content"] ?: @"";
        [self appendChapter:cv title:ct at:ni];
    } failure:^(NSError *e) { _loadingNext = NO; }];
}
- (void)appendChapter:(NSString *)content title:(NSString *)title at:(NSInteger)index
{
    if (!content.length) { _loadingNext = NO; return; }
    NSMutableArray *lines = [NSMutableArray array];
    for (NSString *line in [content componentsSeparatedByString:@"\n"]) {
        NSString *t = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (t.length) [lines addObject:t];
    }
    // 拼接下一章标题 + 正文，保持滑动窗口：只多留一章，内存友好
    NSMutableArray *all = [NSMutableArray arrayWithArray:_paragraphs];
    [all addObject:[NSString stringWithFormat:@"【%@】", title]];
    [all addObjectsFromArray:lines];
    [_paragraphs release]; _paragraphs = [all copy];
    _joinedNext = index;
    _loadingNext = NO;
    [self renderScrollAll];
}
- (void)renderScrollAll
{
    NSString *all = [_paragraphs componentsJoinedByString:@"\n"];
    NSMutableParagraphStyle *ps = [[[NSMutableParagraphStyle alloc] init] autorelease];
    ps.lineSpacing = (_lineSpacing - 1.0) * _fontSize;
    ps.alignment = ([FYTheme textAlignment] == 0) ? NSTextAlignmentLeft : NSTextAlignmentJustified;
    NSDictionary *attrs = [NSDictionary dictionaryWithObjectsAndKeys:
                           [UIFont systemFontOfSize:_fontSize], UITextAttributeFont,
                           [self pageForeground], UITextAttributeTextColor, ps, NSParagraphStyleAttributeName, nil];
    [_text setAttributedText:[[[NSAttributedString alloc] initWithString:all attributes:attrs] autorelease]];
}
- (void)toggleAutoScroll
{
    if (_autoTimer) {
        [_autoTimer invalidate]; _autoTimer = nil;
        FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"自动滚动" message:@"已停止" delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
        [a show]; [a release];
        return;
    }
    if (![_pageMode isEqualToString:@"scroll"]) {
        _pageMode = @"scroll";
        [[NSUserDefaults standardUserDefaults] setObject:_pageMode forKey:kPageModeKey];
        [[NSUserDefaults standardUserDefaults] synchronize];
        [self applyPageModeLayout];
    }
    _autoTimer = [NSTimer scheduledTimerWithTimeInterval:0.1 target:self selector:@selector(autoScrollTick:) userInfo:nil repeats:YES];
    FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"自动滚动" message:@"已开启，点「更多 → 自动滚动」停止" delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
    [a show]; [a release];
}
- (void)autoScrollTick:(NSTimer *)t
{
    if (![_pageMode isEqualToString:@"scroll"]) return;
    CGPoint off = _text.contentOffset;
    off.y += 2.0;
    [_text setContentOffset:off animated:NO];
    [self scrollViewDidScroll:_text];
}

- (void)longPressPara:(UILongPressGestureRecognizer *)g
{
    if (g.state != UIGestureRecognizerStateBegan) return;
    CGPoint p = [g locationInView:_text];
    // 按行高估算段落号（分页模式按当前页首段偏移）
    CGFloat lineH = _fontSize * _lineSpacing;
    NSInteger line = (NSInteger)(p.y / lineH);
    _paraNo = MAX(0, _paraNo + line);  // 以最近一次段评定位为基准
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:[NSString stringWithFormat:@"第%ld段 · 操作", (long)(_paraNo + 1)]
                                        delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
                                        otherButtonTitles:@"复制段落", @"朗读本段", @"加入书签", @"段评", @"搜索", @"分享", nil];
    s.tag = 3;
    [s showInView:self.view];
    [s release];
}
- (void)nextChapter
{
    if (_idx + 1 < (NSInteger)_chapters.count) {
        _idx++; _page = 0;
        [self loadChapterAtIndex:_idx];
    } else {
        FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"已经是最后一章" message:nil delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
        [a show]; [a release];
    }
}
- (void)prevChapter
{
    if (_idx > 0) {
        _idx--; _page = 0;
        [self loadChapterAtIndex:_idx];
    } else {
        FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"已经是第一章" message:nil delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
        [a show]; [a release];
    }
}
// fqapp 仿真翻页动画：book 模式卷曲翻页，page 模式覆盖翻页（无动画）
- (void)animateCurl:(BOOL)forward
{
    if (![FYTheme animationsEnabled] || ![_pageMode isEqualToString:@"book"]) return;
    CATransition *tr = [CATransition animation];
    tr.type = @"pageCurl";
    tr.subtype = forward ? kCATransitionFromRight : kCATransitionFromLeft;
    tr.duration = 0.42;
    tr.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [_text.layer addAnimation:tr forKey:@"pageCurl"];
}
- (void)finishCurl
{
}
- (void)flipDidStop:(NSString *)aid finished:(NSNumber *)f context:(void *)ctx
{
    UIView *snap = (UIView *)ctx;
    [snap removeFromSuperview];
    [snap release];
}
- (void)animateCoverFlip:(BOOL)forward
{
    if (![FYTheme animationsEnabled]) return;
    UIGraphicsBeginImageContext(_text.bounds.size);
    [_text.layer renderInContext:UIGraphicsGetCurrentContext()];
    UIImage *snapImg = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (!snapImg) return;
    UIImageView *snap = [[[UIImageView alloc] initWithImage:snapImg] autorelease];
    snap.frame = _text.frame;
    snap.backgroundColor = [self pageBackground];
    snap.autoresizingMask = _text.autoresizingMask;
    UIView *shade = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, 20, snap.bounds.size.height)] autorelease];
    CAGradientLayer *g = [CAGradientLayer layer];
    g.frame = shade.bounds;
    g.colors = forward ? [NSArray arrayWithObjects:(id)[[UIColor colorWithWhite:0 alpha:.22] CGColor], (id)[[UIColor clearColor] CGColor], nil]
                       : [NSArray arrayWithObjects:(id)[[UIColor clearColor] CGColor], (id)[[UIColor colorWithWhite:0 alpha:.22] CGColor], nil];
    g.startPoint = CGPointMake(0, .5); g.endPoint = CGPointMake(1, .5);
    [shade.layer addSublayer:g];
    shade.autoresizingMask = UIViewAutoresizingFlexibleHeight;
    [snap addSubview:shade];
    [self.view insertSubview:snap aboveSubview:_text];
    [snap retain];
    CGRect dest = snap.frame;
    dest.origin.x = forward ? -dest.size.width : dest.size.width;
    [UIView beginAnimations:@"fyFlip" context:snap];
    [UIView setAnimationDuration:0.26];
    [UIView setAnimationCurve:UIViewAnimationCurveEaseOut];
    [UIView setAnimationDelegate:self];
    [UIView setAnimationDidStopSelector:@selector(flipDidStop:finished:context:)];
    snap.frame = dest;
    [UIView commitAnimations];
}
- (void)nextPage
{
    if ([_pageMode isEqualToString:@"scroll"]) return;
    if ([_pageMode isEqualToString:@"book"]) [self animateCurl:YES];
    else [self animateCoverFlip:YES];
    if (_page + 1 < _pagesCount) { _page++; [self renderPage]; }
    else if (_idx + 1 < (NSInteger)_chapters.count) {
        _idx++; _page = 0;
        [self loadChapterAtIndex:_idx];
    }
    [self finishCurl];
}
- (void)prevPage
{
    if ([_pageMode isEqualToString:@"scroll"]) return;
    if ([_pageMode isEqualToString:@"book"]) [self animateCurl:NO];
    else [self animateCoverFlip:NO];
    if (_page > 0) { _page--; [self renderPage]; }
    else if (_idx > 0) {
        _idx--; _page = 0;
        [self loadChapterAtIndex:_idx];
    }
    [self finishCurl];
}
// 按需读取第 i 章的正文：离线时从磁盘单章读取（_chapters 为索引数组，不含 content），
// 在线时从已缓存到内存的章节数组读取。这样离线阅读不再把整本书正文常驻内存。
- (NSString *)contentOfChapterAtIndex:(NSInteger)i
{
    if (i < 0 || i >= (NSInteger)_chapters.count) return @"";
    NSDictionary *c = [_chapters objectAtIndex:i];
    if (_offline) {
        NSString *iid = [c objectForKey:@"iid"] ?: @"";
        return [[FYOfflineStore chapterOfBook:_bid iid:iid] objectForKey:@"content"] ?: @"";
    }
    return [c objectForKey:@"content"] ?: @"";
}

// 只保留当前章前后 3 章正文，其余释放（iPhone 4s 256MB RAM 友好）
- (void)pruneChapterMemory
{
    if (_offline) return;
    for (NSInteger i = 0; i < (NSInteger)_chapters.count; i++) {
        NSInteger d = i - _idx;
        if (d < -3 || d > 3) {
            NSDictionary *c = [_chapters objectAtIndex:i];
            if ([c objectForKey:@"content"]) {
                NSMutableDictionary *m = [NSMutableDictionary dictionaryWithDictionary:c];
                [m removeObjectForKey:@"content"];
                [_chapters replaceObjectAtIndex:i withObject:m];
            }
        }
    }
}

- (void)loadChapterAtIndex:(NSInteger)i
{
    if (i < 0 || i >= (NSInteger)_chapters.count) return;
    _idx = i;
    _joinedNext = -1;   // 切章后重新计算无缝拼接
    _loadingNext = NO;
    [self pruneChapterMemory];
    NSDictionary *c = [_chapters objectAtIndex:i];
    NSString *content = [self contentOfChapterAtIndex:i];
    if (!_offline && !content.length) {
        _loadPct = 0;
        [_loadTimer invalidate];
        _loadTimer = [NSTimer scheduledTimerWithTimeInterval:0.2 target:self selector:@selector(loadTick) userInfo:nil repeats:YES];
        [[FYLoadingView showInView:self.view text:@"正在加载本章…"] setProgress:0.08];
        NSString *iid = [c objectForKey:@"iid"] ?: @"";
        __block FYReaderVC *me = self;
        [FYNetwork getData:@"/api/v1/chapters/full" params:@{@"book_id": _bid, @"item_ids": iid}
                   success:^(id d) {
            [me->_loadTimer invalidate]; me->_loadTimer = nil;
            [FYLoadingView hideInView:me.view];
            NSDictionary *body = [d isKindOfClass:[NSDictionary class]] ? d : @{};
            NSDictionary *wrapped = [body objectForKey:@"data"];
            if ([wrapped isKindOfClass:[NSDictionary class]]) body = wrapped;
            NSDictionary *infos = [body objectForKey:@"item_infos"] ?: @{};
            NSDictionary *ch = [infos objectForKey:iid] ?: @{};
            NSString *cv = [ch objectForKey:@"content"] ?: @"";
            if (me && i == me->_idx) {
                NSMutableDictionary *m = [NSMutableDictionary dictionaryWithDictionary:[me->_chapters objectAtIndex:i]];
                [m setObject:(cv.length ? cv : @"（本章暂时没有内容）") forKey:@"content"];
                [me->_chapters replaceObjectAtIndex:i withObject:m];
                [me loadChapterAtIndex:i];
            }
        } failure:^(NSError *e) {
            [me->_loadTimer invalidate]; me->_loadTimer = nil;
            [FYLoadingView hideInView:me.view];
            if (me && i == me->_idx) {
                NSMutableDictionary *m = [NSMutableDictionary dictionaryWithDictionary:[me->_chapters objectAtIndex:i]];
                [m setObject:@"本章加载失败，请点「下一章」后返回重试" forKey:@"content"];
                [me->_chapters replaceObjectAtIndex:i withObject:m];
                [me loadChapterAtIndex:i];
            }
        }];
        content = @"";
    } else {
        [_loadTimer invalidate]; _loadTimer = nil;
        [FYLoadingView hideInView:self.view];
    }
    NSMutableArray *ps = [NSMutableArray array];
    for (NSString *line in [content componentsSeparatedByString:@"\n"]) {
        NSString *t = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (t.length) [ps addObject:t];
    }
    [_paragraphs release];
    _paragraphs = [ps copy];
    NSString *ct = [c objectForKey:@"title"] ?: @"正文";
    ((UILabel *)[self.view viewWithTag:10]).text = ct;
    [FYOfflineStore setProgress:[c objectForKey:@"iid"] forBook:_bid chapterTitle:ct];
    // 翻章同步更新阅读历史的章节标题
    NSString *bname = [FYOfflineStore favoriteInfo:_bid] ? [[FYOfflineStore favoriteInfo:_bid] objectForKey:@"name"] : nil;
    if (!bname.length) bname = [FYOfflineStore titleOfBook:_bid];
    [FYOfflineStore addHistory:_bid name:bname ?: @"未知书" chapter:ct];
    [self renderPage];
}

// fqapp 风格目录快捷跳转：UIActionSheet 列出前 24 章（4s 内存友好）
- (void)openTOC
{
    if (!_chapters.count) return;
    FYChapterListVC *l = [[FYChapterListVC alloc] initWithChapters:_chapters
                                                           current:_idx delegate:self];
    [self.navigationController pushViewController:l animated:YES];
    [l release];
}
- (void)chapterListDidPick:(NSInteger)idx
{
    if (idx < 0 || idx >= (NSInteger)_chapters.count) return;
    _idx = idx; _page = 0;
    [self loadChapterAtIndex:_idx];
}
- (void)backTap
{
    [self.navigationController popViewControllerAnimated:YES];
}
- (void)showMore
{
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"更多"
                            delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
                            otherButtonTitles:@"书籍简介", @"阅读设置", @"自动滚动", @"跳转到指定章节", nil];
    s.tag = 5;
    [s showInView:self.view];
    [s release];
}
- (void)showBookIntro
{
    NSString *intro = _bookIntro.length ? _bookIntro : @"暂无简介";
    FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"书籍简介" message:intro
                                    delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
    [a show]; [a release];
}

// fqapp 风格自绘阅读设置面板（白色圆角卡片 + 橙色主色，不再用系统 UIActionSheet）
static UIButton *FYSettingBtn(CGRect r, NSString *t, NSInteger tag, BOOL selected)
{
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = r;
    b.tag = tag;
    b.layer.cornerRadius = 10;
    b.layer.masksToBounds = YES;
    b.layer.borderWidth = 1;
    b.layer.borderColor = [[FYTheme line] CGColor];
    b.backgroundColor = selected ? [FYTheme accent] : [FYTheme canvas];
    [b setTitle:t forState:UIControlStateNormal];
    [b setTitleColor:selected ? [UIColor whiteColor] : [FYTheme ink] forState:UIControlStateNormal];
    b.titleLabel.font = [FYTheme fontSub];
    return b;
}
static UILabel *FYSettingLabel(CGRect r, NSString *t)
{
    UILabel *l = [[[UILabel alloc] initWithFrame:r] autorelease];
    l.text = t;
    l.font = [FYTheme fontSub];
    l.textColor = [FYTheme inkSub];
    l.backgroundColor = [UIColor clearColor];
    return l;
}

- (void)closeSettings
{
    [_settingsPanel removeFromSuperview];
    [_settingsPanel release];
    _settingsPanel = nil;
}

- (void)applyReadSettingsAndClose
{
    _fontSize = MAX(14, MIN(40, [FYTheme fontSize]));
    _lineSpacing = [FYTheme lineSpacing];
    _night = [FYTheme nightMode];
    self.view.backgroundColor = [self pageBackground];
    if ([_pageMode isEqualToString:@"scroll"]) [self renderScrollAll];
    else [self renderPage];
    [self closeSettings];
}

- (void)settingsAction:(UIButton *)b
{
    NSInteger k = b.tag;
    if (k == 900) { [self closeSettings]; return; }
    if (k == 901) [FYTheme setFontSize:[FYTheme fontSize] - 1];
    else if (k == 902) [FYTheme setFontSize:[FYTheme fontSize] + 1];
    else if (k == 910) [FYTheme setLineSpacing:1.4];
    else if (k == 911) [FYTheme setLineSpacing:1.7];
    else if (k == 912) [FYTheme setLineSpacing:1.9];
    else if (k >= 920 && k <= 923) {
        if ([FYTheme powerSaveEnabled]) return;
        [FYTheme setReadTheme:k - 920];
    }
    else if (k == 930) { [self togglePageMode]; [self closeSettings]; return; }
    else if (k == 931) { [self closeSettings]; [self toggleAutoScroll]; return; }
    else if (k == 932) { [self closeSettings]; [self openParaComment]; return; }
    else if (k == 933) { [self closeSettings]; [self showBookIntro]; return; }
    else if (k == 934) [FYTheme setTextAlignment:[FYTheme textAlignment] == 0 ? 1 : 0];
    [self applyReadSettingsAndClose];
}

- (void)showSettings
{
    if (_settingsPanel) { [self closeSettings]; return; }
    CGFloat vw = self.view.bounds.size.width, vh = self.view.bounds.size.height;
    CGFloat ph = 272;
    UIView *mask = [[UIView alloc] initWithFrame:self.view.bounds];
    mask.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    mask.backgroundColor = [UIColor colorWithWhite:0 alpha:.45];
    UITapGestureRecognizer *tg = [[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(closeSettings)] autorelease];
    [mask addGestureRecognizer:tg];

    UIView *p = [[[UIView alloc] initWithFrame:CGRectMake(0, vh - ph, vw, ph)] autorelease];
    p.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    p.backgroundColor = [FYTheme surface];
    p.layer.cornerRadius = 16;
    p.layer.masksToBounds = YES;
    [mask addSubview:p];

    [p addSubview:FYSettingLabel(CGRectMake(14, 10, 120, 24), @"阅读设置")];
    UIButton *close = FYSettingBtn(CGRectMake(vw - 46, 8, 32, 28), @"", 900, NO);
    [close addSubview:[FYIconView icon:FYIconClose tint:[FYTheme inkSub] frame:CGRectMake(6, 2, 20, 20)]];
    [p addSubview:close];
    UIView *hl = [[[UIView alloc] initWithFrame:CGRectMake(0, 40, vw, 1)] autorelease];
    hl.backgroundColor = [FYTheme line];
    [p addSubview:hl];

    CGFloat x0 = 14, lw = 42, bw = (vw - x0 * 2 - lw - 16) / 3;
    // 字号
    [p addSubview:FYSettingLabel(CGRectMake(x0, 52, lw, 30), @"字号")];
    [p addSubview:FYSettingBtn(CGRectMake(x0 + lw + 4, 50, bw, 32), @"A-", 901, NO)];
    [p addSubview:FYSettingBtn(CGRectMake(x0 + lw + 8 + bw, 50, bw, 32),
        [NSString stringWithFormat:@"%ld", (long)_fontSize], 999, NO)];
    [p addSubview:FYSettingBtn(CGRectMake(x0 + lw + 12 + bw * 2, 50, bw, 32), @"A+", 902, NO)];
    // 行距
    [p addSubview:FYSettingLabel(CGRectMake(x0, 94, lw, 30), @"行距")];
    [p addSubview:FYSettingBtn(CGRectMake(x0 + lw + 4, 92, bw, 32), @"紧凑", 910, _lineSpacing < 1.55)];
    [p addSubview:FYSettingBtn(CGRectMake(x0 + lw + 8 + bw, 92, bw, 32), @"适中", 911, _lineSpacing >= 1.55 && _lineSpacing <= 1.8)];
    [p addSubview:FYSettingBtn(CGRectMake(x0 + lw + 12 + bw * 2, 92, bw, 32), @"宽松", 912, _lineSpacing > 1.8)];
    // 背景 4 主题
    [p addSubview:FYSettingLabel(CGRectMake(x0, 136, lw, 30), @"背景")];
    NSArray *bgs = [NSArray arrayWithObjects:@"纸白", @"夜间", @"羊皮", @"护眼", nil];
    UIColor *bcols[4] = {
        [UIColor colorWithRed:0xF4/255.0 green:0xF3/255.0 blue:0xEF/255.0 alpha:1],
        [UIColor colorWithRed:0x17/255.0 green:0x19/255.0 blue:0x1A/255.0 alpha:1],
        [UIColor colorWithRed:0xF5/255.0 green:0xF1/255.0 blue:0xE8/255.0 alpha:1],
        [UIColor colorWithRed:0xE8/255.0 green:0xF1/255.0 blue:0xDF/255.0 alpha:1]
    };
    UIColor *tcols[4] = {
        [FYTheme ink], [UIColor whiteColor], [FYTheme ink], [FYTheme ink]
    };
    CGFloat sw = (vw - x0 * 2 - lw - 24 - 18) / 4;
    for (int i = 0; i < 4; i++) {
        UIButton *b = FYSettingBtn(CGRectMake(x0 + lw + 4 + i * (sw + 6), 134, sw, 32),
                                   [bgs objectAtIndex:i], 920 + i, [FYTheme readTheme] == i);
        b.backgroundColor = bcols[i];
        [b setTitleColor:tcols[i] forState:UIControlStateNormal];
        [p addSubview:b];
    }
    // 翻页 + 对齐
    [p addSubview:FYSettingLabel(CGRectMake(x0, 178, lw, 30), @"翻页")];
    NSString *pm = [_pageMode isEqualToString:@"scroll"] ? @"滚动" : ([_pageMode isEqualToString:@"page"] ? @"上下" : @"左右");
    [p addSubview:FYSettingBtn(CGRectMake(x0 + lw + 4, 176, bw, 32), pm, 930, YES)];
    [p addSubview:FYSettingBtn(CGRectMake(x0 + lw + 8 + bw, 176, bw, 32),
        [FYTheme textAlignment] == 0 ? @"左对齐" : @"首行缩进", 934, NO)];
    [p addSubview:FYSettingBtn(CGRectMake(x0 + lw + 12 + bw * 2, 176, bw, 32), @"自动滚动", 931, NO)];
    // 快捷
    [p addSubview:FYSettingBtn(CGRectMake(x0 + 4, 220, (vw - 24) / 3 - 4, 34), @"段评", 932, NO)];
    [p addSubview:FYSettingBtn(CGRectMake(x0 + 10 + (vw - 24) / 3, 220, (vw - 24) / 3 - 4, 34), @"书籍简介", 933, NO)];
    [p addSubview:FYSettingBtn(CGRectMake(x0 + 16 + ((vw - 24) / 3) * 2, 220, (vw - 24) / 3 - 4, 34), @"关闭", 900, NO)];

    for (UIView *v in p.subviews) {
        if ([v isKindOfClass:[UIButton class]]) [(UIButton *)v addTarget:self action:@selector(settingsAction:) forControlEvents:UIControlEventTouchUpInside];
    }
    [self.view addSubview:mask];
    _settingsPanel = mask;
}

- (void)togglePageMode
{
    if ([_pageMode isEqualToString:@"scroll"]) _pageMode = @"page";
    else if ([_pageMode isEqualToString:@"page"]) _pageMode = @"book";
    else _pageMode = @"scroll";
    [[NSUserDefaults standardUserDefaults] setObject:_pageMode forKey:kPageModeKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self applyPageModeLayout];
    [self renderPage];
}

- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)b
{
    if (s.tag == 4) {
        // destructiveButtonTitle=nil，otherButton 从 index 0 开始
        NSInteger i = b;
        if (i >= 0 && i < (NSInteger)_chapters.count) {
            _idx = i; _page = 0;
            [self loadChapterAtIndex:_idx];
        }
        return;
    }
    if (s.tag == 5) {
        if (b == 0) [self showBookIntro];
        else if (b == 1) [self showSettings];
        else if (b == 2) {
            [self toggleAutoScroll];
        } else if (b == 3) {
            FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"跳转到章节"
                message:[NSString stringWithFormat:@"输入章号（1 ~ %ld）", (long)_chapters.count]
                delegate:self cancelButtonTitle:@"取消" otherButtonTitles:@"跳转", nil];
            a.alertViewStyle = UIAlertViewStylePlainTextInput;
            a.tag = 303;
            [a show]; [a release];
        }
        return;
    }
    if (s.tag == 3) {
        // fqapp 段落三级菜单
        if (b == 0) {
            [[UIPasteboard generalPasteboard] setString:[_paragraphs objectAtIndex:MIN((NSUInteger)_paraNo, _paragraphs.count - 1)] ?: @""];
        } else if (b == 1) {
            FYToneVC *t = [[FYToneVC alloc] initWithBookId:_bid chapter:[[_chapters objectAtIndex:_idx] objectForKey:@"iid"] ?: @""];
            [self.navigationController pushViewController:t animated:YES];
            [t release];
        } else if (b == 2) {
            NSString *key = [NSString stringWithFormat:@"fy_bm_%@_%ld", _bid, (long)_paraNo];
            [[NSUserDefaults standardUserDefaults] setObject:[[_chapters objectAtIndex:_idx] objectForKey:@"iid"] ?: @"" forKey:key];
            [[NSUserDefaults standardUserDefaults] synchronize];
            FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"已加入书签" message:nil delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
            [a show]; [a release];
        } else if (b == 3) {
            [self openParaComment];
        } else if (b == 4) {
            FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"搜索" message:[NSString stringWithFormat:@"第%ld段内容已复制，可到书城搜索", (long)(_paraNo + 1)] delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
            [a show]; [a release];
        } else if (b == 5) {
            FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"分享" message:[NSString stringWithFormat:@"%@/book/%@", [FYNetwork siteURL], _bid] delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
            [a show]; [a release];
        }
        return;
    }
    if (s.tag == 1) {
        NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
        if (b == 0) { [FYTheme setFontSize:[FYTheme fontSize] - 1]; }
        else if (b == 1) { [FYTheme setFontSize:[FYTheme fontSize] + 1]; }
        else if (b == 2) { [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"fy_font_v1"]; }
        else if (b == 3) { [FYTheme setLineSpacing:[FYTheme lineSpacing] > 1.8 ? 1.4 : ([FYTheme lineSpacing] < 1.6 ? 1.9 : 1.7)]; }
        else if (b == 4) { [FYTheme setTextAlignment:[FYTheme textAlignment] == 0 ? 1 : 0]; }
        else if (b == 5) {
            if ([FYTheme powerSaveEnabled]) return;  // 省电模式禁用主题切换
            // 循环 4 主题：纸白→夜间→sepia护眼→绿色→纸白
            [FYTheme setReadTheme:([FYTheme readTheme] + 1) % 4];
        }
        else if (b == 6) { [self togglePageMode]; }
        else if (b == 7) { [self openParaComment]; }
        else if (b == 8) { [self showBookIntro]; return; }
        else if (b == 9) { [self toggleAutoScroll]; return; }
        else return;
        [[NSUserDefaults standardUserDefaults] synchronize];
        _fontSize = MAX(14, MIN(40, [FYTheme fontSize]));
        _lineSpacing = [FYTheme lineSpacing];
        _night = [FYTheme nightMode];
        self.view.backgroundColor = [self pageBackground];
        if ([_pageMode isEqualToString:@"scroll"]) [self renderScrollAll];
        else [self renderPage];
    } else if (s.tag == 2 && b == 0) {
        if (_progressAlert) { [_progressAlert release]; _progressAlert = nil; }  // 防止重复缓存泄漏
        _progressAlert = [[FYAlertView alloc] initWithTitle:@"正在缓存" message:@"0/0 章" delegate:nil cancelButtonTitle:nil otherButtonTitles:nil];
        [_progressAlert show];
        [FYNetwork fetchAllChapters:_bid
                           progress:^(NSInteger done, NSInteger total) {
            [_progressAlert setMessage:[NSString stringWithFormat:@"%d/%d 章", (int)done, (int)total]];
        } success:^(NSArray *chapters, NSString *title) {
            [_progressAlert dismissWithClickedButtonIndex:0 animated:YES];
            [_progressAlert release]; _progressAlert = nil;
            [FYOfflineStore saveBook:_bid title:title chapters:chapters];
            FYAlertView *a = [[[FYAlertView alloc] initWithTitle:@"缓存完成" message:[NSString stringWithFormat:@"《%@》共 %lu 章，断网也可阅读", title, (unsigned long)chapters.count] delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil] autorelease];
            [a show];
        } failure:^(NSError *e) {
            [_progressAlert dismissWithClickedButtonIndex:0 animated:YES];
            [_progressAlert release]; _progressAlert = nil;
            FYAlertView *a = [[[FYAlertView alloc] initWithTitle:@"缓存失败" message:[e localizedDescription] delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil] autorelease];
            [a show];
        }];
    }
}

- (void)cacheBook
{
    if (_offline) {
        FYAlertView *a = [[[FYAlertView alloc] initWithTitle:@"已缓存" message:@"这本书已在离线缓存中" delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil] autorelease];
        [a show];
        return;
    }
    FYActionSheet *s = [[[FYActionSheet alloc] initWithTitle:@"缓存整本书到本地？\n缓存后断网也能阅读"
                            delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
                            otherButtonTitles:@"缓存全书", nil] autorelease];
    s.tag = 2;
    [s showInView:self.view];
}

// ===== 段评（对齐网页版：读评论 + 发表） =====
- (void)openParaComment
{
    NSInteger maxPara = (NSInteger)_paragraphs.count;
    if (maxPara < 1) maxPara = 1;
    NSString *iid = [[_chapters objectAtIndex:_idx] objectForKey:@"iid"] ?: @"";
    FYAlertView *a = [[[FYAlertView alloc] initWithTitle:@"段评"
        message:[NSString stringWithFormat:@"输入段落号（1~%ld），查看/发表该段评论", (long)maxPara]
        delegate:self cancelButtonTitle:@"取消" otherButtonTitles:@"查看", nil] autorelease];
    a.alertViewStyle = UIAlertViewStylePlainTextInput;
    [[a textFieldAtIndex:0] setKeyboardType:UIKeyboardTypeNumberPad];
    [[a textFieldAtIndex:0] setText:@"1"];
    a.tag = 300;
    [a show];
}
- (void)loadParaComments
{
    NSString *iid = [[_chapters objectAtIndex:_idx] objectForKey:@"iid"] ?: @"";
    [FYNetwork paraComments:_bid iid:iid para:_paraNo success:^(NSArray *cs) {
        NSMutableString *txt = [NSMutableString string];
        if (!cs.count) [txt appendString:@"还没有段评，来说第一句吧"];
        for (NSDictionary *c in cs) {
            NSString *u = [c objectForKey:@"user"] ?: @"匿名";
            NSString *t = [c objectForKey:@"text"] ?: @"";
            [txt appendFormat:@"%@：%@\n\n", u, t];
        }
        FYAlertView *a = [[[FYAlertView alloc] initWithTitle:[NSString stringWithFormat:@"第%ld段 · 段评", (long)(_paraNo+1)]
            message:txt delegate:self cancelButtonTitle:@"关闭" otherButtonTitles:@"发表评论", nil] autorelease];
        a.tag = 301;
        [a show];
    } failure:^(NSError *e) {
        FYAlertView *a = [[[FYAlertView alloc] initWithTitle:@"段评" message:@"加载失败，请检查网络" delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil] autorelease];
        [a show];
    }];
}
- (void)alertView:(UIAlertView *)a clickedButtonAtIndex:(NSInteger)b
{
    if (a.tag == 303 && b == 1) {
        NSInteger n = [[[a textFieldAtIndex:0] text] integerValue];
        if (n >= 1 && n <= (NSInteger)_chapters.count) [self chapterListDidPick:n - 1];
    } else if (a.tag == 300 && b == 1) {
        NSInteger p = [[[a textFieldAtIndex:0] text] integerValue];
        NSInteger maxPara = (NSInteger)_paragraphs.count;
        if (p < 1) p = 1;
        if (maxPara > 0 && p > maxPara) p = maxPara;
        _paraNo = p - 1;
        [self loadParaComments];
    } else if (a.tag == 301 && b == 1) {
        FYAlertView *in = [[[FYAlertView alloc] initWithTitle:@"发表段评"
            message:[NSString stringWithFormat:@"第%ld段", (long)(_paraNo+1)] delegate:self
            cancelButtonTitle:@"取消" otherButtonTitles:@"发送", nil] autorelease];
        in.alertViewStyle = UIAlertViewStylePlainTextInput;
        in.tag = 302;
        [in show];
    } else if (a.tag == 302 && b == 1) {
        NSString *text = [[a textFieldAtIndex:0] text];
        if (!text.length) return;
        NSString *iid = [[_chapters objectAtIndex:_idx] objectForKey:@"iid"] ?: @"";
        [FYNetwork sendParaComment:_bid iid:iid para:_paraNo text:text success:^{
            [self loadParaComments];  // 刷新列表
        } failure:^(NSError *e) {
            FYAlertView *x = [[[FYAlertView alloc] initWithTitle:@"段评" message:@"发送失败，请检查网络" delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil] autorelease];
            [x show];
        }];
    }
}

- (void)dealloc
{
    [_autoTimer invalidate];
    [_loadTimer invalidate];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(disarmExit) object:nil];
    [_topChrome release]; [_bottomChrome release];
    [_bid release]; [_chapters release]; [_paragraphs release]; [_text release]; [_settingsPanel release]; [_progressAlert release];
    [_bookIntro release];
    [super dealloc];
}

- (void)back
{
    [self.navigationController popViewControllerAnimated:YES];
}
- (void)viewWillAppear:(BOOL)a
{
    [super viewWillAppear:a];
    self.navigationController.navigationBarHidden = YES;
    [_enterTime release]; _enterTime = [[NSDate date] retain];
}
- (void)viewWillDisappear:(BOOL)a
{
    [super viewWillDisappear:a];
    if (_enterTime) {
        [FYOfflineStore addReadSeconds:(NSInteger)[[NSDate date] timeIntervalSinceDate:_enterTime]];
        [_enterTime release]; _enterTime = nil;
    }
}
@end
