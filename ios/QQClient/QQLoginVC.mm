#import "QQLoginVC.h"
#import "QQNetwork.h"
#import "AppDelegate.h"

@implementation QQLoginVC
{
    UITextField *_hostField;
    UITextField *_portField;
    UITextField *_tokenField;
    UITextField *_qqField;
    UITextField *_pwField;
    UIButton   *_loginBtn;
    UIActivityIndicatorView *_spinner;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"QQ 登录";
    self.view.backgroundColor = [UIColor whiteColor];

    // 默认值（neronet 本地 OneBot）
    NSString *defHost = @"ls.148368.xyz";
    NSString *defPort = @"3001";
    NSString *defTok  = @"Hi03VDYw4rXSmfmnQ6mOTEtXewSqR1_sfYZICYzGeSw";
    NSString *defQQ   = @"3870092769";
    NSString *defPw   = @"123321456654";

    CGFloat y = 60;
    _hostField = [self _fieldWithPlaceholder:@"neronet 地址" text:defHost y:y]; y += 52;
    _portField = [self _fieldWithPlaceholder:@"端口" text:defPort y:y]; y += 52;
    _tokenField = [self _fieldWithPlaceholder:@"OneBot Token" text:defTok y:y]; y += 52;
    _qqField = [self _fieldWithPlaceholder:@"QQ 帐号" text:defQQ y:y]; y += 52;
    _pwField = [self _fieldWithPlaceholder:@"QQ 密码" text:defPw y:y]; y += 52;

    _loginBtn = [UIButton buttonWithType:UIButtonTypeRoundedRect];
    _loginBtn.frame = CGRectMake(40, y, self.view.bounds.size.width - 80, 40);
    [_loginBtn setTitle:@"连接并登录 QQ" forState:UIControlStateNormal];
    _loginBtn.titleLabel.font = [UIFont boldSystemFontOfSize:17];
    [_loginBtn addTarget:self action:@selector(doLogin) forControlEvents:UIControlEventTouchUpInside];
    [_loginBtn setEnabled:YES];
    [self.view addSubview:_loginBtn]; y += 56;

    _spinner = [[[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray] autorelease];
    _spinner.center = CGPointMake(self.view.bounds.size.width/2, y + 10);
    _spinner.hidesWhenStopped = YES;
    [self.view addSubview:_spinner];

    // 提示
    UILabel *tip = [[[UILabel alloc] initWithFrame:CGRectMake(40, y + 30, self.view.bounds.size.width - 80, 44)] autorelease];
    tip.text = @"已登录 QQ 后，消息列表会显示好友和群聊消息";
    tip.font = [UIFont systemFontOfSize:12];
    tip.textColor = [UIColor grayColor];
    tip.numberOfLines = 2;
    tip.textAlignment = NSTextAlignmentCenter;
    [self.view addSubview:tip];
}

- (UITextField *)_fieldWithPlaceholder:(NSString *)ph text:(NSString *)text y:(CGFloat)y
{
    UITextField *f = [[[UITextField alloc] initWithFrame:CGRectMake(40, y, self.view.bounds.size.width - 80, 36)] autorelease];
    f.placeholder = ph;
    f.text = text;
    f.borderStyle = UITextBorderStyleRoundedRect;
    f.font = [UIFont systemFontOfSize:15];
    f.autocapitalizationType = UITextAutocapitalizationTypeNone;
    f.autocorrectionType = UITextAutocorrectionTypeNo;
    f.delegate = self;
    [self.view addSubview:f];
    return f;
}

- (BOOL)textFieldShouldReturn:(UITextField *)tf
{
    if (tf == _hostField) [_portField becomeFirstResponder];
    else if (tf == _portField) [_tokenField becomeFirstResponder];
    else if (tf == _tokenField) [_qqField becomeFirstResponder];
    else if (tf == _qqField) [_pwField becomeFirstResponder];
    else if (tf == _pwField) [self doLogin];
    return YES;
}

- (void)doLogin
{
    [_loginBtn setEnabled:NO];
    [_spinner startAnimating];

    QQNetwork *net = [QQNetwork shared];
    net.host = _hostField.text;
    net.port = [_portField.text intValue];
    net.token = _tokenField.text;
    net.path = @"/";

    // 断开旧连接，重新连接
    [net disconnect];
    [net connect];

    // OneBot 正向 WebSocket：连接建立后即可发送动作请求
    // 先调用 get_login_info 确认登录态，同时保存 QQ 帐号到 AppDelegate
    AppDelegate *ad = (AppDelegate *)[[UIApplication sharedApplication] delegate];
    ad.qqNumber = _qqField.text;

    __block typeof(self) weakSelf = self;
    dispatch_time_t t = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC));
    dispatch_after(t, dispatch_get_main_queue(), ^{
        [weakSelf _checkLogin];
    });
}

- (void)_checkLogin
{
    QQNetwork *net = [QQNetwork shared];
    if (net.isConnected) {
        [net httpPost:@"/get_login_info" params:nil
              success:^(id json) {
                  NSLog(@"QQ login info: %@", json);
                  [self _openMain];
              } failure:^(NSError *e) {
                  [self _showErr:[NSString stringWithFormat:@"连接成功，但获取登录信息失败：%@", e.localizedDescription]];
              }];
    } else {
        [self _showErr:@"未能连接到 neronet OneBot，请检查地址/端口/Token"];
    }
}

- (void)_openMain
{
    AppDelegate *ad = (AppDelegate *)[[UIApplication sharedApplication] delegate];
    // 修复：原代码只设了 tabBar.selectedIndex，却没把 window.rootViewController
    // 从登录页换成 tabBar，导致登录成功后界面仍停在登录页。
    ad.tabBar.selectedIndex = 0;
    [UIView transitionWithView:ad.window
                      duration:0.3
                       options:UIViewAnimationOptionTransitionFlipFromRight
                    animations:^{
                        ad.window.rootViewController = ad.tabBar;
                    }
                    completion:nil];
    [[NSNotificationCenter defaultCenter] postNotificationName:@"QQLoginSucceeded" object:nil];
    [_spinner stopAnimating];
    [_loginBtn setEnabled:YES];
}

- (void)_showErr:(NSString *)msg
{
    [_spinner stopAnimating];
    [_loginBtn setEnabled:YES];
    UIAlertView *alert = [[[UIAlertView alloc] initWithTitle:@"登录失败"
                                                     message:msg
                                                    delegate:nil
                                           cancelButtonTitle:@"好"
                                           otherButtonTitles:nil] autorelease];
    [alert show];
}

- (void)dealloc
{
    _hostField = nil;
    _portField = nil;
    _tokenField = nil;
    _qqField = nil;
    _pwField = nil;
    _loginBtn = nil;
    _spinner = nil;
    [super dealloc];
}

@end
