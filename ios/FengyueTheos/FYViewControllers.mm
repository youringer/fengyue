#import "FYViewControllers.h"
#import "FYNetwork.h"
#import "FYOfflineStore.h"
#import "FYReaderVC.h"

static UIColor *FYAccent(void) { return [UIColor colorWithRed:0xEF/255.0 green:0x50/255.0 blue:0x38/255.0 alpha:1]; } // #EF5038
static UIColor *FYPaper(void) { return [UIColor colorWithRed:0xF4/255.0 green:0xF3/255.0 blue:0xEF/255.0 alpha:1]; } // #F4F3EF

// ===== 书城 =====
@implementation FYBookStoreVC
{
    NSArray *_books;
    NSArray *_cats;
    NSInteger _selCat;
}

- (id)init
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        self.title = @"书城";
        self.tabBarItem = [[[UITabBarItem alloc] initWithTabBarSystemItem:UITabBarSystemItemFeatured tag:0] autorelease];
        _cats = [[NSArray alloc] initWithObjects:@"推荐", @"玄幻", @"都市", @"仙侠", @"历史", @"科幻", @"游戏", @"科幻", nil];
        _selCat = 0;
        _books = [[NSArray alloc] init];
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = FYPaper();
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    [self loadCat];
}

- (void)loadCat
{
    NSString *q = _selCat == 0 ? @"小说" : [_cats objectAtIndex:_selCat];
    [FYNetwork get:@"/api/v1/search" params:@{@"keyword": q, @"offset": @"0"}
           success:^(id json) {
        NSArray *data = [json objectForKey:@"data"] ?: @[];
        NSMutableArray *arr = [NSMutableArray array];
        for (NSDictionary *tab in data) {
            for (NSDictionary *b in ([tab objectForKey:@"data"] ?: @[])) {
                NSArray *bds = [b objectForKey:@"book_data"];
                NSDictionary *bd = (bds.count ? [bds objectAtIndex:0] : nil);
                if (!bd) bd = b;  // 兼容 book_data 为空
                if (bd) [arr addObject:bd];
            }
        }
        _books = [arr copy];
        [self.tableView reloadData];
    } failure:^(NSError *e) {
        UIAlertView *a = [[UIAlertView alloc] initWithTitle:@"网络错误" message:[e localizedDescription] delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
        [a show]; [a release];
    }];
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s
{
    return (NSInteger)_books.count + 1; // 第一行分类
}

- (UITableViewCell *)categoryCellForTableView:(UITableView *)tv
{
    static NSString *idn = @"catcell";
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) {
        c = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        UIScrollView *bar = [[[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, 320, 40)] autorelease];
        bar.tag = 100;
        bar.showsHorizontalScrollIndicator = NO;
        [c.contentView addSubview:bar];
    }
    UIScrollView *bar = (UIScrollView *)[c.contentView viewWithTag:100];
    for (UIView *v in [bar subviews]) [v removeFromSuperview];
    CGFloat x = 8;
    for (int i = 0; i < (int)_cats.count; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(x, 6, 56, 28);
        [b setTitle:[_cats objectAtIndex:i] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:13];
        b.tag = i;
        [b addTarget:self action:@selector(pickCat:) forControlEvents:UIControlEventTouchUpInside];
        if (i == _selCat) { [b setBackgroundImage:[self solidImage:FYAccent()] forState:UIControlStateNormal]; [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal]; }
        else { [b setBackgroundImage:[self solidImage:[UIColor whiteColor]] forState:UIControlStateNormal]; [b setTitleColor:[UIColor grayColor] forState:UIControlStateNormal]; }
        b.layer.cornerRadius = 14;
        [bar addSubview:b];
        x += 62;
    }
    bar.contentSize = CGSizeMake(x, 40);
    return c;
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

- (void)pickCat:(UIButton *)b
{
    _selCat = b.tag;
    [self loadCat];
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    if (ip.row == 0) return [self categoryCellForTableView:tv];
    static NSString *idn = @"bookcell";
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:idn] autorelease];
    NSDictionary *b = [_books objectAtIndex:ip.row - 1];
    NSString *nm = [b objectForKey:@"book_name"] ?: @"未知";
    c.textLabel.text = [NSString stringWithFormat:@"《%@》", nm];
    c.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@字", [b objectForKey:@"author"] ?: @"", [b objectForKey:@"word_number"] ?: @""];
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    // 彩色封面首字
    NSArray *cols = [NSArray arrayWithObjects:
        [UIColor colorWithRed:0xD9/255.0 green:0x41/255.0 blue:0x2A/255.0 alpha:1],
        FYAccent(),
        [UIColor colorWithRed:0x8a/255.0 green:0x9a/255.0 blue:0x6a/255.0 alpha:1],
        [UIColor colorWithRed:0x7a/255.0 green:0x8f/255.0 blue:0xa8/255.0 alpha:1], nil];
    UIColor *col = [cols objectAtIndex:(ip.row - 1) % cols.count];
    UIGraphicsBeginImageContext(CGSizeMake(40, 54));
    [col setFill]; UIRectFill(CGRectMake(0, 0, 40, 54));
    [[UIColor whiteColor] setFill];
    [[nm substringToIndex:1] drawInRect:CGRectMake(0, 12, 40, 30) withFont:[UIFont boldSystemFontOfSize:22] lineBreakMode:UILineBreakModeClip alignment:UITextAlignmentCenter];
    UIImage *cov = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    c.imageView.image = cov;
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.row == 0) return;
    NSDictionary *b = [_books objectAtIndex:ip.row - 1];
    FYBookDetailVC *d = [[FYBookDetailVC alloc] initWithBookId:[b objectForKey:@"book_id"] name:[b objectForKey:@"book_name"]];
    [self.navigationController pushViewController:d animated:YES];
    [d release];
}

- (void)dealloc { [_books release]; [_cats release]; [super dealloc]; }
@end

// ===== 搜索 =====
@implementation FYSearchVC
{
    NSArray *_results;
    UISearchBar *_sb;
}
- (id)init
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        self.title = @"搜索";
        self.tabBarItem = [[[UITabBarItem alloc] initWithTabBarSystemItem:UITabBarSystemItemSearch tag:1] autorelease];
        _results = [[NSArray alloc] init];
    }
    return self;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    _sb = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, 320, 44)];
    _sb.delegate = self;
    _sb.placeholder = @"搜索小说";
    self.tableView.tableHeaderView = _sb;
}
- (void)searchBarSearchButtonClicked:(UISearchBar *)sb
{
    [sb resignFirstResponder];
    [FYNetwork get:@"/api/v1/search" params:@{@"keyword": sb.text, @"offset": @"0"}
           success:^(id json) {
        NSMutableArray *arr = [NSMutableArray array];
        for (NSDictionary *tab in ([json objectForKey:@"data"] ?: @[])) {
            for (NSDictionary *b in ([tab objectForKey:@"data"] ?: @[])) {
                NSArray *bds = [b objectForKey:@"book_data"];
                NSDictionary *bd = (bds.count ? [bds objectAtIndex:0] : nil);
                if (!bd) bd = b;  // 兼容 book_data 为空
                if (bd) [arr addObject:bd];
            }
        }
        _results = [arr copy];
        [self.tableView reloadData];
    } failure:^(NSError *e) { /* 静默 */ }];
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)_results.count; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"scell";
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:idn] autorelease];
    NSDictionary *b = [_results objectAtIndex:ip.row];
    c.textLabel.text = [NSString stringWithFormat:@"《%@》", [b objectForKey:@"book_name"] ?: @""];
    c.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@字", [b objectForKey:@"author"] ?: @"", [b objectForKey:@"word_number"] ?: @""];
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSDictionary *b = [_results objectAtIndex:ip.row];
    FYBookDetailVC *d = [[FYBookDetailVC alloc] initWithBookId:[b objectForKey:@"book_id"] name:[b objectForKey:@"book_name"]];
    [self.navigationController pushViewController:d animated:YES];
    [d release];
}
- (void)dealloc { [_results release]; [_sb release]; [super dealloc]; }
@end

// ===== 书架 =====
@implementation FYShelfVC
{
    NSArray *_favs;
    NSArray *_offline;
}
- (id)init
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        self.title = @"书架";
        self.tabBarItem = [[[UITabBarItem alloc] initWithTabBarSystemItem:UITabBarSystemItemBookmarks tag:2] autorelease];
    }
    return self;
}
- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    _favs = [[FYOfflineStore favorites] retain];
    _offline = [[FYOfflineStore offlineBookIds] retain];
    [self.tableView reloadData];
}
- (void)viewDidDisappear:(BOOL)a { [super viewDidDisappear:a]; [_favs release]; _favs = nil; [_offline release]; _offline = nil; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)_favs.count; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"scell";
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:idn] autorelease];
    NSDictionary *f = [_favs objectAtIndex:ip.row];
    NSString *bid = [f objectForKey:@"bid"];
    NSString *name = [f objectForKey:@"name"];
    BOOL off = [_offline containsObject:bid];
    c.textLabel.text = name;
    NSString *last = [FYOfflineStore lastChapterTitleOfBook:bid];
    c.detailTextLabel.text = off
        ? (last.length ? [NSString stringWithFormat:@"已缓存 · 读到：%@", last] : @"已离线缓存")
        : @"在线阅读（未缓存）";
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSDictionary *f = [_favs objectAtIndex:ip.row];
    NSString *bid = [f objectForKey:@"bid"];
    if ([FYOfflineStore hasOfflineBook:bid]) {
        // 有离线：直接进阅读器，自动跳已读
        NSArray *chs = [FYOfflineStore chaptersOfBook:bid];
        NSString *last = [FYOfflineStore lastChapterOfBook:bid];
        NSInteger idx = 0;
        for (int i = 0; i < (int)chs.count; i++) {
            if ([[[chs objectAtIndex:i] objectForKey:@"iid"] isEqual:last]) { idx = i; break; }
        }
        FYReaderVC *r = [[FYReaderVC alloc] initWithBookId:bid chapters:chs index:idx offline:YES];
        [self.navigationController pushViewController:r animated:YES];
        [r release];
    } else {
        FYBookDetailVC *d = [[FYBookDetailVC alloc] initWithBookId:bid name:[f objectForKey:@"name"]];
        [self.navigationController pushViewController:d animated:YES];
        [d release];
    }
}
@end

// ===== 我的 =====
@implementation FYProfileVC
- (id)init
{
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (self) {
        self.title = @"我的";
        self.tabBarItem = [[[UITabBarItem alloc] initWithTabBarSystemItem:UITabBarSystemItemMore tag:3] autorelease];
    }
    return self;
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 2; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return s == 0 ? 3 : 2; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"pcell";
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:idn] autorelease];
    if (ip.section == 0) {
        if (ip.row == 0) { c.textLabel.text = @"服务器地址"; c.detailTextLabel.text = [FYNetwork baseURL]; }
        else if (ip.row == 1) { c.textLabel.text = @"离线书籍"; c.detailTextLabel.text = [NSString stringWithFormat:@"%lu 本", (unsigned long)[FYOfflineStore offlineBookIds].count]; }
        else { c.textLabel.text = @"枫阅"; c.detailTextLabel.text = @"v0.2.0 原生版"; }
    } else {
        c.textLabel.text = ip.row == 0 ? @"清除离线缓存" : @"关于枫阅";
    }
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0 && ip.row == 0) {
        UIAlertView *a = [[UIAlertView alloc] initWithTitle:@"服务器地址" message:@"输入枫阅服务器地址\n例如 http://192.168.1.5:8091" delegate:self cancelButtonTitle:@"取消" otherButtonTitles:@"保存", nil];
        a.alertViewStyle = UIAlertViewStylePlainTextInput;
        [[a textFieldAtIndex:0] setText:[FYNetwork baseURL]];
        a.tag = 1;
        [a show]; [a release];
    } else if (ip.section == 1 && ip.row == 0) {
        UIActionSheet *s = [[UIActionSheet alloc] initWithTitle:@"确定清除所有离线缓存？" delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:@"清除" otherButtonTitles:nil];
        s.tag = 2; [s showInView:self.view]; [s release];
    }
}
- (void)alertView:(UIAlertView *)a clickedButtonAtIndex:(NSInteger)b
{
    if (a.tag == 1 && b == 1) {
        NSString *u = [[a textFieldAtIndex:0] text];
        if (u.length) { [FYNetwork setBaseURL:u]; [self.tableView reloadData]; }
    }
}
- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)b
{
    if (s.tag == 2 && b == 0) {
        for (NSString *bid in [FYOfflineStore offlineBookIds]) [FYOfflineStore removeBook:bid];
        [self.tableView reloadData];
    }
}
@end

// ===== 书籍详情/目录 =====
@implementation FYBookDetailVC
{
    NSString *_bid;
    NSString *_name;
    NSArray *_items;
}
- (id)initWithBookId:(NSString *)bid name:(NSString *)name
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) { _bid = [bid copy]; _name = [name copy]; self.title = name; }
    return self;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    [FYNetwork get:[NSString stringWithFormat:@"/api/v1/books/%@/directory", _bid] params:nil
           success:^(id json) {
        _items = [[json objectForKey:@"item_data_list"] ?: @[] retain];
        [self.tableView reloadData];
    } failure:^(NSError *e) { }];
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)_items.count + 2; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    if (ip.row == 0) {
        static NSString *idn = @"hcell";
        UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:idn];
        if (!c) c = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
        c.textLabel.text = [NSString stringWithFormat:@"《%@》 · %lu 章", _name, (unsigned long)_items.count];
        c.textLabel.font = [UIFont boldSystemFontOfSize:15];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    if (ip.row == 1) {
        static NSString *idn = @"acell";
        UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:idn];
        if (!c) c = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
        BOOL fav = [FYOfflineStore isFavorite:_bid];
        c.textLabel.text = fav ? @"★ 已在书架（点击移除）" : @"☆ 加入书架";
        c.textLabel.textColor = FYAccent();
        return c;
    }
    static NSString *idn = @"icell";
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    NSDictionary *it = [_items objectAtIndex:ip.row - 2];
    NSString *last = [FYOfflineStore lastChapterOfBook:_bid];
    NSString *iid = [NSString stringWithFormat:@"%@", [it objectForKey:@"item_id"] ?: @""];
    c.textLabel.text = [it objectForKey:@"title"] ?: @"未命名";
    c.textLabel.font = [UIFont systemFontOfSize:14];
    if ([iid isEqual:last]) { c.textLabel.textColor = FYAccent(); c.accessoryType = UITableViewCellAccessoryCheckmark; }
    else { c.textLabel.textColor = [UIColor blackColor]; c.accessoryType = UITableViewCellAccessoryDisclosureIndicator; }
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.row == 1) {
        if ([FYOfflineStore isFavorite:_bid]) [FYOfflineStore removeFavorite:_bid];
        else [FYOfflineStore addFavorite:_bid name:_name];
        [tv reloadData];
        return;
    }
    if (ip.row == 0) return;
    NSDictionary *it = [_items objectAtIndex:ip.row - 2];
    NSString *iid = [NSString stringWithFormat:@"%@", [it objectForKey:@"item_id"] ?: @""];
    // 在线拉单章进阅读器
    [FYNetwork get:@"/api/v1/chapters/full" params:@{@"book_id": _bid, @"item_ids": iid}
           success:^(id json) {
        NSDictionary *infos = [json objectForKey:@"item_infos"] ?: @{};
        NSDictionary *c = [infos objectForKey:iid] ?: @{};
        NSArray *chs = [NSArray arrayWithObject:@{@"iid": iid,
                          @"title": [c objectForKey:@"title"] ?: @"正文",
                          @"content": [c objectForKey:@"content"] ?: @""}];
        FYReaderVC *r = [[FYReaderVC alloc] initWithBookId:_bid chapters:chs index:0 offline:NO];
        [self.navigationController pushViewController:r animated:YES];
        [r release];
    } failure:^(NSError *e) { }];
}
- (void)dealloc { [_bid release]; [_name release]; [_items release]; [super dealloc]; }
@end
