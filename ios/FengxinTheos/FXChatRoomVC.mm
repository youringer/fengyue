#import "FXChatRoomVC.h"
#import <QuartzCore/QuartzCore.h>
#import "FXImageUtil.h"
#import "FXMsgCell.h"
#import "FYTheme.h"
#import "FYDialog.h"
#import "FYIconView.h"

@implementation FXChatRoomVC

- (id)initWithTitle:(NSString *)title hint:(NSString *)hint delegate:(id<FXChatRoomDelegate>)delegate
{
    self = [super init];
    if (self) {
        _room = [delegate retain];
        self.title = title;
        _hint = [hint copy];
        _msgs = [[NSMutableArray alloc] init];
        _lastId = [delegate chatRoomLastId];
    }
    return self;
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
    UILabel *hintL = [[[UILabel alloc] initWithFrame:CGRectMake(12, 6, vw - 24, 18)] autorelease];
    hintL.text = _hint;
    hintL.font = [FYTheme fontCaption];
    hintL.textColor = [FYTheme inkSub];
    hintL.backgroundColor = [UIColor clearColor];
    [_bar addSubview:hintL];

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
    _timer = [NSTimer scheduledTimerWithTimeInterval:4 target:self selector:@selector(pull)
                                            userInfo:nil repeats:YES];
    [self pull];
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
    [_room chatRoomFetchSince:_lastId completion:^(NSArray *items, NSError *err) {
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
            [_room chatRoomSaveLastId:_lastId];
            [_tv reloadData];
            [self scrollBottom];
        }
    }];
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)_msgs.count; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *cid = @"fxroomcell";
    FXMsgCell *c = [tv dequeueReusableCellWithIdentifier:cid];
    if (!c) c = [[[FXMsgCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid] autorelease];
    NSDictionary *m = [_msgs objectAtIndex:ip.row];
    [c setSender:[_room chatRoomSender:m] text:[_room chatRoomDisplayText:m]
           image:[m objectForKey:@"image_b64"] ?: @""
            mine:[_room chatRoomIsMine:m] tag:[_room chatRoomTag:m] width:tv.bounds.size.width];
    return c;
}
- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip
{
    NSDictionary *m = [_msgs objectAtIndex:ip.row];
    return [FXMsgCell heightForText:[_room chatRoomDisplayText:m]
                              image:[m objectForKey:@"image_b64"] ?: @"" width:tv.bounds.size.width];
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
    [self sendText:txt image:[FXImageUtil base64ForImage:img maxBytes:120000]];
}
- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker
{
    [self dismissModalViewControllerAnimated:YES];
}
- (void)sendText:(NSString *)txt image:(NSString *)imageB64
{
    if (!txt.length && !imageB64.length) return;
    [_input resignFirstResponder];
    [[FYLoadingView showInView:self.view text:@"正在发送…"] setProgress:0.2];
    [_room chatRoomSendText:txt image:imageB64 completion:^(NSDictionary *json, NSError *err) {
        [FYLoadingView hideInView:self.view];
        NSDictionary *m = [json objectForKey:@"message"];
        if (err || [[json objectForKey:@"code"] integerValue] != 0 || ![m isKindOfClass:[NSDictionary class]]) {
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
            [_room chatRoomSaveLastId:_lastId];
            [_tv reloadData];
            [self scrollBottom];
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
    [_room release]; [_hint release]; [_tv release]; [_bar release]; [_input release]; [_msgs release];
    [super dealloc];
}
@end
