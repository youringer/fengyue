#import "FXGroupVC.h"
#import <QuartzCore/QuartzCore.h>
#import "FXNetwork.h"
#import "FXStore.h"
#import "FXImageUtil.h"
#import "FXMsgCell.h"
#import "FYTheme.h"
#import "FYDialog.h"
#import "FYIconView.h"

@implementation FXGroupVC
{
    UITableView *_tv;
    UIView *_bar;
    UITextView *_input;
    NSTimer *_timer;
    NSMutableArray *_msgs;
    NSInteger _lastId;
    CGFloat _kbH;
}
- (id)init
{
    self = [super init];
    if (self) {
        self.title = @"枫系列软件交流群";
        _msgs = [[NSMutableArray alloc] init];
        _lastId = [FXStore lastGroupMsgId];
    }
    return self;
}
- (NSString *)topRightTitle { return @"说明"; }
- (void)topRightAction
{
    FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"枫信 · 群同步说明"
        message:[NSString stringWithFormat:@"默认群 %@（枫系列软件交流群）与 %@（iOSIPA软件网 1 群）已置顶，机器人全部群聊均可在消息页打开。\n%@",
                 [FXStore defaultGroup], @"930643297",
                 [[FXStore user] isEqualToString:@"youring"] ? @"当前账号直联机器人账号，发消息不带用户名前缀。" : @"发消息到群内会带「用户名: 内容」前缀。"]
        delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
    [a show]; [a release];
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [FYTheme canvas];
    CGFloat vw = self.view.bounds.size.width, vh = self.view.bounds.size.height;
    _tv = [[UITableView alloc] initWithFrame:CGRectMake(0, 44, vw, vh - 44 - 96)
                                       style:UITableViewStylePlain];
    _tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _tv.dataSource = self; _tv.delegate = self;
    _tv.backgroundColor = [FYTheme canvas];
    _tv.separatorStyle = UITableViewCellSeparatorStyleNone;
    [self.view addSubview:_tv];

    _bar = [[UIView alloc] initWithFrame:CGRectMake(0, vh - 96, vw, 96)];
    _bar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    _bar.backgroundColor = [FYTheme surface];
    UIView *line = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, vw, 1)] autorelease];
    line.backgroundColor = [FYTheme line];
    [_bar addSubview:line];
    UILabel *hint = [[[UILabel alloc] initWithFrame:CGRectMake(12, 6, vw - 24, 18)] autorelease];
    hint.text = [[FXStore user] isEqualToString:@"youring"]
        ? [NSString stringWithFormat:@"默认群 %@ · 直联机器人账号（无前缀）", [FXStore defaultGroup]]
        : [NSString stringWithFormat:@"默认群 %@ · 发送后显示为「%@: 内容」", [FXStore defaultGroup], [FXStore user]];
    hint.font = [FYTheme fontCaption];
    hint.textColor = [FYTheme inkSub];
    hint.backgroundColor = [UIColor clearColor];
    [_bar addSubview:hint];

    UIButton *picB = [UIButton buttonWithType:UIButtonTypeCustom];
    picB.frame = CGRectMake(8, 34, 38, 46);
    picB.backgroundColor = [FYTheme canvas];
    picB.layer.cornerRadius = 10;
    picB.layer.borderWidth = 1;
    picB.layer.borderColor = [[FYTheme line] CGColor];
    [picB addSubview:[FYIconView icon:FYIconImage tint:[FYTheme accent] frame:CGRectMake(10, 14, 18, 18)]];
    [picB addTarget:self action:@selector(pickImage) forControlEvents:UIControlEventTouchUpInside];
    [_bar addSubview:picB];

    _input = [[UITextView alloc] initWithFrame:CGRectMake(52, 30, vw - 114, 54)];
    _input.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _input.font = [FYTheme fontBody];
    _input.textColor = [FYTheme ink];
    _input.backgroundColor = [FYTheme canvas];
    _input.layer.cornerRadius = 10;
    _input.layer.borderWidth = 1;
    _input.layer.borderColor = [[FYTheme line] CGColor];
    _input.delegate = self;
    [_bar addSubview:_input];

    UIButton *sendB = [UIButton buttonWithType:UIButtonTypeCustom];
    sendB.frame = CGRectMake(vw - 56, 34, 48, 46);
    sendB.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    sendB.backgroundColor = [FYTheme accent];
    sendB.layer.cornerRadius = 10;
    [sendB setTitle:@"发送" forState:UIControlStateNormal];
    [sendB.titleLabel setFont:[FYTheme fontSub]];
    [sendB setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [sendB addTarget:self action:@selector(sendTap) forControlEvents:UIControlEventTouchUpInside];
    [_bar addSubview:sendB];
    [self.view addSubview:_bar];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(kbShow:)
                                                 name:UIKeyboardWillShowNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(kbHide:)
                                                 name:UIKeyboardWillHideNotification object:nil];
    _timer = [NSTimer scheduledTimerWithTimeInterval:3 target:self selector:@selector(pull)
                                            userInfo:nil repeats:YES];
    [self pull];
    [self loadRecentHistory];
}
// 每个用户首次加载同步最近 50 条群历史；之后进入只补最近 30 条，
// 避免本地游标偏大或清缓存后画面空白，也不重复拉全量历史
- (void)loadRecentHistory
{
    NSString *u = [FXStore user];
    NSString *flagKey = [NSString stringWithFormat:@"fx_init_synced_%@", u.length ? u : @"guest"];
    BOOL first = ![[NSUserDefaults standardUserDefaults] boolForKey:flagKey];
    [FXNetwork groupHistory:[FXStore defaultGroup] since:0 completion:^(NSArray *items, NSError *err) {
        if (err || !items.count) return;
        NSInteger cap = first ? 50 : 30;
        NSArray *tail = items.count > cap ? [items subarrayWithRange:NSMakeRange(items.count - cap, cap)] : items;
        [_msgs removeAllObjects];
        [_msgs addObjectsFromArray:tail];
        _lastId = [[[tail lastObject] objectForKey:@"id"] integerValue];
        [FXStore setLastGroupMsgId:_lastId];
        if (first) {
            [[NSUserDefaults standardUserDefaults] setBool:YES forKey:flagKey];
            [[NSUserDefaults standardUserDefaults] synchronize];
        }
        [_tv reloadData];
        [self scrollBottom];
    }];
}
- (void)kbShow:(NSNotification *)n
{
    NSValue *v = [[n userInfo] objectForKey:UIKeyboardFrameEndUserInfoKey];
    _kbH = v ? [v CGRectValue].size.height : 216;
    [self layoutInput];
}
- (void)kbHide:(NSNotification *)n { _kbH = 0; [self layoutInput]; }
- (void)layoutInput
{
    CGFloat vh = self.view.bounds.size.height;
    _bar.frame = CGRectMake(0, vh - 96 - _kbH, self.view.bounds.size.width, 96);
    _tv.frame = CGRectMake(0, 44, self.view.bounds.size.width, vh - 44 - 96 - _kbH);
    [self scrollBottom];
}
- (void)scrollBottom
{
    NSInteger n = (NSInteger)_msgs.count;
    if (n > 0) [_tv scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:n - 1 inSection:0]
                         atScrollPosition:UITableViewScrollPositionBottom animated:NO];
}
- (void)pull
{
    [FXNetwork groupMessagesSince:_lastId groupId:[FXStore defaultGroup] completion:^(NSArray *items, NSError *err) {
        if (err || !items.count) return;
        BOOL added = NO;
        for (NSDictionary *m in items) {
            NSInteger mid = [[m objectForKey:@"id"] integerValue];
            if (mid <= _lastId) continue;
            [_msgs addObject:m];
            _lastId = mid;
            added = YES;
        }
        if (added) {
            [FXStore setLastGroupMsgId:_lastId];
            [_tv reloadData];
            [self scrollBottom];
        }
    }];
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)_msgs.count; }
- (NSString *)displayText:(NSDictionary *)m
{
    NSString *src = [m objectForKey:@"source"] ?: @"qq";
    NSString *raw = [m objectForKey:@"raw"] ?: @"";
    NSString *text = [m objectForKey:@"text"] ?: @"";
    return [src isEqualToString:@"app"] ? (raw.length ? raw : text) : text;
}
- ( UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *cid = @"fxgbubble";
    FXMsgCell *c = [tv dequeueReusableCellWithIdentifier:cid];
    if (!c) c = [[[FXMsgCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid] autorelease];
    NSDictionary *m = [_msgs objectAtIndex:ip.row];
    NSString *src = [m objectForKey:@"source"] ?: @"qq";
    BOOL mine = [src isEqualToString:@"app"] && [[m objectForKey:@"sender_user"] isEqualToString:[FXStore user]];
    NSString *sender = [m objectForKey:@"sender_name"] ?: [m objectForKey:@"sender_user"] ?:
                       [m objectForKey:@"sender_qq"] ?: @"群友";
    NSString *img = [m objectForKey:@"image_b64"] ?: @"";
    [c setSender:sender text:[self displayText:m] image:img mine:mine
             tag:([src isEqualToString:@"app"] ? @"App" : @"QQ群") width:tv.bounds.size.width];
    return c;
}
- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip
{
    NSDictionary *m = [_msgs objectAtIndex:ip.row];
    return [FXMsgCell heightForText:[self displayText:m] image:[m objectForKey:@"image_b64"] ?: @""
                              width:tv.bounds.size.width];
}
- (void)sendTap
{
    [self sendText:[_input.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
             image:nil];
}
- (void)pickImage
{
    if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypePhotoLibrary]) return;
    UIImagePickerController *p = [[[UIImagePickerController alloc] init] autorelease];
    p.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
    p.delegate = self;
    [self presentModalViewController:p animated:YES];
}
- (void)imagePickerController:(UIImagePickerController *)picker
        didFinishPickingMediaWithInfo:(NSDictionary *)info
{
    UIImage *img = [info objectForKey:UIImagePickerControllerOriginalImage];
    NSString *txt = [_input.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    [self dismissModalViewControllerAnimated:YES];
    if (!img) return;
    _input.text = @"";
    NSString *b64 = [FXImageUtil base64ForImage:img maxBytes:120000];
    [self sendText:txt image:b64];
}
- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker
{
    [self dismissModalViewControllerAnimated:YES];
}
- (void)sendText:(NSString *)txt image:(NSString *)imageB64
{
    if (!txt.length && !imageB64.length) return;
    [_input resignFirstResponder];
    [[FYLoadingView showInView:self.view text:@"正在发到群…"] setProgress:0.2];
    [FXNetwork groupSendUser:[FXStore user] password:[FXStore password] groupId:[FXStore defaultGroup] text:txt image:imageB64
                  completion:^(NSDictionary *json, NSError *err) {
        [FYLoadingView hideInView:self.view];
        NSDictionary *m = [json objectForKey:@"message"];
        if (err || [[json objectForKey:@"code"] integerValue] != 0 || ![m isKindOfClass:[NSDictionary class]]) {
            // 失败时保留输入框内容，用户可直接点「发送」重试，并展示服务端真实原因
            if (txt.length && ![_input.text isEqualToString:txt]) _input.text = txt;
            NSString *reason = [json objectForKey:@"msg"];
            if (!reason.length) reason = err.localizedDescription.length ? err.localizedDescription : @"请检查网络或重新登录";
            [FYToast showInView:self.view text:[NSString stringWithFormat:@"发送失败：%@", reason]];
            return;
        }
        _input.text = @"";
        NSInteger mid = [[m objectForKey:@"id"] integerValue];
        if (mid > _lastId) {
            [_msgs addObject:m];
            _lastId = mid;
            [FXStore setLastGroupMsgId:_lastId];
            [_tv reloadData];
            [self scrollBottom];
        } else {
            [self loadRecentHistory];
        }
    }];
}
- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    [_input resignFirstResponder];
}
- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_timer invalidate];
    [_tv release]; [_bar release]; [_input release]; [_msgs release];
    [super dealloc];
}
@end
