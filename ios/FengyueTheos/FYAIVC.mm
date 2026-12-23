#import "FYAIVC.h"
#import <QuartzCore/QuartzCore.h>
#import "FYTheme.h"

#define FY_KILO_BASE @"https://api.kilo.ai/api/gateway"
#define FY_KILO_KEY  @"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJlbnYiOiJwcm9kdWN0aW9uIiwia2lsb1VzZXJJZCI6IjdjMjE4MmQ5LTZmZDQtNGQ4YS04ODBhLWM1MTc0NjNhZDE4OCIsImFwaVRva2VuUGVwcGVyIjoiNDU3MTBjM2ItNzc5Zi00MjI1LTgwOTQtY2Q2NzExYTU5Y2YwIiwidmVyc2lvbiI6MywiaWF0IjoxNzk4MDQ0NTI0LCJleHAiOjE4MDA2MzY1MjR9.Kv1uC1quX2VCt_ZFKs0amh21s2JN89bebE0hdxwMTcY"

static NSString *FYBase64Encode(NSData *data)
{
    static const char *tbl = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    const unsigned char *bytes = (const unsigned char *)[data bytes];
    NSUInteger len = [data length];
    NSMutableString *out = [NSMutableString stringWithCapacity:((len + 2) / 3) * 4];
    for (NSUInteger i = 0; i < len; i += 3) {
        unsigned int v = bytes[i] << 16;
        if (i + 1 < len) v |= bytes[i + 1] << 8;
        if (i + 2 < len) v |= bytes[i + 2];
        unichar c[4];
        c[0] = tbl[(v >> 18) & 63];
        c[1] = tbl[(v >> 12) & 63];
        c[2] = (i + 1 < len) ? tbl[(v >> 6) & 63] : '=';
        c[3] = (i + 2 < len) ? tbl[v & 63] : '=';
        [out appendString:[NSString stringWithCharacters:c length:4]];
    }
    return out;
}

@interface FYAICell : UITableViewCell
{
    UILabel *_bubble;
    UIImageView *_img;
    BOOL _mine;
}
- (void)setText:(NSString *)text image:(UIImage *)image mine:(BOOL)mine width:(CGFloat)width;
+ (CGFloat)heightForText:(NSString *)text image:(UIImage *)image width:(CGFloat)width;
@end

@implementation FYAICell
- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid
{
    self = [super initWithStyle:style reuseIdentifier:rid];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = [FYTheme canvas];
        _bubble = [[UILabel alloc] initWithFrame:CGRectZero];
        _bubble.numberOfLines = 0;
        _bubble.font = [FYTheme fontBody];
        _bubble.layer.cornerRadius = 10;
        _bubble.layer.masksToBounds = YES;
        [self.contentView addSubview:_bubble];
        _img = [[UIImageView alloc] initWithFrame:CGRectZero];
        _img.contentMode = UIViewContentModeScaleAspectFit;
        _img.layer.cornerRadius = 8;
        _img.layer.masksToBounds = YES;
        [self.contentView addSubview:_img];
    }
    return self;
}
+ (CGFloat)heightForText:(NSString *)text image:(UIImage *)image width:(CGFloat)width
{
    CGFloat maxW = width - 76;
    CGFloat h = 8;
    if (image) h += MIN(160, maxW);
    if (text.length) {
        CGSize s = [text sizeWithFont:[FYTheme fontBody] constrainedToSize:CGSizeMake(maxW - 20, 2000)
                        lineBreakMode:NSLineBreakByWordWrapping];
        h += s.height + 18;
    }
    return MAX(44, h + 6);
}
- (void)setText:(NSString *)text image:(UIImage *)image mine:(BOOL)mine width:(CGFloat)width
{
    _mine = mine;
    CGFloat maxW = width - 76;
    CGFloat y = 8;
    if (image) {
        CGFloat ih = MIN(160, maxW * image.size.height / MAX(1, image.size.width));
        CGFloat iw = MIN(maxW, ih * image.size.width / MAX(1, image.size.height));
        _img.frame = CGRectMake(mine ? width - 12 - iw : 12, y, iw, ih);
        _img.image = image;
        _img.hidden = NO;
        y += ih + 6;
    } else {
        _img.hidden = YES;
        _img.image = nil;
    }
    if (text.length) {
        CGSize s = [text sizeWithFont:[FYTheme fontBody] constrainedToSize:CGSizeMake(maxW - 20, 2000)
                        lineBreakMode:NSLineBreakByWordWrapping];
        CGFloat bw = MIN(maxW, s.width + 20);
        _bubble.frame = CGRectMake(mine ? width - 12 - bw : 12, y, bw, s.height + 18);
        _bubble.text = text;
        _bubble.textColor = mine ? [UIColor whiteColor] : [FYTheme ink];
        _bubble.backgroundColor = mine ? [FYTheme accent] : [FYTheme surface];
        _bubble.textAlignment = NSTextAlignmentLeft;
        _bubble.hidden = NO;
    } else {
        _bubble.hidden = YES;
    }
}
- (void)dealloc { [_bubble release]; [_img release]; [super dealloc]; }
@end

@implementation FYAIVC
{
    NSArray *_models;
    NSArray *_visionModels;
    NSString *_model;
    NSMutableArray *_msgs;      // @{@"role":..., @"text":..., @"image":...}
    UITableView *_tv;
    UITextField *_input;
    UILabel *_modelL;
    NSURLConnection *_conn;
    NSMutableData *_buf;
    BOOL _loading;
    UIImage *_pendingImage;
}

- (id)init
{
    self = [super init];
    if (self) {
        self.title = @"AI 助手";
        _models = [[NSArray alloc] initWithObjects:
                   @"kilo-auto/free", @"kilo-auto/efficient", @"kilo-auto/balanced", @"kilo-auto/frontier",
                   @"openrouter/free", @"openrouter/auto", @"openrouter/auto-code", @"openrouter/auto-beta",
                   @"openrouter/fusion", @"openrouter/pareto-code", @"typesafe/jev-router", @"nvidia/switchyard",
                   @"upstage/solar-mini-4-5-free", @"prime-intellect/intellect-4:free",
                   @"~recursive/flint-latest:free", @"recursive/flint-v1.1:free", @"recursive/flint-v1.1",
                   @"scaledown/toolcall:free", @"scaledown/toolcall", @"liquid/lfm-3-1.7b:free",
                   @"particle-ai/particle-1:free", @"nvidia/nemotron-3.5-super-vl:free",
                   @"nvidia/nemotron-3.5-lightning:free", @"nvidia/nemotron-3-ultra-550b-a55b:free",
                   @"nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free",
                   @"google/lyria-4", @"google/lyria-3-pro-preview", @"google/lyria-3-clip-preview",
                   @"reflection/beam-contributor", @"stealth/glyph-cluster", nil];
        _visionModels = [[NSArray alloc] initWithObjects:
                         @"kilo-auto/free", @"kilo-auto/efficient", @"kilo-auto/balanced", @"kilo-auto/frontier",
                         @"openrouter/free", @"openrouter/auto", @"openrouter/auto-code", @"openrouter/auto-beta",
                         @"typesafe/jev-router", @"particle-ai/particle-1:free",
                         @"nvidia/nemotron-3.5-super-vl:free", @"nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free",
                         @"google/lyria-3-pro-preview", @"google/lyria-3-clip-preview", nil];
        _model = [@"kilo-auto/free" copy];
        _msgs = [[NSMutableArray alloc] init];
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [FYTheme canvas];
    CGFloat vw = self.view.bounds.size.width, vh = self.view.bounds.size.height;

    // 顶部模型条
    UIView *top = [[[UIView alloc] initWithFrame:CGRectMake(0, 44, vw, 44)] autorelease];
    top.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    top.backgroundColor = [FYTheme surface];
    UIView *tl = [[[UIView alloc] initWithFrame:CGRectMake(0, 43, vw, 1)] autorelease];
    tl.backgroundColor = [FYTheme line];
    [top addSubview:tl];
    UIButton *mb = [UIButton buttonWithType:UIButtonTypeCustom];
    mb.frame = CGRectMake(0, 0, vw, 44);
    mb.backgroundColor = [UIColor clearColor];
    _modelL = [[UILabel alloc] initWithFrame:CGRectMake(12, 8, vw - 24, 28)];
    _modelL.font = [FYTheme fontBody];
    _modelL.textColor = [FYTheme ink];
    _modelL.textAlignment = NSTextAlignmentCenter;
    _modelL.backgroundColor = [UIColor clearColor];
    _modelL.text = [NSString stringWithFormat:@"模型：%@ ›", _model];
    [mb addSubview:_modelL];
    [mb addTarget:self action:@selector(pickModel) forControlEvents:UIControlEventTouchUpInside];
    [top addSubview:mb];
    [self.view addSubview:top];

    // 对话气泡列表
    _tv = [[UITableView alloc] initWithFrame:CGRectMake(0, 88, vw, vh - 88 - 52)
                                       style:UITableViewStylePlain];
    _tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _tv.dataSource = self; _tv.delegate = self;
    _tv.backgroundColor = [FYTheme canvas];
    _tv.separatorStyle = UITableViewCellSeparatorStyleNone;
    [self.view addSubview:_tv];

    // 底部输入条（整块矩形热区）
    UIView *bar = [[[UIView alloc] initWithFrame:CGRectMake(0, vh - 52, vw, 52)] autorelease];
    bar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    bar.backgroundColor = [FYTheme surface];
    UIView *bl = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, vw, 1)] autorelease];
    bl.backgroundColor = [FYTheme line];
    [bar addSubview:bl];
    UIButton *pic = [UIButton buttonWithType:UIButtonTypeCustom];
    pic.frame = CGRectMake(6, 6, 44, 40);
    pic.backgroundColor = [FYTheme canvas];
    pic.layer.cornerRadius = 8;
    pic.layer.borderWidth = 1;
    pic.layer.borderColor = [[FYTheme cardBorder] CGColor];
    [pic setTitle:@"图" forState:UIControlStateNormal];
    [pic setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
    pic.titleLabel.font = [FYTheme fontBody];
    [pic addTarget:self action:@selector(pickImage) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:pic];
    _input = [[UITextField alloc] initWithFrame:CGRectMake(56, 6, vw - 122, 40)];
    _input.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _input.placeholder = @"问点什么…";
    _input.font = [FYTheme fontBody];
    _input.textColor = [FYTheme ink];
    _input.backgroundColor = [FYTheme canvas];
    _input.layer.cornerRadius = 8;
    _input.layer.borderWidth = 1;
    _input.layer.borderColor = [[FYTheme cardBorder] CGColor];
    _input.leftView = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, 8, 1)] autorelease];
    _input.leftViewMode = UITextFieldViewModeAlways;
    _input.returnKeyType = UIReturnKeySend;
    _input.delegate = self;
    [bar addSubview:_input];
    UIButton *send = [UIButton buttonWithType:UIButtonTypeCustom];
    send.frame = CGRectMake(vw - 60, 6, 54, 40);
    send.backgroundColor = [FYTheme accent];
    send.layer.cornerRadius = 8;
    [send setTitle:@"发送" forState:UIControlStateNormal];
    [send setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    send.titleLabel.font = [FYTheme fontBody];
    [send addTarget:self action:@selector(sendMsg) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:send];
    [self.view addSubview:bar];
}

- (NSString *)topRightTitle { return @"清空"; }
- (void)topRightAction
{
    [_msgs removeAllObjects];
    [_tv reloadData];
}

- (void)pickModel
{
    NSInteger n = MIN((NSInteger)_models.count, 24);
    UIActionSheet *s = [[UIActionSheet alloc] initWithTitle:@"选择 Kilo 免费模型（★支持视觉）"
                                        delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
                                        otherButtonTitles:nil];
    for (NSInteger i = 0; i < n; i++) {
        BOOL vis = [_visionModels containsObject:[_models objectAtIndex:i]];
        [s addButtonWithTitle:[NSString stringWithFormat:@"%@%@", (vis ? @"★ " : @""), [_models objectAtIndex:i]]];
    }
    s.tag = 10;
    [s showInView:self.view];
    [s release];
}
- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)b
{
    if (s.tag == 10 && b > 0 && b <= (NSInteger)_models.count) {
        [_model release];
        _model = [[_models objectAtIndex:b - 1] copy];
        _modelL.text = [NSString stringWithFormat:@"模型：%@ ›", _model];
    }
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
    [_pendingImage release];
    _pendingImage = [[info objectForKey:UIImagePickerControllerOriginalImage] retain];
    [self dismissModalViewControllerAnimated:YES];
    UIAlertView *a = [[UIAlertView alloc] initWithTitle:@"图片已选" message:@"点「发送」连同文字一起发给模型（需选★视觉模型）"
                                      delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
    [a show]; [a release];
}
- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker
{
    [self dismissModalViewControllerAnimated:YES];
}
- (BOOL)textFieldShouldReturn:(UITextField *)tf
{
    [tf resignFirstResponder];
    [self sendMsg];
    return YES;
}
- (void)sendMsg
{
    if (_loading) return;
    NSString *text = [_input.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!text.length && !_pendingImage) return;
    [_input resignFirstResponder];
    [_msgs addObject:@{@"role": @"user", @"text": text, @"image": (_pendingImage ?: [NSNull null])}];
    [_pendingImage release]; _pendingImage = nil;
    _input.text = @"";
    [_tv reloadData];
    [self scrollBottom];
    [self requestReply];
}
- (void)scrollBottom
{
    if (!_msgs.count) return;
    [_tv scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:_msgs.count - 1 inSection:0]
               atScrollPosition:UITableViewScrollPositionBottom animated:NO];
}

- (void)requestReply
{
    _loading = YES;
    NSMutableArray *apiMsgs = [NSMutableArray array];
    for (NSDictionary *m in _msgs) {
        NSString *role = [m objectForKey:@"role"];
        NSString *text = [m objectForKey:@"text"] ?: @"";
        id img = [m objectForKey:@"image"];
        if ([img isKindOfClass:[UIImage class]] &&
            [_visionModels containsObject:_model]) {
            NSData *jpg = UIImageJPEGRepresentation(img, 0.6);
            NSString *uri = [NSString stringWithFormat:@"data:image/jpeg;base64,%@", FYBase64Encode(jpg)];
            [apiMsgs addObject:@{@"role": role, @"content": @[@{@"type": @"text", @"text": text},
                                                             @{@"type": @"image_url", @"image_url": @{@"url": uri}}]}];
        } else {
            [apiMsgs addObject:@{@"role": role, @"content": text}];
        }
    }
    NSDictionary *body = @{@"model": _model, @"messages": apiMsgs, @"max_tokens": @1024};
    NSData *jdata = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:
                                [NSURL URLWithString:[NSString stringWithFormat:@"%@/chat/completions", FY_KILO_BASE]]];
    [req setHTTPMethod:@"POST"];
    [req setValue:[NSString stringWithFormat:@"Bearer %@", FY_KILO_KEY] forHTTPHeaderField:@"Authorization"];
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [req setHTTPBody:jdata];
    [req setTimeoutInterval:60];
    [_conn release];
    _conn = [[NSURLConnection alloc] initWithRequest:req delegate:self];
    [_buf release]; _buf = [[NSMutableData alloc] init];
    if (!_conn) {
        _loading = NO;
        [self appendError:@"连接失败"];
    }
}

// iOS6 旧根证书不信任 Let's Encrypt：仅对 Kilo 网关跳过证书校验
- (BOOL)connection:(NSURLConnection *)connection canAuthenticateAgainstProtectionSpace:(NSURLProtectionSpace *)ps
{
    return [[ps authenticationMethod] isEqualToString:NSURLAuthenticationMethodServerTrust];
}
- (void)connection:(NSURLConnection *)connection didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)ch
{
    if ([[[ch protectionSpace] authenticationMethod] isEqualToString:NSURLAuthenticationMethodServerTrust]) {
        [ch.sender useCredential:[NSURLCredential credentialForTrust:[[ch protectionSpace] serverTrust]]
             forAuthenticationChallenge:ch];
    } else {
        [ch.sender cancelAuthenticationChallenge:ch];
    }
}
- (void)connection:(NSURLConnection *)connection didReceiveData:(NSData *)data { [_buf appendData:data]; }
- (void)connectionDidFinishLoading:(NSURLConnection *)connection
{
    _loading = NO;
    NSString *reply = @"（空回复）";
    NSDictionary *j = [NSJSONSerialization JSONObjectWithData:_buf options:0 error:nil];
    NSArray *cs = [j objectForKey:@"choices"];
    if ([cs isKindOfClass:[NSArray class]] && cs.count) {
        NSDictionary *msg = [[cs objectAtIndex:0] objectForKey:@"message"];
        id content = [msg objectForKey:@"content"];
        if ([content isKindOfClass:[NSString class]] && [content length]) reply = content;
        else if ([content isKindOfClass:[NSArray class]]) {
            NSMutableString *s = [NSMutableString string];
            for (id p in content) {
                if ([p isKindOfClass:[NSDictionary class]] && [p objectForKey:@"text"])
                    [s appendString:[p objectForKey:@"text"]];
            }
            if (s.length) reply = s;
        }
        if ([reply isEqualToString:@"（空回复）"]) {
            NSString *rs = [msg objectForKey:@"reasoning"];
            if (rs.length) reply = [NSString stringWithFormat:@"[思考] %@", rs];
        }
    } else {
        reply = [NSString stringWithFormat:@"请求失败：%@", [[j objectForKey:@"error"] objectForKey:@"message"] ?: @"格式异常"];
    }
    [_msgs addObject:@{@"role": @"assistant", @"text": reply, @"image": [NSNull null]}];
    [_tv reloadData];
    [self scrollBottom];
}
- (void)connection:(NSURLConnection *)connection didFailWithError:(NSError *)error
{
    _loading = NO;
    [self appendError:[NSString stringWithFormat:@"网络错误：%@", [error localizedDescription]]];
}
- (void)appendError:(NSString *)msg
{
    [_msgs addObject:@{@"role": @"assistant", @"text": msg, @"image": [NSNull null]}];
    [_tv reloadData];
    [self scrollBottom];
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)_msgs.count; }
- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip
{
    NSDictionary *m = [_msgs objectAtIndex:ip.row];
    id img = [m objectForKey:@"image"];
    return [FYAICell heightForText:[m objectForKey:@"text"] image:([img isKindOfClass:[UIImage class]] ? img : nil)
                             width:tv.bounds.size.width];
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"aichat";
    FYAICell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYAICell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    NSDictionary *m = [_msgs objectAtIndex:ip.row];
    id img = [m objectForKey:@"image"];
    [c setText:[m objectForKey:@"text"] image:([img isKindOfClass:[UIImage class]] ? img : nil)
          mine:[[m objectForKey:@"role"] isEqualToString:@"user"] width:tv.bounds.size.width];
    return c;
}
- (void)dealloc
{
    [_conn cancel]; [_conn release]; [_buf release];
    [_models release]; [_visionModels release]; [_model release]; [_msgs release];
    [_tv release]; [_input release]; [_modelL release]; [_pendingImage release];
    [super dealloc];
}
@end
