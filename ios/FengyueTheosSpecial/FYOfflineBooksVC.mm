#import "FYOfflineBooksVC.h"
#import "FYOfflineStore.h"
#import "FYTheme.h"
#import "FYViewControllers.h"
#import "FYReaderVC.h"
#import "FYDialog.h"
#import "FYTopBarView.h"
#import <QuartzCore/QuartzCore.h>

@implementation FYOfflineBooksVC
{
    NSArray *_books;
    UILabel *_headLabel;
}

- (id)init
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) self.title = @"离线缓存";
    return self;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [FYTheme canvas];
    self.tableView.backgroundColor = [FYTheme canvas];
    self.tableView.rowHeight = 64;

    // 顶部统计：总占用 + 自动缓存说明（对齐 fqapp 缓存管理页）
    UIView *hd = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 52)] autorelease];
    hd.backgroundColor = [FYTheme canvas];
    _headLabel = [[[UILabel alloc] initWithFrame:CGRectMake(14, 8, 292, 36)] autorelease];
    _headLabel.numberOfLines = 2;
    _headLabel.font = [UIFont systemFontOfSize:12];
    _headLabel.textColor = [FYTheme inkSub];
    _headLabel.backgroundColor = [UIColor clearColor];
    _headLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [hd addSubview:_headLabel];
    self.tableView.tableHeaderView = hd;

    // 底部：清除自动缓存（阅读时自动预取产生的章节，保留主动下载的整本）
    UIButton *clr = [UIButton buttonWithType:UIButtonTypeCustom];
    clr.frame = CGRectMake(16, 12, 288, 40);
    clr.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    clr.layer.cornerRadius = 10;
    clr.layer.masksToBounds = YES;
    clr.layer.borderWidth = 1;
    clr.layer.borderColor = [[FYTheme line] CGColor];
    clr.backgroundColor = [FYTheme surface];
    [clr setTitle:@"清除自动缓存（保留已下载整本）" forState:UIControlStateNormal];
    [clr.titleLabel setFont:[UIFont systemFontOfSize:13]];
    [clr setTitleColor:[FYTheme ink] forState:UIControlStateNormal];
    [clr addTarget:self action:@selector(clearAuto) forControlEvents:UIControlEventTouchUpInside];
    UIView *ft = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 64)] autorelease];
    ft.backgroundColor = [FYTheme canvas];
    [ft addSubview:clr];
    self.tableView.tableFooterView = ft;
}
- (void)clearAuto
{
    [FYOfflineStore clearAutoCache];
    [FYToast showInView:self.view text:@"已清除自动缓存，整本下载保留"];
    [self reloadBooks];
}
- (void)reloadBooks
{
    NSMutableArray *arr = [NSMutableArray array];
    for (NSString *bid in [FYOfflineStore offlineBookIds]) {
        NSInteger cached = [FYOfflineStore cachedChapterCountForBook:bid];
        if (cached <= 0) continue;
        NSArray *idx = [FYOfflineStore chapterIndexOfBook:bid];
        [arr addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                        bid, @"bid",
                        [FYOfflineStore titleOfBook:bid] ?: @"未知", @"title",
                        [NSNumber numberWithInteger:cached], @"count",
                        [NSNumber numberWithInteger:idx.count], @"total",
                        [NSNumber numberWithBool:[FYOfflineStore hasOfflineBook:bid]], @"full", nil]];
    }
    [_books release]; _books = [arr copy];
    long long bytes = [FYOfflineStore totalCachedBytes];
    _headLabel.text = [NSString stringWithFormat:@"自动缓存：阅读时自动预取后几章，超出预算自动淘汰旧章\n共缓存 %ld 本 · 占用 %.1f MB", (long)_books.count, (double)bytes / 1048576.0];
    [self.tableView reloadData];
}
- (void)viewWillAppear:(BOOL)a
{
    [super viewWillAppear:a];
    [FYTopBarView installOn:self];
    [self reloadBooks];
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)_books.count; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"ocell";
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:idn] autorelease];
    NSDictionary *b = [_books objectAtIndex:ip.row];
    c.textLabel.text = [b objectForKey:@"title"];
    c.textLabel.textColor = [FYTheme ink];
    c.textLabel.font = [UIFont systemFontOfSize:15];
    BOOL full = [[b objectForKey:@"full"] boolValue];
    c.detailTextLabel.text = [NSString stringWithFormat:@"已缓存 %@ 章 · %@", [b objectForKey:@"count"],
                              full ? @"整本已下载（离线可读）" : @"自动缓存（联网可读全书）"];
    c.detailTextLabel.textColor = [FYTheme inkSub];
    c.detailTextLabel.font = [UIFont systemFontOfSize:12];
    c.backgroundColor = [FYTheme surface];
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    NSDictionary *b = [_books objectAtIndex:ip.row];
    NSString *bid = [b objectForKey:@"bid"];
    // 只把真正落盘的章节交给离线阅读器，避免点开未缓存章节出现空白
    NSArray *idx = [FYOfflineStore chapterIndexOfBook:bid];
    NSMutableArray *chs = [NSMutableArray array];
    for (NSDictionary *it in idx) {
        NSString *iid = [it objectForKey:@"iid"] ?: @"";
        if (![FYOfflineStore hasCachedChapter:bid iid:iid]) continue;
        [chs addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                        iid, @"iid",
                        [it objectForKey:@"title"] ?: @"正文", @"title", nil]];
    }
    if (!chs.count) { [FYToast showInView:self.view text:@"还没有缓存正文"]; return; }
    FYReaderVC *r = [[FYReaderVC alloc] initWithBookId:bid chapters:chs index:0 offline:YES];
    [self.navigationController pushViewController:r animated:YES];
    [r release];
}
- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip
{
    if (st != UITableViewCellEditingStyleDelete) return;
    NSString *bid = [[_books objectAtIndex:ip.row] objectForKey:@"bid"];
    [FYOfflineStore removeBook:bid];
    NSMutableArray *m = [NSMutableArray arrayWithArray:_books];
    [m removeObjectAtIndex:ip.row];
    [_books release]; _books = [m copy];
    [tv deleteRowsAtIndexPaths:[NSArray arrayWithObject:ip] withRowAnimation:UITableViewRowAnimationFade];
}
- (void)dealloc { [_books release]; [super dealloc]; }
@end
