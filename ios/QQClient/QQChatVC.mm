#import "QQChatVC.h"
#import <QuartzCore/QuartzCore.h>
#import "QQNetwork.h"
#import "QQMessage.h"

@interface QQChatVC ()
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) NSMutableArray *messages;
@property (nonatomic, strong) UITextField *inputField;
@property (nonatomic, strong) UIButton *sendBtn;
@property (nonatomic, strong) UIView *inputBar;
@end

@implementation QQChatVC

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = self.targetName;
    self.view.backgroundColor = [UIColor whiteColor];
    _messages = [[NSMutableArray alloc] init];

    // 表格
    _tableView = [[[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain] autorelease];
    _tableView.dataSource = self;
    _tableView.delegate = self;
    _tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    _tableView.backgroundColor = [UIColor colorWithRed:0.94 green:0.94 blue:0.96 alpha:1];
    _tableView.rowHeight = 70;
    [self.view addSubview:_tableView];

    // 输入栏
    _inputBar = [[[UIView alloc] initWithFrame:CGRectZero] autorelease];
    _inputBar.backgroundColor = [UIColor whiteColor];
    _inputBar.layer.borderColor = [UIColor lightGrayColor].CGColor;
    _inputBar.layer.borderWidth = 0.5;

    _inputField = [[[UITextField alloc] initWithFrame:CGRectZero] autorelease];
    _inputField.borderStyle = UITextBorderStyleRoundedRect;
    _inputField.placeholder = @"输入消息（CQ 码如 [CQ:face,id=17]）";
    _inputField.font = [UIFont systemFontOfSize:14];
    _inputField.delegate = self;
    [_inputBar addSubview:_inputField];

    _sendBtn = [UIButton buttonWithType:UIButtonTypeRoundedRect];
    [_sendBtn setTitle:@"发送" forState:UIControlStateNormal];
    _sendBtn.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    [_sendBtn addTarget:self action:@selector(sendMessage) forControlEvents:UIControlEventTouchUpInside];
    [_inputBar addSubview:_sendBtn];

    // 修复：原代码创建了 inputBar 却从未加到 self.view，输入框/发送按钮根本不显示
    [self.view addSubview:_inputBar];

    // 监听 WebSocket 消息事件
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onEvent:)
                                                 name:@"QQEventReceived"
                                               object:nil];
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    self.messages = nil;
    self.tableView = nil;
    self.inputBar = nil;
    self.inputField = nil;
    self.sendBtn = nil;
    [super dealloc];
}

- (void)viewWillLayoutSubviews
{
    [super viewWillLayoutSubviews];
    CGRect b = self.view.bounds;
    CGFloat barH = 44;
    _tableView.frame = CGRectMake(0, 0, b.size.width, b.size.height - barH);
    _inputBar.frame = CGRectMake(0, b.size.height - barH, b.size.width, barH);
    _inputField.frame = CGRectMake(8, 6, b.size.width - 80, 32);
    _sendBtn.frame = CGRectMake(b.size.width - 72, 6, 64, 32);
}

- (void)onEvent:(NSNotification *)noti
{
    NSDictionary *event = noti.userInfo;
    if (!event) return;
    id postType = [event objectForKey:@"post_type"];
    if (![postType isEqualToString:@"message"]) return;

    id msgType = [event objectForKey:@"message_type"];
    BOOL isGroup = [msgType isEqualToString:@"group"];
    if (isGroup != self.isGroup) return;

    // 修复：OneBot 的 group_id/user_id 通常是 NSNumber，直接 isEqualToString 会崩溃，
    // 统一转成字符串再比较
    id eventId = isGroup ? [event objectForKey:@"group_id"] : [event objectForKey:@"user_id"];
    NSString *eventIdStr = [eventId isKindOfClass:[NSString class]] ? eventId
                          : [eventId isKindOfClass:[NSNumber class]] ? [eventId stringValue] : @"";
    NSString *targetStr = [self.targetId isKindOfClass:[NSString class]] ? self.targetId
                         : [self.targetId isKindOfClass:[NSNumber class]] ? [(NSNumber *)self.targetId stringValue] : @"";
    if (![eventIdStr isEqualToString:targetStr]) return;

    QQMessage *msg = [[[QQMessage alloc] initWithEvent:event isSelf:NO] autorelease];
    [self.messages addObject:msg];
    [self.tableView reloadData];
    [self _scrollToBottom];
}

- (void)_scrollToBottom
{
    if (self.messages.count == 0) return;
    NSIndexPath *ip = [NSIndexPath indexPathForRow:self.messages.count - 1 inSection:0];
    [self.tableView scrollToRowAtIndexPath:ip atScrollPosition:UITableViewScrollPositionBottom animated:YES];
}

- (void)sendMessage
{
    NSString *text = _inputField.text;
    if (!text || text.length == 0) return;

    QQNetwork *net = [QQNetwork shared];
    NSString *action = self.isGroup ? @"/send_group_msg" : @"/send_private_msg";
    NSDictionary *params = self.isGroup
        ? @{@"group_id": self.targetId, @"message": text, @"auto_escape": @"false"}
        : @{@"user_id": self.targetId, @"message": text, @"auto_escape": @"false"};

    [net httpPost:action params:params
          success:^(id json) {
              // 本地乐观显示一条自己发的消息
              NSDictionary *event = @{
                  @"post_type": @"message",
                  @"message_type": self.isGroup ? @"group" : @"private",
                  @"user_id": @"self",
                  @"group_id": self.isGroup ? self.targetId : @"",
                  @"message": text,
                  @"message_id": @0
              };
              QQMessage *msg = [[[QQMessage alloc] initWithEvent:event isSelf:YES] autorelease];
              [self.messages addObject:msg];
              [self.tableView reloadData];
              [self _scrollToBottom];
              _inputField.text = @"";
          } failure:^(NSError *e) {
              UIAlertView *alert = [[[UIAlertView alloc] initWithTitle:@"发送失败"
                                                               message:e.localizedDescription
                                                              delegate:nil
                                                      cancelButtonTitle:@"好"
                                                      otherButtonTitles:nil] autorelease];
              [alert show];
          }];
}

- (BOOL)textFieldShouldReturn:(UITextField *)tf
{
    [self sendMessage];
    return YES;
}

#pragma mark - Table view

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section
{
    return self.messages.count;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *kSelf = @"Self";
    static NSString *kOther = @"Other";
    QQMessage *msg = [self.messages objectAtIndex:ip.row];
    NSString *idStr = msg.isSelf ? kSelf : kOther;
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:idStr];
    if (!cell) {
        cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                           reuseIdentifier:idStr] autorelease];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    // 修复：cell 复用时 self/other 两种样式会串色，每次都完整重置
    cell.textLabel.text = msg.message ?: @"";
    cell.textLabel.font = [UIFont systemFontOfSize:15];
    cell.textLabel.numberOfLines = 0;
    cell.detailTextLabel.text = msg.senderName ?: @"";
    cell.detailTextLabel.font = [UIFont systemFontOfSize:12];
    cell.detailTextLabel.textColor = [UIColor grayColor];
    cell.contentView.backgroundColor = [UIColor clearColor];

    if (msg.isSelf) {
        cell.textLabel.textAlignment = NSTextAlignmentRight;
        cell.textLabel.textColor = [UIColor whiteColor];
        cell.contentView.backgroundColor = [UIColor colorWithRed:0.0 green:0.48 blue:1.0 alpha:1];
    } else {
        cell.textLabel.textAlignment = NSTextAlignmentLeft;
        cell.textLabel.textColor = [UIColor blackColor];
        cell.contentView.backgroundColor = [UIColor whiteColor];
    }
    return cell;
}

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip
{
    QQMessage *msg = [self.messages objectAtIndex:ip.row];
    CGFloat h = [msg.message sizeWithFont:[UIFont systemFontOfSize:15]
                constrainedToSize:CGSizeMake(240, 9999)
                lineBreakMode:NSLineBreakByWordWrapping].height;
    return MAX(h + 34, 50);
}

@end
