#import "FXChatVC.h"
#import <QuartzCore/QuartzCore.h>
#import "FXNetwork.h"
#import "FXStore.h"
#import "FXCache.h"
#import "FYTheme.h"
#import "FYDialog.h"
#import "FYIconView.h"

@interface FXBubbleCell : UITableViewCell
{
    UILabel *_bubble;
    UILabel *_status;
    BOOL _mine;
}
- (void)setMessage:(NSDictionary *)m me:(NSString *)me width:(CGFloat)width;
+ (CGFloat)heightForMessage:(NSDictionary *)m me:(NSString *)me width:(CGFloat)width;
@end

@implementation FXBubbleCell
- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid
{
    self = [super initWithStyle:style reuseIdentifier:rid];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = [FYTheme canvas];
        _bubble = [[UILabel alloc] initWithFrame:CGRectZero];
        _bubble.numberOfLines = 0;
        _bubble.font = [FYTheme fontBody];
        _bubble.layer.cornerRadius = 12;
        _bubble.layer.masksToBounds = YES;
        [self.contentView addSubview:_bubble];
        _status = [[UILabel alloc] initWithFrame:CGRectZero];
        _status.font = [FYTheme fontCaption];
        _status.textColor = [FYTheme inkSub];
        _status.backgroundColor = [UIColor clearColor];
        [self.contentView addSubview:_status];
    }
    return self;
}
+ (CGFloat)heightForMessage:(NSDictionary *)m me:(NSString *)me width:(CGFloat)width
{
    NSString *text = [m objectForKey:@"text"] ?: @"";
    CGFloat maxW = width - 96;
    CGSize s = [text sizeWithFont:[FYTheme fontBody]
                constrainedToSize:CGSizeMake(maxW, 1200)
                    lineBreakMode:NSLineBreakByWordWrapping];
    return MAX(48, s.height + 32);
}
- (void)setMessage:(NSDictionary *)m me:(NSString *)me width:(CGFloat)width
{
    NSString *text = [m objectForKey:@"text"] ?: @"";
    _mine = [[m objectForKey:@"from_qq"] isEqualToString:me];
    CGFloat maxW = width - 96;
    CGSize s = [text sizeWithFont:[FYTheme fontBody]
                constrainedToSize:CGSizeMake(maxW, 1200)
                    lineBreakMode:NSLineBreakByWordWrapping];
    CGFloat bw = MAX(44, s.width + 22);
    CGFloat bh = s.height + 18;
    CGFloat x = _mine ? (width - 12 - bw) : 12;
    _bubble.frame = CGRectMake(x, 8, bw, bh);
    _bubble.text = text;
    _bubble.textColor = _mine ? [UIColor whiteColor] : [FYTheme ink];
    _bubble.backgroundColor = _mine ? [FYTheme accent] : [FYTheme surface];
    _bubble.layer.borderWidth = _mine ? 0 : 1;
    _bubble.layer.borderColor = [[FYTheme line] CGColor];
    NSString *mode = [[m objectForKey:@"mode"] isEqualToString:@"relay"] ? @"机器人转达" : @"原生";
    NSString *st = [[m objectForKey:@"status"] isEqualToString:@"read"] ? @"已读" :
                   ([[m objectForKey:@"status"] isEqualToString:@"relayed"] ? @"已转达" : @"已发送");
    _status.text = [NSString stringWithFormat:@"%@ · %@", mode, st];
    _status.frame = CGRectMake(_mine ? width - 150 : 12, 8 + bh + 2, 138, 14);
    _status.textAlignment = _mine ? NSTextAlignmentRight : NSTextAlignmentLeft;
}
- (void)dealloc { [_bubble release]; [_status release]; [super dealloc]; }
@end

@implementation FXChatVC
{
    NSString *_peerQQ;
    NSString *_nick;
    BOOL _native;
    UITableView *_tv;
    UIView *_bar;
    UITextView *_input;
    UIButton *_sendB;
    NSTimer *_timer;
    CGFloat _kbH;
    NSInteger _lastId;
}
- (id)initWithPeerQQ:(NSString *)peerQQ nick:(NSString *)nick native:(BOOL)native
{
    self = [super init];
    if (self) {
        _peerQQ = [peerQQ copy];
        _nick = [nick copy];
        _native = native;
        self.title = nick.length ? nick : (peerQQ ?: @"聊天");
    }
    return self;
}
- (NSString *)topRightTitle { return @"模式"; }
- (void)topRightAction
{
    FYAlertView *a = [[FYAlertView alloc] initWithTitle:(_native ? @"原生聊天" : @"机器人转达")
        message:(_native ? @"对方已注册枫信：消息直接送达对方应用，无需 QQ 机器人中转。"
                : @"对方尚未注册枫信：你发的消息由 QQ 机器人转达到对方 QQ，对方回复后机器人会自动送回这里。")
        delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
    [a show]; [a release];
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [FYTheme canvas];
    CGFloat vw = self.view.bounds.size.width, vh = self.view.bounds.size.height;
    CGFloat top = ([[[UIDevice currentDevice] systemVersion] floatValue] >= 7.0) ? 20 : 0;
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
    UILabel *modeL = [[[UILabel alloc] initWithFrame:CGRectMake(12, 6, vw - 24, 18)] autorelease];
    modeL.text = _native ? @"● 原生聊天（对方已注册枫信）" : @"○ 机器人转达（对方未注册枫信）";
    modeL.font = [FYTheme fontCaption];
    modeL.textColor = [FYTheme accent];
    modeL.backgroundColor = [UIColor clearColor];
    [_bar addSubview:modeL];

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

    _sendB = [UIButton buttonWithType:UIButtonTypeCustom];
    _sendB.frame = CGRectMake(vw - 62, 34, 52, 46);
    _sendB.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    _sendB.backgroundColor = [FYTheme accent];
    _sendB.layer.cornerRadius = 10;
    [_sendB setTitle:@"发送" forState:UIControlStateNormal];
    [_sendB.titleLabel setFont:[FYTheme fontBody]];
    [_sendB setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [_sendB addTarget:self action:@selector(sendTap) forControlEvents:UIControlEventTouchUpInside];
    [_bar addSubview:_sendB];
    [self.view addSubview:_bar];
    (void)top;

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(kbShow:)
                                                 name:UIKeyboardWillShowNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(kbHide:)
                                                 name:UIKeyboardWillHideNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reloadData)
                                                 name:FX_DATA_CHANGED object:nil];
    _timer = [NSTimer scheduledTimerWithTimeInterval:4 target:self selector:@selector(pull)
                                            userInfo:nil repeats:YES];
    [self reloadData];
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
    NSInteger n = (NSInteger)[_tv numberOfRowsInSection:0];
    if (n > 0) [_tv scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:n - 1 inSection:0]
                         atScrollPosition:UITableViewScrollPositionBottom animated:NO];
}
- (void)pull
{
    if (![FXStore qq].length) return;
    [FXNetwork pull:[FXStore qq] since:[FXCache shared].lastId completion:^(NSArray *msgs, NSError *err) {
        if (msgs.count) [[FXCache shared] addMessages:msgs];
    }];
}
- (void)reloadData
{
    [_tv reloadData];
    [self scrollBottom];
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s
{
    return (NSInteger)[[FXCache shared] messagesWith:_peerQQ].count;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *cid = @"fxbubble";
    FXBubbleCell *c = [tv dequeueReusableCellWithIdentifier:cid];
    if (!c) c = [[[FXBubbleCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid] autorelease];
    NSDictionary *m = [[[FXCache shared] messagesWith:_peerQQ] objectAtIndex:ip.row];
    [c setMessage:m me:[FXStore qq] width:tv.bounds.size.width];
    return c;
}
- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip
{
    NSDictionary *m = [[[FXCache shared] messagesWith:_peerQQ] objectAtIndex:ip.row];
    return [FXBubbleCell heightForMessage:m me:[FXStore qq] width:tv.bounds.size.width];
}
- (void)sendTap
{
    NSString *txt = [_input.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!txt.length) return;
    _input.text = @"";
    [_input resignFirstResponder];
    [[FYLoadingView showInView:self.view text:@"正在发送…"] setProgress:0.2];
    [FXNetwork sendFrom:[FXStore qq] to:_peerQQ text:txt
             completion:^(NSDictionary *json, NSError *err) {
        [FYLoadingView hideInView:self.view];
        NSDictionary *m = [json objectForKey:@"message"];
        if (err || ![m isKindOfClass:[NSDictionary class]]) {
            _input.text = txt;
            FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"发送失败" message:@"请检查网络后重试"
                                                       delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
            [a show]; [a release];
            return;
        }
        [[FXCache shared] addMessages:[NSArray arrayWithObject:m]];
        _native = [[m objectForKey:@"mode"] isEqualToString:@"native"];
        [self reloadData];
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
    [_peerQQ release]; [_nick release]; [_tv release]; [_bar release]; [_input release];
    [super dealloc];
}
@end
