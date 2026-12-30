#import "FYStatsVC.h"
#import <QuartzCore/QuartzCore.h>
#import "FYOfflineStore.h"
#import "FYTheme.h"
#import "FYViewControllers.h"


// fqapp mine_heatmap：最近 21 天阅读热力图（自绘方格，深色表示阅读时长更长）
@interface FYHeatmapView : UIView
@end
@implementation FYHeatmapView
- (void)drawRect:(CGRect)r
{
    CGFloat w = r.size.width;
    CGContextRef c = UIGraphicsGetCurrentContext();
    [[FYTheme surface] setFill];
    CGContextFillRect(c, r);
    [[FYTheme ink] setFill];
    [@"阅读热力图" drawAtPoint:CGPointMake(12, 10) withFont:[UIFont boldSystemFontOfSize:14]];
    NSDateFormatter *f = [[[NSDateFormatter alloc] init] autorelease];
    [f setDateFormat:@"yyyy-MM-dd"];
    NSInteger activeDays = 0, streak = 0;
    CGFloat cw = 24, ch = 14, gap = 6;
    CGFloat x0 = 12, y0 = 36;
    for (int i = 0; i < 21; i++) {
        NSDate *d = [NSDate dateWithTimeIntervalSinceNow:-(20 - i) * 86400];
        NSInteger mins = [FYOfflineStore readSecondsForDay:[f stringFromDate:d]] / 60;
        if (mins > 0) activeDays++;
        UIColor *col;
        if (mins <= 0) col = [FYTheme line];
        else if (mins < 10) col = [[FYTheme accent] colorWithAlphaComponent:0.28];
        else if (mins < 30) col = [[FYTheme accent] colorWithAlphaComponent:0.55];
        else col = [FYTheme accent];
        [col setFill];
        int row = i / 7, colIdx = i % 7;
        CGFloat xx = x0 + colIdx * (cw + gap), yy = y0 + row * (ch + gap);
        CGContextFillRect(c, CGRectMake(xx, yy, cw, ch));
    }
    // 从今天往前算连续阅读天数
    for (int i = 20; i >= 0; i--) {
        NSDate *d = [NSDate dateWithTimeIntervalSinceNow:-(20 - i) * 86400];
        NSInteger mins = [FYOfflineStore readSecondsForDay:[f stringFromDate:d]] / 60;
        if (mins > 0) streak++;
        else break;
    }
    [[FYTheme inkSub] setFill];
    NSString *sum = [NSString stringWithFormat:@"近 21 天阅读 %ld 天 · 连续 %ld 天", (long)activeDays, (long)streak];
    [sum drawAtPoint:CGPointMake(12, 88) withFont:[UIFont systemFontOfSize:11]];
    (void)w;
}
@end

@implementation FYStatsVC
{
    NSArray *_rows;
    NSArray *_topBooks;
}

- (id)init
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) self.title = @"阅读统计";
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [FYTheme canvas];
    self.tableView.backgroundColor = [FYTheme canvas];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleSingleLine;
    FYHeatmapView *hm = [[[FYHeatmapView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 108)] autorelease];
    hm.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.tableView.tableHeaderView = hm;
}

- (void)viewWillAppear:(BOOL)a
{
    [super viewWillAppear:a];
    NSInteger sec = [FYOfflineStore totalReadSeconds];
    NSInteger mins = sec / 60;
    NSString *dur = mins >= 60
        ? [NSString stringWithFormat:@"%ld 小时 %ld 分", (long)(mins / 60), (long)(mins % 60)]
        : [NSString stringWithFormat:@"%ld 分钟", (long)mins];

    NSDateFormatter *f = [[[NSDateFormatter alloc] init] autorelease];
    [f setDateFormat:@"yyyy-MM-dd"];
    NSInteger today = [FYOfflineStore readSecondsForDay:[f stringFromDate:[NSDate date]]] / 60;
    NSInteger fav = [FYOfflineStore favorites].count;
    NSInteger off = [FYOfflineStore offlineBookIds].count;
    NSInteger chs = [FYOfflineStore totalCachedChapters];
    NSInteger hist = [FYOfflineStore history].count;

    _rows = [[NSArray alloc] initWithObjects:
             [NSArray arrayWithObjects:@"累计阅读时长", dur, nil],
             [NSArray arrayWithObjects:@"今日阅读", [NSString stringWithFormat:@"%ld 分钟", (long)today], nil],
             [NSArray arrayWithObjects:@"书架藏书", [NSString stringWithFormat:@"%ld 本", (long)fav], nil],
             [NSArray arrayWithObjects:@"离线书籍", [NSString stringWithFormat:@"%ld 本 / %ld 章", (long)off, (long)chs], nil],
             [NSArray arrayWithObjects:@"阅读记录", [NSString stringWithFormat:@"%ld 本", (long)hist], nil],
             nil];

    // 从历史统计常读 TOP 5（按出现次数）
    NSMutableDictionary *cnt = [NSMutableDictionary dictionary];
    NSMutableDictionary *names = [NSMutableDictionary dictionary];
    for (NSDictionary *h in [FYOfflineStore history]) {
        NSString *bid = [NSString stringWithFormat:@"%@", [h objectForKey:@"bid"] ?: @""];
        if (!bid.length) continue;
        [cnt setObject:[NSNumber numberWithInteger:[[cnt objectForKey:bid] integerValue] + 1] forKey:bid];
        [names setObject:[h objectForKey:@"name"] ?: @"未知" forKey:bid];
    }
    NSMutableArray *top = [NSMutableArray array];
    for (NSString *bid in [cnt allKeys]) {
        [top addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                        bid, @"bid", [names objectForKey:bid], @"name",
                        [cnt objectForKey:bid], @"cnt", nil]];
    }
    [top sortUsingComparator:^NSComparisonResult(id a, id b) {
        return [[b objectForKey:@"cnt"] compare:[a objectForKey:@"cnt"]];
    }];
    [_topBooks release]; _topBooks = [[top subarrayWithRange:NSMakeRange(0, MIN(5, (int)top.count))] copy];
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 2; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s
{
    return s == 0 ? @"阅读概览" : @"常读 TOP 5";
}
- (CGFloat)tableView:(UITableView *)tv heightForHeaderInSection:(NSInteger)s { return 34; }
- (UIView *)tableView:(UITableView *)tv viewForHeaderInSection:(NSInteger)s
{
    UIView *v = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, tv.bounds.size.width, 34)] autorelease];
    v.backgroundColor = [FYTheme canvas];
    UIView *bar = [[[UIView alloc] initWithFrame:CGRectMake(12, 10, 3, 14)] autorelease];
    bar.backgroundColor = [FYTheme accent];
    bar.layer.cornerRadius = 1.5;
    [v addSubview:bar];
    UILabel *l = [[[UILabel alloc] initWithFrame:CGRectMake(22, 6, tv.bounds.size.width - 34, 22)] autorelease];
    l.text = [self tableView:tv titleForHeaderInSection:s];
    l.font = [UIFont boldSystemFontOfSize:13];
    l.textColor = [FYTheme inkSub];
    l.backgroundColor = [UIColor clearColor];
    [v addSubview:l];
    return v;
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s
{
    return s == 0 ? _rows.count : _topBooks.count;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"scell";
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:idn] autorelease];
    c.backgroundColor = [FYTheme surface];
    c.textLabel.textColor = [FYTheme ink];
    c.detailTextLabel.textColor = [FYTheme inkSub];
    c.accessoryType = UITableViewCellAccessoryNone;
    if (ip.section == 0) {
        NSArray *r = [_rows objectAtIndex:ip.row];
        c.textLabel.text = [r objectAtIndex:0];
        c.detailTextLabel.text = [r objectAtIndex:1];
    } else {
        NSDictionary *b = [_topBooks objectAtIndex:ip.row];
        c.textLabel.text = [NSString stringWithFormat:@"%ld. %@", (long)(ip.row + 1), [b objectForKey:@"name"]];
        c.detailTextLabel.text = [NSString stringWithFormat:@"%@ 次", [b objectForKey:@"cnt"]];
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section != 1) return;
    NSString *bid = [[_topBooks objectAtIndex:ip.row] objectForKey:@"bid"];
    FYBookDetailVC *d = [[FYBookDetailVC alloc] initWithBookId:bid
                                                          name:[[_topBooks objectAtIndex:ip.row] objectForKey:@"name"] info:nil];
    [self.navigationController pushViewController:d animated:YES];
    [d release];
}
- (void)dealloc
{
    [_rows release]; [_topBooks release]; [super dealloc];
}
@end
