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
    self = [super initWithStyle:UITableViewStylePlain];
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
    sub.text = [NSString stringWithFormat:@"应用内直接注册用户名与密码即可登录，无需给 QQ 机器人发指令。\n注册即默认加入 175622735（枫系列软件交流群）与 930643297（iOSIPA软件网 1 群），并导入机器人全部群聊。\n注册 youring 会自动直联机器人账号，消息不带发送者前缀。"];
    (void)[FXStore botQQ]; (void)[FXStore defaultGroup];
    sub.font = [FYTheme fontSub];
    sub.textColor = [UIColor whiteColor];
    sub.numberOfLines = 0;
    sub.lineBreakMode = NSLineBreakByWordWrapping;
    sub.backgroundColor = [UIColor clearColor];
    [head addSubview:sub];
    self.tableView.tableHeaderView = head;
    // 三个输入框各持有一份，避免 cell 复用时在同一行叠加三个输入框且 ivar 悬空
    _userF = [[self fieldWithPlaceholder:@"用户名" text:[FXStore user] tag:101] retain];
    _pwF = [[self fieldWithPlaceholder:@"密码" text:[FXStore password] tag:102] retain];
    _pwF.secureTextEntry = YES;
    _qqF = [[self fieldWithPlaceholder:@"可选，绑定机器人侧 QQ" text:[FXStore qq] tag:103] retain];
    _qqF.keyboardType = UIKeyboardTypeNumberPad;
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
        c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid] autorelease];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.backgroundColor = [FYTheme surface];
        c.textLabel.font = [FYTheme fontBody];
        c.textLabel.textColor = [FYTheme ink];
    }
    for (UIView *v in [c.contentView subviews]) if (v.tag >= 100 && v.tag < 200) [v removeFromSuperview];
    if (ip.section == 0) {
        UITextField *field = nil;
        if (ip.row == 0) { c.textLabel.text = @"用户"; field = _userF; }
        else if (ip.row == 1) { c.textLabel.text = @"密码"; field = _pwF; }
        else { c.textLabel.text = @"QQ"; field = _qqF; }
        field.frame = CGRectMake(60, 8, c.contentView.bounds.size.width - 74, 32);
        [c.contentView addSubview:field];
    } else {
        c.textLabel.text = nil;
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(12, 7, c.contentView.bounds.size.width - 24, 34);
        b.tag = 150 + ip.row;
        b.layer.cornerRadius = 10;
        [b setTitle:(ip.row == 0 ? @"应用内注册并登录" : @"已有账号 · 登录")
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
        [FYToast showInView:self.view text:[NSString stringWithFormat:@"%@%@", @"提示", @"请填写用户名和密码" ?: @""]];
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
        [FYToast showInView:self.view text:(b.tag == 150 ? @"注册成功，已加入枫系列群与 iOSIPA 群" : @"登录成功，已导入全部机器人群聊")];
        if ([_delegate respondsToSelector:@selector(onboardDidRegister)])
            [_delegate onboardDidRegister];
    };
    if (b.tag == 150) [FXNetwork accountRegisterUser:u password:pw qq:qq completion:done];
    else [FXNetwork accountLoginUser:u password:pw completion:done];
}
- (void)dealloc { [_userF release]; [_pwF release]; [_qqF release]; [super dealloc]; }
@end
