#import "FYAuthorVC.h"
#import "FYTheme.h"
#import "FYNetwork.h"
#import "FYTopBarView.h"
#import "FYDialog.h"
#import "FYViewControllers.h"
#import <QuartzCore/QuartzCore.h>

// fqapp author_page.dart：作者头像/等级/粉丝/简介 + 全部作品（author_book_info）
static NSString *FYAuthStr(id v, NSString *def) { return [v isKindOfClass:[NSString class]] ? v : (def ?: @""); }
static NSString *FYAuthCount(NSInteger n)
{
    if (n >= 10000) return [NSString stringWithFormat:@"%.1f万", n / 10000.0];
    return [NSString stringWithFormat:@"%ld", (long)n];
}

@interface FYAuthorWorkCell : UITableViewCell
{
    UIImageView *_cover;
    UILabel *_title, *_meta, *_abs;
}
- (void)setWork:(NSDictionary *)w width:(CGFloat)w;
@end

@implementation FYAuthorWorkCell
- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid
{
    self = [super initWithStyle:style reuseIdentifier:rid];
    if (self) {
        self.backgroundColor = [FYTheme surface];
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        UIView *card = [[[UIView alloc] initWithFrame:CGRectMake(10, 4, 300, 86)] autorelease];
        card.tag = 801;
        card.backgroundColor = [FYTheme surface];
        card.layer.cornerRadius = [FYTheme radius];
        card.layer.borderWidth = 1;
        card.layer.borderColor = [[FYTheme cardBorder] CGColor];
        [self.contentView addSubview:card];

        _cover = [[UIImageView alloc] initWithFrame:CGRectMake(10, 8, 42, 58)];
        _cover.layer.cornerRadius = 4;
        _cover.clipsToBounds = YES;
        [card addSubview:_cover];

        _title = [[UILabel alloc] initWithFrame:CGRectMake(62, 8, 200, 20)];
        _title.font = [FYTheme fontBody];
        _title.textColor = [FYTheme ink];
        _title.backgroundColor = [UIColor clearColor];
        _title.lineBreakMode = NSLineBreakByTruncatingTail;
        [card addSubview:_title];

        _meta = [[UILabel alloc] initWithFrame:CGRectMake(62, 29, 200, 14)];
        _meta.font = [FYTheme fontCaption];
        _meta.textColor = [FYTheme accent];
        _meta.backgroundColor = [UIColor clearColor];
        _meta.lineBreakMode = NSLineBreakByTruncatingTail;
        [card addSubview:_meta];

        _abs = [[UILabel alloc] initWithFrame:CGRectMake(62, 45, 200, 30)];
        _abs.font = [FYTheme fontCaption];
        _abs.textColor = [FYTheme inkSub];
        _abs.backgroundColor = [UIColor clearColor];
        _abs.numberOfLines = 2;
        _abs.lineBreakMode = NSLineBreakByTruncatingTail;
        [card addSubview:_abs];
    }
    return self;
}
- (void)layoutSubviews
{
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width;
    if (w < 40) return;
    UIView *card = [self.contentView viewWithTag:801];
    card.frame = CGRectMake(10, 4, w - 20, 86);
    CGFloat tw = card.bounds.size.width - 74;
    _title.frame = CGRectMake(62, 8, tw, 20);
    _meta.frame = CGRectMake(62, 29, tw, 14);
    _abs.frame = CGRectMake(62, 45, tw, 30);
}
- (void)setWork:(NSDictionary *)w width:(CGFloat)width
{
    NSString *name = FYAuthStr([w objectForKey:@"book_name"], @"未命名作品");
    _title.text = name;
    NSInteger st = [[w objectForKey:@"creation_status"] integerValue];
    NSString *status = (st == 0 || st == 4) ? @"完结" : @"连载中";
    NSString *cat = FYAuthStr([w objectForKey:@"category"], @"");
    NSArray *cats = [cat componentsSeparatedByString:@","];
    if (cats.count) cat = [[cats objectAtIndex:0] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSInteger words = [[w objectForKey:@"word_number"] integerValue];
    NSString *wl = words >= 10000 ? [NSString stringWithFormat:@"%.1f万字", words / 10000.0]
                                  : (words > 0 ? [NSString stringWithFormat:@"%ld字", (long)words] : @"");
    NSMutableArray *parts = [NSMutableArray array];
    if (cat.length) [parts addObject:cat];
    [parts addObject:status];
    if (wl.length) [parts addObject:wl];
    _meta.text = [parts componentsJoinedByString:@" · "];
    _abs.text = FYAuthStr([w objectForKey:@"abstract"], @"");
    _cover.image = [FYTheme coverImageForName:name index:0 size:CGSizeMake(42, 58)];
    NSString *url = [FYNetwork coverURLFromBook:w];
    if (url.length) {
        __block FYAuthorWorkCell *me = self;
        [FYNetwork loadCover:url targetSize:CGSizeMake(84, 116) completion:^(UIImage *img) {
            if (img) me->_cover.image = img;
        }];
    }
    (void)width;
}
- (void)dealloc { [_cover release]; [_title release]; [_meta release]; [_abs release]; [super dealloc]; }
@end

@interface FYAuthorVC ()
{
    NSString *_aid;
    NSString *_fallback;
    NSDictionary *_profile;
    NSArray *_works;
    BOOL _loading;
    BOOL _failed;
    UIView *_header;
    UIImageView *_avatar;
    UILabel *_bioL;
}
- (void)reload;
@end

@implementation FYAuthorVC

- (id)initWithAuthorId:(NSString *)authorId name:(NSString *)fallbackName
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _aid = [authorId copy];
        _fallback = [fallbackName copy];
        self.title = @"作者作品";
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.tableView.backgroundColor = [FYTheme canvas];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    [self buildHeader];
    _loading = YES;
    [self reload];
}
- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [FYTopBarView installOn:self];
}
- (void)buildHeader
{
    CGFloat vw = self.view.bounds.size.width;
    UIView *h = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, vw, 180)] autorelease];
    h.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    h.backgroundColor = [FYTheme canvas];
    _header = [h retain];

    UIView *card = [[[UIView alloc] initWithFrame:CGRectMake(12, 10, vw - 24, 158)] autorelease];
    card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    card.backgroundColor = [FYTheme surface];
    card.layer.cornerRadius = [FYTheme radius];
    card.layer.borderWidth = 1;
    card.layer.borderColor = [[FYTheme cardBorder] CGColor];
    [h addSubview:card];

    _avatar = [[UIImageView alloc] initWithFrame:CGRectMake(14, 14, 58, 58)];
    _avatar.image = [FYTheme coverImageForName:_fallback ?: @"作" index:0 size:CGSizeMake(58, 58)];
    _avatar.layer.cornerRadius = 29;
    _avatar.clipsToBounds = YES;
    [card addSubview:_avatar];

    UILabel *nameL = [[[UILabel alloc] initWithFrame:CGRectMake(84, 14, vw - 108, 24)] autorelease];
    nameL.text = _fallback.length ? _fallback : @"作者";
    nameL.font = [UIFont boldSystemFontOfSize:18];
    nameL.textColor = [FYTheme ink];
    nameL.backgroundColor = [UIColor clearColor];
    nameL.lineBreakMode = NSLineBreakByTruncatingTail;
    nameL.tag = 811;
    [card addSubview:nameL];

    UILabel *lvL = [[[UILabel alloc] initWithFrame:CGRectMake(84, 40, vw - 108, 16)] autorelease];
    lvL.font = [FYTheme fontCaption];
    lvL.textColor = [FYTheme accent];
    lvL.backgroundColor = [UIColor clearColor];
    lvL.tag = 812;
    [card addSubview:lvL];

    UILabel *statL = [[[UILabel alloc] initWithFrame:CGRectMake(84, 60, vw - 108, 16)] autorelease];
    statL.font = [FYTheme fontCaption];
    statL.textColor = [FYTheme inkSub];
    statL.backgroundColor = [UIColor clearColor];
    statL.tag = 813;
    [card addSubview:statL];

    UIView *ln = [[[UIView alloc] initWithFrame:CGRectMake(14, 82, vw - 52, 1)] autorelease];
    ln.backgroundColor = [FYTheme line];
    [card addSubview:ln];

    _bioL = [[UILabel alloc] initWithFrame:CGRectMake(14, 90, vw - 52, 58)];
    _bioL.font = [FYTheme fontSub];
    _bioL.textColor = [FYTheme inkSub];
    _bioL.backgroundColor = [UIColor clearColor];
    _bioL.numberOfLines = 3;
    _bioL.lineBreakMode = NSLineBreakByTruncatingTail;
    _bioL.text = _loading ? @"正在加载作者信息…" : @"";
    [card addSubview:_bioL];

    self.tableView.tableHeaderView = h;
}
- (void)reload
{
    _loading = YES; _failed = NO;
    self.tableView.tableFooterView = nil;
    [self.tableView reloadData];
    if (!_aid.length) {
        _loading = NO; _failed = YES;
        _bioL.text = @"缺少作者标识，暂无法查看作者主页";
        [self.tableView reloadData];
        return;
    }
    NSString *enc = [_aid stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
    __block FYAuthorVC *me = self;
    [FYNetwork getData:[NSString stringWithFormat:@"/api/v1/authors/%@", enc ?: _aid]
                params:nil success:^(id data) {
        me->_loading = NO;
        if (![data isKindOfClass:[NSDictionary class]]) { me->_failed = YES; [me.tableView reloadData]; return; }
        me->_profile = [(NSDictionary *)data retain];
        id rawWorks = [me->_profile objectForKey:@"author_book_info"];
        me->_works = [rawWorks isKindOfClass:[NSArray class]] ? [rawWorks copy] : [NSArray array];
        [me applyProfile];
    } failure:^(NSError *e) {
        me->_loading = NO; me->_failed = YES;
        [me.tableView reloadData];
    }];
}
- (void)applyProfile
{
    NSDictionary *p = _profile ?: [NSDictionary dictionary];
    NSString *name = FYAuthStr([p objectForKey:@"user_name"], _fallback ?: @"作者");
    self.title = name;
    UILabel *nameL = (UILabel *)[_header viewWithTag:811];
    nameL.text = name;

    NSString *lv = @"";
    id titles = [p objectForKey:@"user_title_infos"];
    if ([titles isKindOfClass:[NSArray class]] && [titles count]) {
        NSDictionary *t0 = [titles objectAtIndex:0];
        if ([t0 isKindOfClass:[NSDictionary class]]) lv = FYAuthStr([t0 objectForKey:@"title_text"], @"");
    }
    ((UILabel *)[_header viewWithTag:812]).text = lv;

    NSInteger fans = [[p objectForKey:@"fans_num"] integerValue];
    NSInteger wcount = [[p objectForKey:@"author_book_num"] integerValue];
    if (!wcount) wcount = (NSInteger)_works.count;
    NSMutableArray *facts = [NSMutableArray array];
    if (fans > 0) [facts addObject:[NSString stringWithFormat:@"%@粉丝", FYAuthCount(fans)]];
    if (wcount > 0) [facts addObject:[NSString stringWithFormat:@"%ld 部作品", (long)wcount]];
    ((UILabel *)[_header viewWithTag:813]).text = [facts componentsJoinedByString:@" · "];

    NSString *bio = FYAuthStr([p objectForKey:@"description"], FYAuthStr([p objectForKey:@"author_desc"], @""));
    _bioL.text = bio.length ? bio : @"这位作者还没有填写简介";

    NSString *avatar = FYAuthStr([p objectForKey:@"user_avatar"], FYAuthStr([p objectForKey:@"expand_user_avatar"], @""));
    if (avatar.length) {
        __block FYAuthorVC *me = self;
        [FYNetwork loadCover:avatar targetSize:CGSizeMake(116, 116) completion:^(UIImage *img) {
            if (img) me->_avatar.image = img;
        }];
    }
    [self.tableView reloadData];
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s
{
    if (_loading || _failed) return 1;
    return (NSInteger)_works.count;
}
- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip
{
    return (_loading || _failed) ? 120 : 94;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    if (_loading || _failed) {
        static NSString *idn = @"fystatecell";
        FYBaseCell *c = [tv dequeueReusableCellWithIdentifier:idn];
        if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
        [c fySetTitle:(_loading ? @"正在加载作者…" : @"作者信息加载失败")
             subtitle:(_loading ? @"请稍候" : @"点此重试") accessory:NO];
        c.backgroundColor = [FYTheme surface];
        return c;
    }
    static NSString *idn = @"fyauthorwork";
    FYAuthorWorkCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYAuthorWorkCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    [c setWork:[_works objectAtIndex:ip.row] width:tv.bounds.size.width];
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    if (_loading || _failed) { [self reload]; return; }
    NSDictionary *w = [_works objectAtIndex:ip.row];
    NSString *bid = FYAuthStr([w objectForKey:@"book_id"], @"");
    if (!bid.length) return;
    FYBookDetailVC *d = [[FYBookDetailVC alloc] initWithBookId:bid
                                                          name:FYAuthStr([w objectForKey:@"book_name"], @"")
                                                          info:w];
    [self.navigationController pushViewController:d animated:YES];
    [d release];
}
- (void)dealloc
{
    [_aid release]; [_fallback release]; [_profile release]; [_works release];
    [_header release]; [_avatar release]; [_bioL release];
    [super dealloc];
}
@end
