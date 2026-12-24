#import "CBChatVC.h"
#import <QuartzCore/QuartzCore.h>
#import "CBTheme.h"
#import "CBNetwork.h"

#define CB_MODELS @[@"kilo-auto/free", @"kilo-auto/efficient", @"kilo-auto/balanced", @"kilo-auto/frontier", \
    @"openrouter/free", @"openrouter/auto", @"openrouter/auto-code", @"nvidia/nemotron-3.5-super-vl:free", \
    @"particle-ai/particle-1:free", @"nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free", \
    @"upstage/solar-mini-4-5-free", @"prime-intellect/intellect-4:free", @"liquid/lfm-3-1.7b:free", \
    @"recursive/flint-v1.1:free", @"scaledown/toolcall:free", @"google/lyria-3-pro-preview"]

#define CB_VISION @[@"kilo-auto/free", @"kilo-auto/efficient", @"kilo-auto/balanced", @"kilo-auto/frontier", \
    @"openrouter/free", @"openrouter/auto", @"openrouter/auto-code", @"nvidia/nemotron-3.5-super-vl:free", \
    @"particle-ai/particle-1:free", @"nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free", @"google/lyria-3-pro-preview"]

static NSString *CBStr(id v, NSString *d) { return [v isKindOfClass:[NSString class]] ? v : (d ?: @""); }

@interface CBBubbleCell : UITableViewCell
{
    UILabel *_bubble;
    UILabel *_avatar;
    UIImageView *_img;
    BOOL _mine;
}
- (void)setMessage:(NSDictionary *)m width:(CGFloat)width;
+ (CGFloat)heightForMessage:(NSDictionary *)m width:(CGFloat)width;
@end

@implementation CBBubbleCell
- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid
{
    self = [super initWithStyle:style reuseIdentifier:rid];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = [CBTheme bg];
        _avatar = [[UILabel alloc] initWithFrame:CGRectMake(10, 10, 28, 28)];
        _avatar.text = @"✦";
        _avatar.font = [UIFont boldSystemFontOfSize:16];
        _avatar.textColor = [UIColor whiteColor];
        _avatar.backgroundColor = [CBTheme blue];
        _avatar.textAlignment = NSTextAlignmentCenter;
        _avatar.layer.cornerRadius = 14;
        _avatar.layer.masksToBounds = YES;
        [self.contentView addSubview:_avatar];
        _bubble = [[UILabel alloc] initWithFrame:CGRectZero];
        _bubble.numberOfLines = 0;
        _bubble.font = [CBTheme fontBody];
        _bubble.layer.cornerRadius = [CBTheme radius];
        _bubble.layer.masksToBounds = YES;
        [self.contentView addSubview:_bubble];
        _img = [[UIImageView alloc] initWithFrame:CGRectZero];
        _img.contentMode = UIViewContentModeScaleAspectFit;
        _img.layer.cornerRadius = 10;
        _img.layer.masksToBounds = YES;
        [self.contentView addSubview:_img];
    }
    return self;
}
+ (CGFloat)heightForMessage:(NSDictionary *)m width:(CGFloat)width
{
    NSString *text = CBStr([m objectForKey:@"text"], @"");
    NSString *b64 = CBStr([m objectForKey:@"img"], @"");
    CGFloat maxW = width - 92;
    CGFloat h = 10;
    if (b64.length) h += MIN(150, maxW * 0.75) + 6;
    if (text.length) {
        CGSize s = [text sizeWithFont:[CBTheme fontBody] constrainedToSize:CGSizeMake(maxW - 24, 3000)
                        lineBreakMode:NSLineBreakByWordWrapping];
        h += s.height + 20;
    }
    return MAX(48, h + 8);
}
- (void)setMessage:(NSDictionary *)m width:(CGFloat)width
{
    _mine = [[m objectForKey:@"role"] isEqualToString:@"user"];
    _avatar.hidden = _mine;
    NSString *text = CBStr([m objectForKey:@"text"], @"");
    NSString *b64 = CBStr([m objectForKey:@"img"], @"");
    CGFloat maxW = width - 92;
    CGFloat y = 10;
    if (b64.length) {
        NSData *d = [NSData dataFromBase64String:b64];
        UIImage *im = [UIImage imageWithData:d];
        CGFloat ih = MIN(150, maxW * 0.75);
        CGFloat iw = MIN(maxW, ih * im.size.width / MAX(1, im.size.height));
        _img.frame = CGRectMake(_mine ? width - 12 - iw : 44, y, iw, ih);
        _img.image = im;
        _img.hidden = NO;
        y += ih + 6;
    } else {
        _img.hidden = YES;
        _img.image = nil;
    }
    if (text.length) {
        CGSize s = [text sizeWithFont:[CBTheme fontBody] constrainedToSize:CGSizeMake(maxW - 24, 3000)
                        lineBreakMode:NSLineBreakByWordWrapping];
        CGFloat bw = MIN(maxW, s.width + 24);
        _bubble.frame = CGRectMake(_mine ? width - 12 - bw : 44, y, bw, s.height + 20);
        _bubble.text = text;
        _bubble.textColor = _mine ? [UIColor whiteColor] : [CBTheme ink];
        _bubble.backgroundColor = _mine ? [CBTheme blue] : [CBTheme card];
        _bubble.hidden = NO;
    } else {
        _bubble.hidden = YES;
    }
}
- (void)dealloc { [_bubble release]; [_avatar release]; [_img release]; [super dealloc]; }
@end

@implementation CBChatVC
{
    NSMutableArray *_sessions;   // @{@"id", @"title", @"model", @"msgs":[...]}
    NSInteger _cur;
    NSMutableArray *_msgs;       // 当前会话消息
    NSString *_model;
    UITableView *_tv;
    UITextView *_input;
    UILabel *_modelL;
    UIView *_drawer;
    UITableView *_drawerTV;
    UIView *_mask;
    BOOL _drawerOpen;
    BOOL _streaming;
    NSString *_pendingImg;
    CGFloat _kbH;
    CGFloat _top;
}

- (id)init
{
    self = [super init];
    if (self) {
        self.title = @"ChatBox";
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        NSArray *saved = [ud arrayForKey:@"cb_sessions"];
        _sessions = saved ? [[NSMutableArray alloc] initWithArray:saved] : [[NSMutableArray alloc] init];
        if (!_sessions.count) [self newSession];
        _cur = 0;
        _model = [[_sessions objectAtIndex:0] objectForKey:@"model"] ?: @"kilo-auto/free";
        _model = [_model copy];
        _msgs = [[[(_sessions objectAtIndex:0) objectForKey:@"msgs"] mutableCopy] retain];
        _kbH = 0;
    }
    return self;
}

- (void)newSession
{
    NSMutableDictionary *s = [NSMutableDictionary dictionaryWithObjectsAndKeys:
                              [NSString stringWithFormat:@"%lld", (long long)[[NSDate date] timeIntervalSince1970]], @"id",
                              @"新对话", @"title",
                              (_model ?: @"kilo-auto/free"), @"model",
                              [NSMutableArray array], @"msgs", nil];
    [_sessions insertObject:s atIndex:0];
    [self saveSessions];
}
- (void)saveSessions
{
    if (_cur >= 0 && _cur < (NSInteger)_sessions.count) {
        NSMutableDictionary *s = [NSMutableDictionary dictionaryWithDictionary:[_sessions objectAtIndex:_cur]];
        [s setObject:[NSArray arrayWithArray:_msgs] forKey:@"msgs"];
        [_sessions replaceObjectAtIndex:_cur withObject:s];
    }
    [[NSUserDefaults standardUserDefaults] setObject:_sessions forKey:@"cb_sessions"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [CBTheme bg];
    CGFloat vw = self.view.bounds.size.width, vh = self.view.bounds.size.height;
    CGFloat top = 0;
    if ([[[UIDevice currentDevice] systemVersion] floatValue] >= 7.0) top = 20;
    _top = top;

    // DeepSeek 风格顶栏：≡ / ChatBox + 模型 / ＋
    UIView *nav = [[[UIView alloc] initWithFrame:CGRectMake(0, top, vw, 52)] autorelease];
    nav.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    nav.backgroundColor = [CBTheme card];
    UIView *nl = [[[UIView alloc] initWithFrame:CGRectMake(0, 51, vw, 1)] autorelease];
    nl.backgroundColor = [CBTheme line];
    [nav addSubview:nl];
    UIButton *menuB = [UIButton buttonWithType:UIButtonTypeCustom];
    menuB.frame = CGRectMake(0, 0, 52, 52);
    [menuB setTitle:@"≡" forState:UIControlStateNormal];
    [menuB.titleLabel setFont:[UIFont boldSystemFontOfSize:24]];
    [menuB setTitleColor:[CBTheme blue] forState:UIControlStateNormal];
    [menuB addTarget:self action:@selector(toggleDrawer) forControlEvents:UIControlEventTouchUpInside];
    [nav addSubview:menuB];
    UIButton *modelB = [UIButton buttonWithType:UIButtonTypeCustom];
    modelB.frame = CGRectMake(60, 4, vw - 120, 44);
    modelB.backgroundColor = [UIColor clearColor];
    [modelB addTarget:self action:@selector(pickModel) forControlEvents:UIControlEventTouchUpInside];
    UILabel *t = [[[UILabel alloc] initWithFrame:CGRectMake(0, 2, vw - 120, 22)] autorelease];
    t.text = @"ChatBox";
    t.font = [CBTheme fontTitle];
    t.textColor = [CBTheme ink];
    t.textAlignment = NSTextAlignmentCenter;
    t.backgroundColor = [UIColor clearColor];
    [modelB addSubview:t];
    _modelL = [[UILabel alloc] initWithFrame:CGRectMake(0, 24, vw - 120, 16)];
    _modelL.text = [NSString stringWithFormat:@"%@ ›", _model];
    _modelL.font = [CBTheme fontSub];
    _modelL.textColor = [CBTheme blue];
    _modelL.textAlignment = NSTextAlignmentCenter;
    _modelL.backgroundColor = [UIColor clearColor];
    [modelB addSubview:_modelL];
    [nav addSubview:modelB];
    UIButton *plusB = [UIButton buttonWithType:UIButtonTypeCustom];
    plusB.frame = CGRectMake(vw - 52, 0, 52, 52);
    [plusB setTitle:@"＋" forState:UIControlStateNormal];
    [plusB.titleLabel setFont:[UIFont boldSystemFontOfSize:24]];
    [plusB setTitleColor:[CBTheme blue] forState:UIControlStateNormal];
    [plusB addTarget:self action:@selector(newChat) forControlEvents:UIControlEventTouchUpInside];
    [nav addSubview:plusB];
    [self.view addSubview:nav];

    // 聊天列表
    _tv = [[UITableView alloc] initWithFrame:CGRectMake(0, top + 52, vw, vh - top - 52 - 64) style:UITableViewStylePlain];
    _tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _tv.dataSource = self; _tv.delegate = self;
    _tv.backgroundColor = [CBTheme bg];
    _tv.separatorStyle = UITableViewCellSeparatorStyleNone;
    [self.view addSubview:_tv];

    // 底部输入区
    UIView *bar = [[[UIView alloc] initWithFrame:CGRectMake(0, vh - 64, vw, 64)] autorelease];
    bar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    bar.backgroundColor = [CBTheme card];
    UIView *bl = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, vw, 1)] autorelease];
    bl.backgroundColor = [CBTheme line];
    [bar addSubview:bl];
    UIButton *pic = [UIButton buttonWithType:UIButtonTypeCustom];
    pic.frame = CGRectMake(8, 12, 40, 40);
    pic.backgroundColor = [CBTheme bg];
    pic.layer.cornerRadius = 20;
    [pic setTitle:@"＋" forState:UIControlStateNormal];
    [pic.titleLabel setFont:[UIFont boldSystemFontOfSize:22]];
    [pic setTitleColor:[CBTheme blue] forState:UIControlStateNormal];
    [pic addTarget:self action:@selector(pickImage) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:pic];
    _input = [[UITextView alloc] initWithFrame:CGRectMake(56, 10, vw - 122, 44)];
    _input.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _input.font = [CBTheme fontBody];
    _input.textColor = [CBTheme ink];
    _input.backgroundColor = [CBTheme bg];
    _input.layer.cornerRadius = 12;
    _input.layer.borderWidth = 1;
    _input.layer.borderColor = [[CBTheme line] CGColor];
    _input.delegate = self;
    [bar addSubview:_input];
    UIButton *send = [UIButton buttonWithType:UIButtonTypeCustom];
    send.frame = CGRectMake(vw - 60, 12, 52, 40);
    send.backgroundColor = [CBTheme blue];
    send.layer.cornerRadius = 12;
    [send setTitle:@"发送" forState:UIControlStateNormal];
    [send setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    send.titleLabel.font = [CBTheme fontBody];
    [send addTarget:self action:@selector(send) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:send];
    [self.view addSubview:bar];

    // 会话抽屉
    _mask = [[UIView alloc] initWithFrame:self.view.bounds];
    _mask.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _mask.backgroundColor = [UIColor colorWithWhite:0 alpha:.35];
    _mask.hidden = YES;
    [self.view addSubview:_mask];
    UITapGestureRecognizer *mt = [[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(toggleDrawer)] autorelease];
    [_mask addGestureRecognizer:mt];
    _drawer = [[UIView alloc] initWithFrame:CGRectMake(-250, 0, 250, vh)];
    _drawer.backgroundColor = [CBTheme card];
    _drawer.autoresizingMask = UIViewAutoresizingFlexibleHeight;
    UILabel *dh = [[[UILabel alloc] initWithFrame:CGRectMake(14, top + 14, 220, 24)] autorelease];
    dh.text = @"历史对话";
    dh.font = [CBTheme fontTitle];
    dh.textColor = [CBTheme ink];
    dh.backgroundColor = [UIColor clearColor];
    [_drawer addSubview:dh];
    _drawerTV = [[UITableView alloc] initWithFrame:CGRectMake(0, top + 46, 250, vh - top - 46) style:UITableViewStylePlain];
    _drawerTV.autoresizingMask = UIViewAutoresizingFlexibleHeight;
    _drawerTV.dataSource = self; _drawerTV.delegate = self;
    _drawerTV.backgroundColor = [CBTheme card];
    _drawerTV.separatorStyle = UITableViewCellSeparatorStyleSingleLine;
    [_drawer addSubview:_drawerTV];
    [self.view addSubview:_drawer];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(kbWillShow:)
                                                 name:UIKeyboardWillShowNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(kbWillHide:)
                                                 name:UIKeyboardWillHideNotification object:nil];
    [_tv reloadData];
}

- (void)kbWillShow:(NSNotification *)n
{
    NSValue *v = [[n userInfo] objectForKey:UIKeyboardFrameEndUserInfoKey];
    _kbH = [v CGRectValue].size.height;
    [self layoutInput];
}
- (void)kbWillHide:(NSNotification *)n { _kbH = 0; [self layoutInput]; }
- (void)layoutInput
{
    CGFloat vh = self.view.bounds.size.height;
    _tv.frame = CGRectMake(0, _top + 52, self.view.bounds.size.width, vh - _top - 52 - 64 - _kbH);
    for (UIView *v in self.view.subviews) {
        if (v == _input.superview) {
            v.frame = CGRectMake(0, vh - 64 - _kbH, self.view.bounds.size.width, 64);
            break;
        }
    }
    [self scrollBottom];
}

- (void)newChat
{
    [self newSession];
    _cur = 0;
    [_model release]; _model = [@"kilo-auto/free" copy];
    [_msgs release]; _msgs = [[NSMutableArray alloc] init];
    _modelL.text = [NSString stringWithFormat:@"%@ ›", _model];
    [_tv reloadData];
    [_drawerTV reloadData];
    [self toggleDrawer];
}
- (void)pickModel
{
    UIActionSheet *s = [[UIActionSheet alloc] initWithTitle:@"选择模型（★支持视觉）" delegate:self
                                        cancelButtonTitle:@"取消" destructiveButtonTitle:nil otherButtonTitles:nil];
    NSArray *ms = CB_MODELS;
    for (NSString *m in ms) {
        BOOL vis = [CB_VISION containsObject:m];
        [s addButtonWithTitle:[NSString stringWithFormat:@"%@%@", (vis ? @"★ " : @""), m]];
    }
    s.tag = 1;
    [s showInView:self.view];
    [s release];
}
- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)b
{
    if (s.tag == 1 && b > 0 && b <= (NSInteger)[CB_MODELS count]) {
        [_model release];
        _model = [[[CB_MODELS objectAtIndex:b - 1] copy] retain];
        _modelL.text = [NSString stringWithFormat:@"%@ ›", _model];
        if (_cur >= 0 && _cur < (NSInteger)_sessions.count) {
            NSMutableDictionary *d = [NSMutableDictionary dictionaryWithDictionary:[_sessions objectAtIndex:_cur]];
            [d setObject:_model forKey:@"model"];
            [_sessions replaceObjectAtIndex:_cur withObject:d];
            [self saveSessions];
        }
    }
}
- (void)toggleDrawer
{
    _drawerOpen = !_drawerOpen;
    CGFloat vh = self.view.bounds.size.height;
    [UIView beginAnimations:nil context:nil];
    [UIView setAnimationDuration:0.22];
    _drawer.frame = CGRectMake(_drawerOpen ? 0 : -250, 0, 250, vh);
    _mask.hidden = !_drawerOpen;
    [UIView commitAnimations];
    if (_drawerOpen) [_drawerTV reloadData];
}
- (void)pickImage
{
    if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypePhotoLibrary]) return;
    UIImagePickerController *p = [[[UIImagePickerController alloc] init] autorelease];
    p.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
    p.delegate = self;
    [self presentModalViewController:p animated:YES];
}
- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary *)info
{
    UIImage *im = [info objectForKey:UIImagePickerControllerOriginalImage];
    NSData *jpg = UIImageJPEGRepresentation(im, 0.5);
    [_pendingImg release];
    _pendingImg = [[CBNetwork base64:jpg] copy];
    [self dismissModalViewControllerAnimated:YES];
    UIAlertView *a = [[UIAlertView alloc] initWithTitle:@"已选图片" message:@"点发送即可发给视觉模型（★）"
                                      delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
    [a show]; [a release];
}
- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker
{
    [self dismissModalViewControllerAnimated:YES];
}

- (void)send
{
    if (_streaming) return;
    NSString *text = [_input.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!text.length && !_pendingImg.length) return;
    [_input resignFirstResponder];
    NSMutableDictionary *um = [NSMutableDictionary dictionaryWithObjectsAndKeys:
                               @"user", @"role", text, @"text", _pendingImg ?: @"", @"img", nil];
    [_msgs addObject:um];
    if (_msgs.count == 1) {
        NSMutableDictionary *s = [NSMutableDictionary dictionaryWithDictionary:[_sessions objectAtIndex:_cur]];
        [s setObject:[text length] ? [text substringToIndex:MIN(20, text.length)] : @"图片对话" forKey:@"title"];
        [_sessions replaceObjectAtIndex:_cur withObject:s];
    }
    [_pendingImg release]; _pendingImg = nil;
    _input.text = @"";
    NSMutableDictionary *am = [NSMutableDictionary dictionaryWithObjectsAndKeys:
                               @"assistant", @"role", @"正在思考…", @"text", @"", @"img", nil];
    [_msgs addObject:am];
    [_tv reloadData];
    [self scrollBottom];
    [self saveSessions];

    NSMutableArray *apiMsgs = [NSMutableArray array];
    for (NSDictionary *m in _msgs) {
        NSString *role = [m objectForKey:@"role"];
        NSString *tx = [m objectForKey:@"text"] ?: @"";
        NSString *b64 = [m objectForKey:@"img"] ?: @"";
        if ([role isEqualToString:@"assistant"]) continue;
        if (b64.length && [CB_VISION containsObject:_model]) {
            NSString *uri = [NSString stringWithFormat:@"data:image/jpeg;base64,%@", b64];
            [apiMsgs addObject:@{@"role": role, @"content": @[@{@"type": @"text", @"text": tx},
                                                             @{@"type": @"image_url", @"image_url": @{@"url": uri}}]}];
        } else {
            [apiMsgs addObject:@{@"role": role, @"content": tx}];
        }
    }
    _streaming = YES;
    NSInteger aiRow = _msgs.count - 1;
    __block CBChatVC *me = self;
    [CBNetwork streamChat:apiMsgs model:_model
                    delta:^(NSString *chunk) {
        NSMutableDictionary *d = [me->_msgs objectAtIndex:aiRow];
        NSString *cur = [d objectForKey:@"text"] ?: @"";
        if ([cur isEqualToString:@"正在思考…"]) cur = @"";
        [d setObject:[cur stringByAppendingString:chunk] forKey:@"text"];
        [me->_tv reloadRowsAtIndexPaths:[NSArray arrayWithObject:[NSIndexPath indexPathForRow:aiRow inSection:0]]
                       withRowAnimation:UITableViewRowAnimationNone];
        [me scrollBottom];
    } complete:^(NSString *full, NSError *err) {
        me->_streaming = NO;
        NSMutableDictionary *d = [me->_msgs objectAtIndex:aiRow];
        if (err) {
            [d setObject:[NSString stringWithFormat:@"请求失败：%@", [err localizedDescription]] forKey:@"text"];
        } else if (![[d objectForKey:@"text"] length]) {
            [d setObject:@"（无回复，可换个模型试试）" forKey:@"text"];
        }
        [me->_tv reloadData];
        [me saveSessions];
        [me scrollBottom];
    }];
}

- (void)scrollBottom
{
    if (!_msgs.count) return;
    [_tv scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:_msgs.count - 1 inSection:0]
               atScrollPosition:UITableViewScrollPositionBottom animated:NO];
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s
{
    return tv == _drawerTV ? (NSInteger)_sessions.count : (NSInteger)_msgs.count;
}
- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip
{
    if (tv == _drawerTV) return 48;
    return [CBBubbleCell heightForMessage:[_msgs objectAtIndex:ip.row] width:tv.bounds.size.width];
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    if (tv == _drawerTV) {
        static NSString *idn = @"dcell";
        UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:idn];
        if (!c) c = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
        NSDictionary *s = [_sessions objectAtIndex:ip.row];
        c.textLabel.text = [s objectForKey:@"title"] ?: @"新对话";
        c.textLabel.font = [CBTheme fontBody];
        c.textLabel.textColor = (ip.row == _cur) ? [CBTheme blue] : [CBTheme ink];
        c.backgroundColor = [CBTheme card];
        return c;
    }
    static NSString *idn = @"bcell";
    CBBubbleCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[CBBubbleCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    [c setMessage:[_msgs objectAtIndex:ip.row] width:tv.bounds.size.width];
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    if (tv == _drawerTV) {
        [tv deselectRowAtIndexPath:ip animated:NO];
        [self saveSessions];
        _cur = ip.row;
        NSDictionary *s = [_sessions objectAtIndex:_cur];
        [_msgs release]; _msgs = [[s objectForKey:@"msgs"] mutableCopy];
        [_model release]; _model = [[s objectForKey:@"model"] ?: @"kilo-auto/free" copy];
        _modelL.text = [NSString stringWithFormat:@"%@ ›", _model];
        [_tv reloadData];
        [self scrollBottom];
        [self toggleDrawer];
    }
}
- (BOOL)tableView:(UITableView *)tv canEditRowAtIndexPath:(NSIndexPath *)ip { return tv == _drawerTV; }
- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)ip
{
    if (tv != _drawerTV || style != UITableViewCellEditingStyleDelete) return;
    [_sessions removeObjectAtIndex:ip.row];
    if (!_sessions.count) {
        [self newSession];
        _cur = 0;
        [_msgs release]; _msgs = [[NSMutableArray alloc] init];
    } else if (ip.row == _cur) {
        _cur = 0;
        [_msgs release]; _msgs = [[[_sessions objectAtIndex:0] objectForKey:@"msgs"] mutableCopy];
    } else if (ip.row < _cur) {
        _cur--;
    }
    [self saveSessions];
    [_tv reloadData];
    [_drawerTV reloadData];
}
- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_sessions release]; [_msgs release]; [_model release]; [_tv release]; [_input release];
    [_modelL release]; [_drawer release]; [_drawerTV release]; [_mask release]; [_pendingImg release];
    [super dealloc];
}
@end
