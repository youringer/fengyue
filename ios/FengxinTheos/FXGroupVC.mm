#import "FXGroupVC.h"
#import <QuartzCore/QuartzCore.h>
#import "FXNetwork.h"
#import "FXStore.h"
#import "FYTheme.h"
#import "FYDialog.h"

@interface FXGroupBubbleCell : UITableViewCell
{
    UILabel *_nameL;
    UILabel *_bubble;
    BOOL _mine;
}
- (void)setMessage:(NSDictionary *)m me:(NSString *)me width:(CGFloat)width;
+ (CGFloat)heightForMessage:(NSDictionary *)m me:(NSString *)me width:(CGFloat)width;
@end

@implementation FXGroupBubbleCell
- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid
{
    self = [super initWithStyle:style reuseIdentifier:rid];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = [FYTheme canvas];
        _nameL = [[UILabel alloc] initWithFrame:CGRectZero];
        _nameL.font = [FYTheme fontCaption];
        _nameL.textColor = [FYTheme inkSub];
        _nameL.backgroundColor = [UIColor clearColor];
        [self.contentView addSubview:_nameL];
        _bubble = [[UILabel alloc] initWithFrame:CGRectZero];
        _bubble.numberOfLines = 0;
        _bubble.font = [FYTheme fontBody];
        _bubble.layer.cornerRadius = 12;
        _bubble.layer.masksToBounds = YES;
        [self.contentView addSubview:_bubble];
    }
    return self;
}
+ (NSString *)displayText:(NSDictionary *)m
{
    NSString *src = [m objectForKey:@"source"] ?: @"qq";
    NSString *raw = [m objectForKey:@"raw"] ?: @"";
    NSString *text = [m objectForKey:@"text"] ?: @"";
    return [src isEqualToString:@"app"] ? (raw.length ? raw : text) : text;
}
+ (CGFloat)heightForMessage:(NSDictionary *)m me:(NSString *)me width:(CGFloat)width
{
    NSString *text = [self displayText:m];
    CGSize s = [text sizeWithFont:[FYTheme fontBody]
                constrainedToSize:CGSizeMake(width - 92, 1200)
                    lineBreakMode:NSLineBreakByWordWrapping];
    return MAX(56, s.height + 40);
}
- (void)setMessage:(NSDictionary *)m me:(NSString *)me width:(CGFloat)width
{
    NSString *src = [m objectForKey:@"source"] ?: @"qq";
    NSString *text = [[self class] displayText:m];
    NSString *sender = [m objectForKey:@"sender_name"] ?: [m objectForKey:@"sender_user"] ?:
                       [m objectForKey:@"sender_qq"] ?: @"群友";
    _mine = [src isEqualToString:@"app"] && [[m objectForKey:@"sender_user"] isEqualToString:me];
    CGSize s = [text sizeWithFont:[FYTheme fontBody]
                constrainedToSize:CGSizeMake(width - 92, 1200)
                    lineBreakMode:NSLineBreakByWordWrapping];
    CGFloat bw = MAX(44, s.width + 22);
    CGFloat bh = s.height + 18;
    CGFloat x = _mine ? (width - 12 - bw) : 12;
    _bubble.frame = CGRectMake(x, 24, bw, bh);
    _bubble.text = text;
    _bubble.textColor = _mine ? [UIColor whiteColor] : [FYTheme ink];
    _bubble.backgroundColor = _mine ? [FYTheme accent] : [FYTheme surface];
    _bubble.layer.borderWidth = _mine ? 0 : 1;
    _bubble.layer.borderColor = [[FYTheme line] CGColor];
    NSString *tag = [src isEqualToString:@"app"] ? @"App" : @"QQ群";
    _nameL.text = [NSString stringWithFormat:@"%@ · %@", sender, tag];
    _nameL.frame = CGRectMake(_mine ? width - 180 : 12, 6, 168, 15);
    _nameL.textAlignment = _mine ? NSTextAlignmentRight : NSTextAlignmentLeft;
}
- (void)dealloc { [_nameL release]; [_bubble release]; [super dealloc]; }
@end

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
        message:[NSString stringWithFormat:@"默认群 %@（枫系列软件交流群）。\n在应用内发消息，群里显示「%@: 内容」；群里其他人发的消息会自动同步回这里。\n给机器人发「注册枫信 用户名 密码」即可注册。",
                 [FXStore defaultGroup], [FXStore user]]
        delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
    [a show]; [a release];
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [FYTheme canvas];
    CGFloat vw = self.view.bounds.size.width, vh = self.view.bounds.size.height;
    _tv = [[UITableView alloc] initWithFrame:CGRectMake(0, 64, vw, vh - 64 - 96)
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
    hint.text = [NSString stringWithFormat:@"默认群 %@ · 发送后显示为「%@: 内容」",
                 [FXStore defaultGroup], [FXStore user]];
    hint.font = [FYTheme fontCaption];
    hint.textColor = [FYTheme inkSub];
    hint.backgroundColor = [UIColor clearColor];
    [_bar addSubview:hint];

    _input = [[UITextView alloc] initWithFrame:CGRectMake(10, 30, vw - 78, 54)];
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
    sendB.frame = CGRectMake(vw - 62, 34, 52, 46);
    sendB.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    sendB.backgroundColor = [FYTheme accent];
    sendB.layer.cornerRadius = 10;
    [sendB setTitle:@"发送" forState:UIControlStateNormal];
    [sendB.titleLabel setFont:[FYTheme fontBody]];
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
    _tv.frame = CGRectMake(0, 64, self.view.bounds.size.width, vh - 64 - 96 - _kbH);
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
    [FXNetwork groupMessagesSince:_lastId completion:^(NSArray *items, NSError *err) {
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
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s
{
    return (NSInteger)_msgs.count;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *cid = @"fxgbubble";
    FXGroupBubbleCell *c = [tv dequeueReusableCellWithIdentifier:cid];
    if (!c) c = [[[FXGroupBubbleCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid] autorelease];
    [c setMessage:[_msgs objectAtIndex:ip.row] me:[FXStore user] width:tv.bounds.size.width];
    return c;
}
- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip
{
    return [FXGroupBubbleCell heightForMessage:[_msgs objectAtIndex:ip.row]
                                            me:[FXStore user] width:tv.bounds.size.width];
}
- (void)sendTap
{
    NSString *txt = [_input.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!txt.length) return;
    _input.text = @"";
    [_input resignFirstResponder];
    [[FYLoadingView showInView:self.view text:@"正在发到群…"] setProgress:0.2];
    [FXNetwork groupSendUser:[FXStore user] password:[FXStore password] text:txt
                  completion:^(NSDictionary *json, NSError *err) {
        [FYLoadingView hideInView:self.view];
        NSDictionary *m = [json objectForKey:@"message"];
        if (err || [[json objectForKey:@"code"] integerValue] != 0 || ![m isKindOfClass:[NSDictionary class]]) {
            _input.text = txt;
            FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"发送失败"
                message:[json objectForKey:@"msg"] ?: @"请检查网络或重新登录"
                delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
            [a show]; [a release];
            return;
        }
        NSInteger mid = [[m objectForKey:@"id"] integerValue];
        if (mid > _lastId) {
            [_msgs addObject:m];
            _lastId = mid;
            [FXStore setLastGroupMsgId:_lastId];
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
    [_tv release]; [_bar release]; [_input release]; [_msgs release];
    [super dealloc];
}
@end
