#import "FXGroupManageVC.h"
#import <QuartzCore/QuartzCore.h>
#import "FXNetwork.h"
#import "FXStore.h"
#import "FXAppGroupVC.h"
#import "FYTheme.h"
#import "FYDialog.h"

@implementation FXGroupManageVC
{
    UITextField *_nameF;
    UITextField *_codeF;
    NSArray *_groups;
}
- (id)init
{
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (self) {
        self.title = @"App 内建群";
        _groups = [[NSArray alloc] init];
    }
    return self;
}
- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self reloadGroups];
}
- (void)reloadGroups
{
    [FXNetwork appGroups:[FXStore user] completion:^(NSArray *items, NSError *err) {
        if (!err) {
            [_groups release];
            _groups = [items copy];
            [self.tableView reloadData];
        }
    }];
}
- (BOOL)textFieldShouldReturn:(UITextField *)tf { [tf resignFirstResponder]; return YES; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 3; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s
{
    if (s == 0) return @"创建新群";
    if (s == 1) return @"通过群号加入";
    return @"我加入的群（仅 App 用户）";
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
    if (s == 2) return MAX(1, (NSInteger)_groups.count);
    if (s == 0) return 2;
    return 2;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *cid = @"fxgmcell";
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
            c.textLabel.text = @"群名";
            _nameF = [[[UITextField alloc] initWithFrame:CGRectMake(60, 8, tv.bounds.size.width - 80, 32)] autorelease];
            _nameF.placeholder = @"例如：枫信内测群";
            _nameF.font = [FYTheme fontBody];
            _nameF.textColor = [FYTheme ink];
            _nameF.delegate = self;
            _nameF.tag = 51;
            [c.contentView addSubview:_nameF];
        } else {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
            b.frame = CGRectMake(12, 7, tv.bounds.size.width - 36, 34);
            b.layer.cornerRadius = 10;
            b.backgroundColor = [FYTheme accent];
            [b setTitle:@"创建群" forState:UIControlStateNormal];
            [b.titleLabel setFont:[FYTheme fontBody]];
            [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
            [b addTarget:self action:@selector(createTap) forControlEvents:UIControlEventTouchUpInside];
            [c.contentView addSubview:b];
        }
    } else if (ip.section == 1) {
        if (ip.row == 0) {
            c.textLabel.text = @"群号";
            _codeF = [[[UITextField alloc] initWithFrame:CGRectMake(60, 8, tv.bounds.size.width - 80, 32)] autorelease];
            _codeF.placeholder = @"例如：100001";
            _codeF.keyboardType = UIKeyboardTypeNumberPad;
            _codeF.font = [FYTheme fontBody];
            _codeF.textColor = [FYTheme ink];
            _codeF.delegate = self;
            _codeF.tag = 52;
            [c.contentView addSubview:_codeF];
        } else {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
            b.frame = CGRectMake(12, 7, tv.bounds.size.width - 36, 34);
            b.layer.cornerRadius = 10;
            b.backgroundColor = [FYTheme canvas];
            b.layer.borderWidth = 1;
            b.layer.borderColor = [[FYTheme accent] CGColor];
            [b setTitle:@"加入群" forState:UIControlStateNormal];
            [b.titleLabel setFont:[FYTheme fontBody]];
            [b setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
            [b addTarget:self action:@selector(joinTap) forControlEvents:UIControlEventTouchUpInside];
            [c.contentView addSubview:b];
        }
    } else {
        if (!_groups.count) {
            c.textLabel.text = @"还没有加入 App 内群，可在上方创建";
            c.textLabel.font = [FYTheme fontSub];
        } else {
            NSDictionary *g = [_groups objectAtIndex:ip.row];
            c.textLabel.text = [g objectForKey:@"name"] ?: @"未命名群";
            c.detailTextLabel.text = [NSString stringWithFormat:@"群号 %@ · %@ 人 · 仅 App 用户",
                                      [g objectForKey:@"group_code"] ?: @"",
                                      [g objectForKey:@"member_count"] ?: @"1"];
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
    }
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    if (ip.section != 2 || !_groups.count) return;
    NSDictionary *g = [_groups objectAtIndex:ip.row];
    FXAppGroupVC *room = [[[FXAppGroupVC alloc] initWithCode:[g objectForKey:@"group_code"] ?: @""
                                                        name:[g objectForKey:@"name"] ?: @""] autorelease];
    [self.navigationController pushViewController:[room makeVC] animated:YES];
}
- (void)openGroup:(NSDictionary *)g
{
    if (![g isKindOfClass:[NSDictionary class]]) return;
    FXAppGroupVC *room = [[[FXAppGroupVC alloc] initWithCode:[g objectForKey:@"group_code"] ?: @""
                                                        name:[g objectForKey:@"name"] ?: @""] autorelease];
    [self.navigationController pushViewController:[room makeVC] animated:YES];
}
- (void)createTap
{
    [self.view endEditing:YES];
    NSString *name = [_nameF.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (!name.length) {
        FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"提示" message:@"请填写群名"
                                                   delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
        [a show]; [a release]; return;
    }
    [[FYLoadingView showInView:self.view text:@"正在建群…"] setProgress:0.2];
    [FXNetwork appGroupCreate:name user:[FXStore user] password:[FXStore password]
                   completion:^(NSDictionary *json, NSError *err) {
        [FYLoadingView hideInView:self.view];
        if (err || [[json objectForKey:@"code"] integerValue] != 0) {
            FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"建群失败"
                message:[json objectForKey:@"msg"] ?: @"请稍后重试" delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
            [a show]; [a release]; return;
        }
        _nameF.text = @"";
        [self reloadGroups];
        [self openGroup:[json objectForKey:@"group"]];
    }];
}
- (void)joinTap
{
    [self.view endEditing:YES];
    NSString *code = [_codeF.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (!code.length) {
        FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"提示" message:@"请填写群号"
                                                   delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
        [a show]; [a release]; return;
    }
    [[FYLoadingView showInView:self.view text:@"正在加入…"] setProgress:0.2];
    [FXNetwork appGroupJoin:code user:[FXStore user] password:[FXStore password]
                 completion:^(NSDictionary *json, NSError *err) {
        [FYLoadingView hideInView:self.view];
        if (err || [[json objectForKey:@"code"] integerValue] != 0) {
            FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"加入失败"
                message:[json objectForKey:@"msg"] ?: @"群号不存在或不是 App 用户" delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
            [a show]; [a release]; return;
        }
        [self reloadGroups];
        [self openGroup:[json objectForKey:@"group"]];
    }];
}
- (void)dealloc { [_groups release]; [super dealloc]; }
@end
