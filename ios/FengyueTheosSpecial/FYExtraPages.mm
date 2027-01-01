#import "FYExtraPages.h"
#import "FYTheme.h"
#import "FYDialog.h"
#import "FYTopBarView.h"
#import "FYOfflineStore.h"
#import "FYNetwork.h"
#import "FYAudioManager.h"
#import "FYViewControllers.h"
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

#pragma mark - 提示词管理（fqapp ai_prompt_candidate_page / ai_prompt_editor_page）

@interface FYAIPromptVC () { NSMutableArray *_prompts; }
@end
@implementation FYAIPromptVC
- (id)init
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        self.title = @"提示词";
        NSArray *def = [NSArray arrayWithObjects:
                        @"请保留原意与全部情节，修正错别字与标点，优化段落与对话排版，只输出整理后的正文，不要解释。",
                        @"请用 3 到 5 句话总结本章主要情节、冲突与关键信息，语言简洁。",
                        @"请在不改变剧情与人物设定的前提下，适当丰富环境、动作与心理描写，只输出改写后的正文。",
                        @"请梳理本章出场人物及其关系，按人物列出简明条目。", nil];
        NSArray *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:@"fy_ai_prompts_v1"];
        _prompts = [[NSMutableArray alloc] initWithArray:(saved.count == def.count ? saved : def)];
    }
    return self;
}
- (void)viewDidLoad { [super viewDidLoad]; FYExtraStyle(self); }
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [FYTopBarView installOn:self]; [self.tableView reloadData]; }
- (void)save { [[NSUserDefaults standardUserDefaults] setObject:_prompts forKey:@"fy_ai_prompts_v1"]; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)_prompts.count; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"fyptcell";
    FYBaseCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    NSArray *names = [NSArray arrayWithObjects:@"精排润色", @"章节总结", @"扩写细节", @"人物关系", nil];
    [c fySetTitle:[names objectAtIndex:MIN(ip.row, names.count - 1)]
         subtitle:FYExtraStr([_prompts objectAtIndex:ip.row], @"") accessory:YES];
    c.backgroundColor = [FYTheme surface];
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"编辑提示词" message:nil
        delegate:self cancelButtonTitle:@"取消" otherButtonTitles:@"保存", nil];
    a.alertViewStyle = 1; a.tag = 90 + ip.row;
    [(FYAlertView *)a textFieldAtIndex:0].text = FYExtraStr([_prompts objectAtIndex:ip.row], @"");
    [a show]; [a release];
}
- (void)alertView:(UIAlertView *)a clickedButtonAtIndex:(NSInteger)b
{
    if (b != 1 || a.tag < 90) return;
    NSInteger row = a.tag - 90;
    if (row >= (NSInteger)_prompts.count) return;
    NSString *t = [[(FYAlertView *)a textFieldAtIndex:0] text];
    if (t.length) { [_prompts replaceObjectAtIndex:row withObject:t]; [self save]; [self.tableView reloadData]; }
}
- (void)dealloc { [_prompts release]; [super dealloc]; }
@end

#pragma mark - 数据管理（fqapp library_backup_page / settings_archive_page / fanqie_history_import_page）

@implementation FYDataManageVC
- (id)init
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) self.title = @"数据管理";
    return self;
}
- (void)viewDidLoad { [super viewDidLoad]; FYExtraStyle(self); }
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [FYTopBarView installOn:self]; [self.tableView reloadData]; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return 5; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"fydatacell";
    FYBaseCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    NSString *t = @"", *sub = @"";
    if (ip.row == 0) { t = @"导出备份"; sub = @"书架 / 阅读进度 / 分组 → 剪贴板"; }
    else if (ip.row == 1) { t = @"导入备份"; sub = @"从剪贴板恢复书架与进度"; }
    else if (ip.row == 2) { t = @"导入书籍 ID"; sub = @"从剪贴板批量导入书号到书架"; }
    else if (ip.row == 3) {
        t = @"本地数据";
        sub = [NSString stringWithFormat:@"书架 %lu 本 · 历史 %lu 条 · 离线 %lu 本",
               (unsigned long)[FYOfflineStore favorites].count,
               (unsigned long)[FYOfflineStore history].count,
               (unsigned long)[FYOfflineStore offlineBookIds].count];
    } else { t = @"清除落地缓存"; sub = @"重新通过 307 获取服务地址"; }
    [c fySetTitle:t subtitle:sub accessory:(ip.row < 3 || ip.row == 4)];
    c.backgroundColor = [FYTheme surface];
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    if (ip.row == 0) {
        NSDictionary *bak = @{@"favs": [FYOfflineStore favoritesForCloud],
                              @"progress": [FYOfflineStore allProgressForSync],
                              @"history": [FYOfflineStore history]};
        NSData *d = [NSJSONSerialization dataWithJSONObject:bak options:0 error:nil];
        NSString *s = d ? [[[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] autorelease] : @"{}";
        [[UIPasteboard generalPasteboard] setString:s];
        [FYToast showInView:self.view text:@"备份已复制到剪贴板"];
    } else if (ip.row == 1) {
        FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"导入备份" message:@"从剪贴板读取备份 JSON"
            delegate:self cancelButtonTitle:@"取消" otherButtonTitles:@"导入", nil];
        a.tag = 95; [a show]; [a release];
    } else if (ip.row == 2) {
        FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"导入书籍 ID" message:@"每行或逗号分隔一个或多个书号"
            delegate:self cancelButtonTitle:@"取消" otherButtonTitles:@"导入", nil];
        a.alertViewStyle = 1; a.tag = 96; [a show]; [a release];
    } else if (ip.row == 4) {
        [FYNetwork clearRedirectCache];
        [FYToast showInView:self.view text:@"落地缓存已清除"];
    }
}
- (void)alertView:(UIAlertView *)a clickedButtonAtIndex:(NSInteger)b
{
    if (b != 1) return;
    if (a.tag == 95) {
        NSString *raw = [UIPasteboard generalPasteboard].string ?: @"";
        NSData *d = [raw dataUsingEncoding:NSUTF8StringEncoding];
        id j = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
        if ([j isKindOfClass:[NSDictionary class]]) {
            [FYOfflineStore mergeCloudShelf:[j objectForKey:@"favs"]];
            [FYToast showInView:self.view text:@"备份已恢复"];
        } else {
            [FYToast showInView:self.view text:@"剪贴板中没有有效备份"];
        }
        [self.tableView reloadData];
    } else if (a.tag == 96) {
        NSString *raw = [[(FYAlertView *)a textFieldAtIndex:0] text] ?: @"";
        NSCharacterSet *sep = [NSCharacterSet characterSetWithCharactersInString:@",\n，、 ;；"];
        NSInteger n = 0;
        for (NSString *part in [raw componentsSeparatedByCharactersInSet:sep]) {
            NSString *bid = [part stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (bid.length >= 6) { [FYOfflineStore addFavorite:bid name:@"导入书籍"]; n++; }
        }
        [FYToast showInView:self.view text:[NSString stringWithFormat:@"已导入 %ld 本书", (long)n]];
        [self.tableView reloadData];
    }
}
- (void)dealloc { [super dealloc]; }
@end

#pragma mark - 段评浮层（fqapp reader_paragraph_menu / 段评）

@interface FYParaCommentsVC () <UIAlertViewDelegate>
{
    NSString *_bid;
    NSString *_iid;
    NSInteger _paraNo;
    NSString *_paraText;
    NSMutableArray *_comments;
}
@end
@implementation FYParaCommentsVC
- (id)initWithBookId:(NSString *)bid chapterId:(NSString *)iid
         paragraphNo:(NSInteger)paraNo text:(NSString *)text
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _bid = [bid copy]; _iid = [iid copy];
        _paraNo = MAX(1, paraNo);
        _paraText = [text copy];
        self.title = [NSString stringWithFormat:@"第%ld段 · 段评", (long)_paraNo];
        [self loadComments];
    }
    return self;
}
- (NSString *)key { return [NSString stringWithFormat:@"fy_parac_%@_%@_%ld", _bid ?: @"0", _iid ?: @"0", (long)_paraNo]; }
- (void)loadComments
{
    NSArray *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:[self key]];
    [_comments release];
    _comments = saved ? [[NSMutableArray alloc] initWithArray:saved] : [[NSMutableArray alloc] init];
}
- (void)saveComments { [[NSUserDefaults standardUserDefaults] setObject:_comments forKey:[self key]]; }
- (void)viewDidLoad
{
    [super viewDidLoad];
    FYExtraStyle(self);
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(fyImageLoaded:)
                                                 name:FYImageLoadedNotification object:nil];
    UIView *head = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 78)] autorelease];
    head.backgroundColor = [FYTheme surface];
    UILabel *quote = [[[UILabel alloc] initWithFrame:CGRectMake(12, 8, self.view.bounds.size.width - 24, 40)] autorelease];
    quote.text = _paraText.length ? _paraText : @"（本段内容）";
    quote.font = [FYTheme fontSub];
    quote.textColor = [FYTheme inkSub];
    quote.backgroundColor = [UIColor clearColor];
    quote.numberOfLines = 2;
    quote.lineBreakMode = NSLineBreakByTruncatingTail;
    [head addSubview:quote];
    UIButton *add = [UIButton buttonWithType:UIButtonTypeCustom];
    add.frame = CGRectMake(12, 48, self.view.bounds.size.width - 24, 26);
    add.backgroundColor = [FYTheme accent];
    add.layer.cornerRadius = 6;
    [add setTitle:@"+ 发表段评" forState:UIControlStateNormal];
    [add setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    add.titleLabel.font = [FYTheme fontCaption];
    [add addTarget:self action:@selector(addComment) forControlEvents:UIControlEventTouchUpInside];
    [head addSubview:add];
    self.tableView.tableHeaderView = head;
}
- (void)viewWillAppear:(BOOL)a
{
    [super viewWillAppear:a];
    [FYTopBarView installOn:self];
    [self loadComments];
    [self.tableView reloadData];
    FYParaCommentsVC *me = self;
    [FYNetwork paraComments:_bid iid:_iid para:_paraNo success:^(NSArray *cs) {
        if (!cs.count) return;
        NSMutableArray *all = [NSMutableArray array];
        for (NSDictionary *c in cs) {
            NSString *t = FYExtraStr([c objectForKey:@"text"], @"");
            NSArray *imgs = [c objectForKey:@"images"];
            if (!t.length && !imgs.count) continue;
            [all addObject:@{@"text": t,
                             @"user": FYExtraStr([c objectForKey:@"user"], @"读者"),
                             @"date": @"",
                             @"images": (imgs ?: @[])}];
        }
        [me->_comments release]; me->_comments = [all retain];
        [me.tableView reloadData];
    } failure:^(NSError *e) {}];
    [FYNetwork paragraphCommentCounts:_iid success:^(NSDictionary *counts) {
        NSInteger n = [[counts objectForKey:[NSString stringWithFormat:@"%ld", (long)_paraNo]] integerValue];
        if (n > 0) me.title = [NSString stringWithFormat:@"第%ld段 · 段评(%ld)", (long)_paraNo, (long)n];
    }];
}
- (void)addComment
{
    FYAlertView *a = [[FYAlertView alloc] initWithTitle:[NSString stringWithFormat:@"第%ld段 · 段评", (long)_paraNo]
        message:@"写下你的想法" delegate:self cancelButtonTitle:@"取消" otherButtonTitles:@"发表", nil];
    a.alertViewStyle = 1; a.tag = 97; [a show]; [a release];
}
- (void)alertView:(UIAlertView *)a clickedButtonAtIndex:(NSInteger)b
{
    if (a.tag != 97 || b != 1) return;
    NSString *t = [[(FYAlertView *)a textFieldAtIndex:0] text];
    t = [t stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!t.length) return;
    FYParaCommentsVC *me = self;
    [FYNetwork sendParaComment:_bid iid:_iid para:_paraNo text:t success:^{
        [me loadComments];
        [me.tableView reloadData];
    } failure:^(NSError *e) {
        [me->_comments insertObject:@{@"text": t,
                                      @"user": [FYOfflineStore userName].length ? [FYOfflineStore userName] : @"我",
                                      @"date": [[NSDate date] description], @"images": @[]} atIndex:0];
        [me saveComments]; [me.tableView reloadData];
    }];
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)_comments.count; }
- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip
{
    NSDictionary *d = [_comments objectAtIndex:ip.row];
    NSString *t = FYExtraStr([d objectForKey:@"text"], @"");
    CGFloat h = MAX(52, [t sizeWithFont:[FYTheme fontBody] constrainedToSize:CGSizeMake(tv.bounds.size.width - 24, 160)
                        lineBreakMode:NSLineBreakByWordWrapping].height + 28);
    if ([[d objectForKey:@"images"] count]) h += 76;
    return h;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"fyparacell";
    FYBaseCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    NSDictionary *d = [_comments objectAtIndex:ip.row];
    [c fySetTitle:FYExtraStr([d objectForKey:@"text"], @"")
         subtitle:[NSString stringWithFormat:@"%@ · %@", FYExtraStr([d objectForKey:@"user"], @"我"), FYExtraStr([d objectForKey:@"date"], @"")]
         accessory:NO];
    [c fyTitleLabel].numberOfLines = 0;
    c.backgroundColor = [FYTheme surface];
    NSArray *imgs = [d objectForKey:@"images"];
    CGFloat y = [c fyTitleLabel].frame.origin.y + [c fyTitleLabel].frame.size.height + 2;
    for (NSUInteger k = 0; k < MIN((NSUInteger)3, imgs.count); k++) {
        NSString *u = [imgs objectAtIndex:k];
        if (![FYImageStore isImageURL:u]) continue;
        UIImageView *iv = [[[UIImageView alloc] initWithFrame:CGRectMake(12 + k * 78, y, 70, 70)] autorelease];
        iv.contentMode = UIViewContentModeScaleAspectFill;
        iv.clipsToBounds = YES;
        iv.backgroundColor = [FYTheme surface];
        iv.tag = 400 + k;
        iv.userInteractionEnabled = YES;
        UITapGestureRecognizer *g = [[[UITapGestureRecognizer alloc] initWithTarget:self
                                      action:@selector(openCommentImage:)] autorelease];
        [iv addGestureRecognizer:g];
        UIImage *im = [FYImageStore imageForURL:u];
        if (im) iv.image = im;
        [c.contentView addSubview:iv];
    }
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    NSDictionary *d = [_comments objectAtIndex:ip.row];
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:FYExtraStr([d objectForKey:@"text"], @"")
        delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
        otherButtonTitles:@"复制", @"删除", nil];
    s.tag = 99 + ip.row; [s showInView:self.view]; [s release];
}
- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)b
{
    NSInteger row = s.tag - 99;
    if (row < 0 || row >= (NSInteger)_comments.count) return;
    if (b == 0) [[UIPasteboard generalPasteboard] setString:FYExtraStr([[_comments objectAtIndex:row] objectForKey:@"text"], @"")];
    else if (b == 1) { [_comments removeObjectAtIndex:row]; [self saveComments]; [self.tableView reloadData]; }
}
- (void)openCommentImage:(UITapGestureRecognizer *)g
{
    UIView *v = g.view;
    UITableViewCell *cell = (UITableViewCell *)[v superview];
    while (cell && ![cell isKindOfClass:[UITableViewCell class]]) cell = (UITableViewCell *)[cell superview];
    NSIndexPath *ip = [self.tableView indexPathForCell:cell];
    if (!ip || ip.row >= (NSInteger)_comments.count) return;
    NSArray *imgs = [[_comments objectAtIndex:ip.row] objectForKey:@"images"];
    NSUInteger k = v.tag - 400;
    if (k >= imgs.count) return;
    NSString *u = [imgs objectAtIndex:k];
    UIImage *img = [FYImageStore imageForURL:u];
    if (img) [FYImageStore show:img title:@"轻触关闭" inView:self.view];
}
- (void)fyImageLoaded:(NSNotification *)n { [self.tableView reloadData]; }
- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_bid release]; [_iid release]; [_paraText release]; [_comments release]; [super dealloc];
}
@end

#pragma mark - 短剧系列详情（fqapp series_detail_page.dart）

@interface FYSeriesDetailVC ()
{
    NSString *_sid, *_title, *_cover;
    NSArray *_eps;
    NSInteger _cur;
    BOOL _fav;
}
@end
@implementation FYSeriesDetailVC
- (id)initWithSeriesId:(NSString *)sid title:(NSString *)title cover:(NSString *)cover
              episodes:(NSArray *)eps current:(NSInteger)idx
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _sid = [sid copy]; _title = [title copy]; _cover = [cover copy];
        _eps = [eps copy]; _cur = idx;
        self.title = @"短剧详情";
        NSArray *favs = [[NSUserDefaults standardUserDefaults] arrayForKey:@"fy_drama_fav_v1"];
        for (NSDictionary *f in favs) {
            if ([[f objectForKey:@"sid"] isEqual:_sid]) { _fav = YES; break; }
        }
    }
    return self;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    FYExtraStyle(self);
    CGFloat vw = self.view.bounds.size.width;
    UIView *hd = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, vw, 178)] autorelease];
    hd.backgroundColor = [FYTheme surface];
    UIImageView *cv = [[[UIImageView alloc] initWithFrame:CGRectMake(12, 12, 88, 122)] autorelease];
    cv.image = [FYTheme coverImageForName:_title ?: @"剧" index:0 size:CGSizeMake(88, 122)];
    cv.layer.cornerRadius = 8;
    cv.clipsToBounds = YES;
    [hd addSubview:cv];
    UILabel *tl = [[[UILabel alloc] initWithFrame:CGRectMake(112, 12, vw - 124, 44)] autorelease];
    tl.text = _title.length ? _title : @"短剧";
    tl.font = [UIFont boldSystemFontOfSize:17];
    tl.textColor = [FYTheme ink];
    tl.backgroundColor = [UIColor clearColor];
    tl.numberOfLines = 2;
    tl.lineBreakMode = NSLineBreakByTruncatingTail;
    [hd addSubview:tl];
    UILabel *ml = [[[UILabel alloc] initWithFrame:CGRectMake(112, 60, vw - 124, 18)] autorelease];
    ml.text = [NSString stringWithFormat:@"共 %lu 集 · %@", (unsigned long)_eps.count, _fav ? @"已收藏" : @"未收藏"];
    ml.font = [FYTheme fontCaption];
    ml.textColor = [FYTheme inkSub];
    ml.backgroundColor = [UIColor clearColor];
    [hd addSubview:ml];
    UIButton *playB = [UIButton buttonWithType:UIButtonTypeCustom];
    playB.frame = CGRectMake(112, 86, (vw - 128) / 2, 32);
    playB.backgroundColor = [FYTheme accent];
    playB.layer.cornerRadius = 8;
    [playB setTitle:@"立即播放" forState:UIControlStateNormal];
    [playB setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    playB.titleLabel.font = [FYTheme fontBody];
    [playB addTarget:self action:@selector(playCurrent) forControlEvents:UIControlEventTouchUpInside];
    [hd addSubview:playB];
    UIButton *favB = [UIButton buttonWithType:UIButtonTypeCustom];
    favB.frame = CGRectMake(116 + (vw - 128) / 2, 86, (vw - 128) / 2, 32);
    favB.backgroundColor = [FYTheme surface];
    favB.layer.cornerRadius = 8;
    favB.layer.borderWidth = 1;
    favB.layer.borderColor = [[FYTheme line] CGColor];
    [favB setTitle:(_fav ? @"已收藏" : @"+ 收藏") forState:UIControlStateNormal];
    [favB setTitleColor:[FYTheme ink] forState:UIControlStateNormal];
    favB.titleLabel.font = [FYTheme fontBody];
    [favB addTarget:self action:@selector(toggleFav:) forControlEvents:UIControlEventTouchUpInside];
    [hd addSubview:favB];
    UIView *ln = [[[UIView alloc] initWithFrame:CGRectMake(0, 177, vw, 1)] autorelease];
    ln.backgroundColor = [FYTheme line];
    [hd addSubview:ln];
    self.tableView.tableHeaderView = hd;
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [FYTopBarView installOn:self]; }
- (void)playCurrent { [self pickEpisode:_cur]; }
- (void)pickEpisode:(NSInteger)i
{
    if (i < 0 || i >= (NSInteger)_eps.count) return;
    [[NSNotificationCenter defaultCenter] postNotificationName:@"FYDramaSelectEpisode"
                                                    object:nil userInfo:[NSDictionary dictionaryWithObject:
                                                                        [NSNumber numberWithInteger:i] forKey:@"index"]];
    [self.navigationController popViewControllerAnimated:YES];
}
- (void)toggleFav:(UIButton *)b
{
    _fav = !_fav;
    NSMutableArray *favs = [NSMutableArray arrayWithArray:[[NSUserDefaults standardUserDefaults] arrayForKey:@"fy_drama_fav_v1"] ?: @[]];
    NSMutableArray *keep = [NSMutableArray array];
    for (NSDictionary *f in favs) if (![[f objectForKey:@"sid"] isEqual:_sid]) [keep addObject:f];
    if (_fav) [keep addObject:[NSDictionary dictionaryWithObjectsAndKeys:_sid ?: @"", @"sid", _title ?: @"", @"title", nil]];
    [[NSUserDefaults standardUserDefaults] setObject:keep forKey:@"fy_drama_fav_v1"];
    [b setTitle:(_fav ? @"已收藏" : @"+ 收藏") forState:UIControlStateNormal];
    [self.tableView reloadData];
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return 3; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s
{
    return @"选集 · 简介 · 原著";
}
- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip
{
    if (ip.row == 0) {
        NSInteger cols = 5, rows = (_eps.count + cols - 1) / cols;
        return 14 + rows * 40;
    }
    if (ip.row == 1) {
        NSString *ab = [[NSUserDefaults standardUserDefaults] stringForKey:[NSString stringWithFormat:@"fy_drama_desc_%@", _sid ?: @""]] ?: @"短剧简介暂未加载，可在播放页查看当前剧集信息。";
        return MAX(60, [ab sizeWithFont:[FYTheme fontSub] constrainedToSize:CGSizeMake(tv.bounds.size.width - 28, 300)
                          lineBreakMode:NSLineBreakByWordWrapping].height + 24);
    }
    return 50;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"fyseriedetail";
    FYBaseCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    if (ip.row == 0) {
        CGFloat vw = tv.bounds.size.width;
        NSInteger cols = 5;
        CGFloat gap = 8, margin = 12;
        CGFloat bw = (vw - margin * 2 - gap * (cols - 1)) / cols;
        for (UIView *v in [c.contentView.subviews copy]) [v removeFromSuperview];
        for (int i = 0; i < (int)_eps.count; i++) {
            NSInteger row = i / cols, col = i % cols;
            UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
            b.frame = CGRectMake(margin + col * (bw + gap), 8 + row * 40, bw, 32);
            b.backgroundColor = (i == _cur) ? [FYTheme accent] : [FYTheme canvas];
            b.layer.cornerRadius = 6;
            b.layer.borderWidth = 1;
            b.layer.borderColor = [[FYTheme line] CGColor];
            b.tag = 500 + i;
            [b setTitle:[NSString stringWithFormat:@"%d", i + 1] forState:UIControlStateNormal];
            [b setTitleColor:(i == _cur ? [UIColor whiteColor] : [FYTheme ink]) forState:UIControlStateNormal];
            b.titleLabel.font = [FYTheme fontSub];
            [b addTarget:self action:@selector(tapEp:) forControlEvents:UIControlEventTouchUpInside];
            [c.contentView addSubview:b];
        }
        c.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (ip.row == 1) {
        NSString *ab = [[NSUserDefaults standardUserDefaults] stringForKey:[NSString stringWithFormat:@"fy_drama_desc_%@", _sid ?: @""]] ?: @"短剧简介暂未加载，可在播放页查看当前剧集信息。";
        [c fySetTitle:ab subtitle:nil accessory:NO];
        [c fyTitleLabel].numberOfLines = 0;
        [c fySetTitleFont:[FYTheme fontSub] color:[FYTheme inkSub]];
    } else {
        [c fySetTitle:@"查看原著小说" subtitle:@"按剧名搜索原著并打开详情" accessory:YES];
    }
    c.backgroundColor = [FYTheme surface];
    return c;
}
- (void)tapEp:(UIButton *)b { [self pickEpisode:b.tag - 500]; }
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    if (ip.row != 2) return;
    [FYNetwork search:_title ?: @"" success:^(NSArray *books) {
        if (!books.count) { [FYToast showInView:self.view text:@"未找到原著小说"]; return; }
        NSDictionary *b = [books objectAtIndex:0];
        FYBookDetailVC *d = [[FYBookDetailVC alloc] initWithBookId:
                             [NSString stringWithFormat:@"%@", [b objectForKey:@"book_id"] ?: @""]
                                                            name:FYExtraStr([b objectForKey:@"book_name"], @"")
                                                            info:b];
        [self.navigationController pushViewController:d animated:YES];
        [d release];
    } failure:^(NSError *e) { [FYToast showInView:self.view text:@"搜索失败"]; }];
}
- (void)dealloc { [_sid release]; [_title release]; [_cover release]; [_eps release]; [super dealloc]; }
@end

#pragma mark - 听书同步字幕独立页（fqapp audio_subtitle_lines.dart）

@interface FYSubtitleVC () <UIActionSheetDelegate>
{
    NSString *_bid, *_ct, *_intro;
    NSArray *_lines;
    NSInteger _fontIdx;
    BOOL _follow;
    NSTimer *_timer;
}
@end
@implementation FYSubtitleVC
- (id)initWithBookId:(NSString *)bid chapterTitle:(NSString *)ct intro:(NSString *)intro
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _bid = [bid copy]; _ct = [ct copy]; _intro = [intro copy];
        self.title = @"同步字幕";
        _follow = [[NSUserDefaults standardUserDefaults] boolForKey:@"fy_sub_follow"];
        _fontIdx = [[NSUserDefaults standardUserDefaults] integerForKey:@"fy_sub_font"];
        NSMutableArray *ls = [NSMutableArray array];
        for (NSString *raw in [_intro componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
            NSString *s = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            if (s.length) [ls addObject:s];
        }
        if (!ls.count) [ls addObject:@"暂无字幕内容，可在听书页查看当前章节"];
        _lines = [ls copy];
    }
    return self;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    FYExtraStyle(self);
    CGFloat vw = self.view.bounds.size.width;
    UIView *hd = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, vw, 66)] autorelease];
    hd.backgroundColor = [FYTheme surface];
    UIButton *fontB = [UIButton buttonWithType:UIButtonTypeCustom];
    fontB.frame = CGRectMake(12, 10, 96, 30);
    fontB.backgroundColor = [FYTheme canvas];
    fontB.layer.cornerRadius = 8;
    [fontB setTitle:[NSString stringWithFormat:@"字号 %ld ›", (long)_fontIdx] forState:UIControlStateNormal];
    [fontB setTitleColor:[FYTheme ink] forState:UIControlStateNormal];
    fontB.titleLabel.font = [FYTheme fontSub];
    fontB.tag = 1;
    [fontB addTarget:self action:@selector(tool:) forControlEvents:UIControlEventTouchUpInside];
    [hd addSubview:fontB];
    UIButton *followB = [UIButton buttonWithType:UIButtonTypeCustom];
    followB.frame = CGRectMake(116, 10, 116, 30);
    followB.backgroundColor = [FYTheme canvas];
    followB.layer.cornerRadius = 8;
    [followB setTitle:(_follow ? @"自动跟随：开" : @"自动跟随：关") forState:UIControlStateNormal];
    [followB setTitleColor:[FYTheme ink] forState:UIControlStateNormal];
    followB.titleLabel.font = [FYTheme fontSub];
    followB.tag = 2;
    [followB addTarget:self action:@selector(tool:) forControlEvents:UIControlEventTouchUpInside];
    [hd addSubview:followB];
    UILabel *hint = [[[UILabel alloc] initWithFrame:CGRectMake(12, 44, vw - 24, 16)] autorelease];
    hint.text = @"字幕为本地估算，点任一句可跳转对应进度";
    hint.font = [FYTheme fontCaption];
    hint.textColor = [FYTheme inkSub];
    hint.backgroundColor = [UIColor clearColor];
    [hd addSubview:hint];
    self.tableView.tableHeaderView = hd;
    _timer = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(followTick) userInfo:nil repeats:YES];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [FYTopBarView installOn:self]; }
- (void)tool:(UIButton *)b
{
    if (b.tag == 1) {
        FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"字幕字号" delegate:self
            cancelButtonTitle:@"取消" destructiveButtonTitle:nil
            otherButtonTitles:@"小", @"中", @"大", @"特大", nil];
        s.tag = 20; [s showInView:self.view]; [s release];
    } else {
        _follow = !_follow;
        [[NSUserDefaults standardUserDefaults] setBool:_follow forKey:@"fy_sub_follow"];
        [b setTitle:(_follow ? @"自动跟随：开" : @"自动跟随：关") forState:UIControlStateNormal];
    }
}
- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)b
{
    if (s.tag == 20 && b < 4) {
        _fontIdx = b;
        [[NSUserDefaults standardUserDefaults] setInteger:_fontIdx forKey:@"fy_sub_font"];
        UIButton *fb = (UIButton *)[self.view viewWithTag:1];
        [fb setTitle:[NSString stringWithFormat:@"字号 %ld ›", (long)_fontIdx] forState:UIControlStateNormal];
        [self.tableView reloadData];
    }
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)_lines.count; }
- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip
{
    CGFloat fs = 14 + _fontIdx * 2;
    NSString *t = [_lines objectAtIndex:ip.row];
    return MAX(44, [t sizeWithFont:[UIFont systemFontOfSize:fs]
                  constrainedToSize:CGSizeMake(tv.bounds.size.width - 28, 300)
                      lineBreakMode:NSLineBreakByWordWrapping].height + 18);
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"fysubcell";
    FYBaseCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    CGFloat fs = 14 + _fontIdx * 2;
    [c fySetTitle:[_lines objectAtIndex:ip.row] subtitle:nil accessory:NO];
    [c fyTitleLabel].numberOfLines = 0;
    [c fySetTitleFont:[UIFont systemFontOfSize:fs] color:[FYTheme ink]];
    c.backgroundColor = [FYTheme surface];
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    if (!_lines.count) return;
    [[FYAudioManager shared] setProgress:(float)ip.row / (float)_lines.count];
    [FYToast showInView:self.view text:[NSString stringWithFormat:@"已跳转至第 %ld 句", (long)(ip.row + 1)]];
}
- (void)followTick
{
    if (!_follow) return;
    FYAudioManager *m = [FYAudioManager shared];
    Float64 d = [m duration], c = [m currentTime];
    if (d <= 0 || !m.active) return;
    NSInteger row = MIN((NSInteger)_lines.count - 1, (NSInteger)(c / d * _lines.count));
    NSIndexPath *ip = [NSIndexPath indexPathForRow:row inSection:0];
    if (row >= 0 && [self.tableView numberOfRowsInSection:0] > row) {
        [self.tableView scrollToRowAtIndexPath:ip atScrollPosition:UITableViewScrollPositionMiddle animated:NO];
    }
}
- (void)dealloc { [_timer invalidate]; [_bid release]; [_ct release]; [_intro release]; [_lines release]; [super dealloc]; }
@end
