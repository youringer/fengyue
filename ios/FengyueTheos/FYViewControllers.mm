#import "FYViewControllers.h"
#import "FYDialog.h"
#import "FYAuthVC.h"
#import "FYMorePages.h"
#import "FYMessagesVC.h"
#import "FYAuthorVC.h"
#import "FYAIVC.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
// iOS6 SDK 兼容：SelectionStyleDefault 是 iOS7 才引入，iOS6 用 Blue 代替
#ifndef UITableViewCellSelectionStyleDefault
#define UITableViewCellSelectionStyleDefault UITableViewCellSelectionStyleBlue
#endif
#import "FYNetwork.h"
#import "FYOfflineStore.h"
#import "FYReaderVC.h"
#import "FYComicVC.h"
#import "FYDramaVC.h"
#import "FYAudioPlayerVC.h"
#import "FYTheme.h"
#import "FYBookCell.h"
#import "FYGridCell.h"
#import "FYIconView.h"

static UIView *FYHeaderView(NSString *title, CGFloat width);

// 把一体化固定头挂到导航控制器的视图上（而非 tableView 子视图），
// 这样它绝对不会随列表上下滚动，也不会被 contentInset 顶穿；可点击区域完整。
#define kFYStoreHeadTag 8895
#define kFYSearchHeadTag 8896
#define kFYShelfHeadTag 8894
static const char kFYHeadOwnerKey = 0;
static void FYPinFixedHead(UIView *head, UITableViewController *vc, NSInteger tag)
{
    if (!head) return;
    head.tag = tag;
    // 记录固定头归属的页面：旧页面 viewWillDisappear 时只隐藏不属于新页面的头。
    // UIKit push 时新页 viewWillAppear 先于旧页 viewWillDisappear，此前一并隐藏会把
    // 搜索页刚挂上的搜索栏（同为 kFYSearchHeadTag）关掉，表现就是「搜索页没有搜索框、搜不了」。
    objc_setAssociatedObject(head, &kFYHeadOwnerKey, vc, OBJC_ASSOCIATION_ASSIGN);
    UIView *host = vc.navigationController.view;
    if (!host) host = vc.view;
    if (head.superview != host) {
        [head removeFromSuperview];
        [host addSubview:head];
    }
    head.hidden = NO;
    [host bringSubviewToFront:head];
}
static void FYHideFixedHeadsExcept(UINavigationController *nc, UIViewController *owner)
{
    if (!nc) return;
    NSArray *tags = [NSArray arrayWithObjects:
                     [NSNumber numberWithInteger:kFYStoreHeadTag],
                     [NSNumber numberWithInteger:kFYSearchHeadTag],
                     [NSNumber numberWithInteger:kFYShelfHeadTag],
                     [NSNumber numberWithInteger:8893], nil];
    for (UIView *v in [nc.view.subviews copy]) {
        if (![tags containsObject:[NSNumber numberWithInteger:v.tag]]) continue;
        id h = objc_getAssociatedObject(v, &kFYHeadOwnerKey);
        // 有归属且属于当前页才保留；无归属的遗留头一律隐藏，防止在别的页面「浮空」
        if (owner && h && h == owner) continue;
        v.hidden = YES;
    }
}
static void FYHideFixedHeads(UINavigationController *nc)
{
    FYHideFixedHeadsExcept(nc, nil);
}
// 只隐藏「属于本页面」的固定头：旧页面 viewWillDisappear 时用它，
// 避免把刚 push 的新页面自己的固定头（如搜索栏）一起关掉。
static void FYHideOwnFixedHeads(UINavigationController *nc, UIViewController *owner)
{
    if (!nc || !owner) return;
    for (UIView *v in [nc.view.subviews copy]) {
        id h = objc_getAssociatedObject(v, &kFYHeadOwnerKey);
        if (h == owner) v.hidden = YES;
    }
}
// 供 FYShellVC 在 willShow/didShow 时统一收口：隐藏不属于当前显示页面的所有固定头，
// 防止书城/搜索/书架的固定头残留盖在新页面（详情/阅读页）上造成双层顶栏。
void FYHideFixedHeadsNotOwnedBy(UINavigationController *nc, UIViewController *owner)
{
    FYHideFixedHeadsExcept(nc, owner);
}

static UIColor *FYAccent(void) { return [FYTheme accent]; }
static NSString *FYAppVersion(void) {
    return [[[NSBundle mainBundle] infoDictionary] objectForKey:@"CFBundleShortVersionString"] ?: @"0.0.0";
}
static NSString *FYToneName(NSString *tid) {
    NSString *saved = [[NSUserDefaults standardUserDefaults] stringForKey:@"fy_tone_name"];
    if (saved.length) return saved;
    NSDictionary *m = [NSDictionary dictionaryWithObjectsAndKeys:
        @"成熟大叔音", @"4", @"甜美少女音", @"1", @"开朗青年音", @"5",
        @"磁性男声", @"74", @"温柔知性音", @"2", @"温柔淑女音", @"3", @"清亮少年音", @"6", nil];
    return [m objectForKey:tid ?: @"4"] ?: @"成熟大叔音";
}
static UIColor *FYPaper(void) { return [FYTheme canvas]; }
// 安全取字符串：?: 对 NSNull 无效，这里显式按类型过滤，避免向 NSNull 发送 length 等消息崩溃
static NSString *FYStr(id v, NSString *def) { return [v isKindOfClass:[NSString class]] ? v : (def ?: @""); }

// 书名兜底：历史/收藏里可能存了「未知」「未知书」占位，统一按 收藏信息 → 记住的书名 → 离线缓存标题 解析，
// 解析不到返回空串（UI 用「继续阅读」等占位文案，不再显示「未知」）
static BOOL FYIsPlaceholderName(id v)
{
    if (![v isKindOfClass:[NSString class]]) return YES;
    NSString *s = (NSString *)v;
    return !s.length || [s isEqualToString:@"未知"] || [s isEqualToString:@"未知书"] || [s isEqualToString:@"未命名"];
}
static NSString *FYResolvedBookName(NSString *bid, id rawName)
{
    if (!FYIsPlaceholderName(rawName)) return (NSString *)rawName;
    if (!bid.length) return @"";
    NSDictionary *fav = [FYOfflineStore favoriteInfo:bid];
    NSString *n = [fav isKindOfClass:[NSDictionary class]] ? [fav objectForKey:@"name"] : nil;
    if (!FYIsPlaceholderName(n)) return n;
    NSString *t = [FYOfflineStore titleOfBook:bid];
    if (!FYIsPlaceholderName(t)) return t;
    return @"";
}

@interface FYBookDetailVC ()
- (void)openChapter:(NSInteger)row;
@end

// ===== 书城 =====
@implementation FYBookStoreVC
{
    NSArray *_rank;
    NSArray *_books;
    NSArray *_booksBackup;
    NSArray *_cats;
    NSInteger _selCat;
    BOOL _loaded;
    NSDictionary *_menuBook;   // 二级菜单当前书
    NSInteger _catOffset;      // 分类列表无限滚动偏移
    BOOL _catLoadingMore;
    UIView *_topHead;          // 一体化固定顶栏（含搜索框与仅横向滑动的分类条）
}
- (id)init
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        self.title = @"书城";
        self.tabBarItem = [[[UITabBarItem alloc] initWithTabBarSystemItem:UITabBarSystemItemFeatured tag:0] autorelease];
        // fqapp 顶栏七分类：推荐/小说/短剧/排行/漫画/听书/短篇
        _cats = [[NSArray alloc] initWithObjects:@"推荐", @"小说", @"短剧", @"排行", @"漫画", @"听书", @"短篇", nil];
        _selCat = 0;
        _books = [[NSArray alloc] init];
        _rank = [[NSArray alloc] init];
    }
    return self;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = FYPaper();
    self.tableView.backgroundColor = FYPaper();
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.rowHeight = 98;
    CGFloat vw = self.view.bounds.size.width;
    // 一体化固定顶栏：0..20 状态栏底色，20..64 品牌+内嵌搜索框，64..104 固定分类横条
    UIView *head = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, vw, 84)] autorelease];
    head.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    head.backgroundColor = [FYTheme surface];
    head.opaque = YES;
    _topHead = [head retain];

    UIView *line = [[[UIView alloc] initWithFrame:CGRectMake(0, 43, vw, 1)] autorelease];
    line.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    line.backgroundColor = [FYTheme line];
    [head addSubview:line];

    UILabel *logo = [[[UILabel alloc] initWithFrame:CGRectMake(12, 6, 80, 28)] autorelease];
    logo.text = @"枫阅";
    logo.font = [UIFont boldSystemFontOfSize:15];
    logo.textColor = [FYTheme accent];
    logo.backgroundColor = [UIColor clearColor];
    [head addSubview:logo];

    UIButton *searchBox = [UIButton buttonWithType:UIButtonTypeCustom];
    searchBox.frame = CGRectMake(92, 6, vw - 104, 32);
    searchBox.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [searchBox setTitle:@"搜索小说、作者" forState:UIControlStateNormal];
    searchBox.titleLabel.font = [FYTheme fontSub];
    [searchBox setTitleColor:[FYTheme inkSub] forState:UIControlStateNormal];
    searchBox.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    searchBox.titleEdgeInsets = UIEdgeInsetsMake(0, 36, 0, 0);
    [searchBox addSubview:[FYIconView icon:FYIconSearch tint:[FYTheme inkSub] frame:CGRectMake(12, 8, 16, 16)]];
    searchBox.backgroundColor = [FYTheme canvas];
    searchBox.layer.masksToBounds = YES;
    searchBox.layer.cornerRadius = 16;
    searchBox.layer.borderWidth = 1;
    searchBox.layer.borderColor = [[FYTheme line] CGColor];
    [searchBox addTarget:self action:@selector(gotoSearch) forControlEvents:UIControlEventTouchUpInside];
    [head addSubview:searchBox];

    UIView *catLine = [[[UIView alloc] initWithFrame:CGRectMake(0, 83, vw, 1)] autorelease];
    catLine.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    catLine.backgroundColor = [FYTheme line];
    [head addSubview:catLine];
    FYPinFixedHead(head, self, kFYStoreHeadTag);
    [self rebuildCatBar];
    self.tableView.contentInset = UIEdgeInsetsMake(84, 0, 0, 0);
    // fqapp TabSwipeArea：内容区左右滑动切换分类（不干扰列表上下滚动）
    UISwipeGestureRecognizer *swL = [[[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swipeCat:)] autorelease];
    swL.direction = UISwipeGestureRecognizerDirectionLeft;
    [self.tableView addGestureRecognizer:swL];
    UISwipeGestureRecognizer *swR = [[[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swipeCat:)] autorelease];
    swR.direction = UISwipeGestureRecognizerDirectionRight;
    [self.tableView addGestureRecognizer:swR];
    [self loadData];
}
// 分类条固定在顶栏下方，只横向滚动，不随列表上下滑，按钮整块矩形热区
- (void)rebuildCatBar
{
    UIScrollView *bar = (UIScrollView *)[_topHead viewWithTag:100];
    if (!bar) {
        bar = [[[UIScrollView alloc] initWithFrame:CGRectMake(0, 44, _topHead.bounds.size.width, 40)] autorelease];
        bar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        bar.tag = 100;
        bar.showsHorizontalScrollIndicator = NO;
        bar.showsVerticalScrollIndicator = NO;
        bar.backgroundColor = [FYTheme surface];
        [_topHead addSubview:bar];
    }
    for (UIView *v in [bar subviews]) [v removeFromSuperview];
    CGFloat x = 8;
    for (int i = 0; i < (int)_cats.count; i++) {
        NSString *t = [_cats objectAtIndex:i];
        CGFloat w = [t sizeWithFont:[UIFont systemFontOfSize:13]].width + 24;
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(x, 4, w, 32);
        [b setTitle:t forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:13];
        b.tag = i;
        [b addTarget:self action:@selector(pickCat:) forControlEvents:UIControlEventTouchUpInside];
        b.backgroundColor = (i == _selCat) ? [FYTheme accent] : [FYTheme canvas];
        [b setTitleColor:(i == _selCat ? [UIColor whiteColor] : [FYTheme inkSub]) forState:UIControlStateNormal];
        b.layer.borderWidth = 1;
        b.layer.borderColor = [[FYTheme line] CGColor];
        b.layer.cornerRadius = 16;
        b.layer.masksToBounds = YES;
        [bar addSubview:b];
        x += w + 8;
    }
    UIButton *all = [UIButton buttonWithType:UIButtonTypeCustom];
    all.frame = CGRectMake(x, 4, 82, 32);
    [all setTitle:@"全部分类" forState:UIControlStateNormal];
    all.titleLabel.font = [UIFont boldSystemFontOfSize:12];
    all.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    all.titleEdgeInsets = UIEdgeInsetsMake(0, 24, 0, 0);
    [all setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
    [all addSubview:[FYIconView icon:FYIconGrid tint:[FYTheme accent] frame:CGRectMake(8, 9, 14, 14)]];
    all.backgroundColor = [FYTheme canvas];
    all.layer.borderWidth = 1;
    all.layer.borderColor = [[FYTheme accent] CGColor];
    all.layer.cornerRadius = 16;
    all.layer.masksToBounds = YES;
    [all addTarget:self action:@selector(openCategory) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:all];
    x += 90;
    // fqapp home_sheet：筛选（全部 / 完结 / 连载）
    UIButton *flt = [UIButton buttonWithType:UIButtonTypeCustom];
    flt.frame = CGRectMake(x, 4, 62, 32);
    [flt setTitle:@"筛选 ›" forState:UIControlStateNormal];
    flt.titleLabel.font = [UIFont systemFontOfSize:12];
    [flt setTitleColor:[FYTheme inkSub] forState:UIControlStateNormal];
    flt.backgroundColor = [FYTheme canvas];
    flt.layer.borderWidth = 1;
    flt.layer.borderColor = [[FYTheme line] CGColor];
    flt.layer.cornerRadius = 16;
    [flt addTarget:self action:@selector(openStoreFilter) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:flt];
    x += 70;
    bar.contentSize = CGSizeMake(x, 40);
}
- (void)gotoSearch
{
    // fqapp 风格：搜索是书城内的入口，不单独占底部主 tab
    FYSearchVC *svc = [[[FYSearchVC alloc] init] autorelease];
    [self.navigationController pushViewController:svc animated:YES];
}

// fqapp home_reading_row：固定分类栏下方的「继续阅读」条，一键续读最近一本书
- (void)installContinueRow
{
    NSArray *hist = [FYOfflineStore history];
    UIView *old = [self.navigationController.view viewWithTag:8893];
    if (old) [old removeFromSuperview];
    if (!hist.count) {
        self.tableView.contentInset = UIEdgeInsetsMake(84, 0, 0, 0);
        return;
    }
    NSDictionary *last = [hist objectAtIndex:0];
    NSString *bid = FYStr([last objectForKey:@"bid"], @"");
    NSString *name = FYResolvedBookName(bid, [last objectForKey:@"name"]);
    NSString *chap = FYStr([last objectForKey:@"chapter"], @"");
    if (!chap.length || [chap isEqualToString:@"正文"]) {
        NSString *lt = [FYOfflineStore lastChapterTitleOfBook:bid];
        if (!FYIsPlaceholderName(lt)) chap = lt;
    }
    // 真实封面：历史里带的 cover → 收藏里 cover → 记住的封面 → 详情补拉
    NSDictionary *favInfo = [FYOfflineStore favoriteInfo:bid];
    NSString *coverURL = FYStr([last objectForKey:@"cover"], @"");
    if (!coverURL.length && [favInfo isKindOfClass:[NSDictionary class]]) coverURL = FYStr([favInfo objectForKey:@"cover"], @"");
    CGFloat vw = self.view.bounds.size.width;
    UIView *row = [[[UIView alloc] initWithFrame:CGRectMake(0, 84, vw, 62)] autorelease];
    row.tag = 8893;
    // 继续阅读条也要按归属页面管理：否则壳层统一收口会把它隐藏，分类栏下方留出 62pt 空白（浮空）
    objc_setAssociatedObject(row, &kFYHeadOwnerKey, self, OBJC_ASSOCIATION_ASSIGN);
    row.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    row.backgroundColor = [FYTheme surface];
    UIView *ln = [[[UIView alloc] initWithFrame:CGRectMake(0, 61, vw, 1)] autorelease];
    ln.backgroundColor = [FYTheme line];
    [row addSubview:ln];
    UIImageView *cv = [[[UIImageView alloc] initWithFrame:CGRectMake(12, 8, 34, 46)] autorelease];
    cv.tag = 8880;
    cv.image = [FYTheme coverImageForName:(name.length ? name : @"书") index:0 size:CGSizeMake(34, 46)];
    cv.layer.cornerRadius = 4;
    cv.clipsToBounds = YES;
    [row addSubview:cv];
    if (coverURL.length) {
        [FYNetwork loadCover:coverURL targetSize:CGSizeMake(68, 92) completion:^(UIImage *img) {
            if (img) cv.image = img;
        }];
    }
    UILabel *tagL = [[[UILabel alloc] initWithFrame:CGRectMake(56, 8, 60, 16)] autorelease];
    tagL.text = @"继续阅读";
    tagL.font = [FYTheme fontCaption];
    tagL.textColor = [FYTheme accent];
    tagL.backgroundColor = [UIColor clearColor];
    [row addSubview:tagL];
    UILabel *nmL = [[[UILabel alloc] initWithFrame:CGRectMake(56, 24, vw - 96, 18)] autorelease];
    nmL.tag = 8881;
    nmL.text = (name.length ? name : (bid.length ? @"正在读取书名…" : @"继续阅读"));
    nmL.font = [FYTheme fontBody];
    nmL.textColor = [FYTheme ink];
    nmL.backgroundColor = [UIColor clearColor];
    nmL.lineBreakMode = NSLineBreakByTruncatingTail;
    [row addSubview:nmL];
    UILabel *chL = [[[UILabel alloc] initWithFrame:CGRectMake(56, 42, vw - 96, 14)] autorelease];
    chL.tag = 8882;
    chL.text = (chap.length ? chap : @"继续阅读");
    chL.font = [FYTheme fontCaption];
    chL.textColor = [FYTheme inkSub];
    chL.backgroundColor = [UIColor clearColor];
    chL.lineBreakMode = NSLineBreakByTruncatingTail;
    [row addSubview:chL];
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = row.bounds;
    b.backgroundColor = [UIColor clearColor];
    objc_setAssociatedObject(b, "fy_bid", bid, OBJC_ASSOCIATION_COPY_NONATOMIC);
    [b addTarget:self action:@selector(openContinueReading:) forControlEvents:UIControlEventTouchUpInside];
    [row addSubview:b];
    // 继续阅读条右侧「+书架」按钮（fqapp 继续阅读可直接收藏，不用再进详情页）
    UIButton *shelf = [UIButton buttonWithType:UIButtonTypeCustom];
    shelf.frame = CGRectMake(vw - 66, 16, 58, 30);
    shelf.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    shelf.layer.cornerRadius = 6;
    shelf.layer.borderWidth = 1;
    shelf.layer.borderColor = [[FYTheme accent] CGColor];
    shelf.backgroundColor = [FYTheme surface];
    BOOL inShelf = ([FYOfflineStore favoriteInfo:bid] != nil);
    [shelf setTitle:(inShelf ? @"已在架" : @"+书架") forState:UIControlStateNormal];
    [shelf setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
    shelf.titleLabel.font = [UIFont systemFontOfSize:11];
    objc_setAssociatedObject(shelf, "fy_bid", bid, OBJC_ASSOCIATION_COPY_NONATOMIC);
    [shelf addTarget:self action:@selector(addContinueToShelf:) forControlEvents:UIControlEventTouchUpInside];
    [row addSubview:shelf];
    [self.navigationController.view addSubview:row];
    self.tableView.contentInset = UIEdgeInsetsMake(146, 0, 0, 0);
    // 书名/章节名/封面缺失时异步补拉书籍详情并回填，避免首页显示「未知 / 正文」或纯色假封面
    if ((!name.length || !chap.length || !coverURL.length) && bid.length) {
        UINavigationController *nav = self.navigationController;
        [FYNetwork bookDetail:bid success:^(NSDictionary *info) {
            UIView *r = [nav.view viewWithTag:8893];
            UIImageView *iv = (UIImageView *)[r viewWithTag:8880];
            NSString *cu = [FYNetwork coverURLFromBook:info];
            if (cu.length) {
                [FYOfflineStore rememberCover:cu forBook:bid];
                if ([iv isKindOfClass:[UIImageView class]]) {
                    [FYNetwork loadCover:cu targetSize:CGSizeMake(68, 92) completion:^(UIImage *img) {
                        if (img) iv.image = img;
                    }];
                }
            }
            NSString *real = [info objectForKey:@"book_name"];
            if (![real isKindOfClass:[NSString class]] || !real.length) real = [info objectForKey:@"name"];
            if (![real isKindOfClass:[NSString class]] || !real.length) real = [info objectForKey:@"title"];
            if (![real isKindOfClass:[NSString class]] || !real.length) return;
            [FYOfflineStore rememberBookName:real forBook:bid];
            if (!r) return;
            UILabel *l = (UILabel *)[r viewWithTag:8881];
            if ([l isKindOfClass:[UILabel class]]) l.text = real;
            if (!cu.length && [iv isKindOfClass:[UIImageView class]]) iv.image = [FYTheme coverImageForName:real index:0 size:CGSizeMake(34, 46)];
        } failure:^(NSError *e) {
            UIView *r = [nav.view viewWithTag:8893];
            UILabel *l = (UILabel *)[r viewWithTag:8881];
            if ([l isKindOfClass:[UILabel class]]) l.text = @"继续阅读";
        }];
    }
}
- (void)addContinueToShelf:(UIButton *)b
{
    NSString *bid = objc_getAssociatedObject(b, "fy_bid");
    if (!bid.length) return;
    if ([FYOfflineStore favoriteInfo:bid]) {
        [FYOfflineStore removeFavorite:bid];
        [b setTitle:@"+书架" forState:UIControlStateNormal];
        [FYToast showInView:self.view text:@"已从书架移除"];
        return;
    }
    NSString *name = FYResolvedBookName(bid, @"");
    NSString *cover = [FYOfflineStore coverOfBook:bid];
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    if (name.length) [info setObject:name forKey:@"name"];
    if (cover.length) [info setObject:cover forKey:@"cover"];
    [FYOfflineStore addFavorite:bid info:info];
    [b setTitle:@"已在架" forState:UIControlStateNormal];
    [FYToast showInView:self.view text:[NSString stringWithFormat:@"已加入书架：%@", name ?: @"本书"]];
    NSString *u = [FYOfflineStore userName];
    if (u.length) [FYNetwork uploadSync:u shelf:[FYOfflineStore favoritesForCloud]
                              progress:[FYOfflineStore allProgressForSync]
                               success:^{} failure:^(NSError *e) {}];
}
- (void)openContinueReading:(UIButton *)b
{
    NSString *bid = objc_getAssociatedObject(b, "fy_bid");
    if (!bid.length) return;
    NSArray *chs = [FYOfflineStore chapterIndexOfBook:bid];
    NSString *last = [FYOfflineStore lastChapterOfBook:bid];
    NSInteger idx = 0;
    for (int i = 0; i < (int)chs.count; i++) {
        if ([[[chs objectAtIndex:i] objectForKey:@"iid"] isEqual:last]) { idx = i; break; }
    }
    FYReaderVC *r = [[FYReaderVC alloc] initWithBookId:bid chapters:chs index:idx offline:NO forceIndex:YES];
    [self.navigationController pushViewController:r animated:YES];
    [r release];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    FYPinFixedHead(_topHead, self, kFYStoreHeadTag);
    [self installContinueRow];
    [FYOfflineStore repairFavoriteNames];
    [self.tableView reloadData];
}
- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    FYHideOwnFixedHeads(self.navigationController, self);
}
- (void)applyHomeData:(NSDictionary *)s cache:(BOOL)save
{
    [_rank release]; _rank = [[s objectForKey:@"rank"] retain];
    [_books release]; _books = [[s objectForKey:@"recommend"] retain];
    [_booksBackup release]; _booksBackup = [_books copy];
    _catOffset = (NSInteger)_books.count;
    _loaded = YES;
    [self.tableView reloadData];
    if (save) {
        NSData *cd = [NSJSONSerialization dataWithJSONObject:s options:0 error:nil];
        if (cd) [[NSUserDefaults standardUserDefaults] setObject:cd forKey:@"fy_home_cache"];
        NSData *rd = [NSJSONSerialization dataWithJSONObject:_rank ?: @[] options:0 error:nil];
        if (rd) [[NSUserDefaults standardUserDefaults] setObject:rd forKey:@"fy_rank_cache"];
    }
}
- (void)loadData
{
    if (_selCat == 0) {
        // 缓存优先秒开，顶部 3pt 细进度条后台刷新，不用模态加载框挡住书城
        NSData *cached = [[NSUserDefaults standardUserDefaults] dataForKey:@"fy_home_cache"];
        if (cached) {
            NSDictionary *s = [NSJSONSerialization JSONObjectWithData:cached options:0 error:nil];
            if ([s isKindOfClass:[NSDictionary class]]) [self applyHomeData:s cache:NO];
        }
        [FYNetwork homeRecommend:^(NSDictionary *s) {
            [self applyHomeData:s cache:YES];
        } failure:^(NSError *e) {
            if (!_loaded) [self loadCatFallback];
            else [FYToast showInView:self.view text:@"刷新失败，当前显示上次缓存"];
        }];
    } else {
        [self loadCat];
    }
}
- (void)loadCatFallback
{
    NSString *q = @"小说";
    [FYNetwork search:q success:^(NSArray *books) {
        [_books release]; _books = [books copy];
        _loaded = YES;
        [self.tableView reloadData];
    } failure:^(NSError *e) {
        NSString *why = e.localizedDescription.length ? e.localizedDescription : @"内容暂时无法读取";
        FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"加载失败"
            message:[NSString stringWithFormat:@"%@\n请检查网络后点「重试」", why]
            delegate:self cancelButtonTitle:@"稍后" otherButtonTitles:@"重试", nil];
        a.tag = 601;
        [a show]; [a release];
    }];
}
- (void)alertView:(UIAlertView *)a clickedButtonAtIndex:(NSInteger)b
{
    if (a.tag == 601 && b == 1) [self loadCat];
}
- (void)loadCat
{
    NSString *q = [_cats objectAtIndex:_selCat];
    [[FYLoadingView showInView:self.view text:@"正在加载分类书籍…"] setProgress:0.15];
    [FYNetwork search:q success:^(NSArray *books) {
        [FYLoadingView hideInView:self.view];
        [_books release]; _books = [books copy];
        _catOffset = books.count;
        [self.tableView reloadData];
    } failure:^(NSError *e) { [FYLoadingView hideInView:self.view]; }];
}
// 书城无限滚动：推荐与分类滚到底部都自动追加下一页
- (void)scrollViewDidScroll:(UIScrollView *)sv
{
    if (_catLoadingMore || _catOffset == 0) return;
    CGFloat th = 200;
    if (sv.contentSize.height - sv.contentOffset.y - sv.bounds.size.height > th) return;
    _catLoadingMore = YES;
    NSString *q = (_selCat == 0 || _selCat >= (NSInteger)_cats.count) ? @"小说" : [_cats objectAtIndex:_selCat];
    NSInteger off = _selCat == 0 ? (NSInteger)_books.count : _catOffset;
    [FYNetwork search:q offset:off success:^(NSArray *books) {
        _catLoadingMore = NO;
        if (!books.count) return;
        NSMutableArray *all = [NSMutableArray arrayWithArray:_books];
        NSMutableSet *seen = [NSMutableSet set];
        for (NSDictionary *b in all) { id bid = [b objectForKey:@"book_id"]; if (bid) [seen addObject:bid]; }
        for (NSDictionary *b in books) {
            id bid = [b objectForKey:@"book_id"];
            if (!bid || ![seen containsObject:bid]) { [all addObject:b]; if (bid) [seen addObject:bid]; }
        }
        [_books release]; _books = [all copy];
        _catOffset = off + books.count;
        [self.tableView reloadData];
    } failure:^(NSError *e) { _catLoadingMore = NO; }];
}
- (void)swipeCat:(UISwipeGestureRecognizer *)g
{
    NSInteger next = _selCat + (g.direction == UISwipeGestureRecognizerDirectionLeft ? 1 : -1);
    if (next < 0 || next >= (NSInteger)_cats.count) return;
    UIButton *dummy = [UIButton buttonWithType:UIButtonTypeCustom];
    dummy.tag = next;
    [self pickCat:dummy];
}
- (void)openCategory
{
    FYCategoryVC *c = [[FYCategoryVC alloc] init];
    [self.navigationController pushViewController:c animated:YES];
    [c release];
}
- (void)pickCat:(UIButton *)b
{
    NSInteger idx = b.tag;
    if (idx < (NSInteger)_cats.count && [[_cats objectAtIndex:idx] isEqualToString:@"短剧"]) {
        // 原生沉浸式短剧播放器（与底部「短剧」tab 同一页）
        FYDramaVC *d = [[[FYDramaVC alloc] init] autorelease];
        [self.navigationController pushViewController:d animated:YES];
        return;
    }
    if (idx < (NSInteger)_cats.count && [[_cats objectAtIndex:idx] isEqualToString:@"排行"]) {
        FYRanksVC *r = [[[FYRanksVC alloc] init] autorelease];
        [self.navigationController pushViewController:r animated:YES];
        return;
    }
    if (idx < (NSInteger)_cats.count && [[_cats objectAtIndex:idx] isEqualToString:@"漫画"]) {
        FYComicVC *c = [[[FYComicVC alloc] init] autorelease];
        [self.navigationController pushViewController:c animated:YES];
        return;
    }
    if (idx < (NSInteger)_cats.count && [[_cats objectAtIndex:idx] isEqualToString:@"听书"]) {
        NSArray *favs = [FYOfflineStore favorites];
        NSString *bid = favs.count ? FYStr([[favs objectAtIndex:0] objectForKey:@"bid"], @"") : @"7143038691944959011";
        FYToneVC *t = [[FYToneVC alloc] initWithBookId:bid chapter:@""];
        [self.navigationController pushViewController:t animated:YES];
        return;
    }
    _selCat = idx;
    [self rebuildCatBar];
    [self.tableView setContentOffset:CGPointMake(0, -104) animated:NO];
    [_rank release]; _rank = [[NSArray alloc] init];
    [self loadData];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return _selCat == 0 ? 2 : 1; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s
{
    if (_selCat != 0) return nil;
    return s == 0 ? @"排行榜" : @"为你推荐";
}

- (CGFloat)tableView:(UITableView *)tv heightForHeaderInSection:(NSInteger)s
{
    NSString *ht = [self tableView:tv titleForHeaderInSection:s];
    return ht.length ? 26 : 0;
}
- (UIView *)tableView:(UITableView *)tv viewForHeaderInSection:(NSInteger)s
{
    NSString *ht = [self tableView:tv titleForHeaderInSection:s];
    return ht.length ? FYHeaderView(ht, tv.bounds.size.width) : nil;
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s
{
    if (_selCat == 0 && s == 0) return (NSInteger)_rank.count;
    // 推荐/分类区：手机两列、iPad 三列
    NSInteger cols = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) ? 3 : 2;
    return ((NSInteger)_books.count + cols - 1) / cols;
}
- (UIImage *)solidImage:(UIColor *)color
{
    CGRect r = CGRectMake(0, 0, 1, 1);
    UIGraphicsBeginImageContext(r.size);
    [color setFill]; UIRectFill(r);
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}
- (void)fillCell:(FYBookCell *)c book:(NSDictionary *)b index:(NSInteger)i
{
    NSString *nm = FYStr([b objectForKey:@"book_name"], @"未知");
    NSString *author = FYStr([b objectForKey:@"author"], @"");
    NSString *words = FYStr([b objectForKey:@"word_number"], @"");
    NSString *score = FYStr([b objectForKey:@"score"], @"");
    NSString *read = FYStr([b objectForKey:@"read_cnt_text"], @"");
    NSString *sub = [NSString stringWithFormat:@"%@ · %@字%@%@", author, words,
                     score.length ? [NSString stringWithFormat:@" · %@分", score] : @"",
                     read.length ? [NSString stringWithFormat:@" · %@", read] : @""];
    NSString *coverURL = [FYNetwork coverURLFromBook:b];
    [c setName:nm author:sub index:i progress:@"点击进入目录 →" coverURL:coverURL];
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    // 排行榜区：保留列表
    if (_selCat == 0 && ip.section == 0) {
        static NSString *rid = @"fybookcell";
        FYBookCell *c = (FYBookCell *)[tv dequeueReusableCellWithIdentifier:rid];
        if (!c) c = [[[FYBookCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:rid] autorelease];
        [self fillCell:c book:[_rank objectAtIndex:ip.row] index:ip.row];
        return c;
    }
    // fqapp 风格两列网格（分类条已固定在顶栏，不再占用表格行）
    static NSString *gid = @"fygridcell";
    FYGridCell *g = (FYGridCell *)[tv dequeueReusableCellWithIdentifier:gid];
    if (!g) g = [[[FYGridCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:gid] autorelease];
    g.delegate = self;
    NSInteger cols = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) ? 3 : 2;
    NSInteger gi = ip.row * cols;
    NSMutableArray *rowBooks = [NSMutableArray arrayWithCapacity:cols];
    for (int k = 0; k < cols; k++) {
        NSInteger idx = gi + k;
        [rowBooks addObject:(idx < (NSInteger)_books.count ? [_books objectAtIndex:idx] : [NSDictionary dictionary])];
    }
    [g setBooks:rowBooks];
    return g;
}
// 网格点击：slot 0=左(gi), 1=右(gi+1)。由 didSelectRow 的 indexPath 换算行首索引
- (void)gridCell:(FYGridCell *)cell didTapSlot:(NSInteger)slotIndex
{
    NSIndexPath *ip = [self.tableView indexPathForCell:cell];
    if (!ip) return;
    NSInteger cols = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) ? 3 : 2;
    NSInteger gi = ip.row * cols + slotIndex;
    if (gi >= 0 && gi < (NSInteger)_books.count) [self openBook:[_books objectAtIndex:gi]];
}
// 书籍二级菜单（长按封面）：加入书架 / 缓存 / 听书 / 分享 / 查看详情
- (void)gridCell:(FYGridCell *)cell didLongPressSlot:(NSInteger)slotIndex
{
    NSIndexPath *ip = [self.tableView indexPathForCell:cell];
    if (!ip) return;
    NSInteger cols = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) ? 3 : 2;
    NSInteger gi = ip.row * cols + slotIndex;
    if (gi < 0 || gi >= (NSInteger)_books.count) return;
    NSDictionary *b = [_books objectAtIndex:gi];
    _menuBook = [b retain];
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:[b objectForKey:@"book_name"] ?: @"书籍操作"
                                        delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
                                        otherButtonTitles:@"加入书架", @"缓存全书", @"听书", @"分享", @"查看详情", nil];
    s.tag = 10;
    [s showInView:self.view];
    [s release];
}
- (void)didLongPressAtBook:(NSDictionary *)b
{
    _menuBook = [b retain];
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:[b objectForKey:@"book_name"] ?: @"书籍操作"
                                        delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
                                        otherButtonTitles:@"加入书架", @"缓存全书", @"听书", @"分享", @"查看详情", nil];
    s.tag = 10;
    [s showInView:self.view];
    [s release];
}
- (void)openStoreFilter
{
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"书城筛选" delegate:self
        cancelButtonTitle:@"取消" destructiveButtonTitle:nil
        otherButtonTitles:@"全部", @"完结", @"连载", nil];
    s.tag = 55; [s showInView:self.view]; [s release];
}
- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)b
{
    if (s.tag == 55) {
        NSArray *src = _booksBackup.count > 0 ? _booksBackup : _books;
        if (b == 0) { [_books release]; _books = [src copy]; }
        else if (b <= 2) {
            NSMutableArray *arr = [NSMutableArray array];
            for (NSDictionary *bk in src) {
                NSInteger st = [[bk objectForKey:@"creation_status"] integerValue];
                BOOL finished = (st == 4) || [[bk objectForKey:@"finish"] integerValue] == 1;
                if ((b == 1 && finished) || (b == 2 && !finished)) [arr addObject:bk];
            }
            [_books release]; _books = [arr copy];
        }
        [self.tableView reloadData];
        return;
    }
    if (!_menuBook) return;
    NSString *bid = [NSString stringWithFormat:@"%@", [_menuBook objectForKey:@"book_id"] ?: @""];
    NSString *name = [_menuBook objectForKey:@"book_name"] ?: @"未知";
    if (s.tag == 11) {
        // 三级菜单：选书架分组后加入
        NSArray *groups = [NSArray arrayWithObjects:@"默认", @"正在读", @"想读", @"已读完", nil];
        if (b < (NSInteger)groups.count) {
            [FYOfflineStore addFavorite:bid info:_menuBook];
            [[NSUserDefaults standardUserDefaults] setObject:[groups objectAtIndex:b] forKey:[@"fy_grp_" stringByAppendingString:bid]];
            [[NSUserDefaults standardUserDefaults] synchronize];
            NSString *u = [FYOfflineStore userName];
            if (u.length) [FYNetwork uploadSync:u shelf:[FYOfflineStore favoritesForCloud] progress:[FYOfflineStore allProgressForSync] success:^{} failure:^(NSError *e) {}];
            [FYToast showInView:self.view text:[NSString stringWithFormat:@"%@%@", @"已加入书架", [NSString stringWithFormat:@"%@（%@）", name, [groups objectAtIndex:b]] ?: @""]];
        }
        [_menuBook release]; _menuBook = nil;
        return;
    }
    if (s.tag == 12) {
        // 三级菜单：分享渠道
        NSString *url = [NSString stringWithFormat:@"%@/book/%@", [FYNetwork siteURL], bid];
        if (b == 0) {
            [[UIPasteboard generalPasteboard] setString:url];
            [FYToast showInView:self.view text:[NSString stringWithFormat:@"%@%@", @"已复制链接", url ?: @""] duration:3.0];
        } else if (b == 1) {
            [[UIApplication sharedApplication] openURL:[NSURL URLWithString:[NSString stringWithFormat:@"sms:?body=%@", url]]];
        }
        [_menuBook release]; _menuBook = nil;
        return;
    }
    if (s.tag != 10) return;
    if (b == 0) {
        FYActionSheet *sub = [[FYActionSheet alloc] initWithTitle:[NSString stringWithFormat:@"加入书架 · %@", name]
                                             delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
                                             otherButtonTitles:@"默认", @"正在读", @"想读", @"已读完", nil];
        sub.tag = 11; [sub showInView:self.view]; [sub release];
        return;   // 保留 _menuBook 给三级菜单
    } else if (b == 1) {
        FYBookDetailVC *d = [[FYBookDetailVC alloc] initWithBookId:bid name:name info:_menuBook];
        [self.navigationController pushViewController:d animated:YES];
        [d release];
    } else if (b == 2) {
        FYToneVC *t = [[FYToneVC alloc] initWithBookId:bid chapter:@""];
        [self.navigationController pushViewController:t animated:YES];
        [t release];
    } else if (b == 3) {
        FYActionSheet *sub = [[FYActionSheet alloc] initWithTitle:[NSString stringWithFormat:@"分享 · %@", name]
                                             delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
                                             otherButtonTitles:@"复制链接", @"短信分享", nil];
        sub.tag = 12; [sub showInView:self.view]; [sub release];
        return;   // 保留 _menuBook
    } else if (b == 4) {
        [self openBook:_menuBook];
    }
    [_menuBook release]; _menuBook = nil;
}
- (void)openBook:(NSDictionary *)b
{
    if (!b) return;
    NSString *bid = [NSString stringWithFormat:@"%@", [b objectForKey:@"book_id"] ?: @""];
    FYBookDetailVC *d = [[FYBookDetailVC alloc] initWithBookId:bid
                                                         name:[b objectForKey:@"book_name"] ?: @"未知"
                                                         info:b];
    [self.navigationController pushViewController:d animated:YES];
    [d release];
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    if (_selCat == 0 && ip.section == 0) { [self openBook:[_rank objectAtIndex:ip.row]]; return; }
    // 推荐/分类区由 FYGridCell 的 tap 手势处理，避免双重打开
}
- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip
{
    if (_selCat == 0 && ip.section == 0) return 98;   // 排行榜列表行
                        // 分类条
    // 网格行高：与 FYGridCell 动态布局一致
    CGFloat vw = tv.bounds.size.width;
    NSInteger cols = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) ? 3 : 2;
    CGFloat w = (vw - 16 - 8 * (cols - 1)) / cols;
    CGFloat ch = (w - 16) * 4.0 / 3.0;
    return 6 + ch + 12 + 18 + 4 + 15 + 8 + 2;
}
- (void)dealloc { [_books release]; [_booksBackup release]; [_rank release]; [_cats release]; [_menuBook release]; [_topHead release]; [super dealloc]; }
@end

// 番茄/iReader 风格热搜榜行：彩色前三名次 + 热搜词 + 标签徽章 + 热度副标题
@interface FYHotWordCell : UITableViewCell
{
    UILabel *_fyhRank, *_fyhWord, *_fyhBadge, *_fyhHot;
    UIView *_fyhBadgeBg;
}
- (void)setRank:(NSInteger)r word:(NSString *)w badge:(NSString *)b hot:(NSString *)h;
@end
@implementation FYHotWordCell
- (id)initWithStyle:(UITableViewCellStyle)s reuseIdentifier:(NSString *)rid
{
    self = [super initWithStyle:s reuseIdentifier:rid];
    if (self) {
        self.backgroundColor = [FYTheme surface];
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        _fyhRank = [[UILabel alloc] initWithFrame:CGRectMake(12, 12, 26, 22)];
        _fyhRank.textAlignment = NSTextAlignmentCenter;
        _fyhRank.font = [UIFont boldSystemFontOfSize:15];
        _fyhRank.backgroundColor = [UIColor clearColor];
        [self.contentView addSubview:_fyhRank];
        _fyhWord = [[UILabel alloc] initWithFrame:CGRectMake(44, 8, 180, 20)];
        _fyhWord.font = [UIFont systemFontOfSize:15];
        _fyhWord.textColor = [FYTheme ink];
        _fyhWord.backgroundColor = [UIColor clearColor];
        _fyhWord.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:_fyhWord];
        _fyhBadgeBg = [[UIView alloc] initWithFrame:CGRectZero];
        _fyhBadgeBg.layer.cornerRadius = 4;
        [self.contentView addSubview:_fyhBadgeBg];
        _fyhBadge = [[UILabel alloc] initWithFrame:CGRectZero];
        _fyhBadge.font = [UIFont systemFontOfSize:10];
        _fyhBadge.textColor = [UIColor whiteColor];
        _fyhBadge.textAlignment = NSTextAlignmentCenter;
        _fyhBadge.backgroundColor = [UIColor clearColor];
        [self.contentView addSubview:_fyhBadge];
        _fyhHot = [[UILabel alloc] initWithFrame:CGRectMake(44, 30, 220, 14)];
        _fyhHot.font = [FYTheme fontCaption];
        _fyhHot.textColor = [FYTheme inkSub];
        _fyhHot.backgroundColor = [UIColor clearColor];
        _fyhHot.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:_fyhHot];
    }
    return self;
}
- (void)layoutSubviews
{
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width;
    _fyhWord.frame = CGRectMake(44, 8, MAX(60, w - 128), 20);
    _fyhHot.frame = CGRectMake(44, 30, MAX(60, w - 60), 14);
    CGFloat bw = _fyhBadge.text.length ? (_fyhBadge.text.length * 12 + 12) : 0;
    _fyhBadgeBg.frame = CGRectMake(w - bw - 14, 10, bw, 17);
    _fyhBadge.frame = _fyhBadgeBg.frame;
}
- (void)setRank:(NSInteger)r word:(NSString *)w badge:(NSString *)b hot:(NSString *)h
{
    _fyhRank.text = [NSString stringWithFormat:@"%ld", (long)r];
    UIColor *col = (r <= 3) ? [FYTheme accent]
                 : ((r <= 10) ? [UIColor colorWithRed:0xF2/255.0 green:0x8A/255.0 blue:0x35/255.0 alpha:1]
                              : [FYTheme inkSub]);
    _fyhRank.textColor = col;
    _fyhWord.text = w;
    _fyhBadge.text = b ?: @"";
    _fyhBadgeBg.hidden = !b.length;
    _fyhBadgeBg.backgroundColor = col;
    _fyhHot.text = h ?: @"";
    [self setNeedsLayout];
}
- (void)dealloc { [_fyhRank release]; [_fyhWord release]; [_fyhBadge release]; [_fyhHot release]; [_fyhBadgeBg release]; [super dealloc]; }
@end

// ===== 搜索 =====
@implementation FYSearchVC
{
    NSArray *_results;
    NSArray *_hotWords;
    NSArray *_suggestWords;   // 联想词独立存放，不污染热搜榜
    NSString *_hotAlias;      // 榜单更新时间
    NSInteger _hotOffset;     // 「换一换」轮播偏移
    UITextField *_sb;
    BOOL _searching;
    BOOL _suggesting;         // 正在展示联想词
    NSInteger _searchOffset;  // 无限滚动分页偏移
    BOOL _loadingMore;
    NSString *_lastKeyword;
    UIView *_sbar;            // 固定搜索头（重新挂回导航视图用）
    NSString *_errorText;     // 空结果/失败提示
}
- (id)init
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        self.title = @"搜索";
        // 搜索作为书城内 push 页面，不占底部 tab
        _results = [[NSArray alloc] init];
        _hotWords = [[NSArray alloc] init];
        _suggestWords = [[NSArray alloc] init];
        _hotAlias = @"";
    }
    return self;
}
- (NSArray *)displayHotWords
{
    if (_hotWords.count <= 1) return _hotWords;
    NSInteger off = ((_hotOffset % (NSInteger)_hotWords.count) + (NSInteger)_hotWords.count) % (NSInteger)_hotWords.count;
    if (off == 0) return _hotWords;
    NSMutableArray *arr = [NSMutableArray arrayWithCapacity:_hotWords.count];
    for (NSInteger i = 0; i < (NSInteger)_hotWords.count; i++) {
        [arr addObject:[_hotWords objectAtIndex:(i + off) % (NSInteger)_hotWords.count]];
    }
    return arr;
}
- (UIView *)historyHeaderView
{
    CGFloat vw = self.view.bounds.size.width;
    NSArray *hist = [FYOfflineStore searchHistory];
    CGFloat h = hist.count ? (40 + ((hist.count + 2) / 3) * 30) : 24;
    UIView *v = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, vw, h)] autorelease];
    v.backgroundColor = [FYTheme surface];
    UILabel *l = [[[UILabel alloc] initWithFrame:CGRectMake(14, 10, 100, 18)] autorelease];
    l.text = @"搜索历史";
    l.font = [UIFont boldSystemFontOfSize:13];
    l.textColor = [FYTheme ink];
    l.backgroundColor = [UIColor clearColor];
    [v addSubview:l];
    if (hist.count) {
        UIButton *clr = [UIButton buttonWithType:UIButtonTypeCustom];
        clr.frame = CGRectMake(vw - 56, 8, 44, 22);
        [clr setTitle:@"清空" forState:UIControlStateNormal];
        [clr.titleLabel setFont:[FYTheme fontCaption]];
        [clr setTitleColor:[FYTheme inkSub] forState:UIControlStateNormal];
        [clr addTarget:self action:@selector(clearHistoryTapped) forControlEvents:UIControlEventTouchUpInside];
        [v addSubview:clr];
        CGFloat cw = (vw - 42) / 3;
        NSInteger n = MIN((NSInteger)hist.count, 9);
        for (NSInteger i = 0; i < n; i++) {
            NSString *w = [hist objectAtIndex:i];
            UIButton *chip = [UIButton buttonWithType:UIButtonTypeCustom];
            chip.frame = CGRectMake(14 + (i % 3) * (cw + 6), 36 + (i / 3) * 30, cw - 6, 24);
            chip.layer.cornerRadius = 12;
            chip.backgroundColor = [FYTheme canvas];
            [chip setTitle:w forState:UIControlStateNormal];
            [chip.titleLabel setFont:[FYTheme fontCaption]];
            [chip.titleLabel setLineBreakMode:NSLineBreakByTruncatingTail];
            [chip setTitleColor:[FYTheme ink] forState:UIControlStateNormal];
            objc_setAssociatedObject(chip, "fy_hist_word", w, OBJC_ASSOCIATION_COPY_NONATOMIC);
            [chip addTarget:self action:@selector(historyChipTapped:) forControlEvents:UIControlEventTouchUpInside];
            [v addSubview:chip];
        }
    }
    UIView *ln = [[[UIView alloc] initWithFrame:CGRectMake(0, h - 1, vw, 1)] autorelease];
    ln.backgroundColor = [FYTheme line];
    [v addSubview:ln];
    return v;
}
- (void)clearHistoryTapped { [FYOfflineStore clearSearchHistory]; [self.tableView reloadData]; }
- (void)historyChipTapped:(UIButton *)b
{
    NSString *w = objc_getAssociatedObject(b, "fy_hist_word");
    if (w.length) { _sb.text = w; [self searchBarSearchButtonClicked:_sb]; }
}
- (void)refreshHotTapped
{
    _hotOffset += 5;
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:1] withRowAnimation:UITableViewRowAnimationFade];
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [FYTheme canvas];
    self.tableView.backgroundColor = [FYTheme canvas];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.rowHeight = 98;
    CGFloat vw = self.view.bounds.size.width;
    CGFloat top = 0;

    // 全自绘搜索框（fqapp 风格：白底圆角输入 + 橙色搜索按钮）
    UIView *sbar = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, vw, 44)] autorelease];
    sbar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    sbar.backgroundColor = [FYTheme surface];
    sbar.opaque = YES;
    UIView *sl = [[[UIView alloc] initWithFrame:CGRectMake(0, 43, vw, 1)] autorelease];
    sl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    sl.backgroundColor = [FYTheme line];
    [sbar addSubview:sl];
    UIButton *back = [UIButton buttonWithType:UIButtonTypeCustom];
    back.frame = CGRectMake(0, 0, 52, 44);
    [back addSubview:[FYIconView icon:FYIconBack tint:[FYTheme accent] frame:CGRectMake(14, 12, 22, 22)]];
    [back addTarget:self action:@selector(goSearchBack) forControlEvents:UIControlEventTouchUpInside];
    [sbar addSubview:back];
    UIView *box = [[[UIView alloc] initWithFrame:CGRectMake(56, 6, vw - 116, 32)] autorelease];
    box.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    box.backgroundColor = [FYTheme canvas];
    box.layer.cornerRadius = 16;
    box.layer.borderWidth = 1;
    box.layer.borderColor = [[FYTheme line] CGColor];
    [sbar addSubview:box];
    _sb = [[UITextField alloc] initWithFrame:CGRectMake(10, 0, box.bounds.size.width - 52, 32)];
    _sb.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _sb.delegate = self;
    _sb.placeholder = @"搜索小说、作者";
    _sb.font = [FYTheme fontSub];
    _sb.textColor = [FYTheme ink];
    _sb.backgroundColor = [UIColor clearColor];
    _sb.returnKeyType = UIReturnKeySearch;
    _sb.enablesReturnKeyAutomatically = YES;
    [box addSubview:_sb];
    UIButton *go = [UIButton buttonWithType:UIButtonTypeCustom];
    go.frame = CGRectMake(box.bounds.size.width - 46, 2, 42, 28);
    go.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    go.backgroundColor = [FYTheme accent];
    go.layer.cornerRadius = 14;
    [go addSubview:[FYIconView icon:FYIconSearch tint:[UIColor whiteColor] frame:CGRectMake(11, 4, 20, 20)]];
    [go addTarget:self action:@selector(doSearchSubmit) forControlEvents:UIControlEventTouchUpInside];
    [box addSubview:go];
    UIButton *cancel = [UIButton buttonWithType:UIButtonTypeCustom];
    cancel.frame = CGRectMake(vw - 56, 6, 52, 32);
    cancel.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [cancel setTitle:@"取消" forState:UIControlStateNormal];
    [cancel setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
    cancel.titleLabel.font = [FYTheme fontSub];
    [cancel addTarget:self action:@selector(goSearchBack) forControlEvents:UIControlEventTouchUpInside];
    [sbar addSubview:cancel];
    _sbar = [sbar retain];
    FYPinFixedHead(_sbar, self, kFYSearchHeadTag);
    self.tableView.contentInset = UIEdgeInsetsMake(44, 0, 52, 0);
    // 热搜榜（含榜单更新时间与「荐/热/飙升」徽章）
    [FYNetwork hotSearch:^(NSArray *items) {
        [_hotWords release]; _hotWords = [items copy];
        if (!_searching) [self.tableView reloadData];
    } failure:^(NSError *e) { }];
    [FYNetwork getData:@"/api/v1/search/hot" params:nil success:^(id d) {
        NSArray *cells = [d isKindOfClass:[NSArray class]] ? d : @[];
        NSDictionary *c = cells.count ? [cells objectAtIndex:0] : nil;
        NSString *alias = [c isKindOfClass:[NSDictionary class]] ? [c objectForKey:@"cell_alias"] : nil;
        NSString *al = ([alias isKindOfClass:[NSString class]] && [(NSString *)alias length]) ? (NSString *)alias : @"";
        [_hotAlias release]; _hotAlias = [al copy];
        if (!_searching) [self.tableView reloadData];
    } failure:^(NSError *e) { }];
}
- (void)doSearchSubmit { [self searchBarSearchButtonClicked:_sb]; }
- (BOOL)textFieldShouldReturn:(UITextField *)tf { [self doSearchSubmit]; return YES; }
- (BOOL)textField:(UITextField *)tf shouldChangeCharactersInRange:(NSRange)range replacementString:(NSString *)str
{
    NSString *next = [tf.text stringByReplacingCharactersInRange:range withString:str];
    [self searchBar:tf textDidChange:next];
    return YES;
}
- (void)goSearchBack { [self.navigationController popViewControllerAnimated:YES]; }
- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    FYPinFixedHead(_sbar, self, kFYSearchHeadTag);
    [self.tableView reloadData];
}
- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    // push 顺序上旧页面 viewWillDisappear 可能晚于本页 viewWillAppear，这里再钉一次确保搜索栏可见
    FYPinFixedHead(_sbar, self, kFYSearchHeadTag);
}
- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    FYHideOwnFixedHeads(self.navigationController, self);
}
- (void)searchBarSearchButtonClicked:(UITextField *)sb
{
    [sb resignFirstResponder];
    NSString *kw = [sb.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!kw.length) return;
    _searching = YES;
    _suggesting = NO;
    _searchOffset = 0;
    [_errorText release]; _errorText = [@"正在搜索…" copy];
    [_lastKeyword release]; _lastKeyword = [kw copy];
    [_results release]; _results = [[NSArray alloc] init];
    [self.tableView reloadData];
    [FYOfflineStore addSearchHistory:kw];
    [[FYLoadingView showInView:self.view text:@"正在搜索…"] setProgress:0.15];
    [FYNetwork search:kw success:^(NSArray *books) {
        [FYLoadingView hideInView:self.view];
        [_results release]; _results = [books copy];
        _searchOffset = books.count;
        NSString *msg = books.count ? nil : @"没有找到相关书籍，换个关键词试试";
        [_errorText release]; _errorText = [msg copy];
        [self.tableView reloadData];
    } failure:^(NSError *e) {
        [FYLoadingView hideInView:self.view];
        [_results release]; _results = [[NSArray alloc] init];
        [_errorText release]; _errorText = [@"搜索失败，请检查网络后重试" copy];
        [self.tableView reloadData];
        [FYToast showInView:self.view text:@"搜索失败，请检查网络"];
    }];
}
// 无限滚动：滚到底部阈值内自动加载下一页（fqapp 风格）
- (void)scrollViewDidScroll:(UIScrollView *)sv
{
    if (!_searching || _loadingMore || !_lastKeyword.length || !_results.count) return;
    CGFloat th = 200;
    if (sv.contentSize.height - sv.contentOffset.y - sv.bounds.size.height > th) return;
    _loadingMore = YES;
    [FYNetwork search:_lastKeyword offset:_searchOffset success:^(NSArray *books) {
        _loadingMore = NO;
        if (!books.count) return;
        NSMutableArray *all = [NSMutableArray arrayWithArray:_results];
        [all addObjectsFromArray:books];
        [_results release]; _results = [all copy];
        _searchOffset += books.count;
        [self.tableView reloadData];
    } failure:^(NSError *e) { _loadingMore = NO; }];
}
- (void)searchBar:(UITextField *)sb textDidChange:(NSString *)text
{
    if (_searching) return;
    if (text.length < 2) {
        // 输入清空/不足两字：恢复真实热搜榜
        if (_suggesting) { _suggesting = NO; [self.tableView reloadData]; }
        return;
    }
    [FYNetwork searchSuggest:text success:^(NSArray *words) {
        if (_searching) return;
        [_suggestWords release]; _suggestWords = [words copy];
        _suggesting = YES;
        [self.tableView reloadData];
    } failure:^(NSError *e) { }];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return _searching ? 1 : 2; }
- (CGFloat)tableView:(UITableView *)tv heightForHeaderInSection:(NSInteger)s
{
    if (_searching) return 0;
    if (s == 0) {
        NSArray *hist = [FYOfflineStore searchHistory];
        return hist.count ? (40 + ((hist.count + 2) / 3) * 30) : 24;
    }
    return 34;
}
- (UIView *)tableView:(UITableView *)tv viewForHeaderInSection:(NSInteger)s
{
    if (_searching) return nil;
    if (s == 0) return [self historyHeaderView];
    CGFloat vw = self.view.bounds.size.width;
    UIView *h = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, vw, 34)] autorelease];
    h.backgroundColor = [FYTheme canvas];
    UILabel *l = [[[UILabel alloc] initWithFrame:CGRectMake(14, 8, 160, 18)] autorelease];
    l.text = @"番茄热搜榜";
    l.font = [UIFont boldSystemFontOfSize:14];
    l.textColor = [FYTheme ink];
    l.backgroundColor = [UIColor clearColor];
    [h addSubview:l];
    UILabel *alias = [[[UILabel alloc] initWithFrame:CGRectMake(96, 10, vw - 190, 14)] autorelease];
    alias.text = _hotAlias;
    alias.font = [UIFont systemFontOfSize:10];
    alias.textColor = [FYTheme inkSub];
    alias.backgroundColor = [UIColor clearColor];
    alias.lineBreakMode = NSLineBreakByTruncatingTail;
    [h addSubview:alias];
    UIButton *shuffle = [UIButton buttonWithType:UIButtonTypeCustom];
    shuffle.frame = CGRectMake(vw - 78, 6, 64, 22);
    [shuffle setTitle:@"换一换" forState:UIControlStateNormal];
    [shuffle.titleLabel setFont:[FYTheme fontCaption]];
    [shuffle setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
    [shuffle addTarget:self action:@selector(refreshHotTapped) forControlEvents:UIControlEventTouchUpInside];
    [h addSubview:shuffle];
    return h;
}
- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip
{
    if (!_searching && ip.section == 0 && !_suggesting) return 54;
    return 98;
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s
{
    if (_searching) return _results.count ? (NSInteger)_results.count : 1;
    if (s == 0) return 0;
    NSInteger n = _suggesting ? (NSInteger)_suggestWords.count : (NSInteger)[self displayHotWords].count;
    return n + (_suggesting ? 1 : 0);
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    if (!_searching && ip.section == 0) return nil;
    if (!_searching) {
        if (_suggesting) {
            static NSString *sid = @"suggheader";
            UITableViewCell *hc = [tv dequeueReusableCellWithIdentifier:sid];
            if (!hc) hc = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:sid] autorelease];
            hc.textLabel.text = @"联想词（点词可搜）";
            hc.textLabel.font = [UIFont boldSystemFontOfSize:13];
            hc.textLabel.textColor = [FYTheme inkSub];
            hc.backgroundColor = [FYTheme surface];
            hc.selectionStyle = UITableViewCellSelectionStyleNone;
            return hc;
        }
        static NSString *idn = @"fyhotcell";
        FYHotWordCell *c = [tv dequeueReusableCellWithIdentifier:idn];
        if (!c) c = [[[FYHotWordCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
        NSArray *src = [self displayHotWords];
        NSDictionary *w = ip.row < (NSInteger)src.count ? [src objectAtIndex:ip.row] : nil;
        NSString *word = [w objectForKey:@"word"] ?: @"";
        NSString *hot = [w objectForKey:@"hot"] ?: @"";
        NSString *badge = [w objectForKey:@"badge"] ?: @"";
        [c setRank:(ip.row + 1) word:word badge:badge hot:hot];
        return c;
    }
    if (!_results.count) {
        // 搜索失败 / 无结果：明确告诉用户，避免只有一片空白像「搜不了」
        static NSString *emptyId = @"fysearchempty";
        UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:emptyId];
        if (!c) c = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:emptyId] autorelease];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.text = _errorText.length ? _errorText : @"没有找到相关书籍";
        c.textLabel.font = [FYTheme fontSub];
        c.textLabel.textAlignment = NSTextAlignmentCenter;
        c.textLabel.textColor = _errorText.length ? [FYTheme accent] : [FYTheme inkSub];
        c.backgroundColor = [FYTheme surface];
        return c;
    }
    static NSString *idn = @"fybookcell";
    FYBookCell *c = (FYBookCell *)[tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBookCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    NSDictionary *b = [_results objectAtIndex:ip.row];
    NSString *nm = FYStr([b objectForKey:@"book_name"], @"");
    NSString *sub = [NSString stringWithFormat:@"%@ · %@字", FYStr([b objectForKey:@"author"], @""), FYStr([b objectForKey:@"word_number"], @"")];
    [c setName:nm author:sub index:ip.row progress:@"点击进入目录 →" coverURL:[FYNetwork coverURLFromBook:b]];
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    if (!_searching) {
        if (ip.section != 1) return;
        if (_suggesting) {
            if (ip.row == 0) return;
            id w = ip.row - 1 < (NSInteger)_suggestWords.count ? [_suggestWords objectAtIndex:ip.row - 1] : nil;
            NSString *word = [w isKindOfClass:[NSString class]] ? w : [w objectForKey:@"word"];
            if (word.length) { _sb.text = word; [self searchBarSearchButtonClicked:_sb]; }
            return;
        }
        NSArray *src = [self displayHotWords];
        id w = ip.row < (NSInteger)src.count ? [src objectAtIndex:ip.row] : nil;
        NSString *word = [w isKindOfClass:[NSString class]] ? w : [w objectForKey:@"word"];
        if (word.length) { _sb.text = word; [self searchBarSearchButtonClicked:_sb]; }
        return;
    }
    if (!_results.count) return;
    NSDictionary *b = [_results objectAtIndex:ip.row];
    FYBookDetailVC *d = [[FYBookDetailVC alloc] initWithBookId:[NSString stringWithFormat:@"%@", [b objectForKey:@"book_id"] ?: @""]
                                                          name:[b objectForKey:@"book_name"] ?: @"未知" info:b];
    [self.navigationController pushViewController:d animated:YES];
    [d release];
}
- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)b
{
    if (s.tag == 10) {
        if (b == 0) { [FYOfflineStore clearSearchHistory]; [_hotWords release]; _hotWords = [[NSArray alloc] init]; [self.tableView reloadData]; }
        else {
            NSArray *hist = [FYOfflineStore searchHistory];
            if (b - 1 < (NSInteger)hist.count) {
                NSString *w = [hist objectAtIndex:b - 1];
                _sb.text = w; [self searchBarSearchButtonClicked:_sb];
            }
        }
    }
}
- (void)dealloc { [_results release]; [_hotWords release]; [_suggestWords release]; [_hotAlias release]; [_sb release]; [_lastKeyword release]; [_errorText release]; [_sbar release]; [super dealloc]; }
@end

// ===== 书架 =====
@interface FYShelfVC ()
- (void)syncShelfToCloud;
@end
@implementation FYShelfVC
{
    NSArray *_favs;
    NSArray *_shown;          // 按分组筛选后展示的书
    NSArray *_offline;
    NSDictionary *_updates;   // bid -> {last_iid,last_title}，用于"已更新"提醒
    NSString *_groupFilter;   // 分组筛选：nil=全部
    NSInteger _shelfTab;      // 0=书架 1=浏览历史 2=收藏
}


// fqapp library_page 一级 tab：书架 / 浏览历史 / 收藏
- (NSArray *)shelfTabItems
{
    if (_shelfTab == 1) return [FYOfflineStore history] ?: @[];
    if (_shelfTab == 2) {
        NSMutableArray *arr = [NSMutableArray array];
        for (NSDictionary *f in _favs) {
            NSString *tp = FYStr([f objectForKey:@"type"], @"");
            if ([tp isEqualToString:@"drama"] || [tp isEqualToString:@"comic"]) [arr addObject:f];
        }
        return arr;
    }
    return _shown ?: @[];
}
- (void)refreshShelfTabs
{
    UIView *head = [self.navigationController.view viewWithTag:kFYShelfHeadTag];
    for (int i = 0; i < 3; i++) {
        UIButton *b = (UIButton *)[head viewWithTag:310 + i];
        if (!b) continue;
        BOOL on = (_shelfTab == i);
        b.backgroundColor = on ? [FYTheme accent] : [UIColor clearColor];
        [b setTitleColor:(on ? [UIColor whiteColor] : [FYTheme inkSub]) forState:UIControlStateNormal];
    }
}
- (void)tapShelfTab:(UIButton *)b
{
    NSInteger t = b.tag - 310;
    if (t == _shelfTab) return;
    _shelfTab = t;
    [self refreshShelfTabs];
    [self.tableView reloadData];
}
- (UITableViewCell *)shelfAltCellForRow:(NSInteger)row
{
    NSArray *items = [self shelfTabItems];
    static NSString *aid = @"shelfaltcell";
    FYBaseCell *c = [self.tableView dequeueReusableCellWithIdentifier:aid];
    if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:aid] autorelease];
    if (!items.count) {
        [c fySetTitle:@"暂无内容" subtitle:(_shelfTab == 1 ? @"阅读书籍后自动记录在这里" : @"在短剧/漫画页收藏后显示在这里") accessory:NO];
        c.backgroundColor = [FYTheme surface];
        return c;
    }
    NSDictionary *d = [items objectAtIndex:row];
    if (_shelfTab == 1) {
        [c fySetTitle:FYStr([d objectForKey:@"name"], @"未知")
             subtitle:FYStr([d objectForKey:@"chapter"], @"正文") accessory:YES];
    } else {
        [c fySetTitle:FYStr([d objectForKey:@"name"], @"未知")
             subtitle:([[d objectForKey:@"type"] isEqualToString:@"drama"] ? @"短剧收藏" : @"漫画收藏") accessory:YES];
    }
    c.backgroundColor = [FYTheme surface];
    return c;
}
- (void)shelfAltSelectRow:(NSInteger)row
{
    NSArray *items = [self shelfTabItems];
    if (row >= (NSInteger)items.count) return;
    NSDictionary *d = [items objectAtIndex:row];
    NSString *bid = FYStr([d objectForKey:@"bid"], @"");
    if (!bid.length) return;
    if (_shelfTab == 2) {
        [[NSUserDefaults standardUserDefaults] setObject:bid forKey:@"fy_drama_last_sid"];
        [[NSUserDefaults standardUserDefaults] synchronize];
        FYDramaVC *vc = [[FYDramaVC alloc] init];
        [self.navigationController pushViewController:vc animated:YES];
        [vc release];
        return;
    }
    [self openReaderForBook:bid name:FYStr([d objectForKey:@"name"], @"未知") info:d];
}
- (id)init
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _updates = [[NSDictionary alloc] init];
        self.title = @"书架";
        self.tabBarItem = [[[UITabBarItem alloc] initWithTabBarSystemItem:UITabBarSystemItemBookmarks tag:2] autorelease];
        self.tableView.rowHeight = 98;
        self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
        self.tableView.contentInset = UIEdgeInsetsMake(84, 0, 52, 0);
    }
    return self;
}
// 一体化书架头（对齐 fqapp library_shelf_chrome）：标题 + 搜索 / 本地缓存 / 云同步
// 与书城固定头同构，挂在 nc.view 上，不依赖通用顶栏，彻底消除顶部空白
- (void)installShelfHead
{
    UIView *head = [self.navigationController.view viewWithTag:kFYShelfHeadTag];
    if (!head) {
        CGFloat vw = self.view.bounds.size.width;
        head = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, vw, 84)] autorelease];
        head.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        head.backgroundColor = [FYTheme surface];
        head.opaque = YES;
        UIView *line = [[[UIView alloc] initWithFrame:CGRectMake(0, 43, vw, 1)] autorelease];
        line.backgroundColor = [FYTheme line];
        line.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [head addSubview:line];
        UILabel *title = [[[UILabel alloc] initWithFrame:CGRectMake(12, 8, 100, 28)] autorelease];
        title.text = @"书架";
        title.font = [FYTheme fontTitle];
        title.textColor = [FYTheme ink];
        title.backgroundColor = [UIColor clearColor];
        [head addSubview:title];
        NSArray *labels = [NSArray arrayWithObjects:@"搜索", @"本地", @"同步", nil];
        SEL sels[] = {@selector(shelfSearch), @selector(shelfOffline), @selector(topRightAction)};
        CGFloat bw = 54;
        for (int i = 0; i < 3; i++) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
            b.frame = CGRectMake(vw - (3 - i) * bw, 0, bw, 44);
            b.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
            b.backgroundColor = [UIColor clearColor];
            [b setTitle:[labels objectAtIndex:i] forState:UIControlStateNormal];
            [b setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
            b.titleLabel.font = [FYTheme fontSub];
            [b addTarget:self action:sels[i] forControlEvents:UIControlEventTouchUpInside];
            b.tag = 300 + i;
            [head addSubview:b];
        }
        [self.navigationController.view addSubview:head];
    }
    head.tag = kFYShelfHeadTag;
    // 书架头归属书架页：留在书架页时不能被收口隐藏（否则顶部出现 84pt 空白）
    objc_setAssociatedObject(head, &kFYHeadOwnerKey, self, OBJC_ASSOCIATION_ASSIGN);
    head.hidden = NO;
    if (![head viewWithTag:313]) {
        CGFloat vw = head.bounds.size.width;
        UIView *tbar = [[[UIView alloc] initWithFrame:CGRectMake(0, 44, vw, 40)] autorelease];
        tbar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        tbar.backgroundColor = [FYTheme surface];
        UIView *ln = [[[UIView alloc] initWithFrame:CGRectMake(0, 39, vw, 1)] autorelease];
        ln.backgroundColor = [FYTheme line];
        [tbar addSubview:ln];
        NSArray *ts = [NSArray arrayWithObjects:@"书架", @"浏览历史", @"收藏", nil];
        CGFloat tw = vw / 3;
        for (int i = 0; i < 3; i++) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
            b.frame = CGRectMake(i * tw, 0, tw, 39);
            b.tag = 310 + i;
            [b setTitle:[ts objectAtIndex:i] forState:UIControlStateNormal];
            b.titleLabel.font = [FYTheme fontBody];
            [b addTarget:self action:@selector(tapShelfTab:) forControlEvents:UIControlEventTouchUpInside];
            [tbar addSubview:b];
        }
        tbar.tag = 313;
        [head addSubview:tbar];
    }
    [self refreshShelfTabs];
    [self.navigationController.view bringSubviewToFront:head];
    [(UIButton *)[head viewWithTag:302] setHidden:![FYOfflineStore accountEnabled]];
}
- (void)shelfSearch
{
    FYSearchVC *vc = [[FYSearchVC alloc] init];
    [self.navigationController pushViewController:vc animated:YES];
    [vc release];
}
- (void)shelfOffline
{
    FYOfflineBooksVC *vc = [[FYOfflineBooksVC alloc] init];
    [self.navigationController pushViewController:vc animated:YES];
    [vc release];
}
- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    // 书架头固定 84pt：每次出现精确重置，避免从带继续阅读条(146pt)的页面切来时布局错位
    UIEdgeInsets in = self.tableView.contentInset;
    if (in.top != 84) { in.top = 84; self.tableView.contentInset = in; }
    [self installShelfHead];
    [_favs release]; _favs = [[FYOfflineStore favorites] retain];
    [_offline release]; _offline = [[FYOfflineStore offlineBookIds] retain];
    [self applyGroupFilter];
    self.view.backgroundColor = FYPaper();
    [self.tableView reloadData];
    // 批量拉最新章节元数据，标记"已更新"（对齐网页版，带缓存，轻量）
    NSMutableArray *bids = [NSMutableArray array];
    for (NSDictionary *f in _favs) { NSString *b = [f objectForKey:@"bid"]; if (b.length) [bids addObject:b]; }
    if (bids.count) {
        [FYNetwork bookMeta:bids success:^(NSDictionary *meta) {
            [_updates release]; _updates = [meta copy];
            [self.tableView reloadData];
        } failure:^(NSError *e) {}];
    }
    // 登录后从云端统一同步（书架 + 阅读进度），与桌面端/网页端共用 /api/sync
    NSString *uname = [FYOfflineStore userName];
    if (uname.length) {
        [FYNetwork fetchSync:uname success:^(NSArray *items, NSDictionary *progress) {
            [FYOfflineStore mergeCloudProgress:progress];
            if ([FYOfflineStore mergeCloudShelf:items]) {
                [_favs release]; _favs = [[FYOfflineStore favorites] retain];
                [self applyGroupFilter];
                [self.tableView reloadData];
            }
        } failure:^(NSError *e) { /* 离线时用本地书架，不打扰用户 */ }];
    }
}
- (void)viewDidDisappear:(BOOL)a
{
    [super viewDidDisappear:a];
    [self syncShelfToCloud];  // 离开书架页时把本地收藏+阅读进度上传云端
    [_favs release]; _favs = nil;
    [_offline release]; _offline = nil;
    [_updates release]; _updates = nil;
}
// 分组筛选（对齐 fqapp library_shelf_views，复用加入书架三级菜单存的 fy_grp_）
- (void)applyGroupFilter
{
    NSMutableArray *arr = [NSMutableArray array];
    for (NSDictionary *f in _favs) {
        NSString *bid = FYStr([f objectForKey:@"bid"], @"");
        NSString *g = [[NSUserDefaults standardUserDefaults] stringForKey:[@"fy_grp_" stringByAppendingString:bid]];
        if (!_groupFilter.length || [_groupFilter isEqualToString:@"全部"] ||
            (g.length ? [g isEqualToString:_groupFilter] : [_groupFilter isEqualToString:@"默认"])) {
            [arr addObject:f];
        }
    }
    [_shown release]; _shown = [arr copy];
}
- (void)tapGroup:(UIButton *)b
{
    [_groupFilter release]; _groupFilter = [[b titleForState:UIControlStateNormal] copy];
    [self applyGroupFilter];
    [self.tableView reloadData];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 2; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s
{
    if (s == 0) return _shelfTab == 0 ? 1 : 0;
    if (_shelfTab != 0) return MAX(1, (NSInteger)[self shelfTabItems].count);
    return (NSInteger)_shown.count;
}
- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip
{
    return ip.section == 0 ? 40 : 98;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    if (ip.section == 1 && _shelfTab != 0) return [self shelfAltCellForRow:ip.row];
    if (ip.section == 0) {
        static NSString *gid = @"shelfgrp";
        UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:gid];
        if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:gid] autorelease];
        [[c.contentView viewWithTag:777] removeFromSuperview];
        UIScrollView *bar = [[[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, tv.bounds.size.width, 44)] autorelease];
        bar.tag = 777; bar.showsHorizontalScrollIndicator = NO;
        bar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        bar.backgroundColor = [FYTheme surface];
        NSArray *gs = [NSArray arrayWithObjects:@"全部", @"默认", @"正在读", @"想读", @"已读完", nil];
        CGFloat x = 10;
        for (NSString *g in gs) {
            CGFloat w = [g sizeWithFont:[UIFont systemFontOfSize:13]].width + 22;
            UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
            b.frame = CGRectMake(x, 5, w, 34);
            BOOL on = [_groupFilter isEqualToString:g] || (!_groupFilter.length && [g isEqualToString:@"全部"]);
            [b setTitle:g forState:UIControlStateNormal];
            b.titleLabel.font = [UIFont systemFontOfSize:13];
            [b setTitleColor:(on ? [UIColor whiteColor] : [FYTheme inkSub]) forState:UIControlStateNormal];
            b.backgroundColor = on ? [FYTheme accent] : [FYTheme canvas];
            b.layer.cornerRadius = 17;
            [b addTarget:self action:@selector(tapGroup:) forControlEvents:UIControlEventTouchUpInside];
            [bar addSubview:b];
            x += w + 8;
        }
        bar.contentSize = CGSizeMake(x + 10, 40);
        [c.contentView addSubview:bar];
        c.backgroundColor = [FYTheme surface];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    static NSString *idn = @"fybookcell";
    FYBookCell *c = (FYBookCell *)[tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBookCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    NSDictionary *f = [_shown objectAtIndex:ip.row];
    NSString *bid = FYStr([f objectForKey:@"bid"], @"");
    NSString *name = FYStr([f objectForKey:@"name"], @"未知");
    BOOL off = [_offline containsObject:bid];
    NSString *last = [FYOfflineStore lastChapterTitleOfBook:bid];
    NSString *lastIid = [FYOfflineStore lastChapterOfBook:bid];
    NSDictionary *meta = [_updates objectForKey:bid];
    NSString *newIid = [meta objectForKey:@"last_iid"] ?: @"";
    // 连载书 + 有进度 + 最新章 ≠ 读到的章 → 已更新（对齐网页版）
    BOOL hasUpdate = lastIid.length && newIid.length && ![newIid isEqualToString:lastIid];
    NSString *prog = hasUpdate
        ? [NSString stringWithFormat:@"已更新 · %@", [meta objectForKey:@"last_title"] ?: @"有新章节"]
        : (off ? (last.length ? [NSString stringWithFormat:@"已缓存 · 读到 %@", last] : @"已离线缓存")
               : @"在线阅读");
    // 连载/完结状态（对齐网页版书架角标；云端同步已带 finish 字段）
    id finVal = [f objectForKey:@"finish"];
    if (![finVal isKindOfClass:[NSNumber class]] && ![finVal isKindOfClass:[NSString class]]) finVal = [f objectForKey:@"status"];
    BOOL finished = NO;
    if ([finVal isKindOfClass:[NSNumber class]]) finished = [finVal integerValue] == 1;
    else if ([finVal isKindOfClass:[NSString class]]) finished = [finVal isEqualToString:@"1"] || [finVal rangeOfString:@"完结"].location != NSNotFound;
    NSString *statusTxt = finished ? @"完结" : @"连载";
    NSString *grp = [[NSUserDefaults standardUserDefaults] stringForKey:[@"fy_grp_" stringByAppendingString:bid]];
    NSString *author = [NSString stringWithFormat:@"[%@%@] %@", statusTxt,
                        grp.length ? [NSString stringWithFormat:@"·%@", grp] : @"",
                        FYStr([f objectForKey:@"author"], @"")];
    NSString *cover = [f objectForKey:@"cover"] ?: [f objectForKey:@"thumb_url"];
    [c setName:name author:author index:ip.row progress:prog coverURL:cover];
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    if (ip.section == 0) return;
    if (_shelfTab != 0) { [self shelfAltSelectRow:ip.row]; return; }
    NSDictionary *f = [_shown objectAtIndex:ip.row];
    NSString *bid = [f objectForKey:@"bid"];
    FYHideFixedHeads(self.navigationController);
    if ([[f objectForKey:@"type"] isEqualToString:@"drama"]) {
        // 书架里的短剧条目直达沉浸短剧播放，不按小说目录打开
        [[NSUserDefaults standardUserDefaults] setObject:bid forKey:@"fy_drama_last_sid"];
        [[NSUserDefaults standardUserDefaults] synchronize];
        FYDramaVC *d = [[FYDramaVC alloc] init];
        [self.navigationController pushViewController:d animated:YES];
        [d release];
        return;
    }
    if ([FYOfflineStore hasOfflineBook:bid]) {
        // 只传章节索引（不含正文），阅读器翻章时按需单章读取，避免整本书正文常驻内存
        NSArray *chs = [FYOfflineStore chapterIndexOfBook:bid];
        NSString *last = [FYOfflineStore lastChapterOfBook:bid];
        NSInteger idx = 0;
        for (int i = 0; i < (int)chs.count; i++) {
            if ([[[chs objectAtIndex:i] objectForKey:@"iid"] isEqual:last]) { idx = i; break; }
        }
        FYReaderVC *r = [[FYReaderVC alloc] initWithBookId:bid chapters:chs index:idx offline:YES];
        [self.navigationController pushViewController:r animated:YES];
        [r release];
    } else {
        [self openReaderForBook:bid name:[f objectForKey:@"name"] info:f];
    }
}
- (NSString *)topRightTitle { return [FYOfflineStore accountEnabled] ? @"同步" : nil; }
- (void)topRightAction
{
    [self syncShelfToCloud];
    NSString *u = [FYOfflineStore userName];
    if (!u.length) {
        FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"云端同步" message:@"请先在「我的」开启账号与云同步并同意用户协议。"
            delegate:nil cancelButtonTitle:@"知道了" otherButtonTitles:nil];
        [a show]; [a release];
        return;
    }
    [FYNetwork fetchSync:u success:^(NSArray *items, NSDictionary *progress) {
        [FYOfflineStore mergeCloudProgress:progress];
        if ([FYOfflineStore mergeCloudShelf:items]) {
            [_favs release]; _favs = [[FYOfflineStore favorites] retain];
            [self applyGroupFilter];
            [self.tableView reloadData];
        }
        FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"同步完成" message:@"书架与阅读进度已与云端对齐"
            delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
        [a show]; [a release];
    } failure:^(NSError *e) {
        FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"同步失败" message:@"网络不可用，请稍后重试"
            delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
        [a show]; [a release];
    }];
}
- (void)openReaderForBook:(NSString *)bid name:(NSString *)name info:(NSDictionary *)info
{
    // 秒开：先用缓存目录/空目录立即进阅读页，目录在后台拉取后回填并定位续读
    NSArray *cached = [FYOfflineStore chapterIndexOfBook:bid];
    NSString *last = [FYOfflineStore lastChapterOfBook:bid];
    NSInteger cidx = 0;
    for (int i = 0; i < (int)cached.count; i++) {
        if ([[[cached objectAtIndex:i] objectForKey:@"iid"] isEqual:last]) { cidx = i; break; }
    }
    FYReaderVC *reader = [[FYReaderVC alloc] initWithBookId:bid chapters:(cached.count ? cached : @[])
                                                     index:cidx offline:NO forceIndex:YES];
    [self.navigationController pushViewController:reader animated:YES];
    [FYNetwork getData:[NSString stringWithFormat:@"/api/v1/books/%@/directory", bid] params:nil
               success:^(id d) {
        NSArray *its = [FYNetwork extractDirectoryItems:d];
        NSMutableArray *chs = [NSMutableArray arrayWithCapacity:its.count];
        for (NSDictionary *it in its) {
            [chs addObject:@{@"iid": FYStr([it objectForKey:@"item_id"], @""),
                             @"title": FYStr([it objectForKey:@"title"], @"正文")}];
        }
        if (!chs.count) return;
        NSInteger idx = 0;
        for (int i = 0; i < (int)chs.count; i++) {
            if ([[[chs objectAtIndex:i] objectForKey:@"iid"] isEqual:last]) { idx = i; break; }
        }
        [reader updateChapters:chs index:idx];
    } failure:^(NSError *e) { }];
    [reader release];
}

// 左滑删除书架单本书（fqapp 风格）
- (BOOL)tableView:(UITableView *)tv canEditRowAtIndexPath:(NSIndexPath *)ip { return ip.section == 1; }
- (UITableViewCellEditingStyle)tableView:(UITableView *)tv editingStyleForRowAtIndexPath:(NSIndexPath *)ip
{
    return ip.section == 1 ? UITableViewCellEditingStyleDelete : UITableViewCellEditingStyleNone;
}
- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)ip
{
    if (style != UITableViewCellEditingStyleDelete || _shelfTab != 0 || ip.section != 1 || ip.row >= (NSInteger)_shown.count) return;
    NSDictionary *f = [_shown objectAtIndex:ip.row];
    NSString *bid = FYStr([f objectForKey:@"bid"], @"");
    if (!bid.length) return;
    [FYOfflineStore removeFavorite:bid];
    [FYOfflineStore removeBook:bid];
    [self syncShelfToCloud];
    [_favs release]; _favs = [[FYOfflineStore favorites] retain];
    [_offline release]; _offline = [[FYOfflineStore offlineBookIds] retain];
    [self applyGroupFilter];
    [tv reloadData];
}
- (NSString *)tableView:(UITableView *)tv titleForDeleteConfirmationButtonForRowAtIndexPath:(NSIndexPath *)ip { return @"移除"; }
- (void)syncShelfToCloud
{
    NSString *uname = [FYOfflineStore userName];
    if (uname.length) {
        [FYNetwork uploadSync:uname shelf:[FYOfflineStore favoritesForCloud]
                     progress:[FYOfflineStore allProgressForSync] success:^{} failure:^(NSError *e) {}];
    }
}
- (void)dealloc { [_favs release]; [_shown release]; [_offline release]; [_updates release]; [_groupFilter release]; [super dealloc]; }
@end

// 自绘分组标题（替换系统默认原版分隔文字，对齐 fqapp）
static UIView *FYHeaderView(NSString *title, CGFloat width)
{
    UIView *v = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 26)] autorelease];
    v.backgroundColor = [FYTheme canvas];
    UIView *bar = [[[UIView alloc] initWithFrame:CGRectMake(12, 7, 3, 12)] autorelease];
    bar.backgroundColor = [FYTheme accent];
    bar.layer.cornerRadius = 1.5;
    [v addSubview:bar];
    UILabel *l = [[[UILabel alloc] initWithFrame:CGRectMake(22, 3, width - 34, 20)] autorelease];
    l.text = title;
    l.font = [UIFont boldSystemFontOfSize:13];
    l.textColor = [FYTheme inkSub];
    l.backgroundColor = [UIColor clearColor];
    [v addSubview:l];
    return v;
}

// ===== 我的 =====
// ===== 全手写开关（不依赖系统 UISwitch）=====
@interface FYToggle : UIControl
{
    BOOL _on;
    UIView *_knob;
    UIView *_track;
}
- (BOOL)on;
- (void)setOn:(BOOL)on animated:(BOOL)anim;
@end
@implementation FYToggle
- (id)initWithFrame:(CGRect)r
{
    self = [super initWithFrame:r];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        _track = [[[UIView alloc] initWithFrame:self.bounds] autorelease];
        _track.layer.cornerRadius = r.size.height / 2;
        _track.layer.masksToBounds = YES;
        [self addSubview:_track];
        _knob = [[[UIView alloc] initWithFrame:CGRectMake(2, 2, r.size.height - 4, r.size.height - 4)] autorelease];
        _knob.backgroundColor = [UIColor whiteColor];
        _knob.layer.cornerRadius = (r.size.height - 4) / 2;
        _knob.layer.shadowColor = [[UIColor colorWithWhite:0 alpha:.25] CGColor];
        _knob.layer.shadowOffset = CGSizeMake(0, 1);
        _knob.layer.shadowRadius = 1;
        [self addSubview:_knob];
        [self setOn:NO animated:NO];
    }
    return self;
}
- (BOOL)on { return _on; }
- (void)setOn:(BOOL)on animated:(BOOL)anim
{
    _on = on;
    _track.backgroundColor = on ? [FYTheme accent] : [UIColor colorWithRed:0.82 green:0.84 blue:0.87 alpha:1];
    CGFloat x = on ? (self.bounds.size.width - self.bounds.size.height + 2) : 2;
    if (anim) {
        [UIView beginAnimations:nil context:nil];
        [UIView setAnimationDuration:0.2];
        _knob.frame = CGRectMake(x, 2, self.bounds.size.height - 4, self.bounds.size.height - 4);
        [UIView commitAnimations];
    } else {
        _knob.frame = CGRectMake(x, 2, self.bounds.size.height - 4, self.bounds.size.height - 4);
    }
}
- (void)touchesEnded:(NSSet *)touches withEvent:(UIEvent *)event
{
    [self setOn:!_on animated:YES];
    [self sendActionsForControlEvents:UIControlEventValueChanged];
}
- (void)dealloc { [super dealloc]; }
@end

// Lucide 风格自绘矢量图标，替代汉字占位（对齐 fqapp）
@interface FYProfileIconView : UIView
{
    NSInteger _kind;
    UIColor *_tint;
}
- (id)initWithKind:(NSInteger)kind tint:(UIColor *)tint;
@end
@implementation FYProfileIconView
- (id)initWithKind:(NSInteger)kind tint:(UIColor *)tint
{
    self = [super initWithFrame:CGRectMake(0, 0, 30, 30)];
    if (self) {
        _kind = kind;
        _tint = [tint retain];
        self.backgroundColor = [tint colorWithAlphaComponent:0.12];
        self.layer.cornerRadius = 9;
        self.layer.masksToBounds = YES;
    }
    return self;
}
- (void)drawRect:(CGRect)r
{
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGContextSetLineWidth(c, 1.6);
    CGContextSetLineCap(c, kCGLineCapRound);
    CGContextSetLineJoin(c, kCGLineJoinRound);
    CGContextSetStrokeColorWithColor(c, [_tint CGColor]);
    CGContextTranslateCTM(c, 5, 5);  // 20x20 绘图区
    if (_kind == 0) {  // 闪电·省电
        CGContextMoveToPoint(c, 11, 2); CGContextAddLineToPoint(c, 5, 11);
        CGContextAddLineToPoint(c, 10, 11); CGContextAddLineToPoint(c, 9, 18);
        CGContextAddLineToPoint(c, 16, 8); CGContextAddLineToPoint(c, 11, 8);
        CGContextClosePath(c); CGContextStrokePath(c);
    } else if (_kind == 1) {  // 四角星·体验优化
        CGContextMoveToPoint(c, 10, 2); CGContextAddLineToPoint(c, 11.8, 8.2);
        CGContextAddLineToPoint(c, 18, 10); CGContextAddLineToPoint(c, 11.8, 11.8);
        CGContextAddLineToPoint(c, 10, 18); CGContextAddLineToPoint(c, 8.2, 11.8);
        CGContextAddLineToPoint(c, 2, 10); CGContextAddLineToPoint(c, 8.2, 8.2);
        CGContextClosePath(c); CGContextStrokePath(c);
    } else if (_kind == 2) {  // 耳机·听书
        CGContextAddArc(c, 10, 10, 7, M_PI, 0, 0); CGContextStrokePath(c);
        CGContextStrokeRect(c, CGRectMake(2.5, 10, 3, 7));
        CGContextStrokeRect(c, CGRectMake(14.5, 10, 3, 7));
    } else if (_kind == 3) {  // 下载·离线缓存
        CGContextMoveToPoint(c, 10, 3); CGContextAddLineToPoint(c, 10, 13);
        CGContextMoveToPoint(c, 6.5, 9.5); CGContextAddLineToPoint(c, 10, 13); CGContextAddLineToPoint(c, 13.5, 9.5);
        CGContextMoveToPoint(c, 3, 15); CGContextAddLineToPoint(c, 3, 18);
        CGContextAddLineToPoint(c, 17, 18); CGContextAddLineToPoint(c, 17, 15);
        CGContextStrokePath(c);
    } else if (_kind == 4) {  // 垃圾桶·清除缓存
        CGContextMoveToPoint(c, 3, 5.5); CGContextAddLineToPoint(c, 17, 5.5);
        CGContextMoveToPoint(c, 8, 5.5); CGContextAddLineToPoint(c, 8, 3);
        CGContextAddLineToPoint(c, 12, 3); CGContextAddLineToPoint(c, 12, 5.5);
        CGContextMoveToPoint(c, 5, 5.5); CGContextAddLineToPoint(c, 6, 18);
        CGContextAddLineToPoint(c, 14, 18); CGContextAddLineToPoint(c, 15, 5.5);
        CGContextStrokePath(c);
    } else if (_kind == 5) {  // 警示圆·清除数据
        CGContextStrokeEllipseInRect(c, CGRectMake(2, 2, 16, 16));
        CGContextMoveToPoint(c, 10, 6); CGContextAddLineToPoint(c, 10, 11.5); CGContextStrokePath(c);
        CGContextSetFillColorWithColor(c, [_tint CGColor]);
        CGContextFillRect(c, CGRectMake(9.2, 13.5, 1.6, 1.6));
    } else {  // 用户/通用
        CGContextStrokeEllipseInRect(c, CGRectMake(7, 3, 6, 6));
        CGContextAddArc(c, 10, 18, 6.5, M_PI, 0, 0); CGContextStrokePath(c);
    }
}
- (void)dealloc { [_tint release]; [super dealloc]; }
@end

static NSInteger FYProfileIconKind(NSString *icon, NSString *title)
{
    if ([icon isEqualToString:@"电"]) return 0;
    if ([icon isEqualToString:@"优"]) return 1;
    if ([icon isEqualToString:@"听"]) return 2;
    if ([icon isEqualToString:@"离"]) return 3;
    if ([icon isEqualToString:@"清"] || [icon isEqualToString:@"删"]) {
        return (title && [title rangeOfString:@"离线"].location != NSNotFound) ? 4 : 5;
    }
    return 6;
}

// ===== 全手写圆角卡片行（图标 + 标题 + 副标题 + 自绘开关/箭头）=====
@interface FYProfileCell : UITableViewCell
{
    FYProfileIconView *_icon;
    UILabel *_title;
    UILabel *_sub;
    FYToggle *_toggle;
    UILabel *_chev;
    UIView *_card;
    BOOL _showToggle;
    BOOL _showChev;
}
- (void)setIcon:(NSString *)icon tint:(UIColor *)col title:(NSString *)t sub:(NSString *)s
         toggle:(BOOL)showToggle on:(BOOL)on chevron:(BOOL)chev target:(id)tg action:(SEL)sel;
- (FYToggle *)toggleView;
@end
@implementation FYProfileCell
- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid
{
    self = [super initWithStyle:style reuseIdentifier:rid];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = [FYTheme canvas];
        _card = [[[UIView alloc] initWithFrame:CGRectZero] autorelease];
        _card.backgroundColor = [FYTheme surface];
        _card.layer.cornerRadius = 12;
        _card.layer.borderWidth = 1;
        _card.layer.borderColor = [[FYTheme line] CGColor];
        [self.contentView addSubview:_card];
        _icon = [[FYProfileIconView alloc] initWithKind:6 tint:[FYTheme accent]];
        _icon.frame = CGRectMake(12, 12, 30, 30);
        [_card addSubview:_icon];
        _title = [[[UILabel alloc] initWithFrame:CGRectZero] autorelease];
        _title.font = [FYTheme fontBody];
        _title.textColor = [FYTheme ink];
        _title.backgroundColor = [UIColor clearColor];
        [_card addSubview:_title];
        _sub = [[[UILabel alloc] initWithFrame:CGRectZero] autorelease];
        _sub.font = [FYTheme fontSub];
        _sub.textColor = [FYTheme inkSub];
        _sub.backgroundColor = [UIColor clearColor];
        [_card addSubview:_sub];
        _chev = [[[UILabel alloc] initWithFrame:CGRectZero] autorelease];
        _chev.text = @"›";
        _chev.font = [UIFont boldSystemFontOfSize:20];
        _chev.textColor = [FYTheme inkSub];
        _chev.backgroundColor = [UIColor clearColor];
        [_card addSubview:_chev];
        _toggle = [[FYToggle alloc] initWithFrame:CGRectMake(0, 0, 46, 26)];
        [_card addSubview:_toggle];
    }
    return self;
}
- (void)setIcon:(NSString *)icon tint:(UIColor *)col title:(NSString *)t sub:(NSString *)s
         toggle:(BOOL)showToggle on:(BOOL)on chevron:(BOOL)chev target:(id)tg action:(SEL)sel
{
    _showToggle = showToggle;
    _showChev = chev && !showToggle;
    [_icon removeFromSuperview];
    [_icon release];
    _icon = [[FYProfileIconView alloc] initWithKind:FYProfileIconKind(icon, t) tint:col];
    _icon.frame = CGRectMake(10, 6, 28, 28);
    [_card addSubview:_icon];
    _title.text = t;
    _sub.text = s;
    _toggle.hidden = !showToggle;
    [_toggle setOn:on animated:NO];
    [_toggle removeTarget:nil action:NULL forControlEvents:UIControlEventValueChanged];
    if (showToggle) [_toggle addTarget:tg action:sel forControlEvents:UIControlEventValueChanged];
    _chev.hidden = _showChev;
    [self setNeedsLayout];
}
// 在 cell 真正拿到宽度后再布局，避免 cellForRow 阶段 contentView.bounds 为 0 导致卡片宽度错乱
- (void)layoutSubviews
{
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width;
    if (w < 40) return;
    _card.frame = CGRectMake(12, 3, w - 24, 40);
    _icon.frame = CGRectMake(10, 6, 28, 28);
    _title.frame = CGRectMake(46, 3, _card.frame.size.width - 56 - (_showToggle ? 52 : 20), 19);
    _sub.frame = CGRectMake(46, 22, _title.frame.size.width, 15);
    _toggle.frame = CGRectMake(_card.frame.size.width - 56, 7, 46, 26);
    _chev.frame = CGRectMake(_card.frame.size.width - 26, 5, 20, 28);
}
- (FYToggle *)toggleView { return _toggle; }
- (void)dealloc { [_icon release]; [_toggle release]; [super dealloc]; }
@end

@implementation FYProfileVC
- (id)init
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        self.title = @"我的";
        self.tabBarItem = [[[UITabBarItem alloc] initWithTabBarSystemItem:UITabBarSystemItemMore tag:3] autorelease];
    }
    return self;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [FYTheme canvas];
    self.tableView.backgroundColor = [FYTheme canvas];
    self.tableView.rowHeight = 46;
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    // 用户卡片 + 功能网格（紧凑版，一屏可见更多分组；作为 tableHeaderView 随表格滚动）
    NSString *uname = [FYOfflineStore userName];
    UIView *head = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 146)] autorelease];
    head.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    head.backgroundColor = [FYTheme powerSaveEnabled] ? [UIColor whiteColor] : [FYTheme accent];
    UIView *avatar = [[[UIView alloc] initWithFrame:CGRectMake(14, 12, 40, 40)] autorelease];
    avatar.layer.cornerRadius = 20;
    avatar.backgroundColor = [FYTheme powerSaveEnabled] ? [UIColor blackColor] : [UIColor colorWithWhite:1 alpha:0.9];
    avatar.layer.borderWidth = 2;
    avatar.layer.borderColor = [[FYTheme powerSaveEnabled] ? [UIColor blackColor] : [UIColor whiteColor] CGColor];
    [avatar addSubview:[FYIconView icon:FYIconUser tint:[FYTheme accent] frame:CGRectMake(8, 8, 24, 24)]];
    [head addSubview:avatar];
    UILabel *nm = [[[UILabel alloc] initWithFrame:CGRectMake(64, 12, 210, 22)] autorelease];
    nm.text = uname.length ? uname : @"点击登录，同步你的书架";
    nm.font = [UIFont boldSystemFontOfSize:16];
    nm.textColor = [FYTheme powerSaveEnabled] ? [UIColor blackColor] : [UIColor whiteColor];
    nm.backgroundColor = [UIColor clearColor];
    [head addSubview:nm];
    UILabel *sub = [[[UILabel alloc] initWithFrame:CGRectMake(64, 34, 210, 16)] autorelease];
    sub.text = [FYOfflineStore accountEnabled] ? @"账号同步已开启" : @"本地阅读 · 无需登录";
    sub.font = [UIFont systemFontOfSize:12];
    sub.textColor = [FYTheme powerSaveEnabled] ? [UIColor darkGrayColor] : [UIColor colorWithWhite:1 alpha:0.8];
    sub.backgroundColor = [UIColor clearColor];
    [head addSubview:sub];
    // 功能网格：5 个整块矩形入口（对齐 fqapp 我的页）
    NSArray *gLabels = [NSArray arrayWithObjects:@"历史", @"统计", @"听书", @"AI", @"消息", nil];
    SEL gSels[] = {@selector(goHistory), @selector(goStats), @selector(goListen), @selector(goAI), @selector(openMessages)};
    CGFloat gGap = 5, gMargin = 10;
    CGFloat gw = (self.view.bounds.size.width - gMargin * 2 - gGap * 4) / 5;
    for (int i = 0; i < 5; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(gMargin + i * (gw + gGap), 66, gw, 40);
        b.backgroundColor = [FYTheme surface];
        b.layer.cornerRadius = [FYTheme radius];
        b.layer.borderWidth = 1;
        b.layer.borderColor = [[FYTheme cardBorder] CGColor];
        b.layer.masksToBounds = YES;
        FYIconKind gKinds[] = {FYIconClock, FYIconBarChart, FYIconHeadphones, FYIconSparkles, FYIconComment};
        UIColor *gc = (i == 2 || i == 3) ? [FYTheme accent] : [FYTheme ink];
        [b setTitle:[gLabels objectAtIndex:i] forState:UIControlStateNormal];
        [b setTitleColor:gc forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:11];
        b.titleLabel.lineBreakMode = NSLineBreakByClipping;
        [b setTitleEdgeInsets:UIEdgeInsetsMake(20, 0, 0, 0)];
        [b addSubview:[FYIconView icon:gKinds[i] tint:gc frame:CGRectMake(gw / 2 - 10, 5, 20, 20)]];
        [b addTarget:self action:gSels[i] forControlEvents:UIControlEventTouchUpInside];
        [head addSubview:b];
    }
    // 头部作为表格头部视图，随内容一起滚动
    self.tableView.tableHeaderView = head;
    self.tableView.contentInset = UIEdgeInsetsMake(0, 0, 0, 0);
    // 仅用户卡片区域（上半 84px）承载登录点击，不干扰下方功能网格
    UIView *tapArea = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 84)] autorelease];
    tapArea.backgroundColor = [UIColor clearColor];
    UITapGestureRecognizer *ht = [[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapHeaderCard)] autorelease];
    [tapArea addGestureRecognizer:ht];
    [head addSubview:tapArea];
}
- (void)goHistory
{
    FYHistoryVC *h = [[FYHistoryVC alloc] init];
    [self.navigationController pushViewController:h animated:YES];
    [h release];
}
- (void)goStats
{
    FYStatsVC *st = [[FYStatsVC alloc] init];
    [self.navigationController pushViewController:st animated:YES];
    [st release];
}
- (void)goAI
{
    FYAIVC *ai = [[FYAIVC alloc] init];
    [self.navigationController pushViewController:ai animated:YES];
    [ai release];
}
- (void)goListen
{
    NSArray *favs = [FYOfflineStore favorites];
    NSString *bid = favs.count ? FYStr([[favs objectAtIndex:0] objectForKey:@"bid"], @"") : @"";
    if (!bid.length) bid = @"7143038691944959011";  // 书架为空时默认热门书，保证随时可听
    FYToneVC *t = [[FYToneVC alloc] initWithBookId:bid chapter:@""];
    [self.navigationController pushViewController:t animated:YES];
    [t release];
}
- (void)tapHeaderCard
{
    if (![FYOfflineStore userName].length) [self showLoginOptions];
}
- (void)showLoginOptions
{
    FYAuthVC *vc = [[FYAuthVC alloc] initWithRegisterMode:NO];
    [self.navigationController pushViewController:vc animated:YES];
    [vc release];
}
- (NSString *)topRightTitle { return [FYOfflineStore accountEnabled] ? @"消息" : nil; }
- (void)topRightAction { [self openMessages]; }
- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    // 登录状态变化时刷新头部卡片
    UIView *head = self.tableView.tableHeaderView;
    if (head && head.subviews.count >= 3) {
        // subviews 顺序：avatar(0), nm(1), sub(2)
        for (UIView *v in head.subviews) {
            if ([v isKindOfClass:[UILabel class]] && v.frame.origin.y < 40) {
                ((UILabel *)v).text = [FYOfflineStore userName].length ? [FYOfflineStore userName] : @"点击登录，同步你的书架";
                break;
            }
        }
    }
    [self.tableView reloadData];
    // 进「我的」页静默检查服务端小更新；仅当服务端明确要求原生大版本升级时才提示
    [FYNetwork fetchHotfixWithCompletion:^(NSDictionary *cfg, NSError *e) {
        if (!cfg || ![[cfg objectForKey:@"needs_full_update"] boolValue]) return;
        static NSString *lastPrompted = nil;
        NSString *v = [cfg objectForKey:@"min_native_version"] ?: @"";
        if (v.length && ![lastPrompted isEqualToString:v]) {
            lastPrompted = [v copy];
            FYAlertView *a = [[FYAlertView alloc] initWithTitle:[NSString stringWithFormat:@"需升级原生版 %@", v]
                message:@"本次修复涉及原生代码，点击「去官网下载」安装新版" delegate:self cancelButtonTitle:@"稍后"
                otherButtonTitles:@"去官网下载", nil];
            a.tag = 200;
            [a show]; [a release];
        }
    }];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 5; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s
{
    if (s == 0) return [FYOfflineStore accountEnabled] ? 2 : 1;   // 开关 + 登录/账号入口
    if (s == 1) return 3;   // 省电 + 体验优化 + 更多设置
    if (s == 2) return [FYOfflineStore accountEnabled] ? 4 : 3;   // 无账号时隐藏消息中心
    if (s == 3) return 3;   // 听书音色 + 离线书籍 + 清除
    return 3;               // 网站版 + 检查更新 + 应用介绍（标准版恢复全部功能）
}
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s
{
    if (s == 0) return @"账号与云同步";
    if (s == 1) return @"阅读偏好";
    if (s == 2) return @"阅读";
    if (s == 3) return @"听书与离线";
    return @"关于枫阅";
}

- (CGFloat)tableView:(UITableView *)tv heightForHeaderInSection:(NSInteger)s
{
    NSString *ht = [self tableView:tv titleForHeaderInSection:s];
    return ht.length ? 26 : 0;
}
- (UIView *)tableView:(UITableView *)tv viewForHeaderInSection:(NSInteger)s
{
    NSString *ht = [self tableView:tv titleForHeaderInSection:s];
    return ht.length ? FYHeaderView(ht, tv.bounds.size.width) : nil;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"fyprofilecell";
    FYProfileCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYProfileCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    c.backgroundColor = [FYTheme canvas];
    FYToggle *tg = [c toggleView];
    [tg removeTarget:nil action:NULL forControlEvents:UIControlEventValueChanged];
    tg.tag = 0;

    if (ip.section == 0) {
        BOOL on = [FYOfflineStore accountEnabled];
        if (ip.row == 0) {
            [c setIcon:@"云" tint:[FYTheme accent] title:@"账号与云同步"
                   sub:(on ? @"已开启 · 体验可能改善" : @"默认关闭 · 纯本地使用")
                toggle:YES on:on chevron:NO target:nil action:NULL];
            tg.tag = 778;
            [tg addTarget:self action:@selector(toggleAccount:) forControlEvents:UIControlEventValueChanged];
        } else {
            NSString *uname = [FYOfflineStore userName];
            [c setIcon:@"号" tint:[FYTheme accent] title:(uname.length ? uname : @"登录 / 注册")
                   sub:(uname.length ? @"已登录 · 点击退出" : @"同步书架与阅读进度")
                toggle:NO on:NO chevron:YES target:nil action:NULL];
        }
    } else if (ip.section == 1) {
        if (ip.row == 0) {
            [c setIcon:@"电" tint:[FYTheme accent] title:@"省电模式"
                   sub:([FYTheme powerSaveEnabled] ? @"黑白界面·无动画·省电" : @"关闭")
                toggle:YES on:[FYTheme powerSaveEnabled] chevron:NO target:nil action:NULL];
            tg.tag = 777;
            [tg addTarget:self action:@selector(togglePowerSave:) forControlEvents:UIControlEventValueChanged];
        } else if (ip.row == 1) {
            [c setIcon:@"优" tint:[FYTheme accent] title:@"体验优化"
                   sub:([FYOfflineStore optimizationEnabled] ? @"已开启 · 体验可能改善" : @"开启后 · 体验可能改善")
                toggle:YES on:[FYOfflineStore optimizationEnabled] chevron:NO target:nil action:NULL];
            tg.tag = 779;
            [tg addTarget:self action:@selector(toggleOptimization:) forControlEvents:UIControlEventValueChanged];
        } else {
            [c setIcon:@"设" tint:[FYTheme accent] title:@"更多设置"
                   sub:@"阅读偏好 · 主题 · 分组 · 接口 · 关于"
                toggle:NO on:NO chevron:YES target:nil action:NULL];
        }
    } else if (ip.section == 2) {
        if (ip.row == 0) {
            [c setIcon:@"历" tint:[FYTheme accent] title:@"阅读历史"
                   sub:[NSString stringWithFormat:@"%lu 条", (unsigned long)[FYOfflineStore history].count]
                toggle:NO on:NO chevron:YES target:nil action:NULL];
        } else if (ip.row == 1) {
            NSInteger m = [FYOfflineStore totalReadSeconds] / 60;
            [c setIcon:@"计" tint:[FYTheme accent] title:@"阅读统计"
                   sub:[NSString stringWithFormat:@"累计 %ld 分钟 · 常读榜", (long)m]
                toggle:NO on:NO chevron:YES target:nil action:NULL];
        } else if (ip.row == 2) {
            [c setIcon:@"备" tint:[FYTheme accent] title:@"备份与导入"
                   sub:@"书架/进度/分组 · 剪贴板导出"
                toggle:NO on:NO chevron:YES target:nil action:NULL];
        } else {
            [c setIcon:@"消" tint:[FYTheme accent] title:@"消息中心"
                   sub:@"反馈问题 / 联系编译 agent"
                toggle:NO on:NO chevron:YES target:nil action:NULL];
        }
    } else if (ip.section == 3) {
        if (ip.row == 0) {
            [c setIcon:@"听" tint:[FYTheme accent] title:@"听书音色"
                   sub:FYToneName([FYOfflineStore toneId])
                toggle:NO on:NO chevron:YES target:nil action:NULL];
        } else if (ip.row == 1) {
            [c setIcon:@"离" tint:[FYTheme accent] title:@"离线缓存"
                   sub:[NSString stringWithFormat:@"%lu 本 · %ld 章",
                        (unsigned long)[FYOfflineStore offlineBookIds].count,
                        (long)[FYOfflineStore totalCachedChapters]]
                toggle:NO on:NO chevron:YES target:nil action:NULL];
        } else {
            [c setIcon:@"清" tint:[FYTheme accent] title:@"清除离线缓存"
                   sub:@"" toggle:NO on:NO chevron:YES target:nil action:NULL];
        }
    } else {
        if (ip.row == 0) {
            [c setIcon:@"网" tint:[FYTheme accent] title:@"网站版（可下载小说）"
                   sub:@"浏览器打开 · 支持整本下载"
                toggle:NO on:NO chevron:YES target:nil action:NULL];
        } else if (ip.row == 1) {
            [c setIcon:@"更" tint:[FYTheme accent] title:@"检查更新"
                   sub:[NSString stringWithFormat:@"当前 v%@", FYAppVersion()]
                toggle:NO on:NO chevron:YES target:nil action:NULL];
        } else {
            [c setIcon:@"关" tint:[FYTheme accent] title:@"应用介绍"
                   sub:@"功能与版权说明"
                toggle:NO on:NO chevron:YES target:nil action:NULL];
        }
    }
    return c;
}
- (void)togglePowerSave:(FYToggle *)sw
{
    [FYTheme setPowerSave:[sw on]];
    [self.tableView reloadData];
    [[NSNotificationCenter defaultCenter] postNotificationName:@"FYThemeChanged" object:nil];
}
- (void)toggleAccount:(FYToggle *)sw
{
    if ([sw on]) {
        [sw setOn:NO animated:NO];
        FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"用户协议与数据说明"
            message:@"1. 账号与云同步默认关闭。开启后，书架、阅读进度与分组可在多设备间同步，体验可能改善。\n\n"
                    "2. 我们仅将上述数据用于提供同步服务，不会向第三方出售或共享；请妥善保管账号密码。\n\n"
                    "3.「体验优化」用于改善官方接口限频时的使用体验，开启后体验可能改善。\n\n"
                    "4. 可随时在「我的」中关闭上述开关，关闭后不再上传同步数据，本地书架与阅读记录仍可正常使用。\n\n"
                    "5. 本应用为第三方阅读客户端，不存储或分发小说正文，请通过正规渠道阅读，尊重著作权。\n\n"
                    "点「同意并开启」即表示已阅读并同意以上条款。"
            delegate:self cancelButtonTitle:@"取消" otherButtonTitles:@"同意并开启", nil];
        a.tag = 500;
        [a show]; [a release];
    } else {
        [FYOfflineStore logout];
        [FYOfflineStore setAccountEnabled:NO];
        [FYOfflineStore setOptimizationEnabled:NO];
        [FYNetwork setBaseURL:@""];
        [self.tableView reloadData];
    }
}
- (void)toggleOptimization:(FYToggle *)sw
{
    [FYOfflineStore setOptimizationEnabled:[sw on]];
    [FYNetwork setBaseURL:@""];  // 体验优化控制 307 落地缓存，不写死落地域名
    if (![sw on] && [FYOfflineStore accountEnabled]) [FYOfflineStore setAccountEnabled:NO];
    [self.tableView reloadData];
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    if (ip.section == 0) {
        if (ip.row == 1 && [FYOfflineStore accountEnabled]) {
            if ([FYOfflineStore userName].length) {
                [FYOfflineStore logout];
                [tv reloadData];
            } else {
                [self showLoginOptions];
            }
        }
        return;
    }
    if (ip.section == 1) {
        if (ip.row == 2) {
            FYSettingsVC *sv = [[FYSettingsVC alloc] init];
            [self.navigationController pushViewController:sv animated:YES];
            [sv release];
        }
        return;
    }
    if (ip.section == 2) {
        if (ip.row == 0) {
            FYHistoryVC *h = [[FYHistoryVC alloc] init];
            [self.navigationController pushViewController:h animated:YES];
            [h release];
        } else if (ip.row == 1) {
            FYStatsVC *st = [[FYStatsVC alloc] init];
            [self.navigationController pushViewController:st animated:YES];
            [st release];
        } else if (ip.row == 2) {
            [self backupShelf];
        } else {
            [self openMessages];
        }
    } else if (ip.section == 3 && ip.row == 0) {
    // 直接选择听书音色（不再要求输入小说 ID）
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"选择听书音色"
        delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
        otherButtonTitles:@"甜美少女音", @"成熟大叔音", @"开朗青年音", @"温柔知性音", @"温柔淑女音", @"活力少年音", nil];
    s.tag = 41; [s showInView:self.view]; [s release];
    } else if (ip.section == 3 && ip.row == 1) {
        FYOfflineBooksVC *o = [[FYOfflineBooksVC alloc] init];
        [self.navigationController pushViewController:o animated:YES];
        [o release];
    } else if (ip.section == 3 && ip.row == 2) {
        FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"确定清除所有离线缓存？" delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:@"清除" otherButtonTitles:nil];
        s.tag = 2; [s showInView:self.view]; [s release];
    } else if (ip.section == 4) {
        if (ip.row == 0) {
            // 跳转网站版（可下载小说 EPUB）
            NSString *base = [FYNetwork siteURL];
            if (!base || !base.length) {
                FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"网站版不可用"
                    message:@"当前为纯本地模式，未配置网站地址。如需使用，请在「我的 → 阅读偏好」开启「体验优化」。"
                    delegate:nil cancelButtonTitle:@"知道了" otherButtonTitles:nil];
                [a show]; [a release];
                return;
            }
            NSString *u = [NSString stringWithFormat:@"%@/", base];
            NSURL *url = [NSURL URLWithString:u];
            if (url && [[UIApplication sharedApplication] canOpenURL:url]) {
                [[UIApplication sharedApplication] openURL:url];
            }
        } else if (ip.row == 1) {
            [self checkForUpdate];
        } else {
            FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"应用介绍"
                message:@"枫阅是一款面向小说阅读场景的第三方客户端，主要围绕番茄小说内容提供移动端阅读入口。应用定位为概念验证，整体设计以轻量、简洁为主，方便读者在手机上集中浏览和阅读小说内容，适合希望体验第三方小说客户端的用户。它不作复杂扩展，重点放在基础阅读体验上，对喜欢网络文学、习惯使用轻量阅读工具的人群较为友好。应用默认直连官方接口，账号与云同步默认关闭，可在官方接口限频时按需开启体验优化。"
                delegate:nil cancelButtonTitle:@"知道了" otherButtonTitles:nil];
            [a show]; [a release];
        }
    }
}
// 消息中心：独立聊天页（文字 + 多张图片，无需登录），不再用弹窗
- (void)openMessages
{
    FYMessagesVC *vc = [[FYMessagesVC alloc] init];
    [self.navigationController pushViewController:vc animated:YES];
    [vc release];
}
- (void)checkForUpdate
{
    [FYNetwork fetchHotfixWithCompletion:^(NSDictionary *cfg, NSError *e) {
        if (e || !cfg) {
            FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"检查小更新"
                message:@"网络异常，暂时无法连接服务端" delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
            [a show]; [a release];
            return;
        }
        NSString *note = [cfg objectForKey:@"hotfix_note"] ?: @"";
        long cv = [[cfg objectForKey:@"config_version"] integerValue];
        if ([[cfg objectForKey:@"needs_full_update"] boolValue]) {
            FYAlertView *a = [[FYAlertView alloc] initWithTitle:[NSString stringWithFormat:@"需升级原生版 %@", [cfg objectForKey:@"min_native_version"] ?: @""]
                message:[NSString stringWithFormat:@"服务端小更新 v%ld 已应用，但本次修复还需重装 IPA。\n%@", cv, note]
                delegate:self cancelButtonTitle:@"稍后" otherButtonTitles:@"去官网下载", nil];
            a.tag = 200;
            [a show]; [a release];
        } else {
            FYAlertView *a = [[FYAlertView alloc] initWithTitle:[NSString stringWithFormat:@"服务端小更新 v%ld", cv]
                message:[NSString stringWithFormat:@"无需重装 IPA，连接服务器即已生效。\n\n%@", note.length ? note : @"已是最新配置"]
                delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
            [a show]; [a release];
        }
    }];
}
- (void)alertView:(UIAlertView *)a clickedButtonAtIndex:(NSInteger)b
{
    if (a.tag == 500 && b == 1) {
        [FYOfflineStore setAccountEnabled:YES];
        [FYOfflineStore setOptimizationEnabled:YES];
        [FYNetwork setBaseURL:@""];
        [self.tableView reloadData];
    } else if (a.tag == 1 && b == 1) {
        NSString *u = [[a textFieldAtIndex:0] text];
        if (u.length) { [FYNetwork setBaseURL:u]; [self.tableView reloadData]; }
    } else if (a.tag == 200 && b == 1) {
        // 有更新 -> 打开安装页
        NSString *base = [FYNetwork siteURL];
        if (!base || !base.length) {
            FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"无法更新"
                message:@"当前为纯本地模式，未配置安装页地址。如需更新，请前往应用下载页获取最新版本。"
                delegate:nil cancelButtonTitle:@"知道了" otherButtonTitles:nil];
            [a show]; [a release];
            return;
        }
        NSString *u = [NSString stringWithFormat:@"%@/install", base];
        NSURL *url = [NSURL URLWithString:u];
        if (url && [[UIApplication sharedApplication] canOpenURL:url]) {
            [[UIApplication sharedApplication] openURL:url];
        }
    } else if (a.tag == 306 && b == 1) {
        NSString *ck = [[a textFieldAtIndex:0] text];
        if (!ck.length) return;
        [FYNetwork importFQShelf:ck proxy:@""
                         success:^(NSArray *books) {
            NSInteger n = 0;
            for (NSDictionary *b in books) {
                NSString *bid = FYStr([b objectForKey:@"bid"], @"");
                if (!bid.length) continue;
                [FYOfflineStore addFavorite:bid info:b];
                n++;
            }
            if (n) {
                NSString *u = [FYOfflineStore userName];
                if (u.length) [FYNetwork syncShelf:u items:[FYOfflineStore favoritesForCloud] success:^{} failure:^(NSError *e) {}];
            }
            FYAlertView *ok = [[FYAlertView alloc] initWithTitle:@"导入完成"
                message:[NSString stringWithFormat:@"已从 fq 账号导入 %ld 本书到书架", (long)n]
                delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
            [ok show]; [ok release];
        } failure:^(NSError *e) {
            FYAlertView *err = [[FYAlertView alloc] initWithTitle:@"导入失败"
                message:[e localizedDescription] ?: @"请检查 Cookie 与账号采集服务"
                delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
            [err show]; [err release];
        }];
    } else if (a.tag == 400 && b == 1) {
        [UIPasteboard generalPasteboard].string = a.message ?: @"";
        FYAlertView *ok = [[FYAlertView alloc] initWithTitle:@"已复制" message:@"消息内容已复制到剪贴板"
            delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
        [ok show]; [ok release];
    } else if (a.tag == 400 && b == 2) {
        FYAlertView *in = [[FYAlertView alloc] initWithTitle:@"发送消息" message:@"反馈问题 / 联系编译 agent"
            delegate:self cancelButtonTitle:@"取消" otherButtonTitles:@"发送", nil];
        in.alertViewStyle = UIAlertViewStylePlainTextInput;
        in.tag = 401;
        [in show]; [in release];
    } else if (a.tag == 401 && b == 1) {
        NSString *text = [[a textFieldAtIndex:0] text];
        if (!text.length) return;
        NSString *uname = [FYOfflineStore userName];
        [FYNetwork sendMessage:text user:uname.length ? uname : @"guest" success:^{
            [self openMessages];
        } failure:^(NSError *e) {
            FYAlertView *x = [[FYAlertView alloc] initWithTitle:@"消息" message:@"发送失败，请检查网络"
                delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
            [x show]; [x release];
        }];
    } else if (a.tag == 3 && b == 1) {
        NSString *bid = [[a textFieldAtIndex:0] text];
        if (!bid.length) bid = @"7237397843521047567";
        FYToneVC *t = [[FYToneVC alloc] initWithBookId:bid chapter:@""];
        [self.navigationController pushViewController:t animated:YES];
        [t release];
    } else if (a.tag == 410 && b == 1) {
        BOOL ok = [FYOfflineStore importBackupJSON:[[a textFieldAtIndex:0] text]];
        FYAlertView *r = [[FYAlertView alloc] initWithTitle:ok ? @"导入成功" : @"导入失败"
            message:ok ? @"书架、阅读进度与分组已恢复" : @"备份格式不正确"
            delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
        [r show]; [r release];
        [self.tableView reloadData];
}
}
- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)b
{
    if (s.tag == 41 && b < 6) {
        NSArray *tids = [NSArray arrayWithObjects:@"1", @"4", @"5", @"2", @"3", @"6", nil];
        NSArray *names = [NSArray arrayWithObjects:@"甜美少女音", @"成熟大叔音", @"开朗青年音", @"温柔知性音", @"温柔淑女音", @"活力少年音", nil];
        [FYOfflineStore setToneId:[tids objectAtIndex:b]];
        [[NSUserDefaults standardUserDefaults] setObject:[names objectAtIndex:b] forKey:@"fy_tone_name"];
        [[NSUserDefaults standardUserDefaults] synchronize];
        [self.tableView reloadData];
    } else if (s.tag == 2 && b == 0) {
        for (NSString *bid in [FYOfflineStore offlineBookIds]) [FYOfflineStore removeBook:bid];
        [self.tableView reloadData];
    } else if (s.tag == 31 && b < 2) {
        if (b == 0) {
            NSString *j = [FYOfflineStore exportBackupJSON];
            [UIPasteboard generalPasteboard].string = j;
            FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"已导出"
                message:[NSString stringWithFormat:@"书架/进度/分组已复制到剪贴板（%lu 字节），可粘贴保存到备忘录或发给自己。", (unsigned long)j.length]
                delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
            [a show]; [a release];
        } else {
            NSString *j = [UIPasteboard generalPasteboard].string;
            if (!j.length) {
                [FYToast showInView:self.view text:[NSString stringWithFormat:@"%@%@", @"导入", @"剪贴板为空，请先复制备份内容"]];
                return;
            }
            FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"从剪贴板导入"
                message:@"将覆盖/合并同名书架与进度，确认继续？" delegate:self
                cancelButtonTitle:@"取消" otherButtonTitles:@"导入", nil];
            a.alertViewStyle = UIAlertViewStylePlainTextInput;
            [[a textFieldAtIndex:0] setText:j];
            a.tag = 410;
            [a show]; [a release];
        }
    } else if (s.tag == 30 && b < 2) {
        [FYOfflineStore setApiMode:(b == 0 ? 1 : 0)];
        if (b == 0) {
            [FYNetwork setBaseURL:@""];
            FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"已切换：官方直连"
                message:@"默认模式：直连番茄免费小说官方服务，不保存任何账号信息。"
                delegate:nil cancelButtonTitle:@"知道了" otherButtonTitles:nil];
            [a show]; [a release];
        } else {
            [FYNetwork setBaseURL:@""];
            FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"已切换：自建代理"
                message:@"仅适用于自己搭建的私有服务；账号与云同步功能默认不启用。"
                delegate:nil cancelButtonTitle:@"知道了" otherButtonTitles:nil];
            [a show]; [a release];
        }
        [self.tableView reloadData];
    }
}
- (void)backupShelf
{
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"备份与导入（本机数据）"
        delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
        otherButtonTitles:@"导出备份到剪贴板", @"从剪贴板导入", nil];
    s.tag = 31; [s showInView:self.view]; [s release];
}
- (void)dealloc { [super dealloc]; }
@end

// ===== 书籍详情/目录（增强） =====

// 书籍详情页全宽简介卡：避免系统 Value1 单元格把简介挤在右侧窄列并被 44pt 行高裁切

// 详情页头卡（对齐 fqapp detail_page）：封面 + 书名 + 作者/分类/评分/状态/字数
@interface FYBookHeadCell : UITableViewCell
{
    UIImageView *_cover;
    UILabel *_title;
    UILabel *_meta;
    UILabel *_stat;
}
- (void)setName:(NSString *)name info:(NSDictionary *)info;
@end
@implementation FYBookHeadCell
- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid
{
    self = [super initWithStyle:style reuseIdentifier:rid];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = [FYTheme surface];
        self.contentView.backgroundColor = [UIColor clearColor];
        _cover = [[UIImageView alloc] initWithFrame:CGRectMake(14, 14, 64, 88)];
        _cover.layer.cornerRadius = 6;
        _cover.clipsToBounds = YES;
        [self.contentView addSubview:_cover];
        _title = [[UILabel alloc] initWithFrame:CGRectZero];
        _title.font = [UIFont boldSystemFontOfSize:18];
        _title.textColor = [FYTheme ink];
        _title.numberOfLines = 2;
        _title.lineBreakMode = NSLineBreakByTruncatingTail;
        _title.backgroundColor = [UIColor clearColor];
        [self.contentView addSubview:_title];
        _meta = [[UILabel alloc] initWithFrame:CGRectZero];
        _meta.font = [UIFont systemFontOfSize:12];
        _meta.textColor = [FYTheme inkSub];
        _meta.backgroundColor = [UIColor clearColor];
        _meta.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:_meta];
        _stat = [[UILabel alloc] initWithFrame:CGRectZero];
        _stat.font = [UIFont systemFontOfSize:12];
        _stat.textColor = [FYTheme accent];
        _stat.backgroundColor = [UIColor clearColor];
        _stat.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:_stat];
    }
    return self;
}
- (void)layoutSubviews
{
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width;
    _title.frame = CGRectMake(90, 14, w - 104, 44);
    _meta.frame = CGRectMake(90, 62, w - 104, 16);
    _stat.frame = CGRectMake(90, 82, w - 104, 16);
}
- (void)setName:(NSString *)name info:(NSDictionary *)info
{
    NSString *nm = [name isKindOfClass:[NSString class]] && name.length ? name : @"书籍详情";
    _title.text = nm;
    // 详情头卡此前只画纯色首字占位图，现改为加载真实书封（无封面时回退占位图）
    [FYNetwork loadCoverInto:_cover url:[FYNetwork coverURLFromBook:info] placeholderName:nm index:0 size:CGSizeMake(128, 176)];
    NSString *au = FYStr([info objectForKey:@"author"], @"");
    NSString *cat = FYStr([info objectForKey:@"category"], @"");
    NSString *score = [info objectForKey:@"score"];
    if (![score isKindOfClass:[NSString class]] && ![score isKindOfClass:[NSNumber class]]) score = nil;
    NSString *scoreS = score ? [NSString stringWithFormat:@"%@", score] : @"";
    _meta.text = [NSString stringWithFormat:@"%@ · %@", au.length ? au : @"佚名作者", cat.length ? cat : @"小说"];
    BOOL fin = [[info objectForKey:@"creation_status"] integerValue] == 4;
    NSString *words = FYStr([info objectForKey:@"word_number"], @"");
    NSMutableArray *parts = [NSMutableArray array];
    if (scoreS.length) [parts addObject:[scoreS stringByAppendingString:@"分"]];
    [parts addObject:(fin ? @"已完结" : @"连载中")];
    if (words.length) [parts addObject:words];
    _stat.text = [parts componentsJoinedByString:@" · "];
}
- (void)dealloc { [_cover release]; [_title release]; [_meta release]; [_stat release]; [super dealloc]; }
@end

@interface FYBookIntroCell : UITableViewCell
{
    UILabel *_introL;
    UILabel *_tipL;
}
- (void)setIntro:(NSString *)s expanded:(BOOL)expanded width:(CGFloat)w;
+ (CGFloat)heightForIntro:(NSString *)s expanded:(BOOL)expanded width:(CGFloat)w;
@end

@implementation FYBookIntroCell
- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid
{
    self = [super initWithStyle:style reuseIdentifier:rid];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = [FYTheme surface];
        self.contentView.backgroundColor = [UIColor clearColor];
        _introL = [[UILabel alloc] initWithFrame:CGRectZero];
        _introL.font = [UIFont systemFontOfSize:13];
        _introL.textColor = [FYTheme inkSub];
        _introL.numberOfLines = 0;
        _introL.backgroundColor = [UIColor clearColor];
        [self.contentView addSubview:_introL];
        _tipL = [[UILabel alloc] initWithFrame:CGRectZero];
        _tipL.font = [FYTheme fontCaption];
        _tipL.textColor = [FYTheme accent];
        _tipL.backgroundColor = [UIColor clearColor];
        [self.contentView addSubview:_tipL];
    }
    return self;
}
+ (CGFloat)heightForIntro:(NSString *)s expanded:(BOOL)expanded width:(CGFloat)w
{
    CGFloat tw = MAX(120, w - 32);
    if (!expanded && s.length > 60) s = [[s substringToIndex:60] stringByAppendingString:@"…"];
    CGSize sz = [s sizeWithFont:[UIFont systemFontOfSize:13]
               constrainedToSize:CGSizeMake(tw, 2000)
                   lineBreakMode:NSLineBreakByWordWrapping];
    return MAX(44, sz.height + 28);
}
- (void)setIntro:(NSString *)s expanded:(BOOL)expanded width:(CGFloat)w
{
    CGFloat tw = MAX(120, w - 32);
    NSString *text = s.length ? s : @"暂无简介";
    if (!expanded && text.length > 60) text = [[text substringToIndex:60] stringByAppendingString:@"…"];
    CGSize sz = [text sizeWithFont:[UIFont systemFontOfSize:13]
                 constrainedToSize:CGSizeMake(tw, 2000)
                     lineBreakMode:NSLineBreakByWordWrapping];
    _introL.frame = CGRectMake(14, 8, tw, sz.height);
    _introL.text = text;
    _tipL.frame = CGRectMake(14, 8 + sz.height + 2, tw, 14);
    _tipL.text = expanded ? @"收起 ‹" : @"展开全部 ›";
}
- (void)dealloc { [_introL release]; [_tipL release]; [super dealloc]; }
@end

@implementation FYBookDetailVC
{
    NSString *_bid;
    NSString *_name;
    NSDictionary *_info;
    NSArray *_items;
    NSArray *_comments;
    NSArray *_related;
    BOOL _descExpanded;
    BOOL _dirLoading;
    BOOL _dirFailed;
    BOOL _epsExpanded;
    NSInteger _dirProgress;
    NSTimer *_dirTimer;
}
- (void)reloadDirectory
{
    _dirLoading = YES; _dirFailed = NO; _dirProgress = 0;
    [_dirTimer invalidate];
    _dirTimer = [NSTimer scheduledTimerWithTimeInterval:0.25 target:self selector:@selector(dirTick) userInfo:nil repeats:YES];
    [[FYLoadingView showInView:self.view text:@"正在加载书籍目录…"] setProgress:0.06];
    [self.tableView reloadData];
    [FYNetwork getData:[NSString stringWithFormat:@"/api/v1/books/%@/directory", _bid] params:nil
               success:^(id d) {
        [FYLoadingView hideInView:self.view];
        [_dirTimer invalidate]; _dirTimer = nil; _dirLoading = NO; _dirProgress = 100;
        [_items release]; _items = [[FYNetwork extractDirectoryItems:d] retain];
        [self.tableView reloadData];
    } failure:^(NSError *e) {
        [FYLoadingView hideInView:self.view];
        [_dirTimer invalidate]; _dirTimer = nil; _dirLoading = NO; _dirFailed = YES;
        [self.tableView reloadData];
    }];
}
- (void)dirTick
{
    _dirProgress = MIN(95, _dirProgress + 7);
    FYLoadingView *lv = (FYLoadingView *)[self.view viewWithTag:8891];
    if ([lv isKindOfClass:[FYLoadingView class]]) [lv setProgress:(CGFloat)_dirProgress / 100.0];
}
- (id)initWithBookId:(NSString *)bid name:(NSString *)name
{
    return [self initWithBookId:bid name:name info:nil];
}
- (id)initWithBookId:(NSString *)bid name:(NSString *)name info:(NSDictionary *)info
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _bid = [bid copy];
        _name = [name copy];
        _info = [info retain];
        self.title = name;
        self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    }
    return self;
}
- (NSDictionary *)bookInfo { return _info ?: @{}; }
- (NSString *)topRightTitle { return @"跳章"; }
- (void)topRightAction
{
    if (!_items.count) return;
    FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"跳转到章节"
        message:[NSString stringWithFormat:@"输入章号（1 ~ %ld）", (long)_items.count]
        delegate:self cancelButtonTitle:@"取消" otherButtonTitles:@"跳转", nil];
    a.alertViewStyle = UIAlertViewStylePlainTextInput;
    a.tag = 305;
    [a show]; [a release];
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = FYPaper();
    [self reloadDirectory];
    // 评论
    [FYNetwork bookComments:_bid success:^(NSArray *cs) {
        [_comments release]; _comments = [cs copy];
        [self.tableView reloadData];
    } failure:^(NSError *e) { }];
    // 相关推荐
    [FYNetwork relatedBooks:_bid success:^(NSArray *bs) {
        [_related release]; _related = [bs copy];
        [self.tableView reloadData];
    } failure:^(NSError *e) { }];
    // 若详情信息不足，补拉
    if (!_info) {
        [FYNetwork bookDetail:_bid success:^(NSDictionary *info) {
            [_info release]; _info = [info retain];
            [self.tableView reloadData];
        } failure:^(NSError *e) { }];
    }
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 3; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s
{
    if (s == 0) return @"简介";
    if (s == 1) return [NSString stringWithFormat:@"目录（%lu章）", (unsigned long)_items.count];
    return @"书友热评";
}

- (CGFloat)tableView:(UITableView *)tv heightForHeaderInSection:(NSInteger)s
{
    NSString *ht = [self tableView:tv titleForHeaderInSection:s];
    return ht.length ? 26 : 0;
}
- (UIView *)tableView:(UITableView *)tv viewForHeaderInSection:(NSInteger)s
{
    NSString *ht = [self tableView:tv titleForHeaderInSection:s];
    return ht.length ? FYHeaderView(ht, tv.bounds.size.width) : nil;
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s
{
    if (s == 0) return 6; // 头卡/简介/标签/作者/加入书架/听书+缓存
    if (s == 1) {
        if (_dirLoading || _dirFailed) return 1;
        NSInteger n = (NSInteger)_items.count;
        if (!_epsExpanded && n > 50) return 51;
        return n;
    }
    return _comments.count ? (NSInteger)_comments.count : 1;   // 空评也占一行显示空态
}
- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip
{
    if (ip.section == 0 && ip.row == 0) return 116;
    if (ip.section == 0 && ip.row == 1) {
        NSString *ab = FYStr([[self bookInfo] objectForKey:@"abstract"], @"");
        if (!ab.length) ab = FYStr([[self bookInfo] objectForKey:@"book_abstract_v2"], @"");
        if (!ab.length) ab = @"暂无简介";
        return [FYBookIntroCell heightForIntro:ab expanded:_descExpanded width:tv.bounds.size.width];
    }
    return 50;
}
- (UITableViewCell *)infoCell:(UITableView *)tv row:(NSInteger)row
{
    NSDictionary *info = [self bookInfo];
    if (row == 0) {
        FYBookHeadCell *hc = [tv dequeueReusableCellWithIdentifier:@"fybookhead"];
        if (!hc) hc = [[[FYBookHeadCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"fybookhead"] autorelease];
        NSString *nm = (_name.length && ![_name isEqualToString:@"书籍详情"]) ? _name : FYStr([info objectForKey:@"book_name"], @"");
        [hc setName:nm info:info];
        return hc;
    }
    if (row == 1) {
        FYBookIntroCell *ic = [tv dequeueReusableCellWithIdentifier:@"introcell"];
        if (!ic) ic = [[[FYBookIntroCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"introcell"] autorelease];
        NSString *ab = FYStr([info objectForKey:@"abstract"], @"");
        if (!ab.length) ab = FYStr([info objectForKey:@"book_abstract_v2"], @"");
        if (!ab.length) ab = @"暂无简介";
        [ic setIntro:ab expanded:_descExpanded width:tv.bounds.size.width];
        return ic;
    }
    static NSString *idn = @"icell";
    FYBaseCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    [c fySetTitleFont:[UIFont systemFontOfSize:14] color:[FYTheme ink]];
    [c fySetSubtitleFont:[UIFont systemFontOfSize:12] color:[FYTheme inkSub]];
    c.backgroundColor = [FYTheme surface];
    NSString *title = @"", *sub = @"";
    BOOL arrow = NO;
    if (row == 2) {
        NSString *tg = FYStr([info objectForKey:@"tags"], @"");
        if (!tg.length) tg = FYStr([info objectForKey:@"category"], @"");
        title = @"标签";
        sub = tg.length ? tg : @"暂无标签";
    } else if (row == 3) {
        NSString *au = FYStr([info objectForKey:@"author"], @"");
        title = @"作者";
        sub = au.length ? [NSString stringWithFormat:@"%@ · 查看作品", au] : @"暂无作者信息";
        arrow = au.length > 0;
    } else if (row == 4) {
        BOOL fav = [FYOfflineStore isFavorite:_bid];
        title = fav ? @"已在书架 · 点击移除" : @"+ 加入书架";
        sub = fav ? @"已同步到书架" : @"加入书架后可在本地与云端阅读";
        [c fySetTitleFont:[UIFont boldSystemFontOfSize:14] color:[FYTheme accent]];
    } else {
        title = @"听书 / 缓存全书";
        sub = @"真人讲书 · 离线缓存 · 下载 EPUB";
        [c fySetTitleFont:[UIFont boldSystemFontOfSize:14] color:[FYTheme accent]];
    }
    [c fySetTitle:title subtitle:sub accessory:arrow];
    return c;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    if (ip.section == 0) return [self infoCell:tv row:ip.row];
    if (ip.section == 1) {
        static NSString *cid = @"fydircell";
        FYBaseCell *c = [tv dequeueReusableCellWithIdentifier:cid];
        if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid] autorelease];
        c.backgroundColor = [FYTheme surface];
        [c fySetTitleFont:[UIFont systemFontOfSize:14] color:[FYTheme ink]];
        [c fySetSubtitleFont:[UIFont systemFontOfSize:11] color:[FYTheme inkSub]];
        if (_dirLoading) {
            [c fySetTitle:@"正在加载目录…" subtitle:nil accessory:NO];
        } else if (_dirFailed) {
            BOOL hasCache = [FYOfflineStore hasOfflineBook:_bid] && [FYOfflineStore chapterIndexOfBook:_bid].count > 0;
            [c fySetTitle:(hasCache ? @"目录加载失败 · 点此从本地缓存阅读" : @"目录加载失败，点击重试") subtitle:nil accessory:hasCache];
        } else if (!_epsExpanded && ip.row == 50 && _items.count > 50) {
            [c fySetTitle:@"展开全部章节" subtitle:[NSString stringWithFormat:@"共 %lu 章", (unsigned long)_items.count] accessory:NO];
        } else if (ip.row < (NSInteger)_items.count) {
            NSDictionary *it = [_items objectAtIndex:ip.row];
            [c fySetTitle:FYStr([it objectForKey:@"title"], @"正文") subtitle:nil accessory:YES];
        } else {
            [c fySetTitle:@"" subtitle:nil accessory:NO];
        }
        return c;
    }
    static NSString *ccid = @"fycmcell";
    FYBaseCell *c = [tv dequeueReusableCellWithIdentifier:ccid];
    if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:ccid] autorelease];
    c.backgroundColor = [FYTheme surface];
    [c fySetTitleFont:[UIFont systemFontOfSize:13] color:[FYTheme ink]];
    [c fySetSubtitleFont:[UIFont systemFontOfSize:11] color:[FYTheme inkSub]];
    if (_comments.count == 0) {
        [c fySetTitle:@"还没有书评" subtitle:@"成为第一个点评这本书的人" accessory:NO];
        [c fySetTitleFont:[UIFont systemFontOfSize:13] color:[FYTheme inkSub]];
        [c fySetSubtitleFont:[UIFont systemFontOfSize:11] color:[FYTheme inkSub]];
        return c;
    }
    if (ip.row < (NSInteger)_comments.count) {
        NSDictionary *cm = [_comments objectAtIndex:ip.row];
        [c fySetTitle:FYStr([cm objectForKey:@"user"], @"读者")
             subtitle:FYStr([cm objectForKey:@"text"], @"") accessory:NO];
    } else {
        [c fySetTitle:@"" subtitle:nil accessory:NO];
    }
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    if (ip.section == 0) {
        if (ip.row == 1) { _descExpanded = !_descExpanded; [tv reloadRowsAtIndexPaths:@[ip] withRowAnimation:UITableViewRowAnimationAutomatic]; }
        else if (ip.row == 3) {
            NSDictionary *info = [self bookInfo];
            NSString *au = FYStr([info objectForKey:@"author"], @"");
            NSString *aid = FYStr([info objectForKey:@"author_id"], @"");
            if (aid.length) {
                FYAuthorVC *a = [[FYAuthorVC alloc] initWithAuthorId:aid name:au];
                [self.navigationController pushViewController:a animated:YES];
                [a release];
            } else if (au.length) {
                FYCategoryVC *a = [[FYCategoryVC alloc] initWithAuthor:au];
                [self.navigationController pushViewController:a animated:YES];
                [a release];
            }
        } else if (ip.row == 4) {
            if ([FYOfflineStore isFavorite:_bid]) [FYOfflineStore removeFavorite:_bid];
            else [FYOfflineStore addFavorite:_bid info:[self bookInfo]];
            // 立即同步到云端，保证换设备书架一致
            NSString *u = [FYOfflineStore userName];
            if (u.length) [FYNetwork syncShelf:u items:[FYOfflineStore favoritesForCloud] success:^{} failure:^(NSError *e) {}];
            [tv reloadData];
        } else if (ip.row == 5) {
            FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"听书 / 缓存 / 下载" delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
                                                  otherButtonTitles:@"番茄音色听书", @"缓存全书离线", @"下载 EPUB（官网）", nil];
            s.tag = 20; [s showInView:self.view]; [s release];
        }
        return;
    }
    if (ip.section == 1) {
        if (_dirFailed) {
            // fqapp detail_page：目录联网失败时用本地整本缓存兜底进入阅读
            NSArray *cached = [FYOfflineStore hasOfflineBook:_bid] ? [FYOfflineStore chapterIndexOfBook:_bid] : nil;
            if (cached.count) {
                FYReaderVC *r = [[FYReaderVC alloc] initWithBookId:_bid chapters:cached index:0 offline:YES];
                [self.navigationController pushViewController:r animated:YES];
                [r release];
                return;
            }
            [self reloadDirectory];
            return;
        }
        if (_dirLoading) return;
        if (!_epsExpanded && ip.row == 50 && _items.count > 50) {
            _epsExpanded = YES;
            [tv reloadSections:[NSIndexSet indexSetWithIndex:1] withRowAnimation:UITableViewRowAnimationAutomatic];
            return;
        }
        [self openChapter:ip.row];
    }
}
- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)b
{
    if (s.tag == 20) {
        if (b == 0) {
            // 听书：打开音色选择（带首章 id）
            NSString *iid = _items.count ? [NSString stringWithFormat:@"%@", [[_items objectAtIndex:0] objectForKey:@"item_id"]] : @"";
            FYToneVC *t = [[FYToneVC alloc] initWithBookId:_bid chapter:iid];
            [self.navigationController pushViewController:t animated:YES];
            [t release];
        } else if (b == 1) {
            [FYNetwork fetchAllChapters:_bid progress:^(NSInteger done, NSInteger total) {
            } success:^(NSArray *chs, NSString *title) {
                [FYOfflineStore saveBook:_bid title:title chapters:chs];
                [FYToast showInView:self.view text:[NSString stringWithFormat:@"%@%@", @"缓存完成", [NSString stringWithFormat:@"《%@》共 %lu 章", title, (unsigned long)chs.count] ?: @""]];
            } failure:^(NSError *e) { }];
        } else if (b == 2) {
            // 下载 EPUB：打开官网下载页
            NSString *base = [FYNetwork siteURL];
            if (!base || !base.length) {
                FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"本地模式"
                    message:@"纯本地模式下暂不支持整本 EPUB 下载。如需下载，请开启「体验优化」。"
                    delegate:nil cancelButtonTitle:@"知道了" otherButtonTitles:nil];
                [a show]; [a release];
                return;
            }
            NSString *u = [NSString stringWithFormat:@"%@/download/%@", base, _bid ?: @""];
            NSURL *url = [NSURL URLWithString:u];
            if (url && [[UIApplication sharedApplication] canOpenURL:url]) {
                [[UIApplication sharedApplication] openURL:url];
            }
        }
    }
}
- (void)alertView:(UIAlertView *)a clickedButtonAtIndex:(NSInteger)b
{
    if (a.tag == 305 && b == 1) {
        NSInteger n = [[[a textFieldAtIndex:0] text] integerValue];
        if (n >= 1 && n <= (NSInteger)_items.count) [self openChapter:n - 1];
    }
}
- (void)openChapter:(NSInteger)row
{
    if (row < 0 || row >= (NSInteger)_items.count) return;
    {
        NSString *bn = _name.length ? _name : FYStr([[self bookInfo] objectForKey:@"book_name"], @"");
        if (bn.length) [FYOfflineStore rememberBookName:bn forBook:_bid];
    }
    NSMutableArray *chs = [NSMutableArray arrayWithCapacity:_items.count];
    for (NSDictionary *it in _items) {
        [chs addObject:@{@"iid": FYStr([it objectForKey:@"item_id"], @""),
                         @"title": FYStr([it objectForKey:@"title"], @"正文")}];
    }
    FYReaderVC *r = [[FYReaderVC alloc] initWithBookId:_bid chapters:chs
                                                index:row offline:NO forceIndex:YES];
    [self.navigationController pushViewController:r animated:YES];
    [r release];
}
- (void)dealloc { [_dirTimer invalidate]; [_bid release]; [_name release]; [_info release]; [_items release]; [_comments release]; [_related release]; [super dealloc]; }
@end

// ===== 阅读历史 =====
@implementation FYHistoryVC
{
    NSArray *_items;
}
- (id)init
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) { self.title = @"阅读历史"; self.tableView.rowHeight = 98; self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone; }
    return self;
}
- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [_items release]; _items = [[FYOfflineStore history] retain];
    self.view.backgroundColor = FYPaper();
    [self.tableView reloadData];
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)_items.count; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"fybookcell";
    FYBookCell *c = (FYBookCell *)[tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBookCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    NSDictionary *h = [_items objectAtIndex:ip.row];
    NSString *prog = FYStr([h objectForKey:@"chapter"], @"");
    if (!prog.length) prog = @"继续阅读";
    NSString *rn = FYResolvedBookName(FYStr([h objectForKey:@"bid"], @""), [h objectForKey:@"name"]);
    [c setName:(rn.length ? rn : @"继续阅读") author:@"" index:ip.row progress:prog coverURL:[h objectForKey:@"cover"]];
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    NSDictionary *h = [_items objectAtIndex:ip.row];
    NSString *dn = FYResolvedBookName(FYStr([h objectForKey:@"bid"], @""), [h objectForKey:@"name"]);
    FYBookDetailVC *d = [[FYBookDetailVC alloc] initWithBookId:[h objectForKey:@"bid"] name:(dn.length ? dn : @"书籍详情")];
    [self.navigationController pushViewController:d animated:YES];
    [d release];
}
- (void)dealloc { [_items release]; [super dealloc]; }
@end

// ===== 书评列表 =====
@implementation FYCommentsVC
{
    NSString *_bid;
    NSArray *_comments;
}
- (id)initWithBookId:(NSString *)bid name:(NSString *)name
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) { _bid = [bid copy]; self.title = [NSString stringWithFormat:@"%@ · 书评", name ?: @"书评"]; }
    return self;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = FYPaper();
    self.tableView.backgroundColor = FYPaper();
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(fyImageLoaded:)
                                                 name:FYImageLoadedNotification object:nil];
    FYCommentsVC *me = self;
    [FYNetwork bookComments:_bid success:^(NSArray *cs) {
        [me->_comments release]; me->_comments = [cs copy]; [me.tableView reloadData];
    } failure:^(NSError *e) {}];
}
- (void)fyImageLoaded:(NSNotification *)n { [self.tableView reloadData]; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)_comments.count; }
- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip
{
    NSDictionary *cm = [_comments objectAtIndex:ip.row];
    NSString *t = [cm objectForKey:@"text"] ?: @"";
    CGFloat w = tv.bounds.size.width - 24;
    CGFloat h = 26 + [t sizeWithFont:[UIFont systemFontOfSize:13]
                   constrainedToSize:CGSizeMake(w, 600) lineBreakMode:NSLineBreakByWordWrapping].height;
    if ([[cm objectForKey:@"images"] count]) h += 80;
    return MAX(62, h + 12);
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"cmcell";
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    for (UIView *sub in c.contentView.subviews) [sub removeFromSuperview];
    NSDictionary *cm = [_comments objectAtIndex:ip.row];
    CGFloat w = tv.bounds.size.width - 24;
    NSString *avatar = [cm objectForKey:@"avatar"];
    UIImageView *av = [[[UIImageView alloc] initWithFrame:CGRectMake(12, 8, 26, 26)] autorelease];
    av.backgroundColor = [UIColor colorWithRed:.96 green:.90 blue:.86 alpha:1];
    av.layer.cornerRadius = 13; av.clipsToBounds = YES;
    if ([FYImageStore isImageURL:avatar]) {
        UIImage *aim = [FYImageStore imageForURL:avatar];
        if (aim) av.image = aim;
    }
    [c.contentView addSubview:av];
    UILabel *who = [[[UILabel alloc] initWithFrame:CGRectMake(44, 8, w - 130, 18)] autorelease];
    who.text = [cm objectForKey:@"user"] ?: @"读者";
    who.font = [UIFont boldSystemFontOfSize:12];
    who.textColor = [FYTheme ink]; who.backgroundColor = [UIColor clearColor];
    [c.contentView addSubview:who];
    UILabel *meta = [[[UILabel alloc] initWithFrame:CGRectMake(tv.bounds.size.width - 86, 8, 74, 18)] autorelease];
    long digg = [[cm objectForKey:@"digg"] longValue];
    meta.text = digg > 0 ? [NSString stringWithFormat:@"赞 %ld", digg] : @"";
    meta.font = [UIFont systemFontOfSize:11]; meta.textAlignment = NSTextAlignmentRight;
    meta.textColor = [FYTheme inkSub]; meta.backgroundColor = [UIColor clearColor];
    [c.contentView addSubview:meta];
    NSString *t = [cm objectForKey:@"text"] ?: @"";
    CGFloat th = [t sizeWithFont:[UIFont systemFontOfSize:13]
                 constrainedToSize:CGSizeMake(w, 600) lineBreakMode:NSLineBreakByWordWrapping].height;
    UILabel *body = [[[UILabel alloc] initWithFrame:CGRectMake(12, 32, w, th)] autorelease];
    body.text = t; body.font = [UIFont systemFontOfSize:13]; body.numberOfLines = 0;
    body.textColor = [FYTheme ink]; body.backgroundColor = [UIColor clearColor];
    [c.contentView addSubview:body];
    NSArray *imgs = [cm objectForKey:@"images"];
    CGFloat y = 34 + th;
    for (NSUInteger k = 0; k < MIN((NSUInteger)3, imgs.count); k++) {
        NSString *u = [imgs objectAtIndex:k];
        if (![FYImageStore isImageURL:u]) continue;
        UIImageView *iv = [[[UIImageView alloc] initWithFrame:CGRectMake(12 + k * 78, y, 70, 70)] autorelease];
        iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES;
        iv.tag = 500 + k; iv.userInteractionEnabled = YES;
        UITapGestureRecognizer *g = [[[UITapGestureRecognizer alloc] initWithTarget:self
                                      action:@selector(openReviewImage:)] autorelease];
        [iv addGestureRecognizer:g];
        UIImage *im = [FYImageStore imageForURL:u];
        if (im) iv.image = im;
        [c.contentView addSubview:iv];
    }
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    c.backgroundColor = [FYTheme surface];
    return c;
}
- (void)openReviewImage:(UITapGestureRecognizer *)g
{
    UIView *v = g.view;
    UITableViewCell *cell = (UITableViewCell *)[v superview];
    while (cell && ![cell isKindOfClass:[UITableViewCell class]]) cell = (UITableViewCell *)[cell superview];
    NSIndexPath *ip = [self.tableView indexPathForCell:cell];
    if (!ip || ip.row >= (NSInteger)_comments.count) return;
    NSArray *imgs = [[_comments objectAtIndex:ip.row] objectForKey:@"images"];
    NSUInteger k = v.tag - 500;
    if (k >= imgs.count) return;
    UIImage *img = [FYImageStore imageForURL:[imgs objectAtIndex:k]];
    if (img) [FYImageStore show:img title:@"轻触关闭" inView:self.view];
}
- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_bid release]; [_comments release]; [super dealloc];
}
@end

// ===== 听书音色选择 + 播放 =====
@implementation FYToneVC
{
    NSString *_bid;
    NSString *_iid;
    NSArray *_tones;
    NSInteger _sleepSeconds;      // 剩余秒数（倒计时用）
    NSInteger _sleepMinutes;      // 用户设定的分钟数（用于“已开启”标记）
    NSTimer *_sleepTimer;
}
- (id)initWithBookId:(NSString *)bid chapter:(NSString *)iid
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) { _bid = [bid copy]; _iid = [iid copy]; self.title = @"番茄音色听书"; }
    return self;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = FYPaper();
    self.tableView.backgroundColor = FYPaper();
    NSArray *fallback = @[@{@"id": @51, @"title": @"经典版"},
                          @{@"id": @74, @"title": @"成熟大叔音升级版"},
                          @{@"id": @4, @"title": @"成熟大叔音"},
                          @{@"id": @1, @"title": @"甜美少女音"},
                          @{@"id": @5, @"title": @"开朗青年音"},
                          @{@"id": @7, @"title": @"温柔淑女音"}];
    [FYNetwork tonesForBook:_bid success:^(NSArray *tones) {
        [_tones release];
        _tones = [tones.count ? tones : fallback copy];
        [self.tableView reloadData];
    } failure:^(NSError *e) {
        [_tones release]; _tones = [fallback copy];
        [self.tableView reloadData];
    }];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 3; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s
{
    if (s == 0) return @"选择番茄真人音色";
    if (s == 1) return @"说明";
    if (s == 2) return @"定时关闭";
    return @"";
}

- (CGFloat)tableView:(UITableView *)tv heightForHeaderInSection:(NSInteger)s
{
    NSString *ht = [self tableView:tv titleForHeaderInSection:s];
    return ht.length ? 26 : 0;
}
- (UIView *)tableView:(UITableView *)tv viewForHeaderInSection:(NSInteger)s
{
    NSString *ht = [self tableView:tv titleForHeaderInSection:s];
    return ht.length ? FYHeaderView(ht, tv.bounds.size.width) : nil;
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s
{
    if (s == 0) return (NSInteger)_tones.count;
    if (s == 1) return 1;
    return 4; // 15/30/60 分钟 + 关闭
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    if (ip.section == 1) {
        static NSString *idn = @"note";
        UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:idn];
        if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
        c.textLabel.text = @"用番茄官方真人音色朗读，音质优于普通合成";
        c.textLabel.font = [UIFont systemFontOfSize:12];
        c.textLabel.numberOfLines = 0;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    if (ip.section == 2) {
        static NSString *idn = @"sleep";
        UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:idn];
        if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:idn] autorelease];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.textColor = [FYTheme ink];
        c.detailTextLabel.textColor = [FYTheme inkSub];
        if (ip.row == 0) { c.textLabel.text = @"15 分钟后关闭"; c.detailTextLabel.text = _sleepMinutes == 15 ? @"已开启" : @""; }
        else if (ip.row == 1) { c.textLabel.text = @"30 分钟后关闭"; c.detailTextLabel.text = _sleepMinutes == 30 ? @"已开启" : @""; }
        else if (ip.row == 2) { c.textLabel.text = @"60 分钟后关闭"; c.detailTextLabel.text = _sleepMinutes == 60 ? @"已开启" : @""; }
        else { c.textLabel.text = @"关闭定时"; c.detailTextLabel.text = _sleepMinutes == 0 ? @"（当前未开启）" : @"点击关闭"; }
        return c;
    }
    static NSString *idn = @"tonecell";
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:idn] autorelease];
    NSDictionary *t = [_tones objectAtIndex:ip.row];
    NSString *tid = [NSString stringWithFormat:@"%@", [t objectForKey:@"id"] ?: @"4"];
    c.textLabel.text = [t objectForKey:@"title"] ?: @"音色";
    c.detailTextLabel.text = [t objectForKey:@"desc"] ?: @"";
    c.accessoryType = [tid isEqual:[FYOfflineStore toneId]] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    c.textLabel.textColor = [FYTheme ink];
    c.backgroundColor = [FYTheme surface];
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    if (ip.section != 0) {
        if (ip.section == 2) {
            [self stopSleepTimer];
            if (ip.row == 0) _sleepMinutes = 15;
            else if (ip.row == 1) _sleepMinutes = 30;
            else if (ip.row == 2) _sleepMinutes = 60;
            else _sleepMinutes = 0;
            _sleepSeconds = _sleepMinutes * 60;  // 分钟换算为秒
            if (_sleepSeconds > 0) {
                _sleepTimer = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(sleepTick:) userInfo:nil repeats:YES];
            }
            [tv reloadData];
        }
        return;
    }
    NSDictionary *t = [_tones objectAtIndex:ip.row];
    NSString *tid = [NSString stringWithFormat:@"%@", [t objectForKey:@"id"] ?: @"4"];
    [FYOfflineStore setToneId:tid];
    [[NSUserDefaults standardUserDefaults] setObject:[t objectForKey:@"title"] ?: @"默认音色" forKey:@"fy_tone_name"];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [tv reloadData];
    // 进内嵌播放器：倍速 / 上下章 / 定时真正停止
    if (_iid.length) {
        FYAudioPlayerVC *p = [[FYAudioPlayerVC alloc] initWithBookId:_bid chapter:_iid tone:tid];
        [self.navigationController pushViewController:p animated:YES];
        [p release];
        return;
    }
    // 未指定章节（从「听书」「听书音色」入口进）：自动取第一章，保证一定能开始听
    [FYNetwork directory:_bid success:^(NSArray *items) {
        if (!items.count) {
            [FYToast showInView:self.view text:[NSString stringWithFormat:@"%@%@", @"听书", @"这本书暂无可用章节"]];
            return;
        }
        NSDictionary *first = [items objectAtIndex:0];
        NSString *iid = [NSString stringWithFormat:@"%@", [first objectForKey:@"item_id"] ?: [first objectForKey:@"iid"] ?: @""];
        if (!iid.length) return;
        FYAudioPlayerVC *p = [[FYAudioPlayerVC alloc] initWithBookId:_bid chapter:iid tone:tid];
        [self.navigationController pushViewController:p animated:YES];
        [p release];
    } failure:^(NSError *e) {
        [FYToast showInView:self.view text:[NSString stringWithFormat:@"%@%@", @"听书", @"目录加载失败，请检查网络后重试"]];
    }];
}

- (void)sleepTick:(NSTimer *)t
{
    _sleepSeconds--;
    if (_sleepSeconds <= 0) {
        [self stopSleepTimer];
        _sleepMinutes = 0;  // 清除“已开启”标记
        // 关闭音频：返回首页/锁屏即可中断播放（iOS6 无法直接杀掉 Safari 音频）
        [FYToast showInView:self.view text:@"定时已到 · 听书已自动停止"];
        [self.tableView reloadData];
    }
}

- (void)dealloc
{
    [self stopSleepTimer];
    [_bid release]; [_iid release]; [_tones release]; [super dealloc];
}

- (void)stopSleepTimer
{
    [_sleepTimer invalidate];
    _sleepTimer = nil;
}
@end

// ===== 排行榜 =====
@implementation FYRanksVC
{
    NSArray *_books;
}
- (id)init
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        self.title = @"排行榜";
        self.tableView.rowHeight = 78;
        self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
        self.tabBarItem = [[[UITabBarItem alloc] initWithTabBarSystemItem:UITabBarSystemItemTopRated tag:1] autorelease];
    }
    return self;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = FYPaper();
    // 先用首页缓存的榜单秒显，避免每次进排行榜都等上游几秒
    NSData *cached = [[NSUserDefaults standardUserDefaults] dataForKey:@"fy_rank_cache"];
    if (cached) {
        NSArray *bs = [NSJSONSerialization JSONObjectWithData:cached options:0 error:nil];
        if ([bs isKindOfClass:[NSArray class]] && bs.count) {
            [_books release]; _books = [bs copy];
            [self.tableView reloadData];
        }
    }
    [FYNetwork rankBooks:^(NSArray *bs) {
        [_books release]; _books = [bs copy];
        NSData *d = [NSJSONSerialization dataWithJSONObject:bs options:0 error:nil];
        if (d) [[NSUserDefaults standardUserDefaults] setObject:d forKey:@"fy_rank_cache"];
        [self.tableView reloadData];
    } failure:^(NSError *e) { }];
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)_books.count; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"fybookcell";
    FYBookCell *c = (FYBookCell *)[tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBookCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    NSDictionary *b = [_books objectAtIndex:ip.row];
    NSString *score = FYStr([b objectForKey:@"score"], @"");
    [c setName:FYStr([b objectForKey:@"book_name"], @"未知")
       author:[NSString stringWithFormat:@"No.%ld · %@%@", (long)ip.row + 1, FYStr([b objectForKey:@"author"], @""), score.length ? [NSString stringWithFormat:@" · %@分", score] : @""]
       index:ip.row progress:@"点击进入 →" coverURL:[FYNetwork coverURLFromBook:b]];
    return c;
}
- (void)backupShelf
{
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"备份与导入（本机数据）"
        delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
        otherButtonTitles:@"导出备份到剪贴板", @"从剪贴板导入", nil];
    s.tag = 31; [s showInView:self.view]; [s release];
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    NSDictionary *b = [_books objectAtIndex:ip.row];
    FYBookDetailVC *d = [[FYBookDetailVC alloc] initWithBookId:[NSString stringWithFormat:@"%@", [b objectForKey:@"book_id"] ?: @""]
                                                          name:[b objectForKey:@"book_name"] ?: @"未知" info:b];
    [self.navigationController pushViewController:d animated:YES];
    [d release];
}
- (void)dealloc { [_books release]; [super dealloc]; }
@end
