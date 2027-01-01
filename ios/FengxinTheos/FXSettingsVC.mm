#import "FXSettingsVC.h"
#import <QuartzCore/QuartzCore.h>
#import "FXNetwork.h"
#import "FXStore.h"
#import "FXCache.h"
#import "FYTheme.h"
#import "FYDialog.h"
#import "FYIconView.h"

@implementation FXSettingsVC
- (id)init
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) self.title = @"设置";
    return self;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [FYTheme canvas];
    self.tableView.backgroundColor = [FYTheme canvas];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.rowHeight = 52;
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 3; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s
{
    if (s == 0) return @"账号与机器人";
    if (s == 1) return @"服务";
    return @"";
}
- (CGFloat)tableView:(UITableView *)tv heightForHeaderInSection:(NSInteger)s { return s == 2 ? 0 : 34; }
- (UIView *)tableView:(UITableView *)tv viewForHeaderInSection:(NSInteger)s
{
    NSString *ht = [self tableView:tv titleForHeaderInSection:s];
    if (!ht.length) return nil;
    UIView *v = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, tv.bounds.size.width, 34)] autorelease];
    v.backgroundColor = [FYTheme canvas];
    UIView *bar = [[[UIView alloc] initWithFrame:CGRectMake(12, 10, 3, 14)] autorelease];
    bar.backgroundColor = [FYTheme accent];
    bar.layer.cornerRadius = 1.5;
    [v addSubview:bar];
    UILabel *l = [[[UILabel alloc] initWithFrame:CGRectMake(22, 6, tv.bounds.size.width - 34, 22)] autorelease];
    l.text = ht;
    l.font = [UIFont boldSystemFontOfSize:13];
    l.textColor = [FYTheme inkSub];
    l.backgroundColor = [UIColor clearColor];
    [v addSubview:l];
    return v;
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s
{
    return s == 0 ? 5 : (s == 1 ? 2 : 2);
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *cid = @"fxsetcell";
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
    c.detailTextLabel.text = nil;
    c.accessoryType = UITableViewCellAccessoryNone;
    if (ip.section == 0) {
        if (ip.row == 0) {
            c.textLabel.text = [NSString stringWithFormat:@"枫信账号：%@", [FXStore user]];
            c.detailTextLabel.text = [NSString stringWithFormat:@"绑定 QQ：%@", [FXStore qq].length ? [FXStore qq] : @"未绑定"];
        } else if (ip.row == 1) {
            c.textLabel.text = [NSString stringWithFormat:@"机器人 QQ：%@", [FXStore botQQ].length ? [FXStore botQQ] : @"未设置"];
            c.detailTextLabel.text = @"youring 直联此账号；其余账号发消息带用户名前缀";
        } else if (ip.row == 2) {
            c.textLabel.text = [NSString stringWithFormat:@"群号：%@", [FXStore groupQQ].length ? [FXStore groupQQ] : @"未设置"];
            c.detailTextLabel.text = @"默认群 175622735（枫系列软件交流群）";
        } else if (ip.row == 3) {
            c.textLabel.text = @"默认群：iOSIPA软件网 1 群";
            c.detailTextLabel.text = @"群号 930643297 · 注册即自动加入，可在消息页打开";
        } else {
            c.textLabel.text = @"应用内注册 / 切换账号";
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
    } else if (ip.section == 1) {
        if (ip.row == 0) {
            c.textLabel.text = @"检查更新";
            c.detailTextLabel.text = @"当前 v0.1.42";
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else {
            c.textLabel.text = [NSString stringWithFormat:@"服务器：%@", [FXStore serverURL]];
            c.detailTextLabel.text = @"点此可切换自建服务地址";
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
    } else {
        c.textLabel.text = (ip.row == 0 ? @"清除本地消息与缓存" : @"关于枫信");
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    if (ip.section == 0 && ip.row == 4) {
        [FXStore clearSession];
        [[FXCache shared] clear];
        [[NSNotificationCenter defaultCenter] postNotificationName:@"FXNeedOnboard" object:nil];
    } else if (ip.section == 1 && ip.row == 0) {
        [[FYLoadingView showInView:self.view text:@"正在检查…"] setProgress:0.2];
        [FXNetwork request:@"/api/update" method:@"GET"
                    params:[NSDictionary dictionaryWithObjectsAndKeys:@"fengxin", @"app", @"0.1.42", @"current", nil]
                completion:^(NSDictionary *json, NSError *err) {
            [FYLoadingView hideInView:self.view];
            NSString *nv = [json objectForKey:@"new_version"];
            FYAlertView *a = [[FYAlertView alloc] initWithTitle:(nv ? @"发现新版本" : @"已是最新")
                message:(nv ? [NSString stringWithFormat:@"枫信 v%@ 可更新，前往官网安装页下载：\n%@", nv, [json objectForKey:@"ipa_url"] ?: @""]
                        : @"当前 v0.1.42 已是最新版本")
                delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
            [a show]; [a release];
        }];
    } else if (ip.section == 1 && ip.row == 1) {
        FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"服务器地址"
            message:@"输入枫信服务地址，例如 https://lyfl.148368.xyz:9253"
            delegate:self cancelButtonTitle:@"取消" otherButtonTitles:@"保存", nil];
        a.alertViewStyle = UIAlertViewStylePlainTextInput;
        [[a textFieldAtIndex:0] setText:[FXStore serverURL]];
        [[a textFieldAtIndex:0] setKeyboardType:UIKeyboardTypeURL];
        a.tag = 701;
        [a show]; [a release];
    } else if (ip.section == 2 && ip.row == 0) {
        FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"确认清除本地消息与缓存？"
            delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:@"清除"
            otherButtonTitles:nil];
        s.tag = 702;
        [s showInView:self.view];
        [s release];
    } else {
        FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"关于枫信 v0.1.42"
            message:[NSString stringWithFormat:@"应用内直接注册用户名与密码即可登录；机器人 QQ %@ 的全部群聊已导入，默认置顶 %@（枫系列软件交流群）与 930643297（iOSIPA软件网 1 群）。youring 账号直联机器人账号，无发送者前缀；其余账号发消息显示「用户名: 内容」。最低支持 iOS 6.0。", [FXStore botQQ], [FXStore defaultGroup]]
            delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
        [a show]; [a release];
    }
}
- (void)alertView:(UIAlertView *)a clickedButtonAtIndex:(NSInteger)b
{
    if (a.tag == 701 && b == 1) {
        NSString *u = [[[a textFieldAtIndex:0] text] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (u.length) [FXStore setServerURL:u];
        [self.tableView reloadData];
    }
}
- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)b
{
    if (s.tag == 702 && b == 0) {
        [[FXCache shared] clear];
        [self.tableView reloadData];
        [FYToast showInView:self.view text:[NSString stringWithFormat:@"%@%@", @"已清除", @"本地消息与缓存已清空" ?: @""]];
    }
}
@end
