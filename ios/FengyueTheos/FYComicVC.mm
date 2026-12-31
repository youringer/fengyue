#import "FYComicVC.h"
#import <QuartzCore/QuartzCore.h>
#import "FYComicReaderVC.h"
#import "FYNetwork.h"
#import "FYBookCell.h"
#import "FYTheme.h"
#import "FYIconView.h"
#import "FYDialog.h"

@implementation FYComicVC
{
    NSMutableArray *_books;
    NSString *_keyword;
    NSInteger _offset;
    BOOL _loading;
    UITextField *_sb;
}

- (id)init
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        self.title = @"漫画";
        _keyword = @"";
        _offset = 0;
        _books = [[NSMutableArray alloc] init];
    }
    return self;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [FYTheme canvas];
    self.tableView.backgroundColor = [FYTheme canvas];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.rowHeight = 98;
    CGFloat vw = self.view.bounds.size.width;
    UIView *sbar = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, vw, 52)] autorelease];
    sbar.tag = 8894;
    sbar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    sbar.backgroundColor = [FYTheme canvas];
    UIView *box = [[[UIView alloc] initWithFrame:CGRectMake(12, 8, vw - 82, 36)] autorelease];
    box.backgroundColor = [FYTheme surface];
    box.layer.cornerRadius = 18;
    box.layer.borderWidth = 1;
    box.layer.borderColor = [[FYTheme line] CGColor];
    [sbar addSubview:box];
    _sb = [[UITextField alloc] initWithFrame:CGRectMake(12, 0, box.bounds.size.width - 56, 36)];
    _sb.delegate = self;
    _sb.placeholder = @"搜索漫画";
    _sb.font = [FYTheme fontBody];
    _sb.textColor = [FYTheme ink];
    _sb.text = _keyword;
    _sb.returnKeyType = UIReturnKeySearch;
    [box addSubview:_sb];
    UIButton *go = [UIButton buttonWithType:UIButtonTypeCustom];
    go.frame = CGRectMake(box.bounds.size.width - 48, 2, 46, 32);
    go.backgroundColor = [FYTheme accent];
    go.layer.cornerRadius = 16;
    [go addSubview:[FYIconView icon:FYIconSearch tint:[UIColor whiteColor] frame:CGRectMake(14, 7, 18, 18)]];
    [go addTarget:self action:@selector(doSearchSubmit) forControlEvents:UIControlEventTouchUpInside];
    [box addSubview:go];
    UIButton *back = [UIButton buttonWithType:UIButtonTypeCustom];
    back.frame = CGRectMake(vw - 64, 8, 56, 36);
    [back setTitle:@"返回" forState:UIControlStateNormal];
    [back setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
    back.titleLabel.font = [UIFont systemFontOfSize:12];
    back.titleEdgeInsets = UIEdgeInsetsMake(0, 18, 0, 0);
    [back addSubview:[FYIconView icon:FYIconBack tint:[FYTheme accent] frame:CGRectMake(7, 10, 18, 18)]];
    [back addTarget:self action:@selector(goComicBack) forControlEvents:UIControlEventTouchUpInside];
    [sbar addSubview:back];
    UIView *host = self.navigationController.view ?: self.view;
    [host addSubview:sbar];
    self.tableView.contentInset = UIEdgeInsetsMake(52, 0, 52, 0);
    [self loadMore];
}
// 推入漫画阅读页时隐藏搜索头，避免穿模叠在读者页上
- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    UIView *h = [self.navigationController.view viewWithTag:8894];
    if (h) h.hidden = NO;
}
- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    UIView *h = [self.navigationController.view viewWithTag:8894];
    if (h) h.hidden = YES;
}
- (void)loadMore
{
    if (_loading) return;
    _loading = YES;
    [[FYLoadingView showInView:self.view text:@"正在加载漫画…"] setProgress:0.15];
    // 漫画频道空关键词时用通用漫画词拉取频道推荐，不在搜索框预填“漫”
    NSString *q = _keyword.length ? _keyword : @"漫";
    [FYNetwork search:q offset:_offset tabType:@"8" success:^(NSArray *books) {
        [FYLoadingView hideInView:self.view];
        _loading = NO;
        if (!books.count) { [self.tableView reloadData]; return; }
        [_books addObjectsFromArray:books];
        _offset += books.count;
        [self.tableView reloadData];
    } failure:^(NSError *e) {
        [FYLoadingView hideInView:self.view];
        _loading = NO;
        [self.tableView reloadData];
    }];
}
- (void)doSearchSubmit
{
    [self searchBarSearchButtonClicked:_sb];
}
- (BOOL)textFieldShouldReturn:(UITextField *)tf
{
    [self doSearchSubmit];
    return YES;
}
- (void)goComicBack { [self.navigationController popViewControllerAnimated:YES]; }
- (void)searchBarSearchButtonClicked:(UITextField *)sb
{
    [sb resignFirstResponder];
    [_keyword release]; _keyword = [sb.text copy];
    [_books removeAllObjects]; _offset = 0;
    [self loadMore];
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s
{
    return _books.count ?: 1;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    if (!_books.count) {
        static NSString *eid = @"empty";
        UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:eid];
        if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:eid] autorelease];
        c.textLabel.text = _loading ? @"正在加载漫画…" : @"暂无漫画结果，换个关键词试试";
        c.textLabel.font = [UIFont systemFontOfSize:14];
        c.textLabel.textColor = [FYTheme inkSub];
        c.backgroundColor = [FYTheme canvas];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    static NSString *idn = @"fybookcell";
    FYBookCell *c = (FYBookCell *)[tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBookCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    NSDictionary *b = [_books objectAtIndex:ip.row];
    [c setName:[b objectForKey:@"book_name"] author:[b objectForKey:@"author"]
         index:ip.row progress:@"点击进入漫画 ›" coverURL:[b objectForKey:@"cover"]];
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    if (!_books.count) return;
    NSDictionary *b = [_books objectAtIndex:ip.row];
    NSString *bid = [NSString stringWithFormat:@"%@", [b objectForKey:@"book_id"] ?: @""];
    [[FYLoadingView showInView:self.view text:@"正在加载漫画目录…"] setProgress:0.12];
    [FYNetwork directory:bid success:^(NSArray *items) {
        [FYLoadingView hideInView:self.view];
        if (!items.count) return;
        // 提取 iid/title
        NSMutableArray *chs = [NSMutableArray array];
        for (NSDictionary *it in items) {
            NSString *iid = [NSString stringWithFormat:@"%@", [it objectForKey:@"item_id"] ?: @""];
            if (!iid.length) continue;
            [chs addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                            iid, @"iid", [it objectForKey:@"title"] ?: @"漫画", @"title", nil]];
        }
        if (!chs.count) return;
        FYComicReaderVC *r = [[FYComicReaderVC alloc] initWithBookId:bid chapters:chs index:0];
        [self.navigationController pushViewController:r animated:YES];
        [r release];
    } failure:^(NSError *e) { [FYLoadingView hideInView:self.view]; }];
}
- (void)scrollViewDidScroll:(UIScrollView *)sv
{
    if (_loading || !_books.count) return;
    if (sv.contentSize.height - sv.contentOffset.y - sv.bounds.size.height > 200) return;
    [self loadMore];
}
- (void)dealloc { [_books release]; [_keyword release]; [_sb release]; [super dealloc]; }
@end
