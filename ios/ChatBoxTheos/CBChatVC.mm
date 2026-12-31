#import "CBChatVC.h"
#import "FYTheme.h"
#import <QuartzCore/QuartzCore.h>
#import "CBTheme.h"
#import "CBNetwork.h"
#import "FYDialog.h"
#import "FYRichText.h"

#define CB_SHARED_BASE @"http://novel.148368.xyz"

#define CB_MODELS @[@"kilo-auto/free", @"kilo-auto/efficient", @"kilo-auto/balanced", @"kilo-auto/frontier", \
    @"openrouter/free", @"openrouter/auto", @"openrouter/auto-code", @"openrouter/auto-beta", \
    @"nvidia/nemotron-3.5-super-vl:free", @"nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free", \
    @"particle-ai/particle-1:free", @"upstage/solar-mini-4-5-free", @"prime-intellect/intellect-4:free", \
    @"liquid/lfm-3-1.7b:free", @"recursive/flint-v1.1:free", @"scaledown/toolcall:free", \
    @"google/lyria-3-pro-preview", @"google/lyria-3-clip-preview"]

#define CB_VISION @[@"kilo-auto/free", @"kilo-auto/efficient", @"kilo-auto/balanced", @"kilo-auto/frontier", \
    @"openrouter/free", @"openrouter/auto", @"openrouter/auto-code", @"openrouter/auto-beta", \
    @"nvidia/nemotron-3.5-super-vl:free", @"particle-ai/particle-1:free", \
    @"nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free", @"google/lyria-3-pro-preview", @"google/lyria-3-clip-preview"]

#define CB_REASON @[@"kilo-auto/efficient", @"kilo-auto/balanced", @"kilo-auto/frontier", \
    @"openrouter/auto", @"nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free", @"recursive/flint-v1.1:free"]

static NSString *CBStr(id v, NSString *d) { return [v isKindOfClass:[NSString class]] ? v : (d ?: @""); }
// iOS6 兼容的 base64 解码（NSData 的 base64 解码方法为 iOS7+，4s 上会 unrecognized selector 崩溃）
static NSData *CBBase64Decode(NSString *s)
{
    if (!s.length) return [NSData data];
    NSString *t = s;
    NSRange comma = [t rangeOfString:@";base64,"];
    if (comma.location != NSNotFound) t = [t substringFromIndex:comma.location + comma.length];
    if ([t hasPrefix:@"base64://"]) t = [t substringFromIndex:9];
    const char *str = [t UTF8String];
    static const signed char inv[256] = {
        -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
        -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
        -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,62,-1,-1,-1,63,
        52,53,54,55,56,57,58,59,60,61,-1,-1,-1,-2,-1,-1,
        -1, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9,10,11,12,13,14,
        15,16,17,18,19,20,21,22,23,24,25,-1,-1,-1,-1,-1,
        -1,26,27,28,29,30,31,32,33,34,35,36,37,38,39,40,
        41,42,43,44,45,46,47,48,49,50,51,-1,-1,-1,-1,-1
    };
    NSMutableData *out = [NSMutableData dataWithCapacity:([t length] * 3) / 4];
    unsigned int acc = 0; int bits = 0;
    for (const unsigned char *p = (const unsigned char *)str; *p; p++) {
        signed char v = inv[*p];
        if (v < 0) continue;
        acc = (acc << 6) | (unsigned int)v;
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            unsigned char byte = (unsigned char)((acc >> bits) & 0xFF);
            [out appendBytes:&byte length:1];
        }
    }
    return out;
}

@interface CBBubbleCell : UITableViewCell
{
    UILabel *_bubble;
    UILabel *_avatar;
    UIImageView *_img;
    UITextView *_reasonL;
    UILabel *_sourcesL;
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
        _reasonL = [[UITextView alloc] initWithFrame:CGRectZero];
        _reasonL.font = [CBTheme fontSub];
        _reasonL.textColor = [CBTheme inkSub];
        _reasonL.backgroundColor = [UIColor colorWithRed:0.925 green:0.937 blue:0.965 alpha:1];
        _reasonL.layer.cornerRadius = 8;
        _reasonL.layer.masksToBounds = YES;
        _reasonL.editable = NO;
        _reasonL.scrollEnabled = YES;
        _reasonL.contentInset = UIEdgeInsetsZero;
        [self.contentView addSubview:_reasonL];
        _bubble = [[UILabel alloc] initWithFrame:CGRectZero];
        _bubble.numberOfLines = 0;
        _bubble.font = [CBTheme fontBody];
        _bubble.layer.cornerRadius = [CBTheme radius];
        _bubble.layer.masksToBounds = YES;
        [self.contentView addSubview:_bubble];
        _sourcesL = [[UILabel alloc] initWithFrame:CGRectZero];
        _sourcesL.numberOfLines = 0;
        _sourcesL.font = [UIFont systemFontOfSize:11];
        _sourcesL.textColor = [CBTheme blue];
        _sourcesL.backgroundColor = [UIColor clearColor];
        [self.contentView addSubview:_sourcesL];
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
    NSString *reason = CBStr([m objectForKey:@"reason"], @"");
    NSString *sources = CBStr([m objectForKey:@"sources"], @"");
    NSString *b64 = CBStr([m objectForKey:@"img"], @"");
    CGFloat maxW = width - 92;
    CGFloat h = 10;
    if (reason.length) {
        h += 112 + 6;  // 深度思考固定区域，内部滚动
    }
    if (b64.length) h += MIN(150, maxW * 0.75) + 6;
    if (text.length) {
        NSString *plain = [FYRichText plainText:text];
        CGSize s = [plain sizeWithFont:[CBTheme fontBody] constrainedToSize:CGSizeMake(maxW - 24, 3000)
                        lineBreakMode:NSLineBreakByWordWrapping];
        h += s.height + 20;
    }
    if (sources.length) {
        CGSize ss = [sources sizeWithFont:[UIFont systemFontOfSize:11] constrainedToSize:CGSizeMake(maxW - 24, 80)
                           lineBreakMode:NSLineBreakByTruncatingTail];
        h += ss.height + 6;
    }
    return MAX(48, h + 8);
}
- (void)setMessage:(NSDictionary *)m width:(CGFloat)width
{
    _mine = [[m objectForKey:@"role"] isEqualToString:@"user"];
    _avatar.hidden = _mine;
    NSString *text = CBStr([m objectForKey:@"text"], @"");
    NSString *reason = CBStr([m objectForKey:@"reason"], @"");
    NSString *sources = CBStr([m objectForKey:@"sources"], @"");
    NSString *b64 = CBStr([m objectForKey:@"img"], @"");
    CGFloat maxW = width - 92;
    CGFloat y = 10;
    if (!_mine && reason.length) {
        CGSize rs = [reason sizeWithFont:[CBTheme fontSub] constrainedToSize:CGSizeMake(maxW - 24, 160)
                           lineBreakMode:NSLineBreakByTruncatingTail];
        CGFloat rw = MIN(maxW, rs.width + 24);
        _reasonL.frame = CGRectMake(44, y, rw, rs.height + 16);
        _reasonL.text = [NSString stringWithFormat:@"深度思考 · %@", reason];
        _reasonL.hidden = NO;
        y += rs.height + 16 + 6;
    } else {
        _reasonL.hidden = YES;
        _reasonL.text = nil;
    }
    if (b64.length) {
        NSData *d = CBBase64Decode(b64);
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
        NSString *plain = [FYRichText plainText:text];
        CGSize s = [plain sizeWithFont:[CBTheme fontBody] constrainedToSize:CGSizeMake(maxW - 24, 3000)
                        lineBreakMode:NSLineBreakByWordWrapping];
        CGFloat bw = MIN(maxW, s.width + 24);
        _bubble.frame = CGRectMake(_mine ? width - 12 - bw : 44, y, bw, s.height + 20);
        _bubble.attributedText = [FYRichText attributedText:text font:[CBTheme fontBody]
                                                       color:(_mine ? [UIColor whiteColor] : [CBTheme ink])
                                                  linkColor:(_mine ? [UIColor whiteColor] : [CBTheme blue])];
        _bubble.backgroundColor = _mine ? [CBTheme blue] : [CBTheme card];
        _bubble.hidden = NO;
        y += s.height + 20;
    } else {
        _bubble.hidden = YES;
    }
    if (!_mine && sources.length) {
        CGSize ss = [sources sizeWithFont:[UIFont systemFontOfSize:11] constrainedToSize:CGSizeMake(maxW - 24, 80)
                           lineBreakMode:NSLineBreakByTruncatingTail];
        _sourcesL.frame = CGRectMake(44, y + 2, maxW, ss.height);
        _sourcesL.text = [NSString stringWithFormat:@"参考来源：%@", sources];
        _sourcesL.hidden = NO;
    } else {
        _sourcesL.hidden = YES;
        _sourcesL.text = nil;
    }
}
- (void)dealloc { [_bubble release]; [_avatar release]; [_img release]; [_reasonL release]; [_sourcesL release]; [super dealloc]; }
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
    BOOL _deep;
    BOOL _search;
    UIButton *_deepB;
    UIButton *_searchB;
    UIButton *_accountB;
    NSString *_pendingImg;
    FYInlineProgress *_streamBar;
    UIImageView *_pendingPreview;
    CGFloat _kbH;
    CGFloat _top;
}

- (id)init
{
    self = [super init];
    if (self) {
        self.title = @"枫灵Ai";
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        NSArray *saved = [ud arrayForKey:@"cb_sessions"];
        _sessions = saved ? [[NSMutableArray alloc] initWithArray:saved] : [[NSMutableArray alloc] init];
        if (!_sessions.count) [self newSession];
        _cur = 0;
        _model = [[_sessions objectAtIndex:0] objectForKey:@"model"] ?: @"kilo-auto/free";
        _model = [_model copy];
        _msgs = [[[_sessions objectAtIndex:0] objectForKey:@"msgs"] mutableCopy];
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
- (NSString *)sharedUser
{
    return [[NSUserDefaults standardUserDefaults] stringForKey:@"cb_user"] ?: @"";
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
    if ([self sharedUser].length) [self syncCloud:NO];
}
- (NSString *)urlEncode:(NSString *)s
{
    return [(NSString *)CFURLCreateStringByAddingPercentEscapes(NULL, (CFStringRef)s, NULL,
            (CFStringRef)@"!*'();:@&=+$,/?%#[]", kCFStringEncodingUTF8) autorelease];
}
- (void)syncCloud:(BOOL)pull
{
    NSString *u = [self sharedUser];
    if (!u.length) return;
    NSError *err = nil;
    NSData *jd = [NSJSONSerialization dataWithJSONObject:_sessions options:0 error:&err];
    if (!jd) return;
    NSString *sjson = [[[NSString alloc] initWithData:jd encoding:NSUTF8StringEncoding] autorelease];
    NSString *body = [NSString stringWithFormat:@"user=%@&sessions=%@",
                      [self urlEncode:u], [self urlEncode:sjson]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:
                                [NSURL URLWithString:[NSString stringWithFormat:@"%@/api/chat/sync", CB_SHARED_BASE]]];
    [req setHTTPMethod:@"POST"];
    [req setHTTPBody:[body dataUsingEncoding:NSUTF8StringEncoding]];
    [req setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    [req setTimeoutInterval:20];
    [CBNetwork asyncRequest:req completion:^(NSData *data, NSError *e) {
        if (e || !data) return;
        NSDictionary *j = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if (![j isKindOfClass:[NSDictionary class]] || [[j objectForKey:@"code"] integerValue] != 0) return;
        NSString *remote = [j objectForKey:@"sessions"];
        if (pull && [remote isKindOfClass:[NSString class]] && remote.length) {
            NSArray *arr = [NSJSONSerialization JSONObjectWithData:[remote dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
            if ([arr isKindOfClass:[NSArray class]] && arr.count) {
                [_sessions release];
                _sessions = [[NSMutableArray alloc] initWithArray:arr];
                _cur = 0;
                [_model release];
                _model = [[[_sessions objectAtIndex:0] objectForKey:@"model"] ?: @"kilo-auto/free" copy];
                [_msgs release];
                _msgs = [[[_sessions objectAtIndex:0] objectForKey:@"msgs"] mutableCopy];
                [[NSUserDefaults standardUserDefaults] setObject:_sessions forKey:@"cb_sessions"];
                [[NSUserDefaults standardUserDefaults] synchronize];
                [_tv reloadData];
                [_drawerTV reloadData];
            }
        }
    }];
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [CBTheme bg];
    CGFloat vw = self.view.bounds.size.width, vh = self.view.bounds.size.height;
    CGFloat top = 0;
    if ([[[UIDevice currentDevice] systemVersion] floatValue] >= 7.0) top = 20;
    _top = top;

    // 顶栏：≡ / 枫灵Ai + 模型 / ＋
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
    t.text = @"枫灵Ai";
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

    _streamBar = [[FYInlineProgress alloc] initWithFrame:CGRectMake(0, top + 52, vw, 3)];
    _streamBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _streamBar.hidden = YES;
    [self.view addSubview:_streamBar];

    _tv = [[UITableView alloc] initWithFrame:CGRectMake(0, top + 52, vw, vh - top - 52 - 100) style:UITableViewStylePlain];
    _tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _tv.dataSource = self; _tv.delegate = self;
    _tv.backgroundColor = [CBTheme bg];
    _tv.separatorStyle = UITableViewCellSeparatorStyleNone;
    [self.view addSubview:_tv];

    // 底部输入区：工具条（深度思考/智能搜索/图片）+ 输入行
    UIView *bar = [[[UIView alloc] initWithFrame:CGRectMake(0, vh - 100, vw, 100)] autorelease];
    bar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    bar.backgroundColor = [CBTheme card];
    UIView *bl = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, vw, 1)] autorelease];
    bl.backgroundColor = [CBTheme line];
    [bar addSubview:bl];
    _deepB = [UIButton buttonWithType:UIButtonTypeCustom];
    _deepB.frame = CGRectMake(10, 6, 96, 26);
    [_deepB setTitle:@"◉ 深度思考" forState:UIControlStateNormal];
    _deepB.titleLabel.font = [UIFont systemFontOfSize:12];
    [_deepB addTarget:self action:@selector(toggleDeep) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:_deepB];
    _searchB = [UIButton buttonWithType:UIButtonTypeCustom];
    _searchB.frame = CGRectMake(114, 6, 96, 26);
    [_searchB setTitle:@"⌕ 智能搜索" forState:UIControlStateNormal];
    _searchB.titleLabel.font = [UIFont systemFontOfSize:12];
    [_searchB addTarget:self action:@selector(toggleSearch) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:_searchB];
    [self refreshToolButtons];

    // 图片入口唯一：左下角加号；选图后显示缩略图，× 可取消
    UIButton *pic = [UIButton buttonWithType:UIButtonTypeCustom];
    pic.frame = CGRectMake(8, 48, 40, 40);
    pic.backgroundColor = [CBTheme bg];
    pic.layer.cornerRadius = 20;
    pic.tag = 964;
    [pic setTitle:@"＋" forState:UIControlStateNormal];
    [pic.titleLabel setFont:[UIFont boldSystemFontOfSize:22]];
    [pic setTitleColor:[CBTheme blue] forState:UIControlStateNormal];
    [pic addTarget:self action:@selector(pickImage) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:pic];
    _pendingPreview = [[UIImageView alloc] initWithFrame:CGRectMake(2, 2, 36, 36)];
    _pendingPreview.contentMode = UIViewContentModeScaleAspectFill;
    _pendingPreview.layer.cornerRadius = 18;
    _pendingPreview.layer.masksToBounds = YES;
    _pendingPreview.hidden = YES;
    _pendingPreview.userInteractionEnabled = NO;
    [pic addSubview:_pendingPreview];
    UIButton *clearPic = [UIButton buttonWithType:UIButtonTypeCustom];
    clearPic.frame = CGRectMake(36, 44, 20, 20);
    clearPic.backgroundColor = [UIColor colorWithWhite:0.2 alpha:0.85];
    clearPic.layer.cornerRadius = 10;
    [clearPic setTitle:@"×" forState:UIControlStateNormal];
    [clearPic setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    clearPic.titleLabel.font = [UIFont boldSystemFontOfSize:13];
    clearPic.hidden = YES;
    clearPic.tag = 966;
    [clearPic addTarget:self action:@selector(clearPendingImage) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:clearPic];
    _input = [[UITextView alloc] initWithFrame:CGRectMake(56, 46, vw - 122, 44)];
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
    send.frame = CGRectMake(vw - 60, 48, 52, 40);
    send.backgroundColor = [CBTheme blue];
    send.layer.cornerRadius = 12;
    [send setTitle:@"发送" forState:UIControlStateNormal];
    [send setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    send.titleLabel.font = [CBTheme fontBody];
    [send addTarget:self action:@selector(send) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:send];
    [self.view addSubview:bar];

    // 会话抽屉（含共用账号入口）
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
    UIView *ah = [[[UIView alloc] initWithFrame:CGRectMake(0, top, 250, 92)] autorelease];
    ah.backgroundColor = [CBTheme bg];
    _accountB = [UIButton buttonWithType:UIButtonTypeCustom];
    _accountB.frame = CGRectMake(12, 8, 226, 36);
    _accountB.backgroundColor = [CBTheme blue];
    _accountB.layer.cornerRadius = 10;
    _accountB.titleLabel.font = [CBTheme fontBody];
    [_accountB setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [_accountB addTarget:self action:@selector(accountAction) forControlEvents:UIControlEventTouchUpInside];
    [ah addSubview:_accountB];
    UILabel *hint = [[[UILabel alloc] initWithFrame:CGRectMake(12, 48, 226, 36)] autorelease];
    hint.text = @"与洋柿子小说共用账号与服务器\n登录后可云端同步对话记录";
    hint.numberOfLines = 2;
    hint.font = [UIFont systemFontOfSize:11];
    hint.textColor = [CBTheme inkSub];
    hint.backgroundColor = [UIColor clearColor];
    [ah addSubview:hint];
    [_drawer addSubview:ah];
    [self refreshAccountButton];
    _drawerTV = [[UITableView alloc] initWithFrame:CGRectMake(0, top + 92, 250, vh - top - 92) style:UITableViewStylePlain];
    _drawerTV.autoresizingMask = UIViewAutoresizingFlexibleHeight;
    _drawerTV.dataSource = self; _drawerTV.delegate = self;
    _drawerTV.backgroundColor = [CBTheme card];
    _drawerTV.separatorStyle = UITableViewCellSeparatorStyleSingleLine;
    UIView *foot = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, 250, 48)] autorelease];
    UIButton *aboutB = [UIButton buttonWithType:UIButtonTypeCustom];
    aboutB.frame = CGRectMake(12, 8, 226, 32);
    aboutB.backgroundColor = [CBTheme bg];
    aboutB.layer.cornerRadius = 8;
    [aboutB setTitle:@"应用介绍" forState:UIControlStateNormal];
    [aboutB setTitleColor:[CBTheme inkSub] forState:UIControlStateNormal];
    aboutB.titleLabel.font = [CBTheme fontSub];
    [aboutB addTarget:self action:@selector(showAbout) forControlEvents:UIControlEventTouchUpInside];
    [foot addSubview:aboutB];
    _drawerTV.tableFooterView = foot;
    [_drawer addSubview:_drawerTV];
    [self.view addSubview:_drawer];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(kbWillShow:)
                                                 name:UIKeyboardWillShowNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(kbWillHide:)
                                                 name:UIKeyboardWillHideNotification object:nil];
    [_tv reloadData];
    [self scrollBottom];
    if ([self sharedUser].length) [self syncCloud:YES];
    // 进 AI 页自动检查一次更新（同一版本只提示一次，避免反复打扰）
    static NSString *cbLastPrompted = nil;
    if (![cbLastPrompted isEqualToString:[[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"0.0.0"]) {
        [self checkForUpdate];
    }
}

- (void)viewWillAppear:(BOOL)a
{
    [super viewWillAppear:a];
    [self scrollBottom];
}
- (void)refreshToolButtons
{
    _deepB.backgroundColor = _deep ? [CBTheme blue] : [CBTheme bg];
    [_deepB setTitleColor:_deep ? [UIColor whiteColor] : [CBTheme blue] forState:UIControlStateNormal];
    _deepB.layer.cornerRadius = 13;
    _deepB.layer.borderWidth = _deep ? 0 : 1;
    _deepB.layer.borderColor = [[CBTheme line] CGColor];
    _searchB.backgroundColor = _search ? [CBTheme blue] : [CBTheme bg];
    [_searchB setTitleColor:_search ? [UIColor whiteColor] : [CBTheme blue] forState:UIControlStateNormal];
    _searchB.layer.cornerRadius = 13;
    _searchB.layer.borderWidth = _search ? 0 : 1;
    _searchB.layer.borderColor = [[CBTheme line] CGColor];
}
- (void)toggleDeep { _deep = !_deep; [self refreshToolButtons]; }
- (void)toggleSearch { _search = !_search; [self refreshToolButtons]; }
- (void)refreshAccountButton
{
    NSString *u = [self sharedUser];
    [_accountB setTitle:u.length ? [NSString stringWithFormat:@"%@ · 已登录（点退出）", u] : @"登录 / 注册"
               forState:UIControlStateNormal];
}
- (void)showAbout
{
    [FYToast showInView:self.view text:@"枫灵Ai · 支持多款免费模型、深度思考、智能搜索与图片输入" duration:3.0];
}
- (void)accountAction
{
    if ([self sharedUser].length) {
        FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"与洋柿子小说共用同一账号，退出仅影响本机登录态"
                                        delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:@"退出登录"
                                        otherButtonTitles:nil];
        s.tag = 51;
        [s showInView:self.view];
        [s release];
        return;
    }
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"与洋柿子小说共用账号\n登录后对话可云端同步"
                                    delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
                                    otherButtonTitles:@"登录", @"注册", nil];
    s.tag = 50;
    [s showInView:self.view];
    [s release];
}
- (void)doAuth:(BOOL)reg
{
    FYAlertView *a = [[FYAlertView alloc] initWithTitle:(reg ? @"注册共用账号" : @"登录共用账号")
        message:@"与洋柿子小说使用同一账号与服务器" delegate:self
        cancelButtonTitle:@"取消" otherButtonTitles:(reg ? @"注册" : @"登录"), nil];
    a.alertViewStyle = UIAlertViewStyleLoginAndPasswordInput;
    a.tag = reg ? 602 : 601;
    [a show]; [a release];
}
- (void)alertView:(UIAlertView *)a clickedButtonAtIndex:(NSInteger)b
{
    if (b == 0) return;
    // 更新弹窗：点击“去官网下载”打开安装页
    if (a.tag == 200 && b == 1) {
        NSString *u = [NSString stringWithFormat:@"%@/install", CB_SHARED_BASE];
        NSURL *url = [NSURL URLWithString:u];
        if (url && [[UIApplication sharedApplication] canOpenURL:url]) {
            [[UIApplication sharedApplication] openURL:url];
        }
        return;
    }
    if (a.tag != 601 && a.tag != 602) return;
    NSString *u = [[a textFieldAtIndex:0] text];
    NSString *p = [[a textFieldAtIndex:1] text];
    if (!u.length || !p.length) return;
    NSString *path = (a.tag == 602) ? @"/api/auth/register" : @"/api/auth/login";
    NSString *body = [NSString stringWithFormat:@"username=%@&password=%@", [self urlEncode:u], [self urlEncode:p]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:
                                [NSURL URLWithString:[NSString stringWithFormat:@"%@%@", CB_SHARED_BASE, path]]];
    [req setHTTPMethod:@"POST"];
    [req setHTTPBody:[body dataUsingEncoding:NSUTF8StringEncoding]];
    [req setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    [req setTimeoutInterval:20];
    [CBNetwork asyncRequest:req completion:^(NSData *data, NSError *e) {
        NSDictionary *j = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if (e || ![j isKindOfClass:[NSDictionary class]] || [[j objectForKey:@"code"] integerValue] != 0) {
            [FYToast showInView:self.view text:[[j objectForKey:@"msg"] isKindOfClass:[NSString class]] ? [j objectForKey:@"msg"] : @"网络异常，请稍后重试"];
            return;
        }
        [[NSUserDefaults standardUserDefaults] setObject:u forKey:@"cb_user"];
        [[NSUserDefaults standardUserDefaults] synchronize];
        [self refreshAccountButton];
        [self syncCloud:YES];
        [FYToast showInView:self.view text:@"已与洋柿子小说共用同一账号"];
    }];
}
- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)b
{
    if (s.tag == 50) {
        if (b == 1) [self doAuth:NO];
        else if (b == 2) [self doAuth:YES];
    } else if (s.tag == 51 && b == 0) {
        [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"cb_user"];
        [[NSUserDefaults standardUserDefaults] synchronize];
        [self refreshAccountButton];
    } else if (s.tag == 1 && b > 0 && b <= (NSInteger)[CB_MODELS count]) {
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
    _tv.frame = CGRectMake(0, _top + 52, self.view.bounds.size.width, vh - _top - 52 - 100 - _kbH);
    for (UIView *v in self.view.subviews) {
        if (v == _input.superview) {
            v.frame = CGRectMake(0, vh - 100 - _kbH, self.view.bounds.size.width, 100);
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
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"选择模型（★视觉 · ◉推理）" delegate:self
                                        cancelButtonTitle:@"取消" destructiveButtonTitle:nil otherButtonTitles:nil];
    for (NSString *m in CB_MODELS) {
        BOOL vis = [CB_VISION containsObject:m];
        BOOL rsn = [CB_REASON containsObject:m];
        NSString *tag = (vis && rsn) ? @"★◉ " : (vis ? @"★ " : (rsn ? @"◉ " : @""));
        [s addButtonWithTitle:[NSString stringWithFormat:@"%@%@", tag, m]];
    }
    s.tag = 1;
    [s showInView:self.view];
    [s release];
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
    if (_drawerOpen) { [self refreshAccountButton]; [_drawerTV reloadData]; }
}
- (void)pickImage
{
    if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypePhotoLibrary]) return;
    UIImagePickerController *p = [[[UIImagePickerController alloc] init] autorelease];
    p.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
    p.delegate = self;
    [self presentModalViewController:p animated:NO];
}
- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary *)info
{
    UIImage *im = [info objectForKey:UIImagePickerControllerOriginalImage];
    NSData *jpg = UIImageJPEGRepresentation(im, 0.5);
    [_pendingImg release];
    _pendingImg = [[CBNetwork base64:jpg] copy];
    [self dismissModalViewControllerAnimated:YES];
    FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"已选图片" message:@"点发送即可发给视觉模型（★）"
                                      delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
    [a show]; [a release];
}
- (void)clearPendingImage
{
    [_pendingImg release]; _pendingImg = nil;
    _pendingPreview.image = nil;
    _pendingPreview.hidden = YES;
    [[self.view viewWithTag:966] setHidden:YES];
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
    _pendingPreview.image = nil;
    _pendingPreview.hidden = YES;
    [[self.view viewWithTag:966] setHidden:YES];
    _input.text = @"";
    NSMutableDictionary *am = [NSMutableDictionary dictionaryWithObjectsAndKeys:
                               @"assistant", @"role", (_deep ? @"正在深度思考…" : @"正在回答…"), @"text",
                               @"", @"img", @"", @"reason", @"", @"sources", nil];
    [_msgs addObject:am];
    [_tv reloadData];
    [self scrollBottom];
    [self saveSessions];

    NSMutableArray *apiMsgs = [NSMutableArray array];
    if (_search) {
        NSString *q = text.length ? text : @"图片内容";
        NSString *sbody = [NSString stringWithFormat:@"q=%@", [self urlEncode:q]];
        NSMutableURLRequest *sreq = [NSMutableURLRequest requestWithURL:
                                     [NSURL URLWithString:[NSString stringWithFormat:@"%@/api/ai/search", CB_SHARED_BASE]]];
        [sreq setHTTPMethod:@"POST"];
        [sreq setHTTPBody:[sbody dataUsingEncoding:NSUTF8StringEncoding]];
        [sreq setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
        [sreq setTimeoutInterval:10];
        [CBNetwork asyncRequest:sreq completion:^(NSData *sdata, NSError *serr) {
            NSString *ws = @"";
        NSDictionary *sj = sdata ? [NSJSONSerialization JSONObjectWithData:sdata options:0 error:nil] : nil;
        NSArray *results = [sj objectForKey:@"results"];
        if ([results isKindOfClass:[NSArray class]] && results.count) {
            NSMutableString *ctx = [NSMutableString stringWithString:@"以下是实时联网检索到的参考资料，请结合回答并注明来源：\n"];
            NSMutableArray *urls = [NSMutableArray array];
            int n = 0;
            for (NSDictionary *r in results) {
                if (++n > 5) break;
                [ctx appendFormat:@"[%d] %@\n%@\n来源：%@\n", n,
                    CBStr([r objectForKey:@"title"], @""), CBStr([r objectForKey:@"snippet"], @""),
                    CBStr([r objectForKey:@"url"], @"")];
                NSString *u = CBStr([r objectForKey:@"url"], @"");
                if (u.length) [urls addObject:[NSString stringWithFormat:@"[%d] %@", n, u]];
            }
            ws = [urls componentsJoinedByString:@"\n"];
            [apiMsgs addObject:@{@"role": @"system", @"content": ctx}];
        } else {
            [apiMsgs addObject:@{@"role": @"system",
                                 @"content": @"你无法访问实时网络；若问题涉及时效信息，请如实说明无法确认。"}];
        }
            [self startStreamWithMessages:apiMsgs webSources:ws];
        }];
    } else {
        [self startStreamWithMessages:apiMsgs webSources:@""];
    }
}

- (void)startStreamWithMessages:(NSMutableArray *)apiMsgs webSources:(NSString *)webSources
{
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
    [me->_streamBar setProgress:-1];
    me->_streamBar.hidden = NO;
    [CBNetwork streamChat:apiMsgs model:_model deepThinking:_deep smartSearch:_search
                    delta:^(NSString *chunk) {
        NSMutableDictionary *d = [me->_msgs objectAtIndex:aiRow];
        NSString *cur = [d objectForKey:@"text"] ?: @"";
        if ([cur isEqualToString:@"正在回答…"] || [cur isEqualToString:@"正在深度思考…"]) cur = @"";
        [d setObject:[cur stringByAppendingString:chunk] forKey:@"text"];
        [me->_tv reloadRowsAtIndexPaths:[NSArray arrayWithObject:[NSIndexPath indexPathForRow:aiRow inSection:0]]
                       withRowAnimation:UITableViewRowAnimationNone];
        [me scrollBottom];
        me->_streamBar.hidden = YES;
    } reasoning:^(NSString *chunk) {
        NSMutableDictionary *d = [me->_msgs objectAtIndex:aiRow];
        NSString *cur = [d objectForKey:@"reason"] ?: @"";
        [d setObject:[cur stringByAppendingString:chunk] forKey:@"reason"];
        [me->_tv reloadRowsAtIndexPaths:[NSArray arrayWithObject:[NSIndexPath indexPathForRow:aiRow inSection:0]]
                       withRowAnimation:UITableViewRowAnimationNone];
        [me scrollBottom];
        me->_streamBar.hidden = YES;
    } complete:^(NSString *full, NSString *sources, NSError *err) {
        me->_streaming = NO;
        NSMutableDictionary *d = [me->_msgs objectAtIndex:aiRow];
        if (err) {
            [d setObject:[NSString stringWithFormat:@"请求失败：%@", [err localizedDescription]] forKey:@"text"];
        } else if (![[d objectForKey:@"text"] length]) {
            [d setObject:@"（无回复，可换个模型试试）" forKey:@"text"];
        }
        if (sources.length) [d setObject:sources forKey:@"sources"];
        else if (webSources.length) [d setObject:webSources forKey:@"sources"];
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
- (void)checkForUpdate
{
    [CBNetwork checkUpdate:^(NSString *newV, NSString *ipaURL, NSString *msg) {
        if (newV.length) {
            FYAlertView *a = [[FYAlertView alloc] initWithTitle:[NSString stringWithFormat:@"发现新版本 %@", newV]
                message:[NSString stringWithFormat:@"当前版本 v%@，有新版本可用。\\n点击「去官网下载」前往安装页更新。\\n\\n%@", [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"0.0.0", msg.length ? msg : @""]
                delegate:self cancelButtonTitle:@"稍后" otherButtonTitles:@"去官网下载", nil];
            a.tag = 200;
            [a show]; [a release];
        }
    } failure:^(NSError *e) {}];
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
        if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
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
    [_deepB release]; [_searchB release]; [_accountB release];
    [_streamBar release]; [_pendingPreview release];
    [super dealloc];
}
@end
