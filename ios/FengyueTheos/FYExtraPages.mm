#import "FYExtraPages.h"
#import "FYTheme.h"
#import "FYDialog.h"
#import "FYTopBarView.h"
#import "FYOfflineStore.h"
#import <QuartzCore/QuartzCore.h>

static void FYExtraStyle(UITableViewController *vc)
{
    vc.view.backgroundColor = [FYTheme canvas];
    vc.tableView.backgroundColor = [FYTheme canvas];
    vc.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    vc.tableView.rowHeight = 46;
}
static NSString *FYExtraStr(id v, NSString *def) { return [v isKindOfClass:[NSString class]] ? v : (def ?: @""); }

#pragma mark - 点击区域设置（fqapp reader_tap_zone_sheet）

@implementation FYReaderTapZoneVC
- (id)init
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) self.title = @"点击区域";
    return self;
}
- (void)viewDidLoad { [super viewDidLoad]; FYExtraStyle(self); }
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [FYTopBarView installOn:self]; [self.tableView reloadData]; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return 3; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"fyzonecell";
    FYBaseCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    NSArray *ts = [NSArray arrayWithObjects:@"默认（左右 28% 翻页）", @"扩大翻页区（左右 38%）", @"仅中央唤出菜单", nil];
    NSArray *subs = [NSArray arrayWithObjects:@"中央点击唤出菜单", @"轻触两侧即翻页", @"整页点击只唤出菜单，滑动翻页", nil];
    NSInteger sel = [[NSUserDefaults standardUserDefaults] integerForKey:@"fy_tap_zone_v1"];
    [c fySetTitle:[ts objectAtIndex:ip.row] subtitle:[subs objectAtIndex:ip.row] accessory:(sel == ip.row)];
    c.backgroundColor = [FYTheme surface];
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    [[NSUserDefaults standardUserDefaults] setInteger:ip.row forKey:@"fy_tap_zone_v1"];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [[NSNotificationCenter defaultCenter] postNotificationName:@"FYReaderPrefsChanged" object:nil];
    [self.tableView reloadData];
}
@end

#pragma mark - 目录筛选与排序（fqapp reader_directory_sheet）

@interface FYChapterPanelVC ()
{
    NSArray *_chs;
    NSArray *_shown;
    NSInteger _cur;
    id<FYChapterPanelDelegate> _del;
    BOOL _desc;
    NSString *_filter;
}
@end

@implementation FYChapterPanelVC
- (id)initWithChapters:(NSArray *)chapters current:(NSInteger)cur delegate:(id<FYChapterPanelDelegate>)del
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _chs = [chapters copy];
        _cur = cur;
        _del = del;
        _filter = @"全部";
        self.title = @"目录";
    }
    return self;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    FYExtraStyle(self);
    UIView *bar = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44)] autorelease];
    bar.backgroundColor = [FYTheme surface];
    NSArray *bs = [NSArray arrayWithObjects:@"正序", @"倒序", @"全部", @"已读", @"未读", nil];
    SEL sels[] = {@selector(tapOrder:), @selector(tapOrder:), @selector(tapFilter:), @selector(tapFilter:), @selector(tapFilter:)};
    CGFloat bw = (self.view.bounds.size.width - 20 - 16) / 5;
    for (int i = 0; i < 5; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(10 + i * (bw + 4), 6, bw, 32);
        b.tag = 400 + i;
        [b setTitle:[bs objectAtIndex:i] forState:UIControlStateNormal];
        b.titleLabel.font = [FYTheme fontCaption];
        [b addTarget:self action:sels[i] forControlEvents:UIControlEventTouchUpInside];
        [bar addSubview:b];
    }
    self.tableView.tableHeaderView = bar;
    [self rebuild];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [FYTopBarView installOn:self]; [self rebuild]; }
- (void)tapOrder:(UIButton *)b
{
    _desc = (b.tag == 401);
    [self rebuild];
}
- (void)tapFilter:(UIButton *)b
{
    _filter = [[b titleForState:UIControlStateNormal] copy];
    [self rebuild];
}
- (void)rebuild
{
    NSMutableArray *arr = [NSMutableArray array];
    for (NSInteger i = 0; i < (NSInteger)_chs.count; i++) {
        NSDictionary *ch = [_chs objectAtIndex:i];
        BOOL read = i < _cur;
        if ([_filter isEqualToString:@"已读"] && !read) continue;
        if ([_filter isEqualToString:@"未读"] && read) continue;
        [arr addObject:[NSNumber numberWithInteger:i]];
    }
    if (_desc) {
        NSMutableArray *rev = [NSMutableArray arrayWithCapacity:arr.count];
        for (NSInteger i = (NSInteger)arr.count - 1; i >= 0; i--) [rev addObject:[arr objectAtIndex:i]];
        arr = rev;
    }
    [_shown release]; _shown = [arr copy];
    [self.tableView reloadData];
    [self refreshButtons];
}
- (void)refreshButtons
{
    for (int i = 0; i < 5; i++) {
        UIButton *b = (UIButton *)[self.tableView.tableHeaderView viewWithTag:400 + i];
        BOOL on = (i == 0 && !_desc) || (i == 1 && _desc) || (i >= 2 && [_filter isEqualToString:[b titleForState:UIControlStateNormal]]);
        b.backgroundColor = on ? [FYTheme accent] : [FYTheme canvas];
        [b setTitleColor:(on ? [UIColor whiteColor] : [FYTheme ink]) forState:UIControlStateNormal];
    }
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)_shown.count; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"fycppanel";
    FYBaseCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    NSInteger real = [[_shown objectAtIndex:ip.row] integerValue];
    NSDictionary *ch = [_chs objectAtIndex:real];
    [c fySetTitle:[NSString stringWithFormat:@"%ld. %@", (long)(real + 1), FYExtraStr([ch objectForKey:@"title"], @"正文")]
         subtitle:(real == _cur ? @"当前阅读" : @"") accessory:(real == _cur)];
    if (real == _cur) [c fySetTitleFont:[FYTheme fontBody] color:[FYTheme accent]];
    else [c fySetTitleFont:[FYTheme fontBody] color:[FYTheme ink]];
    c.backgroundColor = [FYTheme surface];
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    NSInteger real = [[_shown objectAtIndex:ip.row] integerValue];
    if ([_del respondsToSelector:@selector(chapterPanelDidPick:)]) [_del chapterPanelDidPick:real];
    [self.navigationController popViewControllerAnimated:YES];
}
- (void)dealloc { [_chs release]; [_shown release]; [_filter release]; _del = nil; [super dealloc]; }
@end

#pragma mark - 读书笔记（掌阅 readNoteCell / fqapp reader_ideas_sheet）

@interface FYNotesVC () { NSString *_bid; NSMutableArray *_notes; }
@end
@implementation FYNotesVC
- (id)initWithBookId:(NSString *)bid chapterTitle:(NSString *)title
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        self.title = @"读书笔记";
        _bid = [bid copy];
        NSArray *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:@"fy_notes_v1"];
        _notes = saved ? [[NSMutableArray alloc] initWithArray:saved] : [[NSMutableArray alloc] init];
    }
    return self;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    FYExtraStyle(self);
    UIButton *add = [UIButton buttonWithType:UIButtonTypeCustom];
    add.frame = CGRectMake(self.view.bounds.size.width - 64, 0, 64, 44);
    [add setTitle:@"+ 笔记" forState:UIControlStateNormal];
    [add setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
    add.titleLabel.font = [FYTheme fontSub];
    [add addTarget:self action:@selector(addNote) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:add];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [FYTopBarView installOn:self]; [self.tableView reloadData]; }
- (void)saveNotes { [[NSUserDefaults standardUserDefaults] setObject:_notes forKey:@"fy_notes_v1"]; }
- (void)addNote
{
    FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"新增笔记" message:@"记录这一段想法"
        delegate:self cancelButtonTitle:@"取消" otherButtonTitles:@"保存", nil];
    a.alertViewStyle = 1; a.tag = 71; [a show]; [a release];
}
- (void)alertView:(UIAlertView *)a clickedButtonAtIndex:(NSInteger)b
{
    if (a.tag == 71 && b == 1) {
        NSString *text = [[(FYAlertView *)a textFieldAtIndex:0] text];
        text = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (text.length) {
            [_notes insertObject:@{@"text": text, @"book": _bid ?: @"", @"date": [[NSDate date] description]} atIndex:0];
            [self saveNotes]; [self.tableView reloadData];
        }
    }
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)_notes.count; }
- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip
{
    NSString *t = FYExtraStr([[self->_notes objectAtIndex:ip.row] objectForKey:@"text"], @"");
    return MAX(52, [t sizeWithFont:[FYTheme fontBody]
                 constrainedToSize:CGSizeMake(tv.bounds.size.width - 24, 160)
                     lineBreakMode:NSLineBreakByWordWrapping].height + 26);
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"fynotecell";
    FYBaseCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    NSDictionary *d = [_notes objectAtIndex:ip.row];
    [c fySetTitle:FYExtraStr([d objectForKey:@"text"], @"") subtitle:FYExtraStr([d objectForKey:@"date"], @"") accessory:NO];
    [c fyTitleLabel].numberOfLines = 0;
    [c fySetTitleFont:[FYTheme fontBody] color:[FYTheme ink]];
    c.backgroundColor = [FYTheme surface];
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    NSDictionary *d = [_notes objectAtIndex:ip.row];
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:FYExtraStr([d objectForKey:@"text"], @"笔记")
        delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
        otherButtonTitles:@"复制笔记", @"删除笔记", nil];
    s.tag = 80 + ip.row; [s showInView:self.view]; [s release];
}
- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)b
{
    NSInteger row = s.tag - 80;
    if (row < 0 || row >= (NSInteger)_notes.count) return;
    if (b == 0) [[UIPasteboard generalPasteboard] setString:FYExtraStr([[_notes objectAtIndex:row] objectForKey:@"text"], @"")];
    else if (b == 1) { [_notes removeObjectAtIndex:row]; [self saveNotes]; [self.tableView reloadData]; }
}
- (void)dealloc { [_bid release]; [_notes release]; [super dealloc]; }
@end
