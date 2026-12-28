#import "FXAddFriendVC.h"
#import <QuartzCore/QuartzCore.h>
#import "FXNetwork.h"
#import "FXStore.h"
#import "FXCache.h"
#import "FYTheme.h"
#import "FYDialog.h"

@implementation FXAddFriendVC
{
    UITextField *_peerF;
    UITextField *_nickF;
}
- (id)init
{
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (self) self.title = @"请机器人加好友";
    return self;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [FYTheme canvas];
    self.tableView.backgroundColor = [FYTheme canvas];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.rowHeight = 48;
}
- (BOOL)textFieldShouldReturn:(UITextField *)tf
{
    [tf resignFirstResponder];
    return YES;
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 2; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s
{
    return s == 0 ? @"要加的人" : @"";
}
- (CGFloat)tableView:(UITableView *)tv heightForHeaderInSection:(NSInteger)s { return s == 0 ? 34 : 0; }
- (UIView *)tableView:(UITableView *)tv viewForHeaderInSection:(NSInteger)s
{
    if (s != 0) return nil;
    UIView *v = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, tv.bounds.size.width, 34)] autorelease];
    v.backgroundColor = [FYTheme canvas];
    UIView *bar = [[[UIView alloc] initWithFrame:CGRectMake(12, 10, 3, 14)] autorelease];
    bar.backgroundColor = [FYTheme accent];
    bar.layer.cornerRadius = 1.5;
    [v addSubview:bar];
    UILabel *l = [[[UILabel alloc] initWithFrame:CGRectMake(22, 6, tv.bounds.size.width - 34, 22)] autorelease];
    l.text = @"要加的人";
    l.font = [UIFont boldSystemFontOfSize:13];
    l.textColor = [FYTheme inkSub];
    l.backgroundColor = [UIColor clearColor];
    [v addSubview:l];
    return v;
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s
{
    return s == 0 ? 2 : 2;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *cid = @"fxaddcell";
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:cid];
    if (!c) {
        c = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid] autorelease];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.backgroundColor = [FYTheme surface];
        c.textLabel.font = [FYTheme fontBody];
        c.textLabel.textColor = [FYTheme ink];
    }
    for (UIView *v in [c.contentView subviews]) if (v.tag >= 50 && v.tag < 90) [v removeFromSuperview];
    if (ip.section == 0) {
        if (ip.row == 0) {
            c.textLabel.text = @"QQ";
            _peerF = [[[UITextField alloc] initWithFrame:CGRectMake(60, 8, tv.bounds.size.width - 80, 32)] autorelease];
            _peerF.placeholder = @"对方 QQ 号";
            _peerF.font = [FYTheme fontBody];
            _peerF.textColor = [FYTheme ink];
            _peerF.keyboardType = UIKeyboardTypeNumberPad;
            _peerF.delegate = self;
            _peerF.tag = 51;
            [c.contentView addSubview:_peerF];
        } else {
            c.textLabel.text = @"备注";
            _nickF = [[[UITextField alloc] initWithFrame:CGRectMake(60, 8, tv.bounds.size.width - 80, 32)] autorelease];
            _nickF.placeholder = @"备注名（可选）";
            _nickF.font = [FYTheme fontBody];
            _nickF.textColor = [FYTheme ink];
            _nickF.delegate = self;
            _nickF.tag = 52;
            [c.contentView addSubview:_nickF];
        }
    } else {
        c.textLabel.text = nil;
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(12, 7, tv.bounds.size.width - 36, 34);
        b.layer.cornerRadius = 10;
        [b setTitle:(ip.row == 0 ? @"生成指令并请机器人加好友" : @"复制纯指令文本")
           forState:UIControlStateNormal];
        [b.titleLabel setFont:[FYTheme fontBody]];
        [b setTitleColor:(ip.row == 0 ? [UIColor whiteColor] : [FYTheme accent]) forState:UIControlStateNormal];
        b.backgroundColor = (ip.row == 0 ? [FYTheme accent] : [FYTheme canvas]);
        b.layer.borderWidth = 1;
        b.layer.borderColor = [[FYTheme accent] CGColor];
        b.tag = 80 + ip.row;
        [b addTarget:self action:@selector(tapAction:) forControlEvents:UIControlEventTouchUpInside];
        [c.contentView addSubview:b];
    }
    return c;
}
- (NSString *)command
{
    NSString *qq = [_peerF.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSString *nick = [_nickF.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    return [NSString stringWithFormat:@"加好友 %@%@", qq, nick.length ? [NSString stringWithFormat:@" %@", nick] : @""];
}
- (void)tapAction:(UIButton *)b
{
    [self.view endEditing:YES];
    NSString *qq = [_peerF.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSString *nick = [_nickF.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (!qq.length) {
        FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"提示" message:@"请填写对方 QQ 号"
                                                   delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
        [a show]; [a release];
        return;
    }
    NSString *cmd = [self command];
    [UIPasteboard generalPasteboard].string = cmd;
    NSString *bot = [FXStore botQQ].length ? [FXStore botQQ] : @"机器人";
    if (b.tag == 81) {
        FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"指令已复制"
            message:[NSString stringWithFormat:@"请把「%@」发给机器人 QQ %@，机器人会去加他。", cmd, bot]
            delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
        [a show]; [a release];
        return;
    }
    [[FYLoadingView showInView:self.view text:@"正在提交…"] setProgress:0.18];
    [FXNetwork friendReq:[FXStore qq] peerQQ:qq peerNick:nick
              completion:^(NSDictionary *json, NSError *err) {
        [FYLoadingView hideInView:self.view];
        NSDictionary *r = [json objectForKey:@"result"];
        BOOL native = [[r objectForKey:@"peer_registered"] boolValue];
        [FXNetwork contacts:[FXStore qq] completion:^(NSArray *items, NSError *e) {
            if (!e) [[FXCache shared] setContacts:items];
        }];
        FYAlertView *a = [[FYAlertView alloc] initWithTitle:(native ? @"可直接原生聊天" : @"已提交给机器人")
            message:(native ? @"对方也注册了枫信，现在可以直接原生聊天。"
                    : [NSString stringWithFormat:@"指令「%@」已复制，发给机器人 QQ %@ 即可让它去加对方；加好后对方回复会通过机器人转达回来。", cmd, bot])
            delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
        [a show]; [a release];
    }];
}
- (void)dealloc { /* 输入框由 cell.contentView 持有 */ [super dealloc]; }
@end
