#import "FXChatsVC.h"
#import <QuartzCore/QuartzCore.h>
#import "FXGroupVC.h"
#import "FXGroupManageVC.h"
#import "FXQQFriendVC.h"
#import "FXChatVC.h"
#import "FXAddFriendVC.h"
#import "FXNetwork.h"
#import "FXStore.h"
#import "FXCache.h"
#import "FYTheme.h"
#import "FYIconView.h"

@implementation FXChatsVC
{
    NSArray *_rows;
    NSTimer *_timer;
}
- (id)init
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) self.title = @"消息";
    return self;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [FYTheme canvas];
    self.tableView.backgroundColor = [FYTheme canvas];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.rowHeight = 66;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(rebuildRows)
                                                 name:FX_DATA_CHANGED object:nil];
    _timer = [NSTimer scheduledTimerWithTimeInterval:5 target:self selector:@selector(refresh)
                                            userInfo:nil repeats:YES];
    [self refresh];
}
- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self refresh];
}
- (NSString *)topRightTitle { return @"+"; }
- (void)topRightAction
{
    FXAddFriendVC *vc = [[[FXAddFriendVC alloc] init] autorelease];
    [self.navigationController pushViewController:vc animated:YES];
}
- (void)refresh
{
    NSString *qq = [FXStore qq];
    if (!qq.length) return;
    [FXNetwork pull:qq since:[FXCache shared].lastId completion:^(NSArray *msgs, NSError *err) {
        if (msgs.count) [[FXCache shared] addMessages:msgs];
    }];
    [FXNetwork contacts:qq completion:^(NSArray *items, NSError *err) {
        if (!err) [[FXCache shared] setContacts:items];
    }];
}
- (void)rebuildRows
{
    NSString *me = [FXStore qq];
    NSMutableDictionary *byPeer = [NSMutableDictionary dictionary];
    for (NSDictionary *ct in [FXCache shared].contacts) {
        NSString *peer = [ct objectForKey:@"peer_qq"] ?: @"";
        if (!peer.length) continue;
        NSMutableDictionary *d = [NSMutableDictionary dictionaryWithDictionary:ct];
        [d setObject:peer forKey:@"peer"];
        [byPeer setObject:d forKey:peer];
    }
    // 把有聊天记录但未在联系人表中的对方也列出来
    for (NSString *peer in [[FXCache shared] peerQQs]) {
        if ([byPeer objectForKey:peer]) continue;
        NSArray *ms = [[FXCache shared] messagesWith:peer];
        NSDictionary *last = ms.count ? [ms lastObject] : nil;
        [byPeer setObject:[NSDictionary dictionaryWithObjectsAndKeys:
                           peer, @"peer", peer, @"nick",
                           [NSNumber numberWithBool:NO], @"registered",
                           [last objectForKey:@"text"] ?: @"", @"last_text",
                           [last objectForKey:@"created_at"] ?: [NSNumber numberWithInteger:0], @"last_at", nil]
                   forKey:peer];
    }
    (void)me;
    _rows = [[byPeer allValues] sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
        NSInteger ta = [[a objectForKey:@"last_at"] integerValue];
        NSInteger tb = [[b objectForKey:@"last_at"] integerValue];
        if (ta != tb) return tb > ta ? NSOrderedDescending : NSOrderedAscending;
        return [[a objectForKey:@"peer"] compare:[b objectForKey:@"peer"]];
    }];
    [_rows retain];
    [self.tableView reloadData];
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s
{
    return (NSInteger)_rows.count + 3;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *cid = @"fxchatcell";
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:cid];
    if (!c) {
        c = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid] autorelease];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.backgroundColor = [FYTheme canvas];
        UIView *card = [[[UIView alloc] initWithFrame:CGRectMake(10, 4, tv.bounds.size.width - 20, 58)] autorelease];
        card.backgroundColor = [FYTheme surface];
        card.layer.cornerRadius = [FYTheme radius];
        card.layer.borderWidth = 1;
        card.layer.borderColor = [[FYTheme cardBorder] CGColor];
        card.tag = 10;
        card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [c.contentView addSubview:card];
        UIView *av = [[[UIView alloc] initWithFrame:CGRectMake(10, 9, 40, 40)] autorelease];
        av.backgroundColor = [FYTheme accent];
        av.layer.cornerRadius = 20;
        av.tag = 11;
        [card addSubview:av];
        UILabel *ini = [[[UILabel alloc] initWithFrame:av.bounds] autorelease];
        ini.textColor = [UIColor whiteColor];
        ini.font = [UIFont boldSystemFontOfSize:18];
        ini.textAlignment = NSTextAlignmentCenter;
        ini.backgroundColor = [UIColor clearColor];
        ini.tag = 12;
        [av addSubview:ini];
        UILabel *name = [[[UILabel alloc] initWithFrame:CGRectMake(60, 8, 130, 20)] autorelease];
        name.font = [FYTheme fontBody];
        name.textColor = [FYTheme ink];
        name.backgroundColor = [UIColor clearColor];
        name.tag = 13;
        [card addSubview:name];
        UILabel *badge = [[[UILabel alloc] initWithFrame:CGRectZero] autorelease];
        badge.font = [FYTheme fontCaption];
        badge.textColor = [FYTheme accent];
        badge.backgroundColor = [UIColor clearColor];
        badge.tag = 14;
        [card addSubview:badge];
        UILabel *last = [[[UILabel alloc] initWithFrame:CGRectMake(60, 32, tv.bounds.size.width - 140, 18)] autorelease];
        last.font = [FYTheme fontSub];
        last.textColor = [FYTheme inkSub];
        last.lineBreakMode = NSLineBreakByTruncatingTail;
        last.backgroundColor = [UIColor clearColor];
        last.tag = 15;
        last.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [card addSubview:last];
    }
    UIView *card = [c.contentView viewWithTag:10];
    card.frame = CGRectMake(10, 4, tv.bounds.size.width - 20, 58);
    NSInteger pinned = ip.row < 3 ? ip.row : -1;
    NSDictionary *d = pinned < 0 ? [_rows objectAtIndex:ip.row - 3] : nil;
    NSString *nick = pinned == 0 ? @"枫系列软件交流群" :
                     (pinned == 1 ? @"App 内建群" :
                     (pinned == 2 ? @"QQ 好友" :
                      ([d objectForKey:@"nick"] ?: [d objectForKey:@"peer_qq"] ?: @"未知")));
    BOOL native = pinned >= 0 ? YES : [[d objectForKey:@"registered"] boolValue];
    UILabel *ini = (UILabel *)[[card viewWithTag:11] viewWithTag:12];
    ini.text = nick.length ? [nick substringToIndex:1] : @"?";
    UILabel *name = (UILabel *)[card viewWithTag:13];
    name.text = nick;
    name.frame = CGRectMake(60, 8, tv.bounds.size.width - 160, 20);
    UILabel *badge = (UILabel *)[card viewWithTag:14];
    badge.text = pinned == 0 ? @"默认群" : (pinned == 1 ? @"App群" :
                 (pinned == 2 ? @"QQ好友" : (native ? @"原生" : @"机器人转达")));
    badge.frame = CGRectMake(tv.bounds.size.width - 98, 9, 68, 18);
    badge.textAlignment = NSTextAlignmentRight;
    UILabel *last = (UILabel *)[card viewWithTag:15];
    NSString *pinLast[3] = {
        [NSString stringWithFormat:@"群 %@ · 发文字/图片显示为「%@: 内容」，群消息同步回来", [FXStore defaultGroup], [FXStore user]],
        @"仅 App 端用户可建群/加入，支持文字与图片",
        @"发「加好友 QQ号」添加机器人好友，私聊带 username: message"
    };
    last.text = pinned >= 0 ? pinLast[pinned] :
                ([[d objectForKey:@"last_text"] length] ? [d objectForKey:@"last_text"] :
                (native ? @"已可原生聊天 · 发消息吧" : @"未注册 · 消息由机器人转达"));
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    if (ip.row == 0) {
        FXGroupVC *g = [[[FXGroupVC alloc] init] autorelease];
        [self.navigationController pushViewController:g animated:YES];
        return;
    }
    if (ip.row == 1) {
        FXGroupManageVC *g = [[[FXGroupManageVC alloc] init] autorelease];
        [self.navigationController pushViewController:g animated:YES];
        return;
    }
    if (ip.row == 2) {
        FXQQFriendVC *f = [[[FXQQFriendVC alloc] init] autorelease];
        [self.navigationController pushViewController:f animated:YES];
        return;
    }
    NSDictionary *d = [_rows objectAtIndex:ip.row - 3];
    FXChatVC *vc = [[[FXChatVC alloc] initWithPeerQQ:[d objectForKey:@"peer_qq"] ?: @""
                                               nick:[d objectForKey:@"nick"] ?: @""
                                              native:[[d objectForKey:@"registered"] boolValue]] autorelease];
    [self.navigationController pushViewController:vc animated:YES];
}
- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    [self.view endEditing:YES];
}
- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_timer invalidate];
    [_rows release];
    [super dealloc];
}
@end
