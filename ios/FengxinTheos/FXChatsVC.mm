#import "FXChatsVC.h"
#import <QuartzCore/QuartzCore.h>
#import "FXGroupVC.h"
#import "FXGroupManageVC.h"
#import "FXQQFriendVC.h"
#import "FXChatVC.h"
#import "FXChatRoomVC.h"
#import "FXAddFriendVC.h"
#import "FXNetwork.h"
#import "FXStore.h"
#import "FXCache.h"
#import "FYTheme.h"
#import "FYIconView.h"

// 机器人全部群聊的通用房间代理（QQ 式：群名、群成员、聊天记录、发消息）
@interface FXBotGroupRoom : NSObject <FXChatRoomDelegate>
{
    NSString *_gid;
}
- (id)initWithGroupId:(NSString *)gid;
@end

@implementation FXBotGroupRoom
- (id)initWithGroupId:(NSString *)gid
{
    self = [super init];
    if (self) _gid = [gid copy];
    return self;
}
- (void)chatRoomFetchSince:(NSInteger)since completion:(void (^)(NSArray *items, NSError *err))cb
{
    [FXNetwork groupHistory:_gid since:since completion:cb];
}
- (void)chatRoomSendText:(NSString *)text image:(NSString *)b64 completion:(void (^)(NSDictionary *json, NSError *err))cb
{
    [FXNetwork groupSendUser:[FXStore user] password:[FXStore password] groupId:_gid
                        text:text image:b64 completion:cb];
}
- (NSString *)chatRoomDisplayText:(NSDictionary *)m
{
    NSString *src = [m objectForKey:@"source"] ?: @"qq";
    NSString *raw = [m objectForKey:@"raw"] ?: @"";
    NSString *text = [m objectForKey:@"text"] ?: @"";
    return [src isEqualToString:@"app"] ? (raw.length ? raw : text) : text;
}
- (NSString *)chatRoomSender:(NSDictionary *)m
{
    return [m objectForKey:@"sender_name"] ?: [m objectForKey:@"sender_user"] ?:
           [m objectForKey:@"sender_qq"] ?: @"群友";
}
- (NSString *)chatRoomTag:(NSDictionary *)m
{
    return [[m objectForKey:@"source"] isEqualToString:@"app"] ? @"App" : @"QQ群";
}
- (BOOL)chatRoomIsMine:(NSDictionary *)m
{
    NSString *u = [FXStore user];
    if ([[m objectForKey:@"sender_user"] isEqualToString:u]) return YES;
    if ([u isEqualToString:@"youring"] &&
        [[m objectForKey:@"sender_qq"] isEqualToString:[FXStore botQQ]]) return YES;
    return NO;
}
- (NSInteger)chatRoomLastId
{
    // 每个群独立起始游标，避免不同群消息 id 交错造成漏消息
    return 0;
}
- (void)chatRoomSaveLastId:(NSInteger)mid { (void)mid; }
- (void)dealloc { [_gid release]; [super dealloc]; }
@end

@implementation FXChatsVC
{
    NSArray *_rows;
    NSArray *_botGroups;
    NSTimer *_timer;
    NSTimeInterval _lastGroupSync;
    NSString *_rowsSig;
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
    [self.navigationController pushViewController:vc animated:NO];
}
- (void)refresh
{
    NSString *qq = [FXStore qq];
    if (qq.length) {
        [FXNetwork pull:qq since:[FXCache shared].lastId completion:^(NSArray *msgs, NSError *err) {
            if (msgs.count) [[FXCache shared] addMessages:msgs];
        }];
        [FXNetwork contacts:qq completion:^(NSArray *items, NSError *err) {
            if (!err) [[FXCache shared] setContacts:items];
        }];
    }
    // 群列表变化慢：60 秒同步一次，避免每 5 秒拉取 48 个群对象；
    // 首屏或切换回来超过 60 秒才刷新，并在无变化时跳过整表重载
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (now - _lastGroupSync < 60 && _botGroups.count) return;
    _lastGroupSync = now;
    [FXNetwork botGroupsWithCompletion:^(NSArray *items, NSError *err) {
        if (err || !items) return;
        BOOL changed = (items.count != _botGroups.count);
        if (!changed && items.count && _botGroups.count) {
            NSDictionary *a = [items objectAtIndex:0], *b = [_botGroups objectAtIndex:0];
            changed = ![[a objectForKey:@"group_id"] isEqual:[b objectForKey:@"group_id"]] ||
                      ![[a objectForKey:@"updated_at"] isEqual:[b objectForKey:@"updated_at"]];
        }
        if (!changed) return;
        [_botGroups release];
        _botGroups = [items copy];
        [self rebuildRows];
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
    NSArray *sortedContacts = [[byPeer allValues] sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
        NSInteger ta = [[a objectForKey:@"last_at"] integerValue];
        NSInteger tb = [[b objectForKey:@"last_at"] integerValue];
        if (ta != tb) return tb > ta ? NSOrderedDescending : NSOrderedAscending;
        return [[a objectForKey:@"peer"] compare:[b objectForKey:@"peer"]];
    }];
    // 置顶默认群以外的机器人群聊按最近消息/名称排序
    NSMutableArray *groups = [NSMutableArray array];
    for (NSDictionary *g in (_botGroups ?: [NSArray array])) {
        NSString *gid = [NSString stringWithFormat:@"%@", [g objectForKey:@"group_id"] ?: @""];
        if ([gid isEqualToString:[FXStore defaultGroup]] || [gid isEqualToString:@"930643297"]) continue;
        [groups addObject:g];
    }
    NSMutableArray *all = [NSMutableArray arrayWithCapacity:groups.count + sortedContacts.count];
    [all addObjectsFromArray:groups];
    [all addObjectsFromArray:sortedContacts];
    NSMutableString *sig = [NSMutableString string];
    for (NSDictionary *g in groups) [sig appendFormat:@"g%@;", [g objectForKey:@"group_id"] ?: @""];
    for (NSDictionary *d in sortedContacts) [sig appendFormat:@"c%@:%@;", [d objectForKey:@"peer"] ?: @"", [d objectForKey:@"last_text"] ?: @""];
    if (_rowsSig && [_rowsSig isEqualToString:sig]) return;  // 无变化不重载整表
    [_rowsSig release];
    _rowsSig = [sig copy];
    [_rows release];
    _rows = [all copy];
    [self.tableView reloadData];
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s
{
    return (NSInteger)_rows.count + 4;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *cid = @"fxchatcell";
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:cid];
    if (!c) {
        c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid] autorelease];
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
    NSInteger pinned = ip.row < 4 ? ip.row : -1;
    NSDictionary *d = pinned < 0 ? [_rows objectAtIndex:ip.row - 4] : nil;
    NSString *nick = @"", *badgeTxt = @"", *lastTxt = @"";
    if (pinned == 0) {
        nick = @"枫系列软件交流群"; badgeTxt = @"置顶群";
        lastTxt = [NSString stringWithFormat:@"群 %@ · %@",
                   [FXStore defaultGroup],
                   [[FXStore user] isEqualToString:@"youring"] ? @"直联机器人账号，无前缀" : @"App 消息同步到群"];
    } else if (pinned == 1) {
        nick = @"iOSIPA软件网 1 群"; badgeTxt = @"置顶群";
        lastTxt = @"群 930643297 · 默认加入，点击进出群聊";
    } else if (pinned == 2) {
        nick = @"App 内建群"; badgeTxt = @"App群";
        lastTxt = @"仅 App 端用户可建群/加入，支持文字与图片";
    } else if (pinned == 3) {
        nick = @"QQ 好友"; badgeTxt = @"QQ好友";
        lastTxt = @"发「加好友 QQ号」添加机器人好友，私聊带 username: message";
    } else if (d && [d objectForKey:@"group_id"]) {
        nick = [d objectForKey:@"group_name"] ?: [d objectForKey:@"group_id"] ?: @"群聊";
        badgeTxt = [NSString stringWithFormat:@"%@人", [d objectForKey:@"member_count"] ?: @"0"];
        lastTxt = [[d objectForKey:@"last_text"] length]
                ? [d objectForKey:@"last_text"]
                : [NSString stringWithFormat:@"群 %@ · 点击查看聊天记录", [d objectForKey:@"group_id"] ?: @""];
    } else {
        BOOL native = [[d objectForKey:@"registered"] boolValue];
        nick = [d objectForKey:@"nick"] ?: [d objectForKey:@"peer_qq"] ?: @"未知";
        badgeTxt = native ? @"原生" : @"机器人转达";
        lastTxt = [[d objectForKey:@"last_text"] length] ? [d objectForKey:@"last_text"] :
                  (native ? @"已可原生聊天 · 发消息吧" : @"未注册 · 消息由机器人转达");
    }
    UILabel *ini = (UILabel *)[[card viewWithTag:11] viewWithTag:12];
    ini.text = nick.length ? [nick substringToIndex:1] : @"?";
    UILabel *name = (UILabel *)[card viewWithTag:13];
    name.text = nick;
    name.frame = CGRectMake(60, 8, tv.bounds.size.width - 160, 20);
    UILabel *badge = (UILabel *)[card viewWithTag:14];
    badge.text = badgeTxt;
    badge.frame = CGRectMake(tv.bounds.size.width - 98, 9, 68, 18);
    badge.textAlignment = NSTextAlignmentRight;
    UILabel *last = (UILabel *)[card viewWithTag:15];
    last.text = lastTxt;
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    if (ip.row < 4) {
        NSString *gid = @"", *gname = @"";
        if (ip.row == 0) { gid = [FXStore defaultGroup]; gname = @"枫系列软件交流群"; }
        else if (ip.row == 1) { gid = @"930643297"; gname = @"iOSIPA软件网 1 群"; }
        else if (ip.row == 2) {
            FXGroupManageVC *g = [[[FXGroupManageVC alloc] init] autorelease];
            [self.navigationController pushViewController:g animated:NO];
            return;
        } else {
            FXQQFriendVC *f = [[[FXQQFriendVC alloc] init] autorelease];
            [self.navigationController pushViewController:f animated:NO];
            return;
        }
        FXBotGroupRoom *room = [[[FXBotGroupRoom alloc] initWithGroupId:gid] autorelease];
        NSString *hint = [[FXStore user] isEqualToString:@"youring"]
            ? [NSString stringWithFormat:@"群 %@ · 直联机器人账号（无前缀）", gid]
            : [NSString stringWithFormat:@"群 %@ · 发送后显示为「%@: 内容」", gid, [FXStore user]];
        FXChatRoomVC *vc = [[[FXChatRoomVC alloc] initWithTitle:gname hint:hint delegate:room] autorelease];
        [self.navigationController pushViewController:vc animated:NO];
        return;
    }
    NSDictionary *d = [_rows objectAtIndex:ip.row - 4];
    if (d && [d objectForKey:@"group_id"]) {
        NSString *gid = [NSString stringWithFormat:@"%@", [d objectForKey:@"group_id"]];
        NSString *gname = [d objectForKey:@"group_name"] ?: gid;
        FXBotGroupRoom *room = [[[FXBotGroupRoom alloc] initWithGroupId:gid] autorelease];
        NSString *hint = [[FXStore user] isEqualToString:@"youring"]
            ? [NSString stringWithFormat:@"群 %@ · 直联机器人账号（无前缀）", gid]
            : [NSString stringWithFormat:@"群 %@ · 发送后显示为「%@: 内容」", gid, [FXStore user]];
        FXChatRoomVC *vc = [[[FXChatRoomVC alloc] initWithTitle:gname hint:hint delegate:room] autorelease];
        [self.navigationController pushViewController:vc animated:NO];
        return;
    }
    FXChatVC *vc = [[[FXChatVC alloc] initWithPeerQQ:[d objectForKey:@"peer_qq"] ?: @""
                                               nick:[d objectForKey:@"nick"] ?: @""
                                              native:[[d objectForKey:@"registered"] boolValue]] autorelease];
    [self.navigationController pushViewController:vc animated:NO];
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
    [_rowsSig release];
    [_botGroups release];
    [super dealloc];
}
@end
