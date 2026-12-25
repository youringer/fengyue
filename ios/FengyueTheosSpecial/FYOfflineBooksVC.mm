#import "FYOfflineBooksVC.h"
#import "FYOfflineStore.h"
#import "FYTheme.h"
#import "FYViewControllers.h"
#import "FYReaderVC.h"

@implementation FYOfflineBooksVC
{
    NSArray *_books;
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
    self.tableView.rowHeight = 60;
}
- (void)viewWillAppear:(BOOL)a
{
    [super viewWillAppear:a];
    NSMutableArray *arr = [NSMutableArray array];
    for (NSString *bid in [FYOfflineStore offlineBookIds]) {
        NSArray *idx = [FYOfflineStore chapterIndexOfBook:bid];
        [arr addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                        bid, @"bid", [FYOfflineStore titleOfBook:bid] ?: @"未知", @"title",
                        [NSNumber numberWithInteger:idx.count], @"count", nil]];
    }
    [_books release]; _books = [arr copy];
    [self.tableView reloadData];
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)_books.count; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"ocell";
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:idn] autorelease];
    NSDictionary *b = [_books objectAtIndex:ip.row];
    c.textLabel.text = [b objectForKey:@"title"];
    c.textLabel.textColor = [FYTheme ink];
    c.textLabel.font = [UIFont systemFontOfSize:15];
    c.detailTextLabel.text = [NSString stringWithFormat:@"已缓存 %@ 章 · 点击离线阅读", [b objectForKey:@"count"]];
    c.detailTextLabel.textColor = [FYTheme inkSub];
    c.detailTextLabel.font = [UIFont systemFontOfSize:12];
    c.backgroundColor = [FYTheme surface];
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSDictionary *b = [_books objectAtIndex:ip.row];
    NSArray *idx = [FYOfflineStore chapterIndexOfBook:[b objectForKey:@"bid"]];
    NSMutableArray *chs = [NSMutableArray array];
    for (NSDictionary *it in idx) {
        [chs addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                        [it objectForKey:@"iid"] ?: @"", @"iid",
                        [it objectForKey:@"title"] ?: @"正文", @"title", nil]];
    }
    FYReaderVC *r = [[FYReaderVC alloc] initWithBookId:[b objectForKey:@"bid"] chapters:chs index:0 offline:YES];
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
