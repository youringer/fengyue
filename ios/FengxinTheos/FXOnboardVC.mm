#import "FXOnboardVC.h"
#import <QuartzCore/QuartzCore.h>
#import "FXNetwork.h"
#import "FXStore.h"
#import "FYTheme.h"
#import "FYDialog.h"
#import "FYIconView.h"

@implementation FXOnboardVC

- (id)initWithDelegate:(id<FXOnboardDelegate>)delegate
{
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (self) {
        _delegate = delegate;
        self.title = @"注册枫信";
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [FYTheme canvas];
    self.tableView.backgroundColor = [FYTheme canvas];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.rowHeight = 48;

    CGFloat vw = self.view.bounds.size.width;
    UIView *head = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, vw, 178)] autorelease];
    head.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    head.backgroundColor = [FYTheme accent];
    UIView *logoBg = [[[UIView alloc] initWithFrame:CGRectMake(16, 18, 46, 46)] autorelease];
    logoBg.backgroundColor = [UIColor whiteColor];
    logoBg.layer.cornerRadius = 12;
    [logoBg addSubview:[FYIconView icon:FYIconComment tint:[FYTheme accent] frame:CGRectMake(9, 9, 28, 28)]];
    [head addSubview:logoBg];
    UILabel *t = [[[UILabel alloc] initWithFrame:CGRectMake(74, 20, 220, 28)] autorelease];
    t.text = @"枫信";
    t.font = [UIFont boldSystemFontOfSize:20];
    t.textColor = [UIColor whiteColor];
    t.backgroundColor = [UIColor clearColor];
    [head addSubview:t];
    UILabel *sub = [[[UILabel alloc] initWithFrame:CGRectMake(16, 76, vw - 32, 92)] autorelease];
    sub.text = [NSString stringWithFormat:@"给机器人 QQ %@ 发：注册枫信 用户名 密码\n注册成功即默认加入群 %@（枫系列软件交流群）。\nApp 内发消息会在群里显示「用户名: 内容」，群消息同步回来。",
                [FXStore botQQ], [FXStore defaultGroup]];
    sub.font = [FYTheme fontSub];
    sub.textColor = [UIColor whiteColor];
    sub.numberOfLines = 0;
    sub.lineBreakMode = NSLineBreakByWordWrapping;
    sub.backgroundColor = [UIColor clearColor];
    [head addSubview:sub];
    self.tableView.tableHeaderView = head;
}

- (UITextField *)fieldWithPlaceholder:(NSString *)ph text:(NSString *)text tag:(NSInteger)tag
{
    UITextField *f = [[[UITextField alloc] initWithFrame:CGRectMake(14, 8, 260, 32)] autorelease];
    f.placeholder = ph;
    f.text = text;
    f.font = [FYTheme fontBody];
    f.textColor = [FYTheme ink];
    f.backgroundColor = [UIColor clearColor];
    f.returnKeyType = UIReturnKeyDone;
    f.autocapitalizationType = UITextAutocapitalizationTypeNone;
    f.delegate = self;
    f.tag = tag;
    f.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    return f;
}
- (BOOL)textFieldShouldReturn:(UITextField *)tf { [tf resignFirstResponder]; return YES; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 2; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s
{
    return s == 0 ? @"账号密码" : @"";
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
    l.text = @"账号密码";
    l.font = [UIFont boldSystemFontOfSize:13];
    l.textColor = [FYTheme inkSub];
    l.backgroundColor = [UIColor clearColor];
    [v addSubview:l];
    return v;
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return s == 0 ? 3 : 2; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *cid = @"fxonboard";
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:cid];
    if (!c) {
        c = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid] autorelease];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.backgroundColor = [FYTheme surface];
        c.textLabel.font = [FYTheme fontBody];
        c.textLabel.textColor = [FYTheme ink];
    }
    for (UIView *v in [c.contentView subviews]) if (v.tag >= 100 && v.tag < 200) [v removeFromSuperview];
    if (ip.section == 0) {
        if (ip.row == 0) {
            c.textLabel.text = @"用户";
            _userF = [self fieldWithPlaceholder:@"用户名" text:[FXStore user] tag:101];
        } else if (ip.row == 1) {
            c.textLabel.text = @"密码";
            _pwF = [self fieldWithPlaceholder:@"密码" text:[FXStore password] tag:102];
            _pwF.secureTextEntry = YES;
        } else {
            c.textLabel.text = @"QQ";
            _qqF = [self fieldWithPlaceholder:@"可选，绑定机器人侧 QQ" text:[FXStore qq] tag:103];
            _qqF.keyboardType = UIKeyboardTypeNumberPad;
        }
        [_userF setFrame:CGRectMake(60, 8, c.contentView.bounds.size.width - 74, 32)];
        [_pwF setFrame:CGRectMake(60, 8, c.contentView.bounds.size.width - 74, 32)];
        [_qqF setFrame:CGRectMake(60, 8, c.contentView.bounds.size.width - 74, 32)];
        [c.contentView addSubview:_userF];
        [c.contentView addSubview:_pwF];
        [c.contentView addSubview:_qqF];
    } else {
        c.textLabel.text = nil;
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(12, 7, c.contentView.bounds.size.width - 24, 34);
        b.tag = 150 + ip.row;
        b.layer.cornerRadius = 10;
        [b setTitle:(ip.row == 0 ? @"复制注册指令并注册账号" : @"已在 QQ 注册过 · 登录")
           forState:UIControlStateNormal];
        [b.titleLabel setFont:[FYTheme fontBody]];
        [b setTitleColor:(ip.row == 0 ? [UIColor whiteColor] : [FYTheme accent]) forState:UIControlStateNormal];
        b.backgroundColor = (ip.row == 0 ? [FYTheme accent] : [FYTheme canvas]);
        b.layer.borderWidth = 1;
        b.layer.borderColor = [[FYTheme accent] CGColor];
        [b addTarget:self action:@selector(tapAction:) forControlEvents:UIControlEventTouchUpInside];
        [c.contentView addSubview:b];
    }
    return c;
}

- (void)tapAction:(UIButton *)b
{
    [self.view endEditing:YES];
    NSString *u = [_userF.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSString *pw = [_pwF.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSString *qq = [_qqF.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (!u.length || !pw.length) {
        FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"提示" message:@"请填写用户名和密码"
                                                   delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
        [a show]; [a release];
        return;
    }
    [FXStore setUser:u];
    [FXStore setPassword:pw];
    [FXStore setQQ:qq];
    [[FYLoadingView showInView:self.view text:(b.tag == 150 ? @"正在注册…" : @"正在登录…")] setProgress:0.2];
    void (^done)(NSDictionary *, NSError *) = ^(NSDictionary *json, NSError *err) {
        [FYLoadingView hideInView:self.view];
        if (err || [[json objectForKey:@"code"] integerValue] != 0) {
            FYAlertView *a = [[FYAlertView alloc] initWithTitle:(b.tag == 150 ? @"注册失败" : @"登录失败")
                message:[json objectForKey:@"reply"] ?: [json objectForKey:@"msg"] ?: @"请稍后重试"
                delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
            [a show]; [a release];
            return;
        }
        [FXStore setToken:@"fx_ok"];
        if (b.tag == 150) {
            [UIPasteboard generalPasteboard].string = [NSString stringWithFormat:@"注册枫信 %@ %@", u, pw];
        }
        FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"注册成功"
            message:(b.tag == 150 ? [json objectForKey:@"reply"] : @"登录成功，已默认加入群 175622735。")
            delegate:nil cancelButtonTitle:@"进入枫信" otherButtonTitles:nil];
        [a show]; [a release];
        if ([_delegate respondsToSelector:@selector(onboardDidRegister)])
            [_delegate onboardDidRegister];
    };
    if (b.tag == 150) [FXNetwork accountRegisterUser:u password:pw qq:qq completion:done];
    else [FXNetwork accountLoginUser:u password:pw completion:done];
}
- (void)dealloc { /* 输入框由 cell.contentView 持有 */ [super dealloc]; }
@end
