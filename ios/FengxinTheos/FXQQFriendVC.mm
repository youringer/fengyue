#import "FXQQFriendVC.h"
#import <QuartzCore/QuartzCore.h>
#import "FXNetwork.h"
#import "FXStore.h"
#import "FXQqDmVC.h"
#import "FYTheme.h"
#import "FYDialog.h"

@implementation FXQQFriendVC
{
    UITextField *_qqF;
    NSArray *_friends;
}
- (id)init
{
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (self) {
        self.title = @"QQ 好友";
        _friends = [[NSArray alloc] init];
    }
    return self;
}
- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [FXNetwork qqFriends:[FXStore user] completion:^(NSArray *items, NSError *err) {
        if (!err) {
            [_friends release];
            _friends = [items copy];
            [self.tableView reloadData];
        }
    }];
}
- (BOOL)textFieldShouldReturn:(UITextField *)tf { [tf resignFirstResponder]; return YES; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 2; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s
{
    return s == 0 ? @"通过 QQ 机器人加好友" : @"已添加的 QQ 好友";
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
    return s == 0 ? 3 : MAX(1, (NSInteger)_friends.count);
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *cid = @"fxqqfcell";
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:cid];
    if (!c) {
        c = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid] autorelease];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.backgroundColor = [FYTheme surface];
        c.textLabel.font = [FYTheme fontBody];
        c.textLabel.textColor = [FYTheme ink];
        c.detailTextLabel.font = [FYTheme fontSub];
        c.detailTextLabel.textColor = [FYTheme inkSub];
    }
    for (UIView *v in [c.contentView subviews]) if (v.tag >= 50 && v.tag < 90) [v removeFromSuperview];
    c.textLabel.text = nil; c.detailTextLabel.text = nil;
    c.accessoryType = UITableViewCellAccessoryNone;
    if (ip.section == 0) {
        if (ip.row == 0) {
            c.textLabel.numberOfLines = 0;
            c.textLabel.font = [FYTheme fontSub];
            c.textLabel.text = [NSString stringWithFormat:@"给机器人 QQ %@ 发「加好友 QQ号」（对方须是机器人好友），即可在 App 里给他发消息，显示为「%@: 内容」，对方回复同步回来。",
                                [FXStore botQQ], [FXStore user]];
        } else if (ip.row == 1) {
            c.textLabel.text = @"QQ";
            _qqF = [[[UITextField alloc] initWithFrame:CGRectMake(60, 8, tv.bounds.size.width - 80, 32)] autorelease];
            _qqF.placeholder = @"对方 QQ 号";
            _qqF.keyboardType = UIKeyboardTypeNumberPad;
            _qqF.font = [FYTheme fontBody];
            _qqF.textColor = [FYTheme ink];
            _qqF.delegate = self;
            _qqF.tag = 51;
            [c.contentView addSubview:_qqF];
        } else {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
            b.frame = CGRectMake(12, 7, tv.bounds.size.width - 36, 34);
            b.layer.cornerRadius = 10;
            b.backgroundColor = [FYTheme accent];
            [b setTitle:@"复制「加好友 QQ号」指令" forState:UIControlStateNormal];
            [b.titleLabel setFont:[FYTheme fontBody]];
            [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
            [b addTarget:self action:@selector(copyTap) forControlEvents:UIControlEventTouchUpInside];
            [c.contentView addSubview:b];
        }
    } else {
        if (!_friends.count) {
            c.textLabel.text = @"暂无 QQ 好友，先给机器人发「加好友 QQ号」";
            c.textLabel.font = [FYTheme fontSub];
        } else {
            NSDictionary *f = [_friends objectAtIndex:ip.row];
            c.textLabel.text = [f objectForKey:@"peer_name"] ?: [f objectForKey:@"peer_qq"];
            c.detailTextLabel.text = [NSString stringWithFormat:@"QQ %@ · 点击发消息（username: message）",
                                      [f objectForKey:@"peer_qq"] ?: @""];
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
    }
    return c;
}
- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip
{
    return (ip.section == 0 && ip.row == 0) ? 74 : 48;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    if (ip.section != 1 || !_friends.count) return;
    NSDictionary *f = [_friends objectAtIndex:ip.row];
    FXQqDmVC *room = [[[FXQqDmVC alloc] initWithPeerQQ:[f objectForKey:@"peer_qq"] ?: @""
                                                   name:[f objectForKey:@"peer_name"] ?: @""] autorelease];
    [self.navigationController pushViewController:[room makeVC] animated:YES];
}
- (void)copyTap
{
    [self.view endEditing:YES];
    NSString *qq = [_qqF.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (!qq.length) {
        FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"提示" message:@"请填写对方 QQ 号"
                                                   delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
        [a show]; [a release]; return;
    }
    NSString *cmd = [NSString stringWithFormat:@"加好友 %@", qq];
    [UIPasteboard generalPasteboard].string = cmd;
    FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"指令已复制"
        message:[NSString stringWithFormat:@"请把「%@」发给机器人 QQ %@；对方须是机器人好友，成功后回到此页即可发消息。",
                 cmd, [FXStore botQQ]]
        delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
    [a show]; [a release];
}
- (void)dealloc { [_friends release]; [super dealloc]; }
@end
