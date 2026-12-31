#import "FYReaderVC.h"
#import "FYDialog.h"
#import <QuartzCore/QuartzCore.h>
#import <CoreText/CoreText.h>
#include <math.h>
#import "FYViewControllers.h"
#import "FYOfflineStore.h"
#import "FYNetwork.h"
#import "FYTheme.h"
#import "FYIconView.h"
#import "FYMorePages.h"
#import "FYAudioPlayerVC.h"
#import "FYExtraPages.h"
#import "FYAIReaderVC.h"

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
    // 统一使用 FYTopBarView 通用顶栏（0..44），不再自绘重复顶栏
    CGFloat vw = self.view.bounds.size.width, vh = self.view.bounds.size.height;
    UITableView *tv = [[[UITableView alloc] initWithFrame:CGRectMake(0, 0, vw, vh)
                                                    style:UITableViewStylePlain] autorelease];
    tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    tv.contentInset = UIEdgeInsetsMake(44, 0, 0, 0);
    tv.dataSource = self; tv.delegate = self;
    tv.backgroundColor = [FYTheme surface];
    [self.view addSubview:tv];
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)_chs.count; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"chapcell";
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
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
- (void)loadDirectoryAndOpen;
- (void)applyPageModeLayout;
- (NSString *)contentOfChapterAtIndex:(NSInteger)i;
@end


// ===== iOS 6 原生翻页单页（对齐掌阅 iReader：不透明书页 + 随页卷曲的页眉/页脚）=====
// 关键点：
// 1) UIPageViewController PageCurl 要求每一页 view.opaque = YES 且有不透明实色背景，
//    否则卷页阴影会透视下层、出现黑影/重影（掌阅同样用实色书页）。
// 2) UIViewController.view 懒加载：setAttributedText 可能先于 viewDidLoad 调用，
//    必须把内容暂存并在 viewDidLoad 里真正写入文本框，否则整页空白（字不显示）。
@interface FYReaderPageVC : UIViewController
{
    UITextView *_tv;
    UILabel *_headerL;
    UILabel *_footerL;
    NSAttributedString *_pendingText;
    CGFloat _fontSize;
    UIColor *_bgColor;
    UIColor *_fgColor;
    NSString *_headerText;
    NSString *_footerText;
    NSInteger _index;
    id _owner;   // assign，避免与宿主循环引用
}
- (id)initWithIndex:(NSInteger)idx owner:(id)owner;
- (void)setAttributedText:(NSAttributedString *)s fontSize:(CGFloat)fs
                  background:(UIColor *)bg foreground:(UIColor *)fg
                      header:(NSString *)header footer:(NSString *)footer;
- (NSInteger)index;
@end

// iPad 宽屏正文列：限制最大 580pt 并居中，与分页测量严格一致
static CGFloat FYReaderRailWidth(void) { return (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) ? 248 : 0; }
static CGFloat FYReaderAreaWidth(CGFloat vw) { return MAX(240, vw - FYReaderRailWidth()); }
static CGFloat FYReaderColumnWidth(CGFloat vw) { return MIN(vw, 580); }
static CGFloat FYReaderColumnX(CGFloat vw) { return (vw - FYReaderColumnWidth(vw)) / 2; }

@implementation FYReaderPageVC
- (id)initWithIndex:(NSInteger)idx owner:(id)owner
{
    self = [super init];
    if (self) { _index = idx; _owner = owner; _fontSize = 16; }
    return self;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    // 实色不透明书页，保证原生 PageCurl 阴影正确
    self.view.backgroundColor = _bgColor ?: [UIColor whiteColor];
    self.view.opaque = YES;
    CGRect r = self.view.bounds;
    UIColor *sub = [_fgColor colorWithAlphaComponent:0.48];

    CGFloat cw = FYReaderColumnWidth(r.size.width), cx = FYReaderColumnX(r.size.width);
    // 页眉落在顶部 44pt 菜单区、正文 46..h-58、页脚落在底部菜单区，菜单显隐都不会遮住正文
    _headerL = [[UILabel alloc] initWithFrame:CGRectMake(cx + 14, 14, cw - 28, 16)];
    _headerL.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _headerL.font = [UIFont systemFontOfSize:11];
    _headerL.textColor = sub;
    _headerL.backgroundColor = [UIColor clearColor];
    _headerL.text = _headerText;
    [self.view addSubview:_headerL];

    // 正文区与 paginateText: 的测量区域严格一致（上 46、下 58，UITextView 自带左右/上下 8pt 内边距）
    _tv = [[UITextView alloc] initWithFrame:CGRectMake(cx, 46, cw, r.size.height - 46 - 58)];
    _tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _tv.backgroundColor = [UIColor clearColor];
    _tv.editable = NO;
    _tv.scrollEnabled = NO;
    _tv.font = [FYTheme readerFontOfSize:_fontSize];
    if (_pendingText) [_tv setAttributedText:_pendingText];
    UILongPressGestureRecognizer *lp = [[[UILongPressGestureRecognizer alloc] initWithTarget:_owner
                                                          action:@selector(longPressPara:)] autorelease];
    lp.minimumPressDuration = 0.6;
    [_tv addGestureRecognizer:lp];
    [self.view addSubview:_tv];

    _footerL = [[UILabel alloc] initWithFrame:CGRectMake(cx + 14, r.size.height - 40, cw - 28, 16)];
    _footerL.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    _footerL.font = [UIFont systemFontOfSize:11];
    _footerL.textColor = sub;
    _footerL.backgroundColor = [UIColor clearColor];
    _footerL.textAlignment = NSTextAlignmentCenter;
    _footerL.text = _footerText;
    [self.view addSubview:_footerL];
}
- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    CGRect r = self.view.bounds;
    CGFloat cw = FYReaderColumnWidth(r.size.width), cx = FYReaderColumnX(r.size.width);
    _headerL.frame = CGRectMake(cx + 14, 14, cw - 28, 16);
    _tv.frame = CGRectMake(cx, 46, cw, r.size.height - 46 - 58);
    _footerL.frame = CGRectMake(cx + 14, r.size.height - 40, cw - 28, 16);
}
- (void)setAttributedText:(NSAttributedString *)s fontSize:(CGFloat)fs
                  background:(UIColor *)bg foreground:(UIColor *)fg
                      header:(NSString *)header footer:(NSString *)footer
{
    [_pendingText release]; _pendingText = [s copy];
    _fontSize = fs;
    [_bgColor release]; _bgColor = [bg retain];
    [_fgColor release]; _fgColor = [fg retain];
    [_headerText release]; _headerText = [header copy];
    [_footerText release]; _footerText = [footer copy];
    if (_tv) {
        self.view.backgroundColor = _bgColor;
        _tv.font = [FYTheme readerFontOfSize:_fontSize];
        [_tv setAttributedText:_pendingText];
        _headerL.text = _headerText;
        _footerL.text = _footerText;
    }
}
- (NSInteger)index { return _index; }
- (void)dealloc
{
    [_tv release]; [_headerL release]; [_footerL release];
    [_pendingText release]; [_bgColor release]; [_fgColor release];
    [_headerText release]; [_footerText release];
    [super dealloc];
}
@end


// 用 CoreText 精确测量富文本切片高度：iOS6 上 NSAttributedString boundingRectWithSize 对
// 中文换行 + 行距测量偏大，导致每页只排十几行、下方大片空白；CoreText 与 UITextView 同源，分页能填满。
static CGFloat FYMeasureAttributedHeight(NSAttributedString *sub, CGFloat width)
{
    if (!sub || !sub.length || width < 20) return 0;
    CTFramesetterRef fs = CTFramesetterCreateWithAttributedString((CFAttributedStringRef)sub);
    if (!fs) return 0;
    CGSize fit = CTFramesetterSuggestFrameSizeWithConstraints(fs, CFRangeMake(0, 0), NULL, CGSizeMake(width, 20000), NULL);
    CFRelease(fs);
    return ceil(fit.height);
}

@implementation FYReaderVC
{
    NSString *_bid;
    NSMutableArray *_chapters;   // 在线模式只保留滑动窗口内的正文，避免整本书常驻内存
    NSInteger _idx;
    BOOL _offline;
    UITextView *_text;
    UIPageViewController *_pager;
    NSMutableArray *_pageStrings;
    UILabel *_pageInfo;
    NSInteger _fontSize;
    CGFloat _lineSpacing;
    BOOL _night;
    NSArray *_paragraphs;
    NSInteger _page;
    NSInteger _pagesCount;
    UIView *_settingsPanel;
    FYInlineProgress *_cacheBar;
    NSString *_pageMode;   // @"scroll" @"page" @"book"
    NSInteger _paraNo;     // 当前段评的段落号
    NSString *_bookIntro;  // 书籍简介（对齐 fqapp 阅读页）
    NSString *_bookName;   // 书名（页脚/历史用，避免显示「未知」）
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
    UITableView *_chapterRail; // iPad 常驻目录侧栏（对齐 fqapp DesktopChapterSidebar）
}
- (void)toggleChrome
{
    _chromeShown = !_chromeShown;
    _topChrome.hidden = NO; _bottomChrome.hidden = NO;
    BOOL scrollMode = [_pageMode isEqualToString:@"scroll"];
    _text.hidden = scrollMode ? NO : (_pager != nil);
    _pager.view.hidden = scrollMode;
    [UIView beginAnimations:nil context:nil];
    [UIView setAnimationDuration:0.22];
    [UIView setAnimationCurve:UIViewAnimationCurveEaseOut];
    _topChrome.alpha = _chromeShown ? 1 : 0;
    _bottomChrome.alpha = _chromeShown ? 1 : 0;
    [UIView commitAnimations];
    if (!_chromeShown) _exitArmed = NO;
    [[NSNotificationCenter defaultCenter] postNotificationName:@"FYReaderChromeChanged"
                                                    object:[NSNumber numberWithBool:_chromeShown]];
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

// 已知书名：收藏信息 / 离线缓存标题 / 记住的书名；都没有返回 nil（不产出「未知」）
- (NSString *)knownBookName
{
    if (_bookName.length && ![_bookName isEqualToString:@"未知"]) return _bookName;
    NSDictionary *fav = [FYOfflineStore favoriteInfo:_bid];
    NSString *n = [fav isKindOfClass:[NSDictionary class]] ? [fav objectForKey:@"name"] : nil;
    if (![n isKindOfClass:[NSString class]] || !n.length || [n isEqualToString:@"未知"]) n = [FYOfflineStore titleOfBook:_bid];
    if (![n isKindOfClass:[NSString class]] || !n.length || [n isEqualToString:@"未知"] || [n isEqualToString:@"未知书"]) return nil;
    [_bookName release]; _bookName = [n copy];
    return _bookName;
}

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
        _fontSize = MAX(13, MIN(30, [FYTheme fontSize]));
        _joinedNext = -1;
        _lineSpacing = [FYTheme lineSpacing];
        _night = [FYTheme nightMode];
        _page = 0;
        // fqapp 风格默认覆盖翻页：左右点击翻页，可切仿真/滚动
        _pageMode = [[NSUserDefaults standardUserDefaults] stringForKey:kPageModeKey];
        if (!_pageMode.length) _pageMode = @"book";   // 默认 iOS6 原生仿真翻页
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [self pageBackground];
    // 坐标系已归一（见 FYAppDelegate/FYShellVC）：y=0 就是状态栏下方，不再额外加 20pt
    CGFloat top = 0;
    CGFloat vh = self.view.bounds.size.height;
    CGFloat vw = self.view.bounds.size.width;

    // 正文全屏：无顶栏、无底栏占位（fqapp 沉浸阅读）
    CGFloat areaW = FYReaderAreaWidth(vw), railW = FYReaderRailWidth();
    CGFloat colW = FYReaderColumnWidth(areaW), colX = railW + (areaW - colW) / 2;
    _text = [[UITextView alloc] initWithFrame:CGRectMake(colX, top + 6, colW, vh - top - 18)];
    _text.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _text.delegate = self;
    _text.backgroundColor = [UIColor clearColor];
    _text.editable = NO;
    _text.font = [FYTheme readerFontOfSize:_fontSize];
    [self.view addSubview:_text];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(prefsChanged)
                                                 name:@"FYReaderPrefsChanged" object:nil];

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

    // 应用翻页模式布局
    [self applyPageModeLayout];
    [self installChapterRail];

    // 左右翻页点击（仅分页模式下生效；滚动模式由滚动条滚动）
    UITapGestureRecognizer *tap = [[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tap:)] autorelease];
    tap.delegate = self;
    [self.view addGestureRecognizer:tap];
    // fqapp 段落长按三级菜单（复制/朗读/划线/书签/搜索/段评/分享）
    UILongPressGestureRecognizer *lp = [[[UILongPressGestureRecognizer alloc] initWithTarget:self
                                          action:@selector(longPressPara:)] autorelease];
    lp.minimumPressDuration = 0.6;
    [_text addGestureRecognizer:lp];
    // 横向滑动翻页交给 UIPageViewController 原生手势处理

    // 底部浮层工具条（默认隐藏，点屏幕中央唤出）
    CGFloat barH = 52;
    _bottomChrome = [[UIView alloc] initWithFrame:CGRectMake(0, vh - barH, vw, barH)];
    _cacheBar = [[FYInlineProgress alloc] initWithFrame:CGRectMake(0, 0, vw, 3)];
    _cacheBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _cacheBar.hidden = YES;
    [self.view addSubview:_cacheBar];
    _bottomChrome.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    _bottomChrome.backgroundColor = [FYTheme surface];
    _bottomChrome.alpha = 0;
    _bottomChrome.hidden = YES;
    UIView *topLine = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, vw, 1)] autorelease];
    topLine.backgroundColor = [FYTheme line];
    topLine.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [_bottomChrome addSubview:topLine];
    NSArray *titles = [NSArray arrayWithObjects:@"返回", @"目录", @"听书", @"上一章", @"下一章", @"设置", nil];
    FYIconKind bKinds[] = {FYIconBack, FYIconList, FYIconHeadphones, FYIconSkipBack, FYIconSkipForward, FYIconSettings};
    SEL sels[] = {@selector(back), @selector(openTOC), @selector(openListen), @selector(prevChapter), @selector(nextChapter), @selector(showSettings)};
    CGFloat bw = _bottomChrome.bounds.size.width / 6;
    for (int i = 0; i < 6; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(i * bw, 1, bw, barH - 1);
        b.backgroundColor = [UIColor clearColor];
        b.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        UIColor *bc = (i == 5 || i == 2 || i == 0) ? [FYTheme accent] : [FYTheme ink];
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
    NSString *bname = [self knownBookName];
    if (bname.length) [FYOfflineStore addHistory:_bid name:bname chapter:ctitle];

    if (!_offline && !_chapters.count) {
        [self loadDirectoryAndOpen];
    } else if (!_offline && !content.length) {
        [self loadChapterAtIndex:_idx];
    } else {
        [self renderPage];
    }
    // 书籍简介 + 书名回填（对齐 fqapp 阅读页；书名缺失时从详情补，修掉页脚/首页「未知」）
    [FYNetwork bookDetail:_bid success:^(NSDictionary *info) {
        [_bookIntro release];
        _bookIntro = [[info objectForKey:@"abstract"] ?: [info objectForKey:@"description"] ?: @"" copy];
        NSString *real = [info objectForKey:@"book_name"];
        if (![real isKindOfClass:[NSString class]] || !real.length) real = [info objectForKey:@"name"];
        if (![real isKindOfClass:[NSString class]] || !real.length) real = [info objectForKey:@"title"];
        if ([real isKindOfClass:[NSString class]] && real.length) {
            [_bookName release];
            _bookName = [real copy];
            [FYOfflineStore rememberBookName:real forBook:_bid];
        }
        NSString *cu = [FYNetwork coverURLFromBook:info];
        if (cu.length) [FYOfflineStore rememberCover:cu forBook:_bid];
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

// 「继续阅读」等入口可能只有书 id 没有目录：自动拉取目录并按上次进度定位
- (void)loadDirectoryAndOpen
{
    if (_offline || !_bid.length) return;
    [[FYLoadingView showInView:self.view text:@"正在加载目录…"] setProgress:0.1];
    FYReaderVC *me = self;
    [FYNetwork getData:[NSString stringWithFormat:@"/api/v1/books/%@/directory", _bid] params:nil
               success:^(id d) {
        [FYLoadingView hideInView:me.view];
        NSArray *its = [FYNetwork extractDirectoryItems:d];
        NSMutableArray *chs = [NSMutableArray arrayWithCapacity:its.count];
        for (NSDictionary *it in its) {
            NSString *iid = [it objectForKey:@"item_id"];
            if (![iid isKindOfClass:[NSString class]] || !iid.length) continue;
            NSString *tt = [it objectForKey:@"title"];
            [chs addObject:@{@"iid": iid,
                             @"title": ([tt isKindOfClass:[NSString class]] && tt.length) ? tt : @"正文"}];
        }
        if (!chs.count) { me->_text.text = @"目录加载失败，请返回重试"; return; }
        NSInteger idx = 0;
        NSString *last = [FYOfflineStore lastChapterOfBook:me->_bid];
        for (NSInteger i = 0; i < (NSInteger)chs.count; i++) {
            if ([[[chs objectAtIndex:i] objectForKey:@"iid"] isEqual:last]) { idx = i; break; }
        }
        [me updateChapters:chs index:idx];
    } failure:^(NSError *e) {
        [FYLoadingView hideInView:me.view];
        me->_text.text = @"目录加载失败，请返回重试";
    }];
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

// iPad 阅读页常驻目录侧栏（参考 fqapp DesktopChapterSidebar：248pt）
- (void)installChapterRail
{
    if (FYReaderRailWidth() <= 0) return;
    CGFloat vh = self.view.bounds.size.height;
    CGFloat rw = FYReaderRailWidth();
    _chapterRail = [[UITableView alloc] initWithFrame:CGRectMake(0, 44, rw, MAX(100, vh - 96))
                                               style:UITableViewStylePlain];
    _chapterRail.autoresizingMask = UIViewAutoresizingFlexibleHeight;
    _chapterRail.backgroundColor = [FYTheme surface];
    _chapterRail.separatorStyle = UITableViewCellSeparatorStyleNone;
    _chapterRail.dataSource = self;
    _chapterRail.delegate = self;
    UIView *hd = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, rw, 40)] autorelease];
    hd.backgroundColor = [FYTheme surface];
    UILabel *hl = [[[UILabel alloc] initWithFrame:CGRectMake(12, 10, rw - 24, 20)] autorelease];
    hl.text = @"目录";
    hl.font = [FYTheme fontBody];
    hl.textColor = [FYTheme ink];
    hl.backgroundColor = [UIColor clearColor];
    [hd addSubview:hl];
    UIView *ln = [[[UIView alloc] initWithFrame:CGRectMake(0, 39, rw, 1)] autorelease];
    ln.backgroundColor = [FYTheme line];
    [hd addSubview:ln];
    _chapterRail.tableHeaderView = hd;
    [self.view insertSubview:_chapterRail atIndex:0];
    [self layoutReaderArea];
}
- (void)layoutReaderArea
{
    CGFloat vw = self.view.bounds.size.width, vh = self.view.bounds.size.height;
    CGFloat rw = FYReaderRailWidth(), areaW = FYReaderAreaWidth(vw);
    CGFloat colW = FYReaderColumnWidth(areaW), colX = rw + (areaW - colW) / 2;
    CGFloat top = 0;
    _text.frame = CGRectMake(colX, top + 4, colW, MAX(100, vh - top - 58));
    _pager.view.frame = CGRectMake(rw, 0, areaW, vh);
    _chapterRail.frame = CGRectMake(0, 44, rw, MAX(100, vh - 96));
}
- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    if (_chapterRail) [self layoutReaderArea];
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s
{
    return (NSInteger)_chapters.count;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"fypadchapcell";
    FYBaseCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    NSDictionary *ch = [_chapters objectAtIndex:ip.row];
    [c fySetTitle:[NSString stringWithFormat:@"%ld. %@", (long)(ip.row + 1),
                   [ch objectForKey:@"title"] ?: @"正文"]
         subtitle:nil accessory:NO];
    [c fySetTitleFont:[UIFont systemFontOfSize:13]
                color:(ip.row == _idx ? [FYTheme accent] : [FYTheme ink])];
    c.backgroundColor = [FYTheme surface];
    return c;
}
- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip { return 38; }
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    if (ip.row < (NSInteger)_chapters.count) [self loadChapterAtIndex:ip.row];
}
- (void)applyPageModeLayout
{
    // 滚动模式：全文可滚动，不分页
    // 分页/仿真书模式：不可滚动，按字符分页（iOS6 UITextView 不支持多列，book 模式退化为分页）
    if ([_pageMode isEqualToString:@"scroll"]) {
        _text.scrollEnabled = YES;
        _text.userInteractionEnabled = YES;
        _text.hidden = NO;
        _pager.view.hidden = YES;
    } else {
        _text.scrollEnabled = NO;
        _text.userInteractionEnabled = NO;
        _pager.view.hidden = NO;
        _text.hidden = (_pager != nil);
    }
}

// 构造整章富文本：段间 \n，缩进模式在段首插入两个全角空格（不用 firstLineHeadIndent，
// 这样任意切片从段中开始时不会多缩进，分页测量与最终渲染完全一致）
- (NSAttributedString *)chapterAttributedString
{
    BOOL indentOn = ([FYTheme textAlignment] == 1);
    NSString *indent = @"\u3000\u3000";
    NSMutableString *text = [NSMutableString string];
    for (NSString *para in _paragraphs) {
        if (!para.length) continue;
        if (text.length) [text appendString:@"\n"];
        if (indentOn) [text appendString:indent];
        [text appendString:para];
    }
    NSMutableParagraphStyle *ps = [[[NSMutableParagraphStyle alloc] init] autorelease];
    ps.lineSpacing = (_lineSpacing - 1.0) * _fontSize;
    ps.alignment = NSTextAlignmentLeft;
    ps.lineBreakMode = NSLineBreakByWordWrapping;
    NSDictionary *attrs = [NSDictionary dictionaryWithObjectsAndKeys:
                           [FYTheme readerFontOfSize:_fontSize], UITextAttributeFont,
                           [self pageForeground], UITextAttributeTextColor, ps, NSParagraphStyleAttributeName, nil];
    return [[[NSAttributedString alloc] initWithString:text attributes:attrs] autorelease];
}

// 按真实排版高度分页：用 boundingRectWithSize 测量富文本切片，段内自动折行且保留 lineSpacing，
// 页面被正文填满，不再出现「手动拆行导致行距丢失 + 每页只放几行大片空白」的问题。
- (NSArray *)paginateAttributed:(NSAttributedString *)attr bodyWidth:(CGFloat)tw bodyHeight:(CGFloat)th
{
    NSMutableArray *pages = [NSMutableArray array];
    if (!attr || !attr.length) {
        [pages addObject:[[[NSAttributedString alloc] initWithString:@""] autorelease]];
        return pages;
    }
    NSString *plain = attr.string;
    NSInteger len = (NSInteger)attr.length;
    NSInteger pos = 0;
    NSInteger maxSlice = 1400;   // 单页最多字符数上限（320 宽 13pt 也放不下这么多）
    while (pos < len) {
        while (pos < len && [plain characterAtIndex:(NSUInteger)pos] == '\n') pos++;
        if (pos >= len) break;
        NSInteger hi = MIN(len, pos + maxSlice);
        // 二分找最大可容纳的结束位置
        NSInteger lo = pos + 1, best = pos + 1;
        while (lo <= hi) {
            NSInteger mid = (lo + hi) / 2;
            NSAttributedString *sub = [attr attributedSubstringFromRange:NSMakeRange((NSUInteger)pos, (NSUInteger)(mid - pos))];
            CGFloat mh = FYMeasureAttributedHeight(sub, tw);
            if (mh <= th + 0.5) { best = mid; lo = mid + 1; }
            else hi = mid - 1;
        }
        if (best <= pos) best = pos + 1;
        [pages addObject:[attr attributedSubstringFromRange:NSMakeRange((NSUInteger)pos, (NSUInteger)(best - pos))]];
        pos = best;
    }
    if (!pages.count) [pages addObject:[attr attributedSubstringFromRange:NSMakeRange(0, 1)]];
    return pages;
}

- (void)renderScrollAll
{
    _text.font = [FYTheme readerFontOfSize:_fontSize];
    [_text setAttributedText:[self chapterAttributedString]];
}

- (void)renderPage
{
    [self applyPageModeLayout];
    // 滚动模式：直接显示全章内容，可滚动阅读
    if ([_pageMode isEqualToString:@"scroll"]) {
        _text.hidden = NO;
        _pager.view.hidden = YES;
        [self renderScrollAll];
        return;
    }

    // 分页 / 仿真翻页：整章富文本按真实排版高度切片
    NSAttributedString *attr = [self chapterAttributedString];
    CGFloat areaW = FYReaderAreaWidth(self.view.bounds.size.width);
    CGFloat cw = FYReaderColumnWidth(areaW);
    CGFloat vh = self.view.bounds.size.height;
    // 正文区与 FYReaderPageVC._tv 完全一致：上 46、下 58；UITextView 固定内边距左右各 8、上下各 8，
    // 再留 2pt 余量避免最后一行被裁
    NSArray *pages = [self paginateAttributed:attr bodyWidth:(cw - 16) bodyHeight:(vh - 46 - 58 - 16 - 2)];
    if (!pages.count) pages = [NSArray arrayWithObject:[[[NSAttributedString alloc] initWithString:@""] autorelease]];
    [_pageStrings release];
    _pageStrings = [pages copy];
    if (_page >= (NSInteger)_pageStrings.count) _page = (NSInteger)_pageStrings.count - 1;
    if (_page < 0) _page = 0;
    _pagesCount = MAX(1, (NSInteger)_pageStrings.count);
    [_chapterRail reloadData];
    _text.font = [FYTheme readerFontOfSize:_fontSize];

    UIPageViewControllerTransitionStyle ts = [_pageMode isEqualToString:@"book"]
        ? UIPageViewControllerTransitionStylePageCurl
        : UIPageViewControllerTransitionStyleScroll;
    if (!_pager || _pager.transitionStyle != ts) {
        [_pager.view removeFromSuperview];
        [_pager release];
        NSDictionary *opts = [NSDictionary dictionaryWithObject:
                              [NSNumber numberWithInteger:UIPageViewControllerSpineLocationMin]
                                                         forKey:UIPageViewControllerOptionSpineLocationKey];
        _pager = [[UIPageViewController alloc] initWithTransitionStyle:ts
                                          navigationOrientation:UIPageViewControllerNavigationOrientationHorizontal
                                                        options:opts];
        _pager.dataSource = self;
        _pager.doubleSided = NO;
        _pager.view.backgroundColor = [self pageBackground];
        _pager.view.opaque = YES;
        _pager.view.frame = CGRectMake(FYReaderRailWidth(), 0,
                                       FYReaderAreaWidth(self.view.bounds.size.width),
                                       self.view.bounds.size.height);
        _pager.view.autoresizingMask = _text.autoresizingMask;
        [self.view insertSubview:_pager.view belowSubview:_bottomChrome];
        [self.view insertSubview:_pager.view belowSubview:_topChrome];
    }
    [self layoutReaderArea];
    _pager.view.hidden = NO;
    _text.hidden = YES;   // 分页/仿真模式下底层滚动文本必须隐藏，避免卷页时透出重影
    [_pager setViewControllers:[NSArray arrayWithObject:[self pageVCAtIndex:_page]]
                     direction:UIPageViewControllerNavigationDirectionForward
                      animated:NO completion:nil];
}
- (FYReaderPageVC *)pageVCAtIndex:(NSInteger)idx
{
    if (idx < 0 || idx >= (NSInteger)_pageStrings.count) return nil;
    FYReaderPageVC *vc = [[[FYReaderPageVC alloc] initWithIndex:idx owner:self] autorelease];
    NSString *chap = _idx < (NSInteger)_chapters.count
        ? ([[_chapters objectAtIndex:_idx] objectForKey:@"title"] ?: @"正文") : @"正文";
    NSString *bname = [self knownBookName];
    if (!bname.length) bname = [[[NSBundle mainBundle] infoDictionary] objectForKey:@"CFBundleDisplayName"] ?: @"阅读";
    NSString *footer = [NSString stringWithFormat:@"%@  ·  %d/%d", bname, (int)idx + 1, (int)_pageStrings.count];
    [vc setAttributedText:[_pageStrings objectAtIndex:idx] fontSize:_fontSize
                 background:[self pageBackground] foreground:[self pageForeground]
                     header:chap footer:footer];
    return vc;
}
- (UIViewController *)pageViewController:(UIPageViewController *)pvc
      viewControllerBeforeViewController:(UIViewController *)vc
{
    NSInteger i = [(FYReaderPageVC *)vc index];
    return i > 0 ? [self pageVCAtIndex:i - 1] : nil;
}
- (UIViewController *)pageViewController:(UIPageViewController *)pvc
       viewControllerAfterViewController:(UIViewController *)vc
{
    NSInteger i = [(FYReaderPageVC *)vc index];
    return i + 1 < (NSInteger)_pageStrings.count ? [self pageVCAtIndex:i + 1] : nil;
}
- (void)pageViewController:(UIPageViewController *)pvc didFinishAnimating:(BOOL)finished
   previousViewControllers:(NSArray *)previousViewControllers transitionCompleted:(BOOL)completed
{
    if (completed && pvc.viewControllers.count) {
        _page = [(FYReaderPageVC *)[pvc.viewControllers objectAtIndex:0] index];
        }
}
- (void)tap:(UITapGestureRecognizer *)g
{
    CGPoint p = [g locationInView:self.view];
    if (p.x < FYReaderRailWidth()) return; // 侧栏点击不触发翻页
    CGFloat w = self.view.bounds.size.width;
    if (_chromeShown) { [self toggleChrome]; return; }
    NSInteger zone = [[NSUserDefaults standardUserDefaults] integerForKey:@"fy_tap_zone_v1"];
    CGFloat edge = (zone == 1) ? 0.38 : 0.28;
    if (zone == 2) {
        [self toggleChrome];
    } else if (p.x < FYReaderRailWidth() + FYReaderAreaWidth(w) * edge) {
        if (![_pageMode isEqualToString:@"scroll"]) [self prevPage];
    } else if (p.x > FYReaderRailWidth() + FYReaderAreaWidth(w) * (1 - edge)) {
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
- (void)toggleAutoScroll
{
    if (_autoTimer) {
        [_autoTimer invalidate]; _autoTimer = nil;
        [FYToast showInView:self.view text:@"自动滚动已停止"];
        return;
    }
    if (![_pageMode isEqualToString:@"scroll"]) {
        _pageMode = @"scroll";
        [[NSUserDefaults standardUserDefaults] setObject:_pageMode forKey:kPageModeKey];
        [[NSUserDefaults standardUserDefaults] synchronize];
        [self applyPageModeLayout];
    }
    _autoTimer = [NSTimer scheduledTimerWithTimeInterval:0.1 target:self selector:@selector(autoScrollTick:) userInfo:nil repeats:YES];
    [FYToast showInView:self.view text:[NSString stringWithFormat:@"%@%@", @"自动滚动", @"已开启，点「更多 → 自动滚动」停止"]];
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
        [FYToast showInView:self.view text:@"已经是最后一章"];
    }
}
- (void)prevChapter
{
    if (_idx > 0) {
        _idx--; _page = 0;
        [self loadChapterAtIndex:_idx];
    } else {
        [FYToast showInView:self.view text:@"已经是第一章"];
    }
}
// 原生翻页：由 UIPageViewController 提供 PageCurl（仿真）/ Scroll（平移）动画
- (void)nextPage
{
    if ([_pageMode isEqualToString:@"scroll"]) return;
    if (_page + 1 < _pagesCount) {
        _page++;
        if (_pager) {
            [_pager setViewControllers:[NSArray arrayWithObject:[self pageVCAtIndex:_page]]
                             direction:UIPageViewControllerNavigationDirectionForward
                              animated:YES completion:nil];
        }
        } else if (_idx + 1 < (NSInteger)_chapters.count) {
        _idx++; _page = 0;
        [self loadChapterAtIndex:_idx];
    }
}
- (void)prevPage
{
    if ([_pageMode isEqualToString:@"scroll"]) return;
    if (_page > 0) {
        _page--;
        if (_pager) {
            [_pager setViewControllers:[NSArray arrayWithObject:[self pageVCAtIndex:_page]]
                             direction:UIPageViewControllerNavigationDirectionReverse
                              animated:YES completion:nil];
        }
        } else if (_idx > 0) {
        _idx--; _page = 0;
        [self loadChapterAtIndex:_idx];
    }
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
        FYReaderVC *me = self;  // 强捕获，避免退出页面后回调访问已释放对象
        [FYNetwork getData:@"/api/v1/chapters/full" params:@{@"book_id": _bid, @"item_ids": iid}
                   success:^(id d) {
            [me->_loadTimer invalidate]; me->_loadTimer = nil;
            [FYLoadingView hideInView:me.view];
            NSDictionary *body = [d isKindOfClass:[NSDictionary class]] ? d : @{};
            NSDictionary *wrapped = [body objectForKey:@"data"];
            if ([wrapped isKindOfClass:[NSDictionary class]]) body = wrapped;
            NSDictionary *infos = [body objectForKey:@"item_infos"];
            if (![infos isKindOfClass:[NSDictionary class]]) infos = @{};
            NSDictionary *ch = [infos objectForKey:iid];
            if (![ch isKindOfClass:[NSDictionary class]]) ch = @{};
            NSString *cv = [ch objectForKey:@"content"];
            if (![cv isKindOfClass:[NSString class]]) cv = @"";
            if (me && i == me->_idx) {
                if (cv.length && i >= 0 && i < (NSInteger)me->_chapters.count) {
                    NSMutableDictionary *m = [NSMutableDictionary dictionaryWithDictionary:[me->_chapters objectAtIndex:i]];
                    [m setObject:cv forKey:@"content"];
                    [me->_chapters replaceObjectAtIndex:i withObject:m];
                    [me loadChapterAtIndex:i];
                } else {
                    // /chapters/full 空正文：回落单章 novel/toutiao 接口
                    [FYNetwork chapterContent:iid completion:^(NSString *fc, NSString *ft) {
                        if (!me || i != me->_idx) return;
                        NSMutableDictionary *m = [NSMutableDictionary dictionaryWithDictionary:[me->_chapters objectAtIndex:i]];
                        [m setObject:(fc.length ? fc : @"本章暂时没有内容") forKey:@"content"];
                        if (ft.length) [m setObject:ft forKey:@"title"];
                        [me->_chapters replaceObjectAtIndex:i withObject:m];
                        [me loadChapterAtIndex:i];
                    }];
                }
            }
        } failure:^(NSError *e) {
            [me->_loadTimer invalidate]; me->_loadTimer = nil;
            [FYLoadingView hideInView:me.view];
            if (me && i == me->_idx) {
                // /chapters/full 500 时回落单章 novel/toutiao 接口
                [FYNetwork chapterContent:iid completion:^(NSString *fc, NSString *ft) {
                    if (!me || i != me->_idx) return;
                    NSMutableDictionary *m = [NSMutableDictionary dictionaryWithDictionary:[me->_chapters objectAtIndex:i]];
                    [m setObject:(fc.length ? fc : @"本章加载失败，请点「下一章」后返回重试") forKey:@"content"];
                    if (ft.length) [m setObject:ft forKey:@"title"];
                    [me->_chapters replaceObjectAtIndex:i withObject:m];
                    [me loadChapterAtIndex:i];
                }];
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
    // 翻章同步更新阅读历史的章节标题（书名未知时不写「未知书」占位，等详情回来后补写）
    NSString *bname = [self knownBookName];
    if (bname.length) [FYOfflineStore addHistory:_bid name:bname chapter:ct];
    [self renderPage];
}

// fqapp 风格目录快捷跳转：UIActionSheet 列出前 24 章（4s 内存友好）
- (void)openTOC
{
    if (!_chapters.count) return;
    FYChapterPanelVC *l = [[FYChapterPanelVC alloc] initWithChapters:_chapters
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
- (void)chapterPanelDidPick:(NSInteger)idx
{
    [self chapterListDidPick:idx];
}
- (void)backTap
{
    [self.navigationController popViewControllerAnimated:YES];
}
- (void)prefsChanged
{
    _fontSize = MAX(13, MIN(30, [FYTheme fontSize]));
    _lineSpacing = [FYTheme lineSpacing];
    NSString *m = [[NSUserDefaults standardUserDefaults] stringForKey:kPageModeKey];
    if (m.length) {
        [_pageMode release];
        _pageMode = [m copy];
    }
    self.view.backgroundColor = [self pageBackground];
    [self applyPageModeLayout];
    [self renderPage];
}
- (void)openListen
{
    NSString *iid = _idx < (NSInteger)_chapters.count
        ? ([[_chapters objectAtIndex:_idx] objectForKey:@"iid"] ?: @"") : @"";
    FYAudioPlayerVC *v = [[FYAudioPlayerVC alloc] initWithBookId:_bid
                                                         chapter:iid
                                                            tone:[FYOfflineStore toneId]];
    [self.navigationController pushViewController:v animated:YES];
    [v release];
}
- (void)showMore
{
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"更多"
                            delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
                            otherButtonTitles:@"书籍简介", @"阅读设置", @"自动滚动", @"跳转到指定章节",
                            @"书签与想法", @"书内查找", @"更多偏好", @"AI 阅读", @"读书笔记", nil];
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

// 实时应用阅读设置（面板保持打开，像掌阅一样边调边看）
- (void)applyReadSettingsKeepingPanel
{
    _fontSize = MAX(13, MIN(30, [FYTheme fontSize]));
    _lineSpacing = [FYTheme lineSpacing];
    _night = [FYTheme nightMode];
    self.view.backgroundColor = [self pageBackground];
    if ([_pageMode isEqualToString:@"scroll"]) [self renderScrollAll];
    else [self renderPage];
}

- (void)applyReadSettingsAndClose
{
    [self applyReadSettingsKeepingPanel];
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
    else if (k >= 940 && k <= 943) [FYTheme setFontFamilyIdx:k - 940];
    else if (k == 999) return;   // 字号数字只读
    _fontSize = MAX(13, MIN(30, [FYTheme fontSize]));
    _lineSpacing = [FYTheme lineSpacing];
    [self applyReadSettingsKeepingPanel];
    // 面板保持打开并重绘：字号数字、行距/背景/对齐的选中态实时刷新（掌阅式边调边看）
    [self closeSettings];
    [self showSettings];
}

- (void)showSettings
{
    if (_settingsPanel) { [self closeSettings]; return; }
    if ([_pageMode isEqualToString:@"scroll"]) [self renderScrollAll];
    CGFloat vw = self.view.bounds.size.width, vh = self.view.bounds.size.height;
    CGFloat ph = 314;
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
    // 字体族（系统/宋体/楷体/黑体）——此前只有字号没有字体切换，用户反馈「字体设置不起作用」
    [p addSubview:FYSettingLabel(CGRectMake(x0, 136, lw, 30), @"字体")];
    CGFloat swF = (vw - x0 * 2 - lw - 24 - 18) / 4;
    NSArray *ffNames = [NSArray arrayWithObjects:@"系统", @"宋体", @"楷体", @"黑体", nil];
    for (int i = 0; i < 4; i++) {
        BOOL fsel = ([FYTheme fontFamilyIdx] == i);
        [p addSubview:FYSettingBtn(CGRectMake(x0 + lw + 4 + i * (swF + 6), 134, swF, 32),
                                   [ffNames objectAtIndex:i], 940 + i, fsel)];
    }
    // 背景 4 主题
    [p addSubview:FYSettingLabel(CGRectMake(x0, 178, lw, 30), @"背景")];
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
        BOOL sel = ([FYTheme readTheme] == i);
        UIButton *b = FYSettingBtn(CGRectMake(x0 + lw + 4 + i * (sw + 6), 176, sw, 32),
                                   [bgs objectAtIndex:i], 920 + i, sel);
        b.backgroundColor = bcols[i];
        [b setTitleColor:tcols[i] forState:UIControlStateNormal];
        b.layer.borderWidth = sel ? 2.0 : 1.0;
        b.layer.borderColor = [(sel ? [FYTheme accent] : [FYTheme line]) CGColor];
        [p addSubview:b];
    }
    // 翻页 + 对齐
    [p addSubview:FYSettingLabel(CGRectMake(x0, 220, lw, 30), @"翻页")];
    NSString *pm = [_pageMode isEqualToString:@"scroll"] ? @"滚动" : ([_pageMode isEqualToString:@"page"] ? @"平移" : @"仿真");
    [p addSubview:FYSettingBtn(CGRectMake(x0 + lw + 4, 218, bw, 32), pm, 930, YES)];
    [p addSubview:FYSettingBtn(CGRectMake(x0 + lw + 8 + bw, 218, bw, 32),
        [FYTheme textAlignment] == 0 ? @"左对齐" : @"首行缩进", 934, NO)];
    [p addSubview:FYSettingBtn(CGRectMake(x0 + lw + 12 + bw * 2, 218, bw, 32), @"自动滚动", 931, NO)];
    // 快捷
    [p addSubview:FYSettingBtn(CGRectMake(x0 + 4, 262, (vw - 24) / 3 - 4, 34), @"段评", 932, NO)];
    [p addSubview:FYSettingBtn(CGRectMake(x0 + 10 + (vw - 24) / 3, 262, (vw - 24) / 3 - 4, 34), @"书籍简介", 933, NO)];
    [p addSubview:FYSettingBtn(CGRectMake(x0 + 16 + ((vw - 24) / 3) * 2, 262, (vw - 24) / 3 - 4, 34), @"关闭", 900, NO)];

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
        } else if (b == 4) {
            FYBookmarksVC *v = [[FYBookmarksVC alloc] initWithBookId:_bid chapterTitle:@""];
            [self.navigationController pushViewController:v animated:YES]; [v release];
        } else if (b == 5) {
            NSString *all = [_paragraphs componentsJoinedByString:@"\n"] ?: @"";
            FYFindVC *v = [[FYFindVC alloc] initWithBookId:_bid chapterTitle:@"" content:all];
            [self.navigationController pushViewController:v animated:YES]; [v release];
        } else if (b == 6) {
            FYReaderPrefsVC *v = [[FYReaderPrefsVC alloc] init];
            [self.navigationController pushViewController:v animated:YES]; [v release];
        } else if (b == 8) {
            FYNotesVC *v = [[FYNotesVC alloc] initWithBookId:_bid chapterTitle:@""];
            [self.navigationController pushViewController:v animated:YES]; [v release];
        } else if (b == 7) {
            NSString *all = [_paragraphs componentsJoinedByString:@"\n"] ?: @"";
            NSString *ct = _idx < (NSInteger)_chapters.count
                ? ([[_chapters objectAtIndex:_idx] objectForKey:@"title"] ?: @"正文") : @"正文";
            FYAIReaderVC *v = [[FYAIReaderVC alloc] initWithBookId:_bid chapterTitle:ct content:all];
            [self.navigationController pushViewController:v animated:YES]; [v release];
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
            [FYToast showInView:self.view text:@"已加入书签"];
        } else if (b == 3) {
            [self openParaComment];
        } else if (b == 4) {
            [FYToast showInView:self.view text:[NSString stringWithFormat:@"第%ld段已复制，可到书城搜索", (long)(_paraNo + 1)]];
        } else if (b == 5) {
            [FYToast showInView:self.view text:[NSString stringWithFormat:@"链接：%@/book/%@", [FYNetwork siteURL], _bid] duration:3.0];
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
        _fontSize = MAX(13, MIN(30, [FYTheme fontSize]));
        _lineSpacing = [FYTheme lineSpacing];
        _night = [FYTheme nightMode];
        self.view.backgroundColor = [self pageBackground];
        if ([_pageMode isEqualToString:@"scroll"]) [self renderScrollAll];
        else [self renderPage];
    } else if (s.tag == 2 && b == 0) {
        [_cacheBar setProgress:0];
        _cacheBar.hidden = NO;
        [FYNetwork fetchAllChapters:_bid
                           progress:^(NSInteger done, NSInteger total) {
            [_cacheBar setProgress:(CGFloat)done / MAX(1, total)];
        } success:^(NSArray *chapters, NSString *title) {
            _cacheBar.hidden = YES;
            [FYOfflineStore saveBook:_bid title:title chapters:chapters];
            [FYToast showInView:self.view text:[NSString stringWithFormat:@"%@%@", @"缓存完成", [NSString stringWithFormat:@"《%@》共 %lu 章，断网也可阅读", title, (unsigned long)chapters.count] ?: @""]];
        } failure:^(NSError *e) {
            _cacheBar.hidden = YES;
            [FYToast showInView:self.view text:[NSString stringWithFormat:@"%@%@", @"缓存失败", [e localizedDescription] ?: @""]];
        }];
    }
}

- (void)cacheBook
{
    if (_offline) {
        [FYToast showInView:self.view text:@"已缓存，这本书已在离线缓存中"];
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
    NSString *iid = _idx < (NSInteger)_chapters.count
        ? ([[_chapters objectAtIndex:_idx] objectForKey:@"iid"] ?: @"") : @"";
    NSString *para = (_paraNo >= 0 && _paraNo < (NSInteger)_paragraphs.count)
        ? [_paragraphs objectAtIndex:_paraNo] : @"";
    FYParaCommentsVC *v = [[FYParaCommentsVC alloc] initWithBookId:_bid chapterId:iid
                                                        paragraphNo:_paraNo + 1 text:para];
    [self.navigationController pushViewController:v animated:YES];
    [v release];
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
        [FYToast showInView:self.view text:@"段评加载失败，请检查网络"];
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
            [FYToast showInView:self.view text:@"段评发送失败，请检查网络"];
        }];
    }
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_autoTimer invalidate];
    [_loadTimer invalidate];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(disarmExit) object:nil];
    [_topChrome release]; [_bottomChrome release]; [_pager release]; [_pageStrings release]; [_chapterRail release];
    [_bid release]; [_chapters release]; [_paragraphs release]; [_text release]; [_settingsPanel release]; [_cacheBar release];
    [_bookIntro release]; [_bookName release];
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
