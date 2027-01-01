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
#import "FYOfflineBooksVC.h"

static NSString *kPageModeKey = @"fy_page_mode_v1";

// ===== 正文插图（CoreText RunDelegate + 图片缓存）=====
static NSString * const kFYImageAttrURL = @"FYInlineImageURL";
static NSString * const kFYImageAttrW   = @"FYInlineImageW";
static NSString * const kFYImageAttrH   = @"FYInlineImageH";
typedef struct { CGFloat width; CGFloat height; } FYImgMetrics;
static CGFloat FYImgGetAscent(const void *ref)  { return ((FYImgMetrics *)ref)->height; }
static CGFloat FYImgGetDescent(const void *ref) { return 0; }
static CGFloat FYImgGetWidth(const void *ref)   { return ((FYImgMetrics *)ref)->width; }
static void FYImgDealloc(const void *ref)       { free((void *)ref); }
static const CTRunDelegateCallbacks kFYImgCallbacks = {
    kCTRunDelegateVersion1, FYImgDealloc, FYImgGetAscent, FYImgGetDescent, FYImgGetWidth
};
static BOOL FYIsImageMarker(NSString *line, NSString **outURL)
{
    NSString *s = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (![s hasPrefix:@"[[IMG:"] || ![s hasSuffix:@"]]"] || s.length < 9) return NO;
    NSString *u = [s substringWithRange:NSMakeRange(6, s.length - 8)];
    if (!u.length) return NO;
    if (outURL) *outURL = u;
    return YES;
}
static NSAttributedString *FYInlineImageAttributed(NSString *url, CGFloat maxW, UIColor *fg)
{
    CGFloat w = MIN(240, maxW);
    UIImage *cached = [FYImageStore cachedImage:url];
    CGFloat h = 160;
    if (cached && cached.size.width > 0) {
        h = MIN(360, MAX(80, w * cached.size.height / cached.size.width));
    }
    [FYImageStore prefetch:url];
    FYImgMetrics *m = (FYImgMetrics *)malloc(sizeof(FYImgMetrics));
    m->width = w; m->height = h;
    CTRunDelegateRef d = CTRunDelegateCreate(&kFYImgCallbacks, m);
    CTTextAlignment al = kCTTextAlignmentCenter;
    CTParagraphStyleSetting st[] = {
        { kCTParagraphStyleSpecifierMinimumLineHeight, sizeof(CGFloat), &h },
        { kCTParagraphStyleSpecifierMaximumLineHeight, sizeof(CGFloat), &h },
        { kCTParagraphStyleSpecifierAlignment, sizeof(CTTextAlignment), &al }
    };
    CTParagraphStyleRef ps = CTParagraphStyleCreate(st, 3);
    NSMutableDictionary *attrs = [NSMutableDictionary dictionaryWithObjectsAndKeys:
        (id)d, (id)kCTRunDelegateAttributeName,
        url, kFYImageAttrURL,
        [NSNumber numberWithFloat:w], kFYImageAttrW,
        [NSNumber numberWithFloat:h], kFYImageAttrH,
        (id)ps, (id)kCTParagraphStyleAttributeName,
        (id)[UIFont systemFontOfSize:1], (id)kCTFontAttributeName, nil];
    if (fg) [attrs setObject:(id)[fg CGColor] forKey:(id)kCTForegroundColorAttributeName];
    if (d) CFRelease(d);
    if (ps) CFRelease(ps);
    return [[[NSAttributedString alloc] initWithString:@"\uFFFC" attributes:attrs] autorelease];
}
static BOOL FYDrawInlineImagesInFrame(CTFrameRef frame, CGContextRef ctx)
{
    if (!frame || !ctx) return NO;
    NSArray *lines = (NSArray *)CTFrameGetLines(frame);
    if (!lines.count) return NO;
    CGPoint *origins = (CGPoint *)malloc(sizeof(CGPoint) * lines.count);
    if (!origins) return NO;
    CTFrameGetLineOrigins(frame, CFRangeMake(0, 0), origins);
    BOOL drawn = NO;
    for (CFIndex li = 0; li < (CFIndex)lines.count; li++) {
        CTLineRef line = (CTLineRef)[lines objectAtIndex:li];
        CGFloat x = origins[li].x;
        NSArray *runs = (NSArray *)CTLineGetGlyphRuns(line);
        for (id ro in runs) {
            CTRunRef run = (CTRunRef)ro;
            CGFloat asc = 0, desc = 0;
            CGFloat rw = CTRunGetTypographicBounds(run, CFRangeMake(0, 0), &asc, &desc, NULL);
            NSDictionary *attrs = (NSDictionary *)CTRunGetAttributes(run);
            NSString *url = [attrs objectForKey:kFYImageAttrURL];
            if ([url isKindOfClass:[NSString class]] && url.length) {
                CGFloat ih = [[attrs objectForKey:kFYImageAttrH] floatValue];
                if (ih <= 0) ih = asc + desc;
                CGRect r = CGRectMake(x, origins[li].y - desc, rw, ih);
                UIImage *img = [FYImageStore imageForURL:url];
                if (img) {
                    CGContextSaveGState(ctx);
                    CGContextTranslateCTM(ctx, r.origin.x, r.origin.y + r.size.height);
                    CGContextScaleCTM(ctx, 1, -1);
                    CGContextDrawImage(ctx, CGRectMake(0, 0, r.size.width, r.size.height), img.CGImage);
                    CGContextRestoreGState(ctx);
                } else {
                    CGContextSetStrokeColorWithColor(ctx, [UIColor colorWithWhite:.82 alpha:1].CGColor);
                    CGContextStrokeRect(ctx, CGRectInset(r, 1, 1));
                }
                drawn = YES;
            }
            x += rw;
        }
    }
    free(origins);
    return drawn;
}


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


// ===== CoreText 文本视图：分页测量与屏幕绘制共用同一套 CTFramesetter/CTFrame，
// 保证每一页都被正文按可用高度填满，并且行距/字体（宋体/楷体/黑体）与设置完全一致 =====
@interface FYCTTextView : UIView
{
    NSAttributedString *_attr;
}
- (void)setAttributedString:(NSAttributedString *)s;
- (NSAttributedString *)attributedString;
+ (CGFloat)heightForAttributedString:(NSAttributedString *)s width:(CGFloat)w;
@end

@implementation FYCTTextView
- (id)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.contentMode = UIViewContentModeRedraw;
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(fyImageLoaded:)
                                                     name:FYImageLoadedNotification object:nil];
    }
    return self;
}
- (void)fyImageLoaded:(NSNotification *)n { [self setNeedsDisplay]; }
- (void)setAttributedString:(NSAttributedString *)s
{
    if (_attr == s) return;
    [_attr release];
    _attr = [s copy];
    [self setNeedsDisplay];
}
- (NSAttributedString *)attributedString { return _attr; }
+ (CGFloat)heightForAttributedString:(NSAttributedString *)s width:(CGFloat)w
{
    if (!s || !s.length || w < 10) return 0;
    CTFramesetterRef fs = CTFramesetterCreateWithAttributedString((CFAttributedStringRef)s);
    if (!fs) return 0;
    CGSize fit = CTFramesetterSuggestFrameSizeWithConstraints(fs, CFRangeMake(0, 0), NULL, CGSizeMake(w, 2000000), NULL);
    CFRelease(fs);
    return ceil(fit.height) + 4;
}
- (void)drawRect:(CGRect)rect
{
    (void)rect;
    if (!_attr || !_attr.length) return;
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;
    CGContextSaveGState(ctx);
    // UIKit 的 drawRect 上下文原点已按 y 向下翻转，CoreText 需要翻回标准笛卡尔坐标
    CGContextTranslateCTM(ctx, 0, self.bounds.size.height);
    CGContextScaleCTM(ctx, 1, -1);
    CGContextSetTextMatrix(ctx, CGAffineTransformIdentity);
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathAddRect(path, NULL, CGRectMake(0, 0, self.bounds.size.width, self.bounds.size.height));
    CTFramesetterRef fs = CTFramesetterCreateWithAttributedString((CFAttributedStringRef)_attr);
    if (fs) {
        CTFrameRef frame = CTFramesetterCreateFrame(fs, CFRangeMake(0, 0), path, NULL);
        if (frame) { CTFrameDraw(frame, ctx); FYDrawInlineImagesInFrame(frame, ctx); CFRelease(frame); }
        CFRelease(fs);
    }
    CGPathRelease(path);
    CGContextRestoreGState(ctx);
}
- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; [_attr release]; [super dealloc]; }
@end

// iPad 宽屏正文列：限制最大 580pt 并居中，与分页测量严格一致
static CGFloat FYReaderRailWidth(void) { return (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) ? 248 : 0; }
static CGFloat FYReaderAreaWidth(CGFloat vw) { return MAX(240, vw - FYReaderRailWidth()); }
static CGFloat FYReaderColumnWidth(CGFloat vw) { return MIN(vw, 580); }
static CGFloat FYReaderColumnX(CGFloat vw) { return (vw - FYReaderColumnWidth(vw)) / 2; }

static const CGFloat kFYReaderMarginX = 12;   // 正文左右留白（iReader 风格更饱满）
static const CGFloat kFYReaderBodyTop = 36;   // 正文顶部（页眉/电量状态在留白区）
static const CGFloat kFYReaderBodyBottom = 34; // 正文底部（页脚在留白区）

// ===== iOS 6 原生翻页单页（对齐掌阅 iReader：不透明书页 + 随页卷曲的页眉/页脚）=====
@interface FYReaderPageVC : UIViewController
{
    FYCTTextView *_body;
    UILabel *_headerL;
    UILabel *_footerL;
    NSAttributedString *_pendingText;
    CGFloat _fontSize;
    UIColor *_bgColor;
    UIColor *_fgColor;
    NSString *_headerText;
    NSString *_footerText;
    NSInteger _index;        // 页在 flow 中的下标
    NSInteger _chapIndex;    // 章节下标
    NSInteger _localPage;    // 章内页码
    NSInteger _localTotal;   // 该章总页数
    id _owner;
}
- (id)initWithIndex:(NSInteger)idx owner:(id)owner;
- (void)setAttributedText:(NSAttributedString *)s fontSize:(CGFloat)fs
                background:(UIColor *)bg foreground:(UIColor *)fg
                    header:(NSString *)header footer:(NSString *)footer
                   chapter:(NSInteger)chap local:(NSInteger)local total:(NSInteger)total;
- (NSInteger)index;
- (NSInteger)chapterIndex;
- (NSInteger)localPage;
@end

@implementation FYReaderPageVC
- (id)initWithIndex:(NSInteger)idx owner:(id)owner
{
    self = [super init];
    if (self) { _index = idx; _owner = owner; _fontSize = 16; _chapIndex = 0; }
    return self;
}
- (void)applyFrames
{
    CGRect r = self.view.bounds;
    CGFloat cw = FYReaderColumnWidth(r.size.width), cx = FYReaderColumnX(r.size.width);
    _headerL.frame = CGRectMake(cx + kFYReaderMarginX, 12, cw - 2 * kFYReaderMarginX, 16);
    _body.frame = CGRectMake(cx + kFYReaderMarginX, kFYReaderBodyTop, cw - 2 * kFYReaderMarginX,
                             MAX(40, r.size.height - kFYReaderBodyTop - kFYReaderBodyBottom));
    _footerL.frame = CGRectMake(cx + kFYReaderMarginX, r.size.height - 32, cw - 2 * kFYReaderMarginX, 16);
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = _bgColor ?: [UIColor whiteColor];
    self.view.opaque = YES;
    UIColor *sub = [_fgColor colorWithAlphaComponent:0.48];

    _headerL = [[UILabel alloc] initWithFrame:CGRectZero];
    _headerL.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _headerL.font = [UIFont systemFontOfSize:11];
    _headerL.textColor = sub;
    _headerL.backgroundColor = [UIColor clearColor];
    _headerL.text = _headerText;
    [self.view addSubview:_headerL];

    // 正文使用 CoreText 视图，与分页测量完全同源，页面被文字填满，行距/字体真实生效
    _body = [[FYCTTextView alloc] initWithFrame:CGRectZero];
    _body.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    if (_pendingText) [_body setAttributedString:_pendingText];
    [self.view addSubview:_body];
    UILongPressGestureRecognizer *lp = [[[UILongPressGestureRecognizer alloc] initWithTarget:_owner
                                                          action:@selector(longPressPara:)] autorelease];
    lp.minimumPressDuration = 0.6;
    [self.view addGestureRecognizer:lp];

    _footerL = [[UILabel alloc] initWithFrame:CGRectZero];
    _footerL.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    _footerL.font = [UIFont systemFontOfSize:11];
    _footerL.textColor = sub;
    _footerL.backgroundColor = [UIColor clearColor];
    _footerL.textAlignment = NSTextAlignmentCenter;
    _footerL.text = _footerText;
    [self.view addSubview:_footerL];
    [self applyFrames];
}
- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    [self applyFrames];
}
- (void)setAttributedText:(NSAttributedString *)s fontSize:(CGFloat)fs
                background:(UIColor *)bg foreground:(UIColor *)fg
                    header:(NSString *)header footer:(NSString *)footer
                   chapter:(NSInteger)chap local:(NSInteger)local total:(NSInteger)total
{
    [_pendingText release]; _pendingText = [s copy];
    _fontSize = fs;
    [_bgColor release]; _bgColor = [bg retain];
    [_fgColor release]; _fgColor = [fg retain];
    [_headerText release]; _headerText = [header copy];
    [_footerText release]; _footerText = [footer copy];
    _chapIndex = chap; _localPage = local; _localTotal = total;
    if (_body) {
        self.view.backgroundColor = _bgColor;
        [_body setAttributedString:_pendingText];
        _headerL.text = _headerText;
        _headerL.textColor = [_fgColor colorWithAlphaComponent:0.48];
        _footerL.text = _footerText;
        _footerL.textColor = [_fgColor colorWithAlphaComponent:0.48];
    }
}
- (NSInteger)index { return _index; }
- (NSInteger)chapterIndex { return _chapIndex; }
- (NSInteger)localPage { return _localPage; }
- (void)dealloc
{
    [_body release]; [_headerL release]; [_footerL release];
    [_pendingText release]; [_bgColor release]; [_fgColor release];
    [_headerText release]; [_footerText release];
    [super dealloc];
}
@end

// 用 CoreText 属性构造整章富文本：字体族、字号、行距（行高 = 字号 × 倍率）、前景色都用 CT 原生键，
// 与 FYCTTextView / FYPaginateAttributed 同一引擎，彻底避免 UITextView 忽略 NSParagraphStyle 导致的
// 「测量按 1.7 倍行距、显示按单倍行距 → 每页只排半页、下面大片空白」。
static NSAttributedString *FYBuildChapterAttributed(NSArray *paragraphs, CGFloat fontSize, CGFloat lineSpacing,
                                                    UIColor *fg, BOOL indentOn)
{
    NSMutableAttributedString *out = [[[NSMutableAttributedString alloc] initWithString:@""] autorelease];
    CGFloat lineHeight = MAX(fontSize, fontSize * lineSpacing);
    CGFloat paraSpacing = MAX(2.0, fontSize * 0.22);
    CTTextAlignment al = kCTTextAlignmentLeft;
    CTLineBreakMode lb = kCTLineBreakByWordWrapping;
    CTParagraphStyleSetting settings[] = {
        { kCTParagraphStyleSpecifierMinimumLineHeight, sizeof(CGFloat), &lineHeight },
        { kCTParagraphStyleSpecifierMaximumLineHeight, sizeof(CGFloat), &lineHeight },
        { kCTParagraphStyleSpecifierParagraphSpacing, sizeof(CGFloat), &paraSpacing },
        { kCTParagraphStyleSpecifierLineBreakMode, sizeof(CTLineBreakMode), &lb },
        { kCTParagraphStyleSpecifierAlignment, sizeof(CTTextAlignment), &al }
    };
    CTParagraphStyleRef ctps = CTParagraphStyleCreate(settings, 5);
    UIFont *uf = [FYTheme readerFontOfSize:fontSize];
    CTFontRef ctFont = CTFontCreateWithName((CFStringRef)(uf.fontName ?: @"Helvetica"), fontSize, NULL);
    UIFont *titleUF = [UIFont boldSystemFontOfSize:fontSize + 2];
    CTFontRef ctTitleFont = CTFontCreateWithName((CFStringRef)(titleUF.fontName ?: @"Helvetica-Bold"), fontSize + 2, NULL);
    CGColorRef fgColor = [fg isKindOfClass:[UIColor class]] ? [fg CGColor] : NULL;
    NSMutableParagraphStyle *ps = [[[NSMutableParagraphStyle alloc] init] autorelease];
    ps.minimumLineHeight = lineHeight;
    ps.maximumLineHeight = lineHeight;
    ps.paragraphSpacing = paraSpacing;
    NSUInteger count = paragraphs.count;
    for (NSUInteger pi = 0; pi < count; pi++) {
        NSString *para = [paragraphs objectAtIndex:pi];
        if (![para isKindOfClass:[NSString class]] || !para.length) continue;
        // 章首标题【xxx】：加粗放大并用主题色，iReader / fqapp 风格每章开头都有清晰标题
        BOOL isTitle = (para.length <= 64 && [para hasPrefix:@"【"] && [para hasSuffix:@"】"]);
        NSString *imgURL = nil;
        if (FYIsImageMarker(para, &imgURL)) {
            [out appendAttributedString:FYInlineImageAttributed(imgURL, 240, fg)];
            if (pi + 1 < count) [out appendAttributedString:[[[NSAttributedString alloc] initWithString:@"\n"] autorelease]];
            continue;
        }
        NSMutableString *line = [NSMutableString string];
        if (indentOn && !isTitle) [line appendString:@"\u3000\u3000"];
        [line appendString:para];
        NSMutableDictionary *attrs = [NSMutableDictionary dictionary];
        CTFontRef cf = isTitle ? ctTitleFont : ctFont;
        if (cf) [attrs setObject:(id)cf forKey:(NSString *)kCTFontAttributeName];
        if (fgColor) [attrs setObject:(id)fgColor forKey:(NSString *)kCTForegroundColorAttributeName];
        if (ctps) [attrs setObject:(id)ctps forKey:(NSString *)kCTParagraphStyleAttributeName];
        [attrs setObject:ps forKey:NSParagraphStyleAttributeName];
        if (isTitle) {
            UIColor *accent = [FYTheme accent];
            if (accent) [attrs setObject:(id)[accent CGColor] forKey:(NSString *)kCTForegroundColorAttributeName];
        }
        [out appendAttributedString:[[[NSAttributedString alloc] initWithString:line attributes:attrs] autorelease]];
        if (pi + 1 < count) {
            [out appendAttributedString:[[[NSAttributedString alloc] initWithString:@"\n" attributes:attrs] autorelease]];
        }
    }
    if (ctFont) CFRelease(ctFont);
    if (ctTitleFont) CFRelease(ctTitleFont);
    if (ctps) CFRelease(ctps);
    return out;
}

static NSArray *FYParagraphsFromContent(NSString *content)
{
    NSMutableArray *ps = [NSMutableArray array];
    for (NSString *line in [content componentsSeparatedByString:@"\n"]) {
        NSString *t = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (t.length) [ps addObject:t];
    }
    return ps;
}

// 精确分页：CTFrameGetVisibleStringRange 返回当前 (width, height) 下真正能放下的字符范围，
// 切片与最终绘制使用同一套 framesetter，每页恰好填满、不溢出也不留大片空白。
static NSArray *FYPaginateAttributed(NSAttributedString *attr, CGFloat width, CGFloat height)
{
    NSMutableArray *pages = [NSMutableArray array];
    if (!attr || !attr.length || width < 20 || height < 20) {
        [pages addObject:[[[NSAttributedString alloc] initWithString:@""] autorelease]];
        return pages;
    }
    CTFramesetterRef fs = CTFramesetterCreateWithAttributedString((CFAttributedStringRef)attr);
    if (!fs) {
        [pages addObject:[[[NSAttributedString alloc] initWithString:@""] autorelease]];
        return pages;
    }
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathAddRect(path, NULL, CGRectMake(0, 0, width, height));
    NSString *plain = attr.string;
    NSUInteger len = attr.length;
    NSUInteger pos = 0;
    NSInteger guard = 0;
    while (pos < len && guard++ < 5000) {
        // 跳过页首的段落分隔换行，避免新页第一行空白
        while (pos < len && [plain characterAtIndex:pos] == '\n') pos++;
        if (pos >= len) break;
        CTFrameRef frame = CTFramesetterCreateFrame(fs, CFRangeMake((CFIndex)pos, 0), path, NULL);
        CFRange vis = frame ? CTFrameGetVisibleStringRange(frame) : CFRangeMake((CFIndex)pos, 0);
        if (frame) CFRelease(frame);
        NSUInteger n = (NSUInteger)MAX(1, vis.length);
        if (pos + n > len) n = len - pos;
        [pages addObject:[attr attributedSubstringFromRange:NSMakeRange(pos, n)]];
        pos += n;
    }
    CGPathRelease(path);
    CFRelease(fs);
    if (!pages.count) [pages addObject:[[[NSAttributedString alloc] initWithString:@""] autorelease]];
    return pages;
}

@implementation FYReaderVC
{
    NSString *_bid;
    NSMutableArray *_chapters;   // 在线模式只保留滑动窗口内的正文，避免整本书常驻内存
    NSInteger _idx;
    BOOL _offline;
    UIScrollView *_scroll;       // 滚动模式容器
    FYCTTextView *_scrollBody;   // 滚动模式正文（CoreText 绘制）
    UIPageViewController *_pager;
    NSMutableArray *_pageStrings; // 当前章分页切片
    NSMutableArray *_flowPages;   // 分页模式连续页流：当前章 + 已预取到的后续章节
    NSInteger _flowIndex;         // 当前页在 _flowPages 中的下标
    UILabel *_pageInfo;
    UILabel *_msgLabel;           // 目录加载/缓存提示占位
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
    CGFloat _scrollJoinBoundary; // 滚动模式当前章与已拼接下一章的分界 offset
    NSUInteger _scrollJoinedStart; // 已拼接下一章在 _paragraphs 中的起始下标（用于滑动窗口裁剪）
    BOOL _turning;             // 翻页动画进行中，防止多次触发导致 UIPageViewController 崩溃/连翻
    NSTimeInterval _lastTurnTime;
    UIButton *_shelfB;         // 阅读页顶栏「+书架」按钮
    NSDictionary *_bookInfo;   // 书籍详情（加入书架带真实书名/封面）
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
    NSMutableSet *_prefetching; // 正在预取的章节 iid，避免重复请求
    BOOL _pendingLastPage;      // 上一章返回时落到该章最后一页
}
- (void)updateReaderStatusLabel
{
    UILabel *sl = (UILabel *)[self.view viewWithTag:11];
    if (![sl isKindOfClass:[UILabel class]]) return;
    UIDevice *dev = [UIDevice currentDevice];
    dev.batteryMonitoringEnabled = YES;
    NSString *bat = @"";
    if (dev.batteryState != UIDeviceBatteryStateUnknown) {
        bat = [NSString stringWithFormat:@"电量 %d%%", (int)(MAX(0, dev.batteryLevel) * 100)];
    }
    NSInteger total = MAX(1, (NSInteger)_chapters.count);
    NSString *prog = [NSString stringWithFormat:@"第 %ld/%ld 章", (long)(_idx + 1), (long)total];
    NSDateFormatter *df = [[[NSDateFormatter alloc] init] autorelease];
    [df setDateStyle:NSDateFormatterNoStyle];
    [df setTimeStyle:NSDateFormatterShortStyle];
    NSString *clock = [df stringFromDate:[NSDate date]];
    sl.text = [NSString stringWithFormat:@"%@  ·  %@  ·  %@", prog, bat, clock];
}
- (void)refreshShelfButton
{
    if (![_shelfB isKindOfClass:[UIButton class]]) return;
    BOOL inShelf = ([FYOfflineStore favoriteInfo:_bid] != nil);
    [_shelfB setTitle:(inShelf ? @"已在架" : @"+书架") forState:UIControlStateNormal];
}
- (void)toggleShelfAction
{
    if (!_bid.length) return;
    BOOL inShelf = ([FYOfflineStore favoriteInfo:_bid] != nil);
    if (inShelf) {
        [FYOfflineStore removeFavorite:_bid];
        [FYToast showInView:self.view text:@"已从书架移除"];
    } else {
        NSString *name = [self knownBookName];
        NSMutableDictionary *m = [NSMutableDictionary dictionaryWithDictionary:(_bookInfo ?: @{})];
        if (name.length) [m setObject:name forKey:@"name"];
        NSString *cu = [FYOfflineStore coverOfBook:_bid];
        if (cu.length) [m setObject:cu forKey:@"cover"];
        [FYOfflineStore addFavorite:_bid info:m];
        [FYToast showInView:self.view text:[NSString stringWithFormat:@"已加入书架：%@", name ?: @"本书"]];
        NSString *u = [FYOfflineStore userName];
        if (u.length) [FYNetwork uploadSync:u shelf:[FYOfflineStore favoritesForCloud]
                                  progress:[FYOfflineStore allProgressForSync] success:^{} failure:^(NSError *e) {}];
    }
    [self refreshShelfButton];
}
- (void)toggleChrome
{
    _chromeShown = !_chromeShown;
    [self updateReaderStatusLabel];
    [self refreshShelfButton];
    _topChrome.hidden = NO; _bottomChrome.hidden = NO;
    [self.view bringSubviewToFront:_topChrome];
    [self.view bringSubviewToFront:_bottomChrome];
    BOOL scrollMode = [_pageMode isEqualToString:@"scroll"];
    _scroll.hidden = scrollMode ? NO : YES;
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
        _prefetching = [[NSMutableSet alloc] init];
        _flowPages = [[NSMutableArray alloc] init];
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
    _scroll = [[UIScrollView alloc] initWithFrame:CGRectMake(railW, top, areaW, vh)];
    _scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _scroll.delegate = self;
    _scroll.backgroundColor = [UIColor clearColor];
    _scroll.showsVerticalScrollIndicator = YES;
    _scroll.hidden = YES;
    [self.view addSubview:_scroll];
    _scrollBody = [[FYCTTextView alloc] initWithFrame:CGRectMake(0, 0, areaW, vh)];
    [_scroll addSubview:_scrollBody];

    // 占位提示（加载目录失败 / 空章节等）
    _msgLabel = [[UILabel alloc] initWithFrame:CGRectMake(24, top + 120, vw - 48, 44)];
    _msgLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _msgLabel.backgroundColor = [UIColor clearColor];
    _msgLabel.textColor = [FYTheme inkSub];
    _msgLabel.font = [FYTheme fontBody];
    _msgLabel.textAlignment = NSTextAlignmentCenter;
    _msgLabel.hidden = YES;
    [self.view addSubview:_msgLabel];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(prefsChanged)
                                                 name:@"FYReaderPrefsChanged" object:nil];

    // 点屏幕中央唤出的顶部浮层
    _topChrome = [[UIView alloc] initWithFrame:CGRectMake(0, top, vw, 56)];
    _topChrome.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _topChrome.backgroundColor = [FYTheme surface];
    _topChrome.alpha = 0;
    _topChrome.hidden = YES;
    UIView *tl = [[[UIView alloc] initWithFrame:CGRectMake(0, 55, vw, 1)] autorelease];
    tl.backgroundColor = [FYTheme line];
    [_topChrome addSubview:tl];
    UIButton *rback = [UIButton buttonWithType:UIButtonTypeCustom];
    rback.frame = CGRectMake(0, 0, 78, 56);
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
    rtoc.frame = CGRectMake(vw - 68, 0, 68, 56);
    rtoc.backgroundColor = [UIColor clearColor];
    [rtoc setTitle:@"目录" forState:UIControlStateNormal];
    [rtoc.titleLabel setFont:[FYTheme fontBody]];
    rtoc.contentHorizontalAlignment = UIControlContentHorizontalAlignmentRight;
    rtoc.titleEdgeInsets = UIEdgeInsetsMake(0, 0, 0, 24);
    [rtoc setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
    [rtoc addSubview:[FYIconView icon:FYIconList tint:[FYTheme accent] frame:CGRectMake(46, 13, 18, 18)]];
    [rtoc addTarget:self action:@selector(openTOC) forControlEvents:UIControlEventTouchUpInside];
    [_topChrome addSubview:rtoc];
    _shelfB = [UIButton buttonWithType:UIButtonTypeCustom];
    _shelfB.frame = CGRectMake(vw - 136, 0, 68, 56);
    _shelfB.backgroundColor = [UIColor clearColor];
    [_shelfB setTitle:@"+书架" forState:UIControlStateNormal];
    [_shelfB.titleLabel setFont:[UIFont systemFontOfSize:13]];
    [_shelfB setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
    [_shelfB addTarget:self action:@selector(toggleShelfAction) forControlEvents:UIControlEventTouchUpInside];
    [_topChrome addSubview:_shelfB];
    [self refreshShelfButton];
    UILabel *sl = [[[UILabel alloc] initWithFrame:CGRectMake(78, 31, vw - 216, 14)] autorelease];
    sl.tag = 11;
    sl.font = [UIFont systemFontOfSize:10];
    sl.textColor = [FYTheme inkSub];
    sl.backgroundColor = [UIColor clearColor];
    sl.lineBreakMode = NSLineBreakByTruncatingTail;
    [_topChrome addSubview:sl];
    [self updateReaderStatusLabel];
    UILabel *titleL = [[[UILabel alloc] initWithFrame:CGRectMake(78, 5, vw - 216, 26)] autorelease];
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
    tap.cancelsTouchesInView = NO;   // 不吞掉浮层按钮自己的点击
    [self.view addGestureRecognizer:tap];
    // fqapp 段落长按三级菜单（复制/朗读/划线/书签/搜索/段评/分享）
    UILongPressGestureRecognizer *lp = [[[UILongPressGestureRecognizer alloc] initWithTarget:self
                                          action:@selector(longPressPara:)] autorelease];
    lp.minimumPressDuration = 0.6;
    [_scroll addGestureRecognizer:lp];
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
    NSString *firstTitle = (_chapters.count && _idx < (NSInteger)_chapters.count)
        ? [NSString stringWithFormat:@"【%@】", ([[_chapters objectAtIndex:_idx] objectForKey:@"title"] ?: @"正文")] : nil;
    if (firstTitle.length && (ps.count == 0 || ![[ps objectAtIndex:0] isEqualToString:firstTitle])) {
        NSMutableArray *withTitle = [NSMutableArray arrayWithObject:firstTitle];
        [withTitle addObjectsFromArray:ps];
        [_paragraphs release];
        _paragraphs = [withTitle copy];
    } else {
        [_paragraphs release];
        _paragraphs = [ps copy];
    }
    _scrollJoinedStart = 0;

    // 记录进度 + 阅读历史
    NSString *ct = _chapters.count ? ([[_chapters objectAtIndex:_idx] objectForKey:@"iid"] ?: @"") : @"";
    NSString *ctitle = _chapters.count ? ([[_chapters objectAtIndex:_idx] objectForKey:@"title"] ?: @"正文") : @"正文";
    if (ct.length) [FYOfflineStore setProgress:ct forBook:_bid chapterTitle:ctitle];
    NSString *bname = [self knownBookName];
    if (bname.length) [FYOfflineStore addHistory:_bid name:bname chapter:ctitle];
    // 持久化整本目录，供离线缓存管理/断网时列出全部章节
    if (_chapters.count) [FYOfflineStore saveCatalogue:_bid title:(bname ?: @"未知") chapters:_chapters];

    if (!_chapters.count) {
        if (!content.length) [self showPlaceholder:@"正在加载目录…"];
        [self loadDirectoryAndOpen];
    } else if (!content.length) {
        [self loadChapterAtIndex:_idx];
    } else {
        [self renderPage];
    }
    // 书籍简介 + 书名回填（对齐 fqapp 阅读页；书名缺失时从详情补，修掉页脚/首页「未知」）
    [FYNetwork bookDetail:_bid success:^(NSDictionary *info) {
        [_bookInfo release];
        _bookInfo = [info copy];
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
        if (!chs.count) { [me showPlaceholder:@"目录加载失败，请返回重试"]; return; }
        NSInteger idx = 0;
        NSString *last = [FYOfflineStore lastChapterOfBook:me->_bid];
        for (NSInteger i = 0; i < (NSInteger)chs.count; i++) {
            if ([[[chs objectAtIndex:i] objectForKey:@"iid"] isEqual:last]) { idx = i; break; }
        }
        [me updateChapters:chs index:idx];
    } failure:^(NSError *e) {
        [FYLoadingView hideInView:me.view];
        [me showPlaceholder:@"目录加载失败，请返回重试"];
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
    _scroll.frame = CGRectMake(rw, 0, areaW, vh);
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
- (void)showPlaceholder:(NSString *)text
{
    _msgLabel.text = text;
    _msgLabel.hidden = (text.length == 0);
}

- (void)applyPageModeLayout
{
    // 滚动模式：整章连续滚动（CoreText 文本放在 UIScrollView 里）
    // 分页/仿真书模式：UIPageViewController 原生翻页，页流里可接上预取好的下一章
    if (!_scroll) return;
    if ([_pageMode isEqualToString:@"scroll"]) {
        _scroll.hidden = NO;
        _scroll.scrollEnabled = YES;
        _scroll.userInteractionEnabled = YES;
        if (_pager) _pager.view.hidden = YES;
    } else {
        _scroll.hidden = YES;
        if (_pager) {
            _pager.view.hidden = NO;
            // 分页容器必须压在上下浮层之下：此前 bringSubviewToFront 把不透明的 pager 提到
            // _topChrome/_bottomChrome 上层，点中部后浮层其实已显示却被书页整块盖住
            if (_topChrome) [self.view insertSubview:_pager.view belowSubview:_topChrome];
            else [self.view sendSubviewToBack:_pager.view];
        }
    }
}

- (NSAttributedString *)attributedStringForContent:(NSString *)content
{
    NSArray *ps = FYParagraphsFromContent(content ?: @"");
    BOOL indentOn = ([FYTheme textAlignment] == 1);
    return FYBuildChapterAttributed(ps, _fontSize, _lineSpacing, [self pageForeground], indentOn);
}

// 构造整章富文本：段间 \n，缩进模式在段首插入两个全角空格（不用 firstLineHeadIndent，
// 这样任意切片从段中开始时不会多缩进，分页测量与最终渲染完全一致）
- (NSAttributedString *)chapterAttributedString
{
    NSMutableArray *ps = [NSMutableArray arrayWithArray:_paragraphs ?: @[]];
    return FYBuildChapterAttributed(ps, _fontSize, _lineSpacing, [self pageForeground], ([FYTheme textAlignment] == 1));
}

- (NSArray *)pagesForChapterIndex:(NSInteger)ci
{
    if (ci < 0 || ci >= (NSInteger)_chapters.count) return nil;
    NSString *content = [self contentOfChapterAtIndex:ci];
    if (!content.length) return nil;
    NSAttributedString *attr = [self attributedStringForContent:content];
    if (!attr.length) return nil;
    CGFloat areaW = FYReaderAreaWidth(self.view.bounds.size.width);
    CGFloat cw = FYReaderColumnWidth(areaW);
    CGFloat vh = self.view.bounds.size.height;
    CGFloat bw = MAX(80, cw - 2 * kFYReaderMarginX);
    CGFloat bh = MAX(40, vh - kFYReaderBodyTop - kFYReaderBodyBottom);
    return FYPaginateAttributed(attr, bw, bh);
}

- (void)appendPagesForChapter:(NSInteger)ci
{
    NSArray *pages = [self pagesForChapterIndex:ci];
    if (!pages.count) return;
    NSInteger total = (NSInteger)pages.count;
    for (NSInteger i = 0; i < total; i++) {
        [_flowPages addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                               [pages objectAtIndex:i], @"attr",
                               [NSNumber numberWithInteger:ci], @"chap",
                               [NSNumber numberWithInteger:i], @"local",
                               [NSNumber numberWithInteger:total], @"total", nil]];
    }
}

// 把已经预取/缓存好的后续章节页追加进页流，翻到章末时可以直接无缝滑入下一章
- (void)appendNextChaptersToFlow
{
    if (!_flowPages.count) return;
    NSInteger lastChap = _idx;
    for (NSDictionary *e in _flowPages) {
        NSInteger c = [[e objectForKey:@"chap"] integerValue];
        if (c > lastChap) lastChap = c;
    }
    for (NSInteger ci = _idx + 1; ci <= _idx + 2 && ci < (NSInteger)_chapters.count; ci++) {
        if (ci <= lastChap) continue;
        if (![self contentOfChapterAtIndex:ci].length) break;
        [self appendPagesForChapter:ci];
        lastChap = ci;
    }
}

- (void)rebuildFlowPages
{
    [_flowPages removeAllObjects];
    [self appendPagesForChapter:_idx];
    if (!_flowPages.count) {
        [_flowPages addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                               [[[NSAttributedString alloc] initWithString:@""] autorelease], @"attr",
                               [NSNumber numberWithInteger:_idx], @"chap",
                               [NSNumber numberWithInteger:0], @"local",
                               [NSNumber numberWithInteger:1], @"total", nil]];
    }
    _flowIndex = MIN(MAX(0, _page), (NSInteger)_flowPages.count - 1);
    [self appendNextChaptersToFlow];
}

- (void)renderScrollAll
{
    CGFloat vw = self.view.bounds.size.width, vh = self.view.bounds.size.height;
    (void)vh;
    CGFloat areaW = FYReaderAreaWidth(vw), railW = FYReaderRailWidth();
    CGFloat cw = FYReaderColumnWidth(areaW);
    CGFloat bw = MAX(80, cw - 2 * kFYReaderMarginX);
    CGFloat x = FYReaderColumnX(areaW) + kFYReaderMarginX;
    NSAttributedString *attr = [self chapterAttributedString];
    CGFloat h = [FYCTTextView heightForAttributedString:attr width:bw];
    _scrollBody.frame = CGRectMake(x, kFYReaderBodyTop, bw, MAX(40, h));
    [_scrollBody setAttributedString:attr];
    _scroll.contentSize = CGSizeMake(areaW, kFYReaderBodyTop + h + kFYReaderBodyBottom);
    (void)railW;
    _msgLabel.hidden = YES;
}

- (void)renderPage
{
    [self applyPageModeLayout];
    // 滚动模式：直接显示全章内容，可滚动阅读
    if ([_pageMode isEqualToString:@"scroll"]) {
        _scroll.hidden = NO;
        if (_pager) _pager.view.hidden = YES;
        [self renderScrollAll];
        return;
    }

    // 分页 / 仿真翻页：CoreText 精确分页，当前章 + 已缓存后续章组成连续页流
    NSArray *pages = [self pagesForChapterIndex:_idx];
    if (!pages.count) {
        pages = [NSArray arrayWithObject:[[[NSAttributedString alloc] initWithString:@""] autorelease]];
    }
    _pagesCount = MAX(1, (NSInteger)pages.count);
    if (_pendingLastPage) { _pendingLastPage = NO; _page = _pagesCount - 1; }
    if (_page >= _pagesCount) _page = _pagesCount - 1;
    if (_page < 0) _page = 0;
    [_pageStrings release];
    _pageStrings = [[NSMutableArray alloc] initWithArray:pages];
    [self rebuildFlowPages];
    [_chapterRail reloadData];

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
        _pager.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        // 关掉 UIPageViewController 自带 tap：否则与阅读页单击手势叠加，一次点击连翻数页
        for (UIGestureRecognizer *g in [NSArray arrayWithArray:_pager.view.gestureRecognizers]) {
            if ([g isKindOfClass:[UITapGestureRecognizer class]]) g.enabled = NO;
        }
        [self.view insertSubview:_pager.view belowSubview:_bottomChrome];
        [self.view insertSubview:_pager.view belowSubview:_topChrome];
    }
    [self layoutReaderArea];
    _pager.view.hidden = NO;
    _scroll.hidden = YES;
    [_pager setViewControllers:[NSArray arrayWithObject:[self pageVCAtIndex:_flowIndex]]
                     direction:UIPageViewControllerNavigationDirectionForward
                      animated:NO completion:nil];
    [self prefetchChaptersAhead];
}

- (FYReaderPageVC *)pageVCAtIndex:(NSInteger)fidx
{
    if (fidx < 0 || fidx >= (NSInteger)_flowPages.count) return nil;
    NSDictionary *e = [_flowPages objectAtIndex:fidx];
    NSInteger ci = [[e objectForKey:@"chap"] integerValue];
    NSInteger local = [[e objectForKey:@"local"] integerValue];
    NSInteger total = [[e objectForKey:@"total"] integerValue];
    FYReaderPageVC *vc = [[[FYReaderPageVC alloc] initWithIndex:fidx owner:self] autorelease];
    NSString *chap = ci < (NSInteger)_chapters.count
        ? ([[_chapters objectAtIndex:ci] objectForKey:@"title"] ?: @"正文") : @"正文";
    NSString *bname = [self knownBookName];
    if (!bname.length) bname = [[[NSBundle mainBundle] infoDictionary] objectForKey:@"CFBundleDisplayName"] ?: @"阅读";
    NSString *footer = [NSString stringWithFormat:@"%@  ·  %d/%d", bname, (int)local + 1, (int)MAX(1, total)];
    [vc setAttributedText:[e objectForKey:@"attr"] fontSize:_fontSize
                background:[self pageBackground] foreground:[self pageForeground]
                    header:chap footer:footer
                   chapter:ci local:local total:total];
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
    // 数据源回调中严禁修改 _flowPages（UIPageViewController 正在遍历），避免滑动翻页多页后崩溃
    if (i + 1 < (NSInteger)_flowPages.count) return [self pageVCAtIndex:i + 1];
    return nil;
}

// 页面稳定（滑动完成/点击翻页完成）后同步章节进度；跨章时无缝重建页流并继续预取
- (void)flowDidSettleOnPageVC:(FYReaderPageVC *)vc
{
    if (!vc) return;
    NSInteger fidx = [vc index];
    if (fidx < 0 || fidx >= (NSInteger)_flowPages.count) return;
    _flowIndex = fidx;
    if (_flowIndex + 3 >= (NSInteger)_flowPages.count) [self ensureNextChapterPrefetched];
    NSDictionary *e = [_flowPages objectAtIndex:fidx];
    NSInteger chap = [[e objectForKey:@"chap"] integerValue];
    NSInteger local = [[e objectForKey:@"local"] integerValue];
    NSInteger total = [[e objectForKey:@"total"] integerValue];
    BOOL changed = (chap != _idx);
    _idx = chap;
    _page = local;
    _pagesCount = MAX(1, total);
    NSString *title = _idx < (NSInteger)_chapters.count
        ? ([[_chapters objectAtIndex:_idx] objectForKey:@"title"] ?: @"正文") : @"正文";
    UILabel *tl = (UILabel *)[self.view viewWithTag:10];
    if ([tl isKindOfClass:[UILabel class]]) tl.text = title;
    NSString *iid = _idx < (NSInteger)_chapters.count
        ? ([[_chapters objectAtIndex:_idx] objectForKey:@"iid"] ?: @"") : @"";
    if (iid.length) {
        [FYOfflineStore setProgress:iid forBook:_bid chapterTitle:title];
        NSString *bname = [self knownBookName];
        if (bname.length) [FYOfflineStore addHistory:_bid name:bname chapter:title];
    }
    [self updateReaderStatusLabel];
    if (changed) {
        [self uploadCurrentProgress];
        [self pruneChapterMemory];
        [self prefetchChaptersAhead];
        // 动画完成回调里同步重建 UIPageViewController 会卡顿/连翻；延迟到下一轮安全重建有界页流
        [self performSelector:@selector(rebuildPagerAfterSettle) withObject:nil afterDelay:0.08];
    } else if (_flowPages.count > 240) {
        [self performSelector:@selector(rebuildPagerAfterSettle) withObject:nil afterDelay:0.08];
    }
}
- (void)clearTurning { _turning = NO; }
- (void)rebuildPagerAfterSettle
{
    if (_turning || [_pageMode isEqualToString:@"scroll"] || !_pager || !_flowPages.count) return;
    NSInteger ci = [[[_flowPages objectAtIndex:MIN(_flowIndex, (NSInteger)_flowPages.count - 1)] objectForKey:@"chap"] integerValue];
    if (_flowPages.count > 240 || _flowIndex >= (NSInteger)_flowPages.count - 2 || ci != _idx) {
        [self renderPage];
    }
}

- (void)pageViewController:(UIPageViewController *)pvc didFinishAnimating:(BOOL)finished
   previousViewControllers:(NSArray *)previousViewControllers transitionCompleted:(BOOL)completed
{
    if (completed && pvc.viewControllers.count) {
        [self flowDidSettleOnPageVC:(FYReaderPageVC *)[pvc.viewControllers objectAtIndex:0]];
    }
}
- (BOOL)hitInlineImageAtPoint:(CGPoint)p
{
    NSMutableArray *views = [NSMutableArray arrayWithObject:self.view];
    for (NSUInteger i = 0; i < views.count; i++) {
        UIView *v = [views objectAtIndex:i];
        [views addObjectsFromArray:v.subviews];
    }
    for (UIView *v in views) {
        if (![v isKindOfClass:NSClassFromString(@"FYCTTextView")] || v.hidden) continue;
        CGPoint lp = [self.view convertPoint:p toView:v];
        if (!CGRectContainsPoint(v.bounds, lp)) continue;
        CTFramesetterRef fs = CTFramesetterCreateWithAttributedString((CFAttributedStringRef)((FYCTTextView *)v).attributedString);
        if (!fs) continue;
        CGMutablePathRef path = CGPathCreateMutable();
        CGPathAddRect(path, NULL, v.bounds);
        CTFrameRef frame = CTFramesetterCreateFrame(fs, CFRangeMake(0, 0), path, NULL);
        if (frame) {
            NSArray *lines = (NSArray *)CTFrameGetLines(frame);
            CGPoint *origins = (CGPoint *)malloc(sizeof(CGPoint) * lines.count);
            if (origins) {
                CTFrameGetLineOrigins(frame, CFRangeMake(0, 0), origins);
                for (CFIndex li = 0; li < (CFIndex)lines.count; li++) {
                    CTLineRef line = (CTLineRef)[lines objectAtIndex:li];
                    CGFloat x = origins[li].x;
                    for (id ro in (NSArray *)CTLineGetGlyphRuns(line)) {
                        CTRunRef run = (CTRunRef)ro;
                        CGFloat asc = 0, desc = 0;
                        CGFloat rw = CTRunGetTypographicBounds(run, CFRangeMake(0, 0), &asc, &desc, NULL);
                        NSDictionary *attrs = (NSDictionary *)CTRunGetAttributes(run);
                        NSString *url = [attrs objectForKey:kFYImageAttrURL];
                        if ([url isKindOfClass:[NSString class]] && url.length) {
                            CGFloat ih = [[attrs objectForKey:kFYImageAttrH] floatValue];
                            if (ih <= 0) ih = asc + desc;
                            // CoreText 坐标是底向上；转成视图坐标（顶向下）
                            CGRect cr = CGRectMake(x, origins[li].y - desc, rw, ih);
                            CGRect vr = CGRectMake(cr.origin.x, v.bounds.size.height - CGRectGetMaxY(cr), rw, ih);
                            if (CGRectContainsPoint(vr, lp)) {
                                UIImage *img = [FYImageStore imageForURL:url];
                                if (img) {
                                    [FYImageStore show:img title:@"轻触关闭" inView:self.view];
                                    free(origins); CFRelease(frame); CGPathRelease(path); CFRelease(fs);
                                    return YES;
                                }
                            }
                        }
                        x += rw;
                    }
                }
                free(origins);
            }
            CFRelease(frame);
        }
        CGPathRelease(path);
        CFRelease(fs);
    }
    return NO;
}
- (void)tap:(UITapGestureRecognizer *)g
{
    CGPoint p = [g locationInView:self.view];
    if (p.x < FYReaderRailWidth()) return; // 侧栏点击不触发翻页
    if ([self hitInlineImageAtPoint:p]) return;
    if (_chromeShown) {
        // 点在浮层按钮上交给按钮自己处理，只有点正文区域才收起浮层
        if (!_topChrome.hidden && p.y <= CGRectGetMaxY(_topChrome.frame)) return;
        if (!_bottomChrome.hidden && p.y >= CGRectGetMinY(_bottomChrome.frame)) return;
        [self toggleChrome];
        return;
    }
    CGFloat w = self.view.bounds.size.width;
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
// 分页模式下 UIPageViewController 内部的滚动手势会截获触摸：允许挂在 self.view 上的
// 单击手势与内部分页/翻页手势同时识别，保证点中部能弹出浮层、点左右能翻页
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other
{
    if ([g isKindOfClass:[UITapGestureRecognizer class]] && [other isKindOfClass:[UITapGestureRecognizer class]]) return NO;
    if ([g isKindOfClass:[UITapGestureRecognizer class]] || [other isKindOfClass:[UITapGestureRecognizer class]]) return YES;
    return NO;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch
{
    return YES;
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
    if (sv != _scroll || ![_pageMode isEqualToString:@"scroll"]) return;
    // 滚过拼接分界：切到下一章并裁掉已读的上章段落（滚动缓冲区最多两章，
    // 彻底修掉长时间滚动后正文无限累积导致的「回到开头 / 文字拉伸 / 内存暴涨」）
    if (_joinedNext >= 0 && _scrollJoinBoundary > 0 && sv.contentOffset.y + 80 > _scrollJoinBoundary && _joinedNext < (NSInteger)_chapters.count) {
        CGFloat oldOffset = sv.contentOffset.y;
        CGFloat joinedStartY = MAX(0, _scrollJoinBoundary - kFYReaderBodyBottom - 4);
        CGFloat consumed = MAX(0, oldOffset - joinedStartY);
        NSUInteger dropped = MIN(_scrollJoinedStart, _paragraphs.count);
        if (dropped > 0) {
            NSArray *rest = [_paragraphs subarrayWithRange:NSMakeRange(dropped, _paragraphs.count - dropped)];
            [_paragraphs release];
            _paragraphs = [rest copy];
        }
        _idx = _joinedNext;
        _joinedNext = -1;
        _scrollJoinBoundary = 0;
        _scrollJoinedStart = 0;
        [self renderScrollAll];
        CGFloat maxY = MAX(0, _scroll.contentSize.height - _scroll.bounds.size.height);
        [_scroll setContentOffset:CGPointMake(0, MIN(maxY, kFYReaderBodyTop + consumed)) animated:NO];
        [self updateChapterProgressAndTitle];
        [self prefetchChaptersAhead];
        return;
    }
    if (_loadingNext) return;
    CGFloat threshold = 300;  // 距底部 300px 开始接下一章，做到无缝滚动
    if (sv.contentSize.height - sv.contentOffset.y - sv.bounds.size.height > threshold) return;
    if (_joinedNext >= 0) return;
    if (_idx + 1 >= (NSInteger)_chapters.count) return;
    NSInteger ni = _idx + 1;
    NSString *iid = [[_chapters objectAtIndex:ni] objectForKey:@"iid"] ?: @"";
    NSString *ct = [[_chapters objectAtIndex:ni] objectForKey:@"title"] ?: @"正文";
    NSString *cached = [self contentOfChapterAtIndex:ni];
    if (cached.length) {
        [self appendChapter:cached title:ct at:ni];
        return;
    }
    _loadingNext = YES;
    FYReaderVC *me = self;
    [self fetchChapter:ni completion:^(NSString *content, NSString *title) {
        if (!me) return;
        if (content.length) {
            for (NSInteger k = 0; k < (NSInteger)me->_chapters.count; k++) {
                if ([[[me->_chapters objectAtIndex:k] objectForKey:@"iid"] isEqual:iid]) {
                    NSMutableDictionary *m = [NSMutableDictionary dictionaryWithDictionary:[me->_chapters objectAtIndex:k]];
                    [m setObject:content forKey:@"content"];
                    if (title.length) [m setObject:title forKey:@"title"];
                    [me->_chapters replaceObjectAtIndex:k withObject:m];
                    break;
                }
            }
            [FYOfflineStore cacheChapter:me->_bid bookTitle:[me knownBookName] iid:iid title:(title ?: ct) content:content pinned:NO];
        }
        [me appendChapter:content title:(title ?: ct) at:ni];
    }];
}
- (void)appendChapter:(NSString *)content title:(NSString *)title at:(NSInteger)index
{
    if (!content.length) { _loadingNext = NO; return; }
    if (_joinedNext == index) { _loadingNext = NO; return; }
    // 记录当前章末尾位置（去掉页脚留白），滚动到这里就把 _idx 切到下一章
    _scrollJoinBoundary = MAX(0, _scroll.contentSize.height - kFYReaderBodyBottom - 4);
    NSMutableArray *lines = [NSMutableArray arrayWithObjects:[NSString stringWithFormat:@"【%@】", title], nil];
    [lines addObjectsFromArray:FYParagraphsFromContent(content)];
    _scrollJoinedStart = _paragraphs.count;
    NSMutableArray *all = [NSMutableArray arrayWithArray:_paragraphs];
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
    CGPoint off = _scroll.contentOffset;
    off.y += 2.0;
    [_scroll setContentOffset:off animated:NO];
    [self scrollViewDidScroll:_scroll];
}

- (void)longPressPara:(UILongPressGestureRecognizer *)g
{
    if (g.state != UIGestureRecognizerStateBegan) return;
    CGPoint p = [g locationInView:self.view];
    // 按行高估算段落号（分页模式按当前页首段偏移）
    CGFloat lineH = MAX(1, _fontSize * _lineSpacing);
    NSInteger line = (NSInteger)(MAX(0, p.y - kFYReaderBodyTop) / lineH);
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
    if (_turning) return;
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (now - _lastTurnTime < 0.25) return;
    if (_flowIndex + 1 < (NSInteger)_flowPages.count) {
        NSInteger ni = _flowIndex + 1;
        FYReaderPageVC *target = [self pageVCAtIndex:ni];
        if (!target) return;
        _turning = YES;
        _lastTurnTime = now;
        [self performSelector:@selector(clearTurning) withObject:nil afterDelay:0.8];
        FYReaderVC *me = self;
        [_pager setViewControllers:[NSArray arrayWithObject:target]
                         direction:UIPageViewControllerNavigationDirectionForward
                          animated:YES completion:^(BOOL finished) {
            me->_turning = NO;
            if (finished) [me flowDidSettleOnPageVC:target];
        }];
        return;
    }
    // 页流末尾：尝试把已预取的下一章接进页流（章末自动换下一章）
    [self appendNextChaptersToFlow];
    if (_flowIndex + 1 < (NSInteger)_flowPages.count) { [self nextPage]; return; }
    if (_idx + 1 < (NSInteger)_chapters.count) {
        NSInteger ni = _idx + 1;
        NSString *iid = [[_chapters objectAtIndex:ni] objectForKey:@"iid"] ?: @"";
        if ([self contentOfChapterAtIndex:ni].length || [FYOfflineStore hasCachedChapter:_bid iid:iid]) {
            [self appendNextChaptersToFlow];
            if (_flowIndex + 1 < (NSInteger)_flowPages.count) { [self nextPage]; return; }
        }
        _idx = ni; _page = 0;
        [self loadChapterAtIndex:_idx];
    } else {
        [FYToast showInView:self.view text:@"已经是最后一章"];
    }
}
- (void)prevPage
{
    if ([_pageMode isEqualToString:@"scroll"]) return;
    if (_turning) return;
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (now - _lastTurnTime < 0.25) return;
    if (_flowIndex > 0) {
        NSInteger ni = _flowIndex - 1;
        FYReaderPageVC *target = [self pageVCAtIndex:ni];
        if (!target) return;
        _turning = YES;
        _lastTurnTime = now;
        [self performSelector:@selector(clearTurning) withObject:nil afterDelay:0.8];
        FYReaderVC *me = self;
        [_pager setViewControllers:[NSArray arrayWithObject:target]
                         direction:UIPageViewControllerNavigationDirectionReverse
                          animated:YES completion:^(BOOL finished) {
            me->_turning = NO;
            if (finished) [me flowDidSettleOnPageVC:target];
        }];
    } else if (_idx > 0) {
        _pendingLastPage = YES;
        _idx--; _page = 0;
        [self loadChapterAtIndex:_idx];
    }
}
// 按需读取第 i 章的正文：优先内存里的正文，其次本地缓存（离线整本 / 自动预取），离线在线统一处理。
- (NSString *)contentOfChapterAtIndex:(NSInteger)i
{
    if (i < 0 || i >= (NSInteger)_chapters.count) return @"";
    NSDictionary *c = [_chapters objectAtIndex:i];
    NSString *mem = [c objectForKey:@"content"];
    if ([mem isKindOfClass:[NSString class]] && mem.length) return mem;
    NSString *iid = [c objectForKey:@"iid"] ?: @"";
    if (!iid.length) return @"";
    NSString *disk = [[FYOfflineStore chapterOfBook:_bid iid:iid] objectForKey:@"content"] ?: @"";
    return disk;
}
- (NSString *)cachedContentForChapter:(NSInteger)i
{
    if (i < 0 || i >= (NSInteger)_chapters.count) return @"";
    NSString *iid = [[_chapters objectAtIndex:i] objectForKey:@"iid"] ?: @"";
    if (!iid.length) return @"";
    return [[FYOfflineStore chapterOfBook:_bid iid:iid] objectForKey:@"content"] ?: @"";
}
- (void)updateChapterProgressAndTitle
{
    if (_idx < 0 || _idx >= (NSInteger)_chapters.count) return;
    NSDictionary *c = [_chapters objectAtIndex:_idx];
    NSString *ct = [c objectForKey:@"title"] ?: @"正文";
    NSString *iid = [c objectForKey:@"iid"] ?: @"";
    UILabel *tl = (UILabel *)[self.view viewWithTag:10];
    if ([tl isKindOfClass:[UILabel class]]) tl.text = ct;
    if (iid.length) [FYOfflineStore setProgress:iid forBook:_bid chapterTitle:ct];
    NSString *bname = [self knownBookName];
    if (bname.length) [FYOfflineStore addHistory:_bid name:bname chapter:ct];
    [self uploadCurrentProgress];
}

// ===== 自动缓存后续章节（对齐 fqapp reader 预取：当前章 + 前后若干章自动落盘）=====
- (void)fetchChapter:(NSInteger)i completion:(void (^)(NSString *content, NSString *title))completion
{
    if (i < 0 || i >= (NSInteger)_chapters.count) { if (completion) completion(nil, nil); return; }
    NSDictionary *c = [_chapters objectAtIndex:i];
    NSString *iid = [c objectForKey:@"iid"] ?: @"";
    NSString *title = [c objectForKey:@"title"] ?: @"正文";
    if (!iid.length) { if (completion) completion(nil, title); return; }
    void (^done)(NSString *, NSString *) = [[completion copy] autorelease];
    [FYNetwork getData:@"/api/v1/chapters/full" params:@{@"book_id": _bid, @"item_ids": iid}
               success:^(id d) {
        NSDictionary *body = [d isKindOfClass:[NSDictionary class]] ? d : @{};
        NSDictionary *wrapped = [body objectForKey:@"data"];
        if ([wrapped isKindOfClass:[NSDictionary class]]) body = wrapped;
        NSDictionary *infos = [body objectForKey:@"item_infos"] ?: @{};
        NSDictionary *ch = [infos objectForKey:iid];
        NSString *cv = [ch isKindOfClass:[NSDictionary class]] ? [ch objectForKey:@"content"] : nil;
        if ([cv isKindOfClass:[NSString class]] && cv.length) { if (done) done(cv, title); return; }
        [FYNetwork chapterContent:iid completion:^(NSString *fc, NSString *ft) {
            if (done) done(fc.length ? fc : nil, (ft.length ? ft : title));
        }];
    } failure:^(NSError *e) {
        [FYNetwork chapterContent:iid completion:^(NSString *fc, NSString *ft) {
            if (done) done(fc.length ? fc : nil, (ft.length ? ft : title));
        }];
    }];
}
- (void)prefetchChapterAtIndex:(NSInteger)i
{
    if (i < 0 || i >= (NSInteger)_chapters.count) return;
    if (!_prefetching) _prefetching = [[NSMutableSet alloc] init];
    NSDictionary *c = [_chapters objectAtIndex:i];
    NSString *iid = [c objectForKey:@"iid"] ?: @"";
    if (!iid.length) return;
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    if ([ud objectForKey:@"fy_auto_cache_v1"] && ![ud boolForKey:@"fy_auto_cache_v1"]) return;
    if ([self contentOfChapterAtIndex:i].length) return;
    if ([FYOfflineStore hasCachedChapter:_bid iid:iid]) return;
    if ([_prefetching containsObject:iid]) return;
    [_prefetching addObject:iid];
    FYReaderVC *me = self;
    NSString *bt = [self knownBookName];
    [self fetchChapter:i completion:^(NSString *content, NSString *title) {
        [me->_prefetching removeObject:iid];
        if (!content.length) return;
        // 写回内存窗口
        for (NSInteger k = 0; k < (NSInteger)me->_chapters.count; k++) {
            if ([[[me->_chapters objectAtIndex:k] objectForKey:@"iid"] isEqual:iid]) {
                NSMutableDictionary *m = [NSMutableDictionary dictionaryWithDictionary:[me->_chapters objectAtIndex:k]];
                [m setObject:content forKey:@"content"];
                if (title.length) [m setObject:title forKey:@"title"];
                [me->_chapters replaceObjectAtIndex:k withObject:m];
                break;
            }
        }
        [FYOfflineStore cacheChapter:me->_bid bookTitle:bt iid:iid title:(title ?: @"正文") content:content pinned:NO];
        // 分页模式下把刚预取到的下一章页追加到页流，用户翻到章末即可无缝进入
        if (![me->_pageMode isEqualToString:@"scroll"] && me->_pager && me->_flowPages.count) {
            [me appendNextChaptersToFlow];
        }
    }];
}
- (void)ensureNextChapterPrefetched
{
    NSInteger ni = _idx + 1;
    if (ni < (NSInteger)_chapters.count) [self prefetchChapterAtIndex:ni];
}
- (void)prefetchChaptersAhead
{
    if (!_chapters.count) return;
    // 优先下一章 → 再往后两章 → 上一章（对齐 fqapp 预取邻居章节）
    for (NSInteger step = 1; step <= 3; step++) {
        NSInteger j = _idx + step;
        if (j < (NSInteger)_chapters.count) [self prefetchChapterAtIndex:j];
    }
    if (_idx - 1 >= 0) [self prefetchChapterAtIndex:_idx - 1];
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
    if (!content.length) {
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
                    NSString *cht = [ch objectForKey:@"title"];
                    if ([cht isKindOfClass:[NSString class]] && cht.length) [m setObject:cht forKey:@"title"];
                    [me->_chapters replaceObjectAtIndex:i withObject:m];
                    // 读过的章节自动缓存（未 pinned，受自动缓存预算限制）
                    [FYOfflineStore cacheChapter:me->_bid bookTitle:[me knownBookName] iid:iid title:(cht ?: @"正文") content:cv pinned:NO];
                    [me loadChapterAtIndex:i];
                } else {
                    // /chapters/full 空正文：回落单章 novel/toutiao 接口
                    [FYNetwork chapterContent:iid completion:^(NSString *fc, NSString *ft) {
                        if (!me || i != me->_idx) return;
                        NSMutableDictionary *m = [NSMutableDictionary dictionaryWithDictionary:[me->_chapters objectAtIndex:i]];
                        [m setObject:(fc.length ? fc : @"本章暂时没有内容") forKey:@"content"];
                        if (ft.length) [m setObject:ft forKey:@"title"];
                        [me->_chapters replaceObjectAtIndex:i withObject:m];
                        if (fc.length) [FYOfflineStore cacheChapter:me->_bid bookTitle:[me knownBookName] iid:iid title:(ft.length ? ft : @"正文") content:fc pinned:NO];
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
                        NSString *msg = fc.length ? fc : (me->_offline ? @"本章尚未缓存，联网后会自动加载" : @"本章加载失败，请连网后重试");
                        [m setObject:msg forKey:@"content"];
                        if (ft.length) [m setObject:ft forKey:@"title"];
                        [me->_chapters replaceObjectAtIndex:i withObject:m];
                        if (fc.length) [FYOfflineStore cacheChapter:me->_bid bookTitle:[me knownBookName] iid:iid title:(ft.length ? ft : @"正文") content:fc pinned:NO];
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
    NSString *ct = [c objectForKey:@"title"] ?: @"正文";
    NSString *titleMark = [NSString stringWithFormat:@"【%@】", ct];
    if (ps.count == 0 || ![[ps objectAtIndex:0] isEqualToString:titleMark]) {
        NSMutableArray *withTitle = [NSMutableArray arrayWithObject:titleMark];
        [withTitle addObjectsFromArray:ps];
        [_paragraphs release];
        _paragraphs = [withTitle copy];
    } else {
        [_paragraphs release];
        _paragraphs = [ps copy];
    }
    _scrollJoinedStart = 0;
    ((UILabel *)[self.view viewWithTag:10]).text = ct;
    [FYOfflineStore setProgress:[c objectForKey:@"iid"] forBook:_bid chapterTitle:ct];
    // 翻章同步更新阅读历史的章节标题（书名未知时不写「未知书」占位，等详情回来后补写）
    NSString *bname = [self knownBookName];
    if (bname.length) [FYOfflineStore addHistory:_bid name:bname chapter:ct];
    [self renderPage];
    [self prefetchChaptersAhead];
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
                            @"书签与想法", @"书内查找", @"更多偏好", @"AI 阅读", @"读书笔记",
                            @"缓存本章", @"缓存全书（下载整本）", @"离线缓存管理", @"加入书架 / 移出书架", nil];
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
        } else if (b == 9) {
            [self cacheCurrentChapter];
        } else if (b == 10) {
            [self cacheBook];
        } else if (b == 11) {
            FYOfflineBooksVC *v = [[FYOfflineBooksVC alloc] init];
            [self.navigationController pushViewController:v animated:YES];
            [v release];
        } else if (b == 12) {
            [self toggleShelfAction];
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

- (void)cacheCurrentChapter
{
    if (_idx < 0 || _idx >= (NSInteger)_chapters.count) return;
    NSDictionary *c = [_chapters objectAtIndex:_idx];
    NSString *iid = [c objectForKey:@"iid"] ?: @"";
    NSString *ct = [c objectForKey:@"title"] ?: @"正文";
    NSString *content = [self contentOfChapterAtIndex:_idx];
    if (!iid.length || !content.length) {
        [FYToast showInView:self.view text:@"本章内容还没加载出来，稍后再试"];
        return;
    }
    [FYOfflineStore cacheChapter:_bid bookTitle:[self knownBookName] iid:iid title:ct content:content pinned:YES];
    [FYToast showInView:self.view text:[NSString stringWithFormat:@"已缓存本章：%@", ct]];
}

- (void)cacheBook
{
    if ([FYOfflineStore hasOfflineBook:_bid]) {
        [FYToast showInView:self.view text:@"整本已缓存，断网也能阅读"];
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
    [_topChrome release]; [_bottomChrome release]; [_pager release]; [_pageStrings release]; [_flowPages release]; [_chapterRail release];
    [_bid release]; [_chapters release]; [_paragraphs release]; [_scroll release]; [_scrollBody release];
    [_msgLabel release]; [_prefetching release]; [_settingsPanel release]; [_cacheBar release];
    [_bookIntro release]; [_bookName release]; [_bookInfo release];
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
