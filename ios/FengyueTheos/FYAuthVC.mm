#import "FYAuthVC.h"
#import <QuartzCore/QuartzCore.h>
#import "FYTheme.h"
#import "FYIconView.h"
#import "FYDialog.h"
#import "FYNetwork.h"
#import "FYOfflineStore.h"

@implementation FYAuthVC
{
    UITextField *_userF;
    UITextField *_passF;
    UITextField *_confirmF;
    UIButton *_submitB;
    UIButton *_switchB;
    BOOL _registerMode;
    CGFloat _kbH;
    CGFloat _baseY;
}

- (id)initWithRegisterMode:(BOOL)reg
{
    self = [super init];
    if (self) {
        _registerMode = reg;
        self.title = reg ? @"注册" : @"登录";
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [FYTheme canvas];
    CGFloat vw = self.view.bounds.size.width, vh = self.view.bounds.size.height;
    CGFloat top = 0;
    if ([[[UIDevice currentDevice] systemVersion] floatValue] >= 7.0) top = 20;

    UIView *nav = [[[UIView alloc] initWithFrame:CGRectMake(0, top, vw, 44)] autorelease];
    nav.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    nav.backgroundColor = [FYTheme surface];
    UIView *nl = [[[UIView alloc] initWithFrame:CGRectMake(0, 43, vw, 1)] autorelease];
    nl.backgroundColor = [FYTheme line];
    [nav addSubview:nl];
    UIButton *back = [UIButton buttonWithType:UIButtonTypeCustom];
    back.frame = CGRectMake(0, 0, 76, 44);
    back.backgroundColor = [UIColor clearColor];
    [back setTitle:@"返回" forState:UIControlStateNormal];
    [back.titleLabel setFont:[FYTheme fontBody]];
    [back setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
    back.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    back.titleEdgeInsets = UIEdgeInsetsMake(0, 30, 0, 0);
    [back addSubview:[FYIconView icon:FYIconBack tint:[FYTheme accent] frame:CGRectMake(8, 12, 20, 20)]];
    [back addTarget:self action:@selector(goBack) forControlEvents:UIControlEventTouchUpInside];
    [nav addSubview:back];
    UILabel *t = [[[UILabel alloc] initWithFrame:CGRectMake(76, 8, vw - 152, 28)] autorelease];
    t.text = self.title;
    t.font = [FYTheme fontTitle];
    t.textColor = [FYTheme ink];
    t.backgroundColor = [UIColor clearColor];
    t.textAlignment = NSTextAlignmentCenter;
    [nav addSubview:t];
    [self.view addSubview:nav];

    UIScrollView *scroll = [[[UIScrollView alloc] initWithFrame:CGRectMake(0, top + 44, vw, vh - top - 44)] autorelease];
    scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    scroll.backgroundColor = [FYTheme canvas];
    _baseY = top + 44;
    [self.view addSubview:scroll];

    CGFloat cw = vw - 32;
    UIView *card = [[[UIView alloc] initWithFrame:CGRectMake(16, 20, cw, _registerMode ? 214 : 166)] autorelease];
    card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    card.backgroundColor = [FYTheme surface];
    card.layer.cornerRadius = [FYTheme radius];
    card.layer.borderWidth = 1;
    card.layer.borderColor = [[FYTheme cardBorder] CGColor];
    [scroll addSubview:card];

    _userF = [[UITextField alloc] initWithFrame:CGRectMake(14, 14, cw - 28, 40)];
    _userF.placeholder = @"用户名（至少 2 字）";
    _userF.font = [FYTheme fontBody];
    _userF.textColor = [FYTheme ink];
    _userF.backgroundColor = [FYTheme canvas];
    _userF.layer.cornerRadius = 8;
    _userF.layer.borderWidth = 1;
    _userF.layer.borderColor = [[FYTheme line] CGColor];
    _userF.leftView = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 10)] autorelease];
    _userF.leftViewMode = UITextFieldViewModeAlways;
    _userF.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _userF.autocorrectionType = UITextAutocorrectionTypeNo;
    _userF.returnKeyType = UIReturnKeyNext;
    _userF.delegate = self;
    [card addSubview:_userF];

    _passF = [[UITextField alloc] initWithFrame:CGRectMake(14, 62, cw - 28, 40)];
    _passF.placeholder = @"密码（至少 4 位）";
    _passF.font = [FYTheme fontBody];
    _passF.textColor = [FYTheme ink];
    _passF.backgroundColor = [FYTheme canvas];
    _passF.layer.cornerRadius = 8;
    _passF.layer.borderWidth = 1;
    _passF.layer.borderColor = [[FYTheme line] CGColor];
    _passF.leftView = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 10)] autorelease];
    _passF.leftViewMode = UITextFieldViewModeAlways;
    _passF.secureTextEntry = YES;
    _passF.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _passF.returnKeyType = _registerMode ? UIReturnKeyNext : UIReturnKeyGo;
    _passF.delegate = self;
    [card addSubview:_passF];

    if (_registerMode) {
        _confirmF = [[UITextField alloc] initWithFrame:CGRectMake(14, 110, cw - 28, 40)];
        _confirmF.placeholder = @"再次输入密码";
        _confirmF.font = [FYTheme fontBody];
        _confirmF.textColor = [FYTheme ink];
        _confirmF.backgroundColor = [FYTheme canvas];
        _confirmF.layer.cornerRadius = 8;
        _confirmF.layer.borderWidth = 1;
        _confirmF.layer.borderColor = [[FYTheme line] CGColor];
        _confirmF.leftView = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 10)] autorelease];
        _confirmF.leftViewMode = UITextFieldViewModeAlways;
        _confirmF.secureTextEntry = YES;
        _confirmF.returnKeyType = UIReturnKeyGo;
        _confirmF.delegate = self;
        [card addSubview:_confirmF];
    }

    CGFloat by = _registerMode ? 162 : 114;
    _submitB = [UIButton buttonWithType:UIButtonTypeCustom];
    _submitB.frame = CGRectMake(14, by, cw - 28, 40);
    _submitB.backgroundColor = [FYTheme accent];
    _submitB.layer.cornerRadius = 10;
    [_submitB setTitle:(_registerMode ? @"注册并登录" : @"登录") forState:UIControlStateNormal];
    [_submitB setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    _submitB.titleLabel.font = [FYTheme fontBody];
    [_submitB addTarget:self action:@selector(submit) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:_submitB];

    UILabel *tip = [[[UILabel alloc] initWithFrame:CGRectMake(16, 20 + card.frame.size.height + 12, cw, 38)] autorelease];
    tip.text = @"登录后可开启书架与阅读进度云同步；账号信息仅用于同步，密码不明文保存在本机。";
    tip.font = [FYTheme fontCaption];
    tip.textColor = [FYTheme inkSub];
    tip.numberOfLines = 2;
    tip.backgroundColor = [UIColor clearColor];
    [scroll addSubview:tip];

    _switchB = [UIButton buttonWithType:UIButtonTypeCustom];
    _switchB.frame = CGRectMake(16, 20 + card.frame.size.height + 60, cw, 40);
    _switchB.backgroundColor = [FYTheme surface];
    _switchB.layer.cornerRadius = 10;
    _switchB.layer.borderWidth = 1;
    _switchB.layer.borderColor = [[FYTheme line] CGColor];
    [_switchB setTitle:(_registerMode ? @"已有账号？去登录" : @"没有账号？去注册") forState:UIControlStateNormal];
    [_switchB setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
    _switchB.titleLabel.font = [FYTheme fontBody];
    [_switchB addTarget:self action:@selector(toggleMode) forControlEvents:UIControlEventTouchUpInside];
    [scroll addSubview:_switchB];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(kbWillShow:)
                                                 name:UIKeyboardWillShowNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(kbWillHide:)
                                                 name:UIKeyboardWillHideNotification object:nil];
}

- (void)kbWillShow:(NSNotification *)n
{
    NSValue *v = [[n userInfo] objectForKey:UIKeyboardFrameEndUserInfoKey];
    _kbH = [v CGRectValue].size.height;
    [self layoutForm];
}
- (void)kbWillHide:(NSNotification *)n { _kbH = 0; [self layoutForm]; }
- (void)layoutForm
{
    CGFloat vh = self.view.bounds.size.height;
    CGFloat vw = self.view.bounds.size.width;
    UIScrollView *scroll = nil;
    for (UIView *v in self.view.subviews) {
        if ([v isKindOfClass:[UIScrollView class]]) { scroll = (UIScrollView *)v; break; }
    }
    if (scroll) scroll.frame = CGRectMake(0, _baseY, vw, MAX(80, vh - _baseY - _kbH));
}

- (BOOL)textFieldShouldReturn:(UITextField *)tf
{
    if (tf == _userF) { [_passF becomeFirstResponder]; return YES; }
    if (tf == _passF && _registerMode) { [_confirmF becomeFirstResponder]; return YES; }
    [tf resignFirstResponder];
    [self submit];
    return YES;
}

- (void)toggleMode
{
    FYAuthVC *vc = [[FYAuthVC alloc] initWithRegisterMode:!_registerMode];
    NSMutableArray *vcs = [NSMutableArray arrayWithArray:self.navigationController.viewControllers];
    if (vcs.count) [vcs replaceObjectAtIndex:vcs.count - 1 withObject:vc];
    else [vcs addObject:vc];
    [self.navigationController setViewControllers:vcs animated:NO];
    [vc release];
}

- (void)goBack
{
    if (self.navigationController.viewControllers.count > 1) [self.navigationController popViewControllerAnimated:YES];
    else [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)submit
{
    [_userF resignFirstResponder]; [_passF resignFirstResponder]; [_confirmF resignFirstResponder];
    NSString *u = [_userF.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *p = _passF.text ?: @"";
    if (u.length < 2) { [FYToast showInView:self.view text:@"用户名至少 2 个字"]; return; }
    if (p.length < 4) { [FYToast showInView:self.view text:@"密码至少 4 位"]; return; }
    if (_registerMode && ![p isEqualToString:(_confirmF.text ?: @"")]) {
        [FYToast showInView:self.view text:@"两次输入的密码不一致"]; return;
    }
    [_submitB setEnabled:NO];
    [_submitB setTitle:@"提交中…" forState:UIControlStateNormal];
    void (^done)(NSDictionary *) = ^(NSDictionary *user) {
        [_submitB setEnabled:YES];
        [_submitB setTitle:(_registerMode ? @"注册并登录" : @"登录") forState:UIControlStateNormal];
        [FYOfflineStore saveUser:[user objectForKey:@"username"] token:[user objectForKey:@"token"]];
        [FYToast showInView:self.view text:(_registerMode ? @"注册成功，已登录" : @"登录成功")];
        [self performSelector:@selector(goBack) withObject:nil afterDelay:0.6];
    };
    void (^bad)(NSError *) = ^(NSError *e) {
        [_submitB setEnabled:YES];
        [_submitB setTitle:(_registerMode ? @"注册并登录" : @"登录") forState:UIControlStateNormal];
        NSString *msg = [[e userInfo] objectForKey:NSLocalizedDescriptionKey];
        [FYToast showInView:self.view text:(msg.length ? msg : @"网络异常，请稍后重试") duration:2.5];
    };
    if (_registerMode) [FYNetwork registerUser:u password:p success:done failure:bad];
    else [FYNetwork loginUser:u password:p success:done failure:bad];
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_userF release]; [_passF release]; [_confirmF release];
    [super dealloc];
}
@end
