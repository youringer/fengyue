#import "QQContactVC.h"
#import "FYTheme.h"
#import "QQNetwork.h"
#import "QQChatVC.h"

@interface QQContactVC ()
@property (nonatomic, strong) NSArray *friends;
@property (nonatomic, strong) NSArray *groups;
@end

@implementation QQContactVC

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"联系人";
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleSingleLine;
    self.tableView.rowHeight = 56;

    UIButton *refresh = [UIButton buttonWithType:UIButtonTypeRoundedRect];
    refresh.frame = CGRectMake(0, 0, 60, 30);
    [refresh setTitle:@"刷新" forState:UIControlStateNormal];
    [refresh addTarget:self action:@selector(loadData) forControlEvents:UIControlEventTouchUpInside];
    self.navigationItem.rightBarButtonItem = [[[UIBarButtonItem alloc] initWithCustomView:refresh] autorelease];

    // 登录成功后自动加载好友列表
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onLoginSucceeded)
                                                 name:@"QQLoginSucceeded"
                                               object:nil];

    [self loadData];
}

- (void)loadData
{
    QQNetwork *net = [QQNetwork shared];
    __block typeof(self) weakSelf = self;
    [net httpPost:@"/get_friend_list" params:nil
          success:^(id json) {
              NSArray *arr = [json isKindOfClass:[NSArray class]] ? json : @[];
              // 修复：走 setter 赋值，MRC 下 strong( retain ) 语义才会生效，直接 ivar 赋值会野指针
              weakSelf.friends = arr;
              [weakSelf _loadGroups];
          } failure:^(NSError *e) {
              [weakSelf _loadGroups];
          }];
}

- (void)_loadGroups
{
    QQNetwork *net = [QQNetwork shared];
    __block typeof(self) weakSelf = self;
    [net httpPost:@"/get_group_list" params:nil
          success:^(id json) {
              NSArray *arr = [json isKindOfClass:[NSArray class]] ? json : @[];
              weakSelf.groups = arr;
              [weakSelf.tableView reloadData];
          } failure:^(NSError *e) {
              [weakSelf.tableView reloadData];
          }];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv
{
    return 2;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)section
{
    return section == 0 ? @"好友" : @"群聊";
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    self.friends = nil;
    self.groups = nil;
    [super dealloc];
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section
{
    return section == 0 ? self.friends.count : self.groups.count;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *kId = @"Cell";
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:kId];
    if (!cell) {
        cell = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                           reuseIdentifier:kId] autorelease];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    id item;
    if (ip.section == 0) {
        item = [self.friends objectAtIndex:ip.row];
    } else {
        item = [self.groups objectAtIndex:ip.row];
    }
    NSDictionary *d = (NSDictionary *)item;
    NSString *name = [d objectForKey:@"nickname"] ?: [d objectForKey:@"group_name"] ?: @"未知";
    NSString *sub = [NSString stringWithFormat:@"ID: %@", [d objectForKey:@"user_id"] ?: [d objectForKey:@"group_id"] ?: @"?"];
    cell.textLabel.text = name;
    cell.detailTextLabel.text = sub;
    cell.textLabel.font = [UIFont systemFontOfSize:16];
    cell.detailTextLabel.font = [UIFont systemFontOfSize:12];
    cell.detailTextLabel.textColor = [UIColor grayColor];
    return cell;
}

- (void)onLoginSucceeded
{
    // 登录成功后刷新好友/群聊列表
    [self loadData];
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:YES];
    id item = ip.section == 0 ? [self.friends objectAtIndex:ip.row]
                              : [self.groups objectAtIndex:ip.row];
    NSDictionary *d = (NSDictionary *)item;
    QQChatVC *chat = [[[QQChatVC alloc] init] autorelease];
    // 修复：user_id/group_id 可能是 NSNumber，targetId 是 NSString(copy)，
    // 直接赋值 NSNumber 会在后续 isEqualToString 崩溃，统一转字符串
    id uid = [d objectForKey:@"user_id"];
    if (!uid || uid == [NSNull null]) uid = [d objectForKey:@"group_id"];
    chat.targetId = [uid isKindOfClass:[NSString class]] ? uid
                   : [uid isKindOfClass:[NSNumber class]] ? [uid stringValue] : @"";
    id nn = [d objectForKey:@"nickname"];
    if (!nn || nn == [NSNull null]) nn = [d objectForKey:@"group_name"];
    chat.targetName = [nn isKindOfClass:[NSString class]] ? nn : @"未知";
    chat.isGroup = ip.section == 1;
    [self.navigationController pushViewController:chat animated:YES];
}

@end
