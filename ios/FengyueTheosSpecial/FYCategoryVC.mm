#import "FYCategoryVC.h"
#import <QuartzCore/QuartzCore.h>
#import "FYNetwork.h"
#import "FYTheme.h"
#import "FYDialog.h"
#import "FYViewControllers.h"
#import "FYBookCell.h"

@implementation FYCategoryVC
{
    NSArray *_cats;
    NSArray *_books;
    NSString *_sel;
    NSInteger _offset;
    BOOL _loading;
    NSString *_author;   // 非空时为「作者作品」模式
}

- (id)init
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        self.title = @"分类";
        _cats = [[NSArray alloc] initWithObjects:
                 @"玄幻", @"都市", @"言情", @"悬疑", @"历史", @"科幻",
                 @"仙侠", @"奇幻", @"校园", @"轻小说", @"职场", @"军事", nil];
        _sel = @"玄幻";
        _offset = 0;
    }
    return self;
}
- (id)initWithAuthor:(NSString *)author
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _author = [author copy];
        self.title = [NSString stringWithFormat:@"%@ 的作品", author];
        _offset = 0;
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
    [self loadCat];
}
- (void)loadCat
{
    _loading = YES;
    [[FYLoadingView showInView:self.view text:@"正在加载分类…"] setProgress:0.14];
    [FYNetwork search:(_author.length ? _author : _sel) offset:0 success:^(NSArray *books) {
        [FYLoadingView hideInView:self.view];
        _loading = NO;
        _offset = books.count;
        [_books release]; _books = [books copy];
        [self.tableView reloadData];
    } failure:^(NSError *e) { [FYLoadingView hideInView:self.view]; _loading = NO; }];
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s
{
    return (_author.length ? 0 : (_sel.length ? 1 : 0)) + _books.count;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    if (!_author.length && _sel.length && ip.row == 0) {
        static NSString *cid = @"catbar";
        UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:cid];
        if (!c) c = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid] autorelease];
        [[c.contentView viewWithTag:888] removeFromSuperview];
        UIScrollView *bar = [[[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, tv.bounds.size.width, 44)] autorelease];
        bar.tag = 888;
        bar.showsHorizontalScrollIndicator = NO;
        bar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        bar.backgroundColor = [FYTheme surface];
        CGFloat x = 10;
        for (NSString *cat in _cats) {
            CGFloat w = [cat sizeWithFont:[UIFont systemFontOfSize:14]].width + 24;
            UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
            b.frame = CGRectMake(x, 5, w, 34);
            BOOL on = [cat isEqualToString:_sel];
            [b setTitle:cat forState:UIControlStateNormal];
            b.titleLabel.font = [UIFont systemFontOfSize:14];
            [b setTitleColor:(on ? [UIColor whiteColor] : [FYTheme inkSub]) forState:UIControlStateNormal];
            b.backgroundColor = on ? [FYTheme accent] : [FYTheme canvas];
            b.layer.cornerRadius = 17;
            [b addTarget:self action:@selector(tapCat:) forControlEvents:UIControlEventTouchUpInside];
            [bar addSubview:b];
            x += w + 8;
        }
        bar.contentSize = CGSizeMake(x + 10, 40);
        [c.contentView addSubview:bar];
        c.backgroundColor = [FYTheme surface];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    NSInteger bi = ip.row - (_author.length ? 0 : (_sel.length ? 1 : 0));
    static NSString *idn = @"fybookcell";
    FYBookCell *c = (FYBookCell *)[tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBookCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    NSDictionary *b = [_books objectAtIndex:bi];
    [c setName:[b objectForKey:@"book_name"] author:[b objectForKey:@"author"]
         index:ip.row progress:nil coverURL:[b objectForKey:@"cover"]];
    return c;
}
- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip
{
    return (!_author.length && _sel.length && ip.row == 0) ? 40 : 98;
}
- (void)tapCat:(UIButton *)b
{
    [_sel release]; _sel = [[b titleForState:UIControlStateNormal] copy];
    [self loadCat];
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (!_author.length && _sel.length && ip.row == 0) return;
    NSInteger bi = ip.row - (_author.length ? 0 : (_sel.length ? 1 : 0));
    NSDictionary *bk = [_books objectAtIndex:bi];
    FYBookDetailVC *d = [[FYBookDetailVC alloc] initWithBookId:[bk objectForKey:@"book_id"]
                                                          name:[bk objectForKey:@"book_name"] info:bk];
    [self.navigationController pushViewController:d animated:YES];
    [d release];
}
- (void)scrollViewDidScroll:(UIScrollView *)sv
{
    if (_loading || !_books.count) return;
    if (sv.contentSize.height - sv.contentOffset.y - sv.bounds.size.height > 200) return;
    _loading = YES;
    [FYNetwork search:(_author.length ? _author : _sel) offset:_offset success:^(NSArray *books) {
        _loading = NO;
        if (!books.count) return;
        NSMutableArray *all = [NSMutableArray arrayWithArray:_books];
        [all addObjectsFromArray:books];
        [_books release]; _books = [all copy];
        _offset += books.count;
        [self.tableView reloadData];
    } failure:^(NSError *e) { _loading = NO; }];
}
- (void)dealloc { [_cats release]; [_books release]; [_sel release]; [_author release]; [super dealloc]; }
@end
