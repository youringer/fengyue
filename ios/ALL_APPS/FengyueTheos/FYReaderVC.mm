#import "FYReaderVC.h"
#import "FYOfflineStore.h"
#import "FYNetwork.h"
#import "FYTheme.h"

@interface FYReaderVC ()
- (void)renderPage;
- (void)loadCurrentChapter;
@end

@implementation FYReaderVC
{
    NSString *_bid;
    NSArray *_chapterIndex;   // 仅含 iid/title/file，不含 content（省内存）
    NSInteger _idx;
    BOOL _offline;
    NSDictionary *_singleChapter; // 在线单章模式下的章节内容
    UITextView *_text;
    UILabel *_pageInfo;
    NSInteger _fontSize;
    CGFloat _lineSpacing;
    BOOL _night;
    NSArray *_paragraphs;     // 仅当前章节的段落（翻页时释放重建）
    NSInteger _page;
    NSInteger _pagesCount;
    UIView *_settingsPanel;
    UIAlertView *_progressAlert;
}

// 省电模式强制纯白黑字（墨水屏/OLED 最省电），否则跟随夜间设置
- (UIColor *)pageBackground
{
    if ([FYTheme powerSaveEnabled]) return [UIColor whiteColor];
    return _night ? [UIColor colorWithRed:0.11 green:0.10 blue:0.09 alpha:1] : [FYTheme canvas];
}
- (UIColor *)pageForeground
{
    if ([FYTheme powerSaveEnabled]) return [UIColor blackColor];
    return _night ? [UIColor colorWithRed:0.85 green:0.82 blue:0.78 alpha:1] : [UIColor colorWithRed:0.23 green:0.18 blue:0.14 alpha:1];
}

- (id)initWithBookId:(NSString *)bid index:(NSInteger)idx offline:(BOOL)offline singleChapter:(NSDictionary *)singleChapter
{
    self = [super init];
    if (self) {
        _bid = [bid copy];
        _idx = MAX(0, idx);
        _offline = offline;
        _fontSize = [FYTheme fontSize];
        _lineSpacing = [FYTheme lineSpacing];
        _night = [FYTheme nightMode];
        _page = 0;
        _singleChapter = [singleChapter retain];
        if (_offline) {
            _chapterIndex = [[FYOfflineStore chapterIndexOfBook:bid] retain];
        } else {
            _chapterIndex = [NSArray arrayWithObject:@{@"iid": [singleChapter objectForKey:@"iid"] ?: @"", @"title": [singleChapter objectForKey:@"title"] ?: @"正文"}];
            _chapterIndex = [_chapterIndex retain];
        }
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [self pageBackground];
    CGFloat top = 0, bottom = 44;
    if ([[[UIDevice currentDevice] systemVersion] floatValue] >= 7.0) { top = 20; }

    _text = [[UITextView alloc] initWithFrame:CGRectMake(12, top + 34, 296, self.view.bounds.size.height - top - 34 - bottom - 12)];
    _text.backgroundColor = [UIColor clearColor];
    _text.editable = NO;
    _text.scrollEnabled = NO;
    _text.userInteractionEnabled = NO;
    _text.font = [UIFont systemFontOfSize:_fontSize];
    [self.view addSubview:_text];

    UILabel *titleL = [[[UILabel alloc] initWithFrame:CGRectMake(12, top + 8, 220, 22)] autorelease];
    titleL.text = @"正文";
    titleL.font = [UIFont boldSystemFontOfSize:14];
    titleL.backgroundColor = [UIColor clearColor];
    titleL.textColor = _night ? [UIColor lightGrayColor] : [UIColor darkGrayColor];
    titleL.tag = 10;
    [self.view addSubview:titleL];

    _pageInfo = [[[UILabel alloc] initWithFrame:CGRectMake(236, top + 8, 72, 22)] autorelease];
    _pageInfo.font = [UIFont systemFontOfSize:12];
    _pageInfo.textAlignment = NSTextAlignmentRight;
    _pageInfo.backgroundColor = [UIColor clearColor];
    _pageInfo.textColor = [UIColor grayColor];
    [self.view addSubview:_pageInfo];

    // 左右翻页点击
    UITapGestureRecognizer *tap = [[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tap:)] autorelease];
    tap.delegate = self;
    [self.view addGestureRecognizer:tap];
    // 左右滑动
    UISwipeGestureRecognizer *swipeL = [[[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swipeLeft:)] autorelease];
    swipeL.direction = UISwipeGestureRecognizerDirectionLeft;
    [self.view addGestureRecognizer:swipeL];
    UISwipeGestureRecognizer *swipeR = [[[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swipeRight:)] autorelease];
    swipeR.direction = UISwipeGestureRecognizerDirectionRight;
    [self.view addGestureRecognizer:swipeR];

    // 底部工具条
    UIToolbar *bar = [[[UIToolbar alloc] initWithFrame:CGRectMake(0, self.view.bounds.size.height - 44, 320, 44)] autorelease];
    UIBarButtonItem *back = [[[UIBarButtonItem alloc] initWithTitle:@"目录返回" style:UIBarButtonItemStylePlain target:self action:@selector(back)] autorelease];
    UIBarButtonItem *space = [[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil] autorelease];
    UIBarButtonItem *set = [[[UIBarButtonItem alloc] initWithTitle:@"设置" style:UIBarButtonItemStylePlain target:self action:@selector(showSettings)] autorelease];
    [bar setItems:[NSArray arrayWithObjects:back, space, set, nil]];
    [self.view addSubview:bar];

    [self loadCurrentChapter];
}

// 按需加载当前章节内容（仅当前章节入内存，翻页时释放旧章节）
- (void)loadCurrentChapter
{
    NSDictionary *ch;
    if (_singleChapter) {
        ch = _singleChapter;
    } else if (_offline) {
        if (_idx < 0 || _idx >= (NSInteger)_chapterIndex.count) return;
        NSDictionary *meta = [_chapterIndex objectAtIndex:_idx];
        NSString *iid = [meta objectForKey:@"iid"] ?: @"";
        ch = [FYOfflineStore chapterOfBook:_bid iid:iid];
    } else {
        return;
    }
    NSString *content = [ch objectForKey:@"content"] ?: @"";
    NSMutableArray *ps = [NSMutableArray array];
    for (NSString *line in [content componentsSeparatedByString:@"\n"]) {
        NSString *t = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (t.length) [ps addObject:t];
    }
    [_paragraphs release];
    _paragraphs = [ps copy];
    ((UILabel *)[self.view viewWithTag:10]).text = [ch objectForKey:@"title"] ?: @"正文";
    _page = 0;
    NSString *iid = [ch objectForKey:@"iid"] ?: @"";
    [FYOfflineStore setProgress:iid forBook:_bid chapterTitle:[ch objectForKey:@"title"] ?: @"正文"];
    NSString *bname = [FYOfflineStore favoriteInfo:_bid] ? [[FYOfflineStore favoriteInfo:_bid] objectForKey:@"name"] : nil;
    if (!bname.length) bname = [FYOfflineStore titleOfBook:_bid];
    [FYOfflineStore addHistory:_bid name:bname ?: @"未知书" chapter:[ch objectForKey:@"title"] ?: @"正文"];
    [self renderPage];
}

// 按可视区域估算每页字符数
- (NSInteger)charsPerPage
{
    CGFloat h = _text.frame.size.height;
    CGFloat lineH = _fontSize * _lineSpacing;
    NSInteger lines = (NSInteger)(h / lineH) - 1;
    NSInteger cols = (NSInteger)(_text.frame.size.width / (_fontSize * 0.95));
    return MAX(20, lines * cols);
}

- (void)renderPage
{
    NSInteger cpp = [self charsPerPage];
    NSInteger start = _page * cpp;
    if (start >= (NSInteger)[[_paragraphs componentsJoinedByString:@"\n"] length]) { _page = 0; start = 0; }
    NSString *all = [_paragraphs componentsJoinedByString:@"\n"];
    NSInteger len = (NSInteger)all.length;
    NSInteger end = MIN(start + cpp, len);
    NSString *seg = @"";
    if (start < len) seg = [all substringWithRange:NSMakeRange(start, end - start)];
    // 首行缩进（仅首行对齐方式为 1 时缩进，左对齐不缩进）
    if ([FYTheme textAlignment] == 1) seg = [@"\u3000\u3000" stringByAppendingString:seg];

    NSMutableParagraphStyle *ps = [[[NSMutableParagraphStyle alloc] init] autorelease];
    ps.lineSpacing = (_lineSpacing - 1.0) * _fontSize;
    ps.firstLineHeadIndent = ([FYTheme textAlignment] == 1) ? _fontSize * 1.5 : 0;
    ps.alignment = ([FYTheme textAlignment] == 0) ? NSTextAlignmentLeft : NSTextAlignmentJustified;
    UIColor *fg = [self pageForeground];
    NSDictionary *attrs = [NSDictionary dictionaryWithObjectsAndKeys:
                           [UIFont systemFontOfSize:_fontSize], UITextAttributeFont,
                           fg, UITextAttributeTextColor, ps, NSParagraphStyleAttributeName, nil];
    [_text setAttributedText:[[[NSAttributedString alloc] initWithString:seg attributes:attrs] autorelease]];
    _pagesCount = MAX(1, (len + cpp - 1) / cpp);
    _pageInfo.text = [NSString stringWithFormat:@"%d/%d 页", (int)_page + 1, (int)_pagesCount];
}

- (void)tap:(UITapGestureRecognizer *)g
{
    CGPoint p = [g locationInView:self.view];
    if (p.x < self.view.bounds.size.width / 2) [self prevPage];
    else [self nextPage];
}
- (void)swipeLeft:(id)s { [self nextPage]; }
- (void)swipeRight:(id)s { [self prevPage]; }
- (void)nextPage
{
    if (_singleChapter) return; // 在线单章无下一章
    if (_page + 1 < _pagesCount) { _page++; [self renderPage]; }
    else if (_idx + 1 < (NSInteger)_chapterIndex.count) {
        _idx++; _page = 0;
        [self loadCurrentChapter];
    }
}
- (void)prevPage
{
    if (_singleChapter) return;
    if (_page > 0) { _page--; [self renderPage]; }
    else if (_idx > 0) {
        _idx--; _page = 0;
        [self loadCurrentChapter];
    }
}

- (void)showSettings
{
    UIActionSheet *s = [[[UIActionSheet alloc] initWithTitle:@"阅读设置"
                            delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
                            otherButtonTitles:@"字号 -", @"字号 +", @"行距切换", @"对齐方式切换", @"夜间/日间", nil] autorelease];
    s.tag = 1;
    [s showInView:self.view];
}

- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)b
{
    if (s.tag == 1) {
        NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
        if (b == 0) { [FYTheme setFontSize:[FYTheme fontSize] - 2]; }
        else if (b == 1) { [FYTheme setFontSize:[FYTheme fontSize] + 2]; }
        else if (b == 2) { [FYTheme setLineSpacing:[FYTheme lineSpacing] > 1.8 ? 1.4 : ([FYTheme lineSpacing] < 1.6 ? 1.9 : 1.7)]; }
        else if (b == 3) { [FYTheme setTextAlignment:[FYTheme textAlignment] == 0 ? 1 : 0]; }
        else if (b == 4) {
            if ([FYTheme powerSaveEnabled]) return;  // 省电模式禁用夜间切换
            [FYTheme setNightMode:[FYTheme nightMode] == NO];
        }
        else return;
        [[NSUserDefaults standardUserDefaults] synchronize];
        _fontSize = [FYTheme fontSize];
        _lineSpacing = [FYTheme lineSpacing];
        _night = [FYTheme nightMode];
        self.view.backgroundColor = [self pageBackground];
        [self renderPage];
    } else if (s.tag == 2 && b == 0) {
        _progressAlert = [[UIAlertView alloc] initWithTitle:@"正在缓存" message:@"0/0 章" delegate:nil cancelButtonTitle:nil otherButtonTitles:nil];
        [_progressAlert show];
        [FYNetwork fetchAllChapters:_bid
                           progress:^(NSInteger done, NSInteger total) {
            [_progressAlert setMessage:[NSString stringWithFormat:@"%d/%d 章", (int)done, (int)total]];
        } success:^(NSArray *chapters, NSString *title) {
            [_progressAlert dismissWithClickedButtonIndex:0 animated:YES];
            [FYOfflineStore saveBook:_bid title:title chapters:chapters];
            _chapterIndex = [[FYOfflineStore chapterIndexOfBook:_bid] retain];
            UIAlertView *a = [[[UIAlertView alloc] initWithTitle:@"缓存完成" message:[NSString stringWithFormat:@"《%@》共 %lu 章，断网也可阅读", title, (unsigned long)_chapterIndex.count] delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil] autorelease];
            [a show];
        } failure:^(NSError *e) {
            [_progressAlert dismissWithClickedButtonIndex:0 animated:YES];
            UIAlertView *a = [[[UIAlertView alloc] initWithTitle:@"缓存失败" message:[e localizedDescription] delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil] autorelease];
            [a show];
        }];
    }
}

- (void)dealloc
{
    [_bid release]; [_chapterIndex release]; [_singleChapter release]; [_paragraphs release]; [_text release]; [_settingsPanel release]; [_progressAlert release];
    [super dealloc];
}

- (void)back { [self.navigationController popViewControllerAnimated:YES]; }
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; self.navigationController.navigationBarHidden = YES; }

@end
