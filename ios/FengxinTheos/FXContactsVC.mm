#import "FXContactsVC.h"
#import "FXChatVC.h"
#import "FXAddFriendVC.h"
#import "FXCache.h"
#import "FXNetwork.h"
#import "FXStore.h"
#import "FYTheme.h"

@implementation FXContactsVC
- (id)init
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) self.title = @"联系人";
    return self;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [FYTheme canvas];
    self.tableView.backgroundColor = [FYTheme canvas];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.rowHeight = 60;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reload)
                                                 name:FX_DATA_CHANGED object:nil];
}
- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self loadContacts];
}
- (void)loadContacts
{
    // 账号密码登录的用户往往没有单独的 fx_qq，回退用账号名由服务端按直联机器人好友生成联系人
    NSString *qq = [FXStore qq];
    if (!qq.length) qq = [FXStore user];
    [FXNetwork contacts:qq completion:^(NSArray *items, NSError *err) {
        if (!err && [items count]) {
            [[FXCache shared] setContacts:items];
            [self.tableView reloadData];
            return;
        }
        // 服务端联系人表为空时，直接退回机器人已同步的 53 位 QQ 好友，保证联系人列表不为空
        [FXNetwork qqFriends:[FXStore user] completion:^(NSArray *friends, NSError *e2) {
            if (!e2 && [friends count]) {
                NSMutableArray *arr = [NSMutableArray array];
                for (NSDictionary *f in friends) {
                    NSString *pq = [f objectForKey:@"peer_qq"] ?: @"";
                    NSString *pn = [f objectForKey:@"peer_name"] ?: pq;
                    [arr addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                                    pq, @"peer_qq", pn, @"peer_nick", pn, @"nick",
                                    [NSNumber numberWithBool:NO], @"registered", @"done", @"status", nil]];
                }
                [[FXCache shared] setContacts:arr];
                [self.tableView reloadData];
            }
        }];
    }];
    [self.tableView reloadData];
}
- (NSString *)topRightTitle { return @"+"; }
- (void)topRightAction
{
    FXAddFriendVC *vc = [[[FXAddFriendVC alloc] init] autorelease];
    [self.navigationController pushViewController:vc animated:NO];
}
- (void)reload { [self.tableView reloadData]; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s
{
    return (NSInteger)[FXCache shared].contacts.count;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *cid = @"fxcontactcell";
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:cid];
    if (!c) {
        c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid] autorelease];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.backgroundColor = [FYTheme surface];
        c.textLabel.font = [FYTheme fontBody];
        c.textLabel.textColor = [FYTheme ink];
        c.detailTextLabel.font = [FYTheme fontSub];
        c.detailTextLabel.textColor = [FYTheme inkSub];
    }
    NSDictionary *d = [[FXCache shared].contacts objectAtIndex:ip.row];
    NSString *nick = [d objectForKey:@"nick"] ?: [d objectForKey:@"peer_qq"] ?: @"未知";
    BOOL native = [[d objectForKey:@"registered"] boolValue];
    BOOL pending = [[d objectForKey:@"status"] isEqualToString:@"pending"];
    c.textLabel.text = [NSString stringWithFormat:@"%@  %@", nick, native ? @"● 原生" : @"○ 机器人转达"];
    c.detailTextLabel.text = [NSString stringWithFormat:@"QQ %@%@", [d objectForKey:@"peer_qq"] ?: @"",
                              pending ? @" · 等待机器人添加" : @""];
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    NSDictionary *d = [[FXCache shared].contacts objectAtIndex:ip.row];
    FXChatVC *vc = [[[FXChatVC alloc] initWithPeerQQ:[d objectForKey:@"peer_qq"] ?: @""
                                               nick:[d objectForKey:@"nick"] ?: @""
                                              native:[[d objectForKey:@"registered"] boolValue]] autorelease];
    [self.navigationController pushViewController:vc animated:NO];
}
- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [super dealloc];
}
@end
