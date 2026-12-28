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

    UIView *head = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 150)] autorelease];
    head.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    head.backgroundColor = [FYTheme accent];
    UIView *logoBg = [[[UIView alloc] initWithFrame:CGRectMake(16, 20, 48, 48)] autorelease];
    logoBg.backgroundColor = [UIColor whiteColor];
    logoBg.layer.cornerRadius = 12;
    [logoBg addSubview:[FYIconView icon:FYIconComment tint:[FYTheme accent] frame:CGRectMake(10, 10, 28, 28)]];
    [head addSubview:logoBg];
    UILabel *t = [[[UILabel alloc] initWithFrame:CGRectMake(76, 22, 220, 28)] autorelease];
    t.text = @"枫信";
    t.font = [UIFont boldSystemFontOfSize:20];
    t.textColor = [UIColor whiteColor];
    t.backgroundColor = [UIColor clearColor];
    [head addSubview:t];
    UILabel *sub = [[[UILabel alloc] initWithFrame:CGRectMake(16, 80, self.view.bounds.size.width - 32, 58)] autorelease];
    sub.text = @"先加机器人 QQ 或进群，向机器人发送注册指令；\n之后可请机器人代为加好友、转达消息。\n好友也注册枫信时，双方直接原生聊天。";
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
    f.keyboardType = UIKeyboardTypeNumberPad;
    f.returnKeyType = UIReturnKeyDone;
    f.delegate = self;
    f.tag = tag;
    f.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    return f;
}

- (BOOL)textFieldShouldReturn:(UITextField *)tf
{
    [tf resignFirstResponder];
    return YES;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 3; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s
{
    if (s == 0) return @"账号信息";
    if (s == 1) return @"机器人配置";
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
    return s == 0 ? 2 : (s == 1 ? 2 : 2);
}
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
        c.contentView.layer.borderWidth = 1;
        c.contentView.layer.borderColor = [[FYTheme line] CGColor];
    }
    for (UIView *v in [c.contentView subviews]) if (v.tag >= 100 && v.tag < 200) [v removeFromSuperview];
    if (ip.section == 0) {
        if (ip.row == 0) {
            c.textLabel.text = @"QQ";
            _qqF = [self fieldWithPlaceholder:@"你的 QQ 号" text:[FXStore qq] tag:101];
            [_qqF setFrame:CGRectMake(60, 8, c.contentView.bounds.size.width - 74, 32)];
            [c.contentView addSubview:_qqF];
        } else {
            c.textLabel.text = @"昵称";
            _nickF = [self fieldWithPlaceholder:@"显示在好友侧" text:[FXStore nick] tag:102];
            _nickF.keyboardType = UIKeyboardTypeDefault;
            [_nickF setFrame:CGRectMake(60, 8, c.contentView.bounds.size.width - 74, 32)];
            [c.contentView addSubview:_nickF];
        }
    } else if (ip.section == 1) {
        if (ip.row == 0) {
            c.textLabel.text = @"机器人";
            _botF = [self fieldWithPlaceholder:@"机器人 QQ" text:[FXStore botQQ] tag:103];
            [_botF setFrame:CGRectMake(60, 8, c.contentView.bounds.size.width - 74, 32)];
            [c.contentView addSubview:_botF];
        } else {
            c.textLabel.text = @"群号";
            _groupF = [self fieldWithPlaceholder:@"可选" text:[FXStore groupQQ] tag:104];
            [_groupF setFrame:CGRectMake(60, 8, c.contentView.bounds.size.width - 74, 32)];
            [c.contentView addSubview:_groupF];
        }
    } else {
        c.textLabel.text = nil;
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(12, 7, c.contentView.bounds.size.width - 24, 34);
        b.tag = 150 + ip.row;
        b.layer.cornerRadius = 10;
        [b setTitle:(ip.row == 0 ? @"复制注册指令并绑定" : @"我已发给机器人 · 检查注册")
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

- (NSString *)registerCommand
{
    NSString *qq = [_qqF.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSString *nick = [_nickF.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    return [NSString stringWithFormat:@"注册 %@%@", qq, nick.length ? [NSString stringWithFormat:@" %@", nick] : @""];
}

- (void)tapAction:(UIButton *)b
{
    [self.view endEditing:YES];
    NSString *qq = [_qqF.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSString *nick = [_nickF.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (!qq.length) {
        FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"提示" message:@"请先填写你的 QQ 号"
                                                   delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
        [a show]; [a release];
        return;
    }
    [FXStore setQQ:qq];
    [FXStore setNick:nick];
    [FXStore setBotQQ:_botF.text ?: @""];
    [FXStore setGroupQQ:_groupF.text ?: @""];
    if (b.tag == 150) {
        [UIPasteboard generalPasteboard].string = [self registerCommand];
        [[FYLoadingView showInView:self.view text:@"正在绑定…"] setProgress:0.2];
        [FXNetwork registerQQ:qq nick:nick botQQ:_botF.text groupQQ:_groupF.text
                   completion:^(NSDictionary *json, NSError *err) {
            [FYLoadingView hideInView:self.view];
            if (err || [[json objectForKey:@"code"] integerValue] != 0) {
                FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"网络错误"
                    message:@"绑定暂时失败，可稍后点「检查注册」重试；注册指令已复制到剪贴板。"
                    delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
                [a show]; [a release];
                return;
            }
            NSDictionary *u = [json objectForKey:@"user"];
            if ([u isKindOfClass:[NSDictionary class]] && [[u objectForKey:@"token"] length]) {
                [FXStore setToken:[u objectForKey:@"token"]];
                if ([_delegate respondsToSelector:@selector(onboardDidRegister)])
                    [_delegate onboardDidRegister];
            } else {
                FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"注册指令已复制"
                    message:[NSString stringWithFormat:@"请把「%@」发给机器人，然后点「检查注册」。", [self registerCommand]]
                    delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
                [a show]; [a release];
            }
        }];
    } else {
        [[FYLoadingView showInView:self.view text:@"正在检查…"] setProgress:0.2];
        [FXNetwork status:qq completion:^(NSDictionary *json, NSError *err) {
            [FYLoadingView hideInView:self.view];
            NSDictionary *u = [json objectForKey:@"user"];
            if (!err && [[json objectForKey:@"registered"] boolValue] && [u isKindOfClass:[NSDictionary class]]) {
                [FXStore setToken:[u objectForKey:@"token"]];
                if ([[u objectForKey:@"nick"] length]) [FXStore setNick:[u objectForKey:@"nick"]];
                if ([_delegate respondsToSelector:@selector(onboardDidRegister)])
                    [_delegate onboardDidRegister];
            } else {
                FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"尚未注册"
                    message:[NSString stringWithFormat:@"请先把「%@」发给机器人 QQ，再点检查。", [self registerCommand]]
                    delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
                [a show]; [a release];
            }
        }];
    }
}

- (void)dealloc
{
    // _qqF/_nickF/_botF/_groupF 由 cell.contentView 持有，此处不 release
    [super dealloc];
}
@end
