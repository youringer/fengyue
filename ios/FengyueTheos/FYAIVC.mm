#import "FYAIVC.h"
#import "FYDialog.h"
#import "FYRichText.h"
#import "FYIconView.h"
#import <QuartzCore/QuartzCore.h>
#import "FYTheme.h"
#import "FYNetwork.h"
#import "FYOfflineStore.h"
#import "FYTopBarView.h"

// 枫灵Ai 内置 AI 页：专业对话，与 ChatBox 共用账号
#define FYAI_SHARED_BASE [FYNetwork siteURL]

// 仅列出明确免费（含 free）的模型，避免显示 no free / 付费模型
#define FYAI_MODELS @[@"kilo-auto/free", @"openrouter/free", \
    @"nvidia/nemotron-3.5-super-vl:free", @"nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free", \
    @"particle-ai/particle-1:free", @"upstage/solar-mini-4-5-free", @"prime-intellect/intellect-4:free", \
    @"liquid/lfm-3-1.7b:free", @"recursive/flint-v1.1:free", @"scaledown/toolcall:free"]

#define FYAI_VISION @[@"kilo-auto/free", @"openrouter/free", \
    @"nvidia/nemotron-3.5-super-vl:free", @"particle-ai/particle-1:free", \
    @"nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free"]

#define FYAI_REASON @[@"nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free", @"recursive/flint-v1.1:free"]

static NSString *FYAIStr(id v, NSString *d) { return [v isKindOfClass:[NSString class]] ? v : (d ?: @""); }
// 把底层网络/网关错误翻译成用户能看懂、可操作的中文提示
static NSString *FYAIErrorText(NSError *err)
{
    if (!err) return @"请求失败，请稍后重试";
    NSString *d = [err localizedDescription] ?: @"";
    NSInteger code = [err code];
    if ([d rangeOfString:@"HTTP 429"].location != NSNotFound || code == 429)
        return @"模型请求过于频繁（429），请稍等片刻或换个模型重试";
    if ([d rangeOfString:@"HTTP 401"].location != NSNotFound || [d rangeOfString:@"HTTP 403"].location != NSNotFound)
        return @"AI 服务授权失败（401/403），请稍后重试或换个模型";
    if ([d rangeOfString:@"HTTP 5"].location != NSNotFound)
        return @"模型服务暂时不可用（服务器繁忙），请换个模型重试";
    if ([d rangeOfString:@"timeout"].location != NSNotFound || [d rangeOfString:@"超时"].location != NSNotFound || code == -3)
        return @"请求超时，请检查网络或换个模型重试";
    if (d.length && ![d hasPrefix:@"HTTP"]) return d;
    return d.length ? [NSString stringWithFormat:@"请求失败（%@），请换个模型重试", d] : @"请求失败，请检查网络后重试";
}
static NSData *FYAIBase64Decode(NSString *s)
{
    if (!s.length) return [NSData data];
    const char *str = [s UTF8String];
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
    NSMutableData *out = [NSMutableData dataWithCapacity:([s length] * 3) / 4];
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
static NSString *FYAIBase64(NSData *data)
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


// ===== 多图输入：图片以文件形式存 Documents/fyai_images，消息里只记文件名（不把 base64 塞进 NSUserDefaults）=====
#define FYAI_MAX_IMGS 6
static NSCache *FYAIThumbCache(void)
{
    static NSCache *c = nil;
    if (!c) { c = [[NSCache alloc] init]; [c setCountLimit:16]; }
    return c;
}
static NSString *FYAIImageDir(void)
{
    NSString *dir = [[FYOfflineStore docsDir] stringByAppendingPathComponent:@"fyai_images"];
    if (![[NSFileManager defaultManager] fileExistsAtPath:dir])
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}
static BOOL FYAIIsFileRef(NSString *ref)
{
    return [ref rangeOfString:@"."].location != NSNotFound;
}
static NSString *FYAISaveImage(UIImage *im)
{
    if (!im) return @"";
    static NSInteger seq = 0;
    CGFloat maxSide = 900;
    CGFloat w = im.size.width, h = im.size.height;
    if (w > maxSide || h > maxSide) {
        CGFloat s = maxSide / MAX(w, h);
        CGSize nz = CGSizeMake(MAX(1, floor(w * s)), MAX(1, floor(h * s)));
        UIGraphicsBeginImageContextWithOptions(nz, NO, 1.0);
        [im drawInRect:CGRectMake(0, 0, nz.width, nz.height)];
        UIImage *small = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        if (small) im = small;
    }
    NSData *jpg = UIImageJPEGRepresentation(im, 0.62);
    if (!jpg.length) return @"";
    NSString *fn = [NSString stringWithFormat:@"ai_%lld_%ld.jpg",
                    (long long)[[NSDate date] timeIntervalSince1970] * 1000 + (long long)(seq++), (long)(seq % 97)];
    if (![jpg writeToFile:[FYAIImageDir() stringByAppendingPathComponent:fn] atomically:YES]) return @"";
    return fn;
}
static UIImage *FYAIDisplayImage(NSString *ref)
{
    if (!ref.length) return nil;
    UIImage *hit = [FYAIThumbCache() objectForKey:ref];
    if (hit) return hit;
    UIImage *im = nil;
    if (FYAIIsFileRef(ref)) im = [UIImage imageWithContentsOfFile:[FYAIImageDir() stringByAppendingPathComponent:ref]];
    else im = [UIImage imageWithData:FYAIBase64Decode(ref)];
    if (!im) return nil;
    // 展示用缩略图限最大边 360，避免 4s 上多图占满内存
    CGFloat m = 360;
    if (im.size.width > m || im.size.height > m) {
        CGFloat s = m / MAX(im.size.width, im.size.height);
        CGSize nz = CGSizeMake(MAX(1, floor(im.size.width * s)), MAX(1, floor(im.size.height * s)));
        UIGraphicsBeginImageContextWithOptions(nz, NO, 1.0);
        [im drawInRect:CGRectMake(0, 0, nz.width, nz.height)];
        UIImage *small = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        if (small) im = small;
    }
    [FYAIThumbCache() setObject:im forKey:ref];
    return im;
}
static NSString *FYAIImageBase64(NSString *ref)
{
    if (!ref.length) return @"";
    if (!FYAIIsFileRef(ref)) return ref;   // 旧会话里直接存的是 base64
    NSData *d = [NSData dataWithContentsOfFile:[FYAIImageDir() stringByAppendingPathComponent:ref]];
    return d.length ? FYAIBase64(d) : @"";
}
static NSArray *FYAIMsgImageRefs(NSDictionary *m)
{
    NSMutableArray *a = [NSMutableArray array];
    id arr = [m objectForKey:@"imgs"];
    if ([arr isKindOfClass:[NSArray class]]) {
        for (id x in (NSArray *)arr) if ([x isKindOfClass:[NSString class]] && [(NSString *)x length]) [a addObject:x];
    }
    NSString *legacy = FYAIStr([m objectForKey:@"img"], @"");
    if (!a.count && legacy.length) [a addObject:legacy];
    return a;
}
static CGFloat FYAIImageGridHeight(NSInteger n, CGFloat maxW)
{
    if (n <= 0) return 0;
    if (n == 1) return MIN(150, maxW * 0.75);
    CGFloat side = MIN(96, floor((maxW - 8) / 3));
    NSInteger rows = (n + 2) / 3;
    return rows * side + (rows - 1) * 4;
}

@interface FYAIBubbleCell : UITableViewCell
{
    UILabel *_bubble;
    UILabel *_avatar;
    NSMutableArray *_imgViews;
    UITextView *_reasonL;
    UILabel *_sourcesL;
    BOOL _mine;
}
- (void)setMessage:(NSDictionary *)m width:(CGFloat)width;
+ (CGFloat)heightForMessage:(NSDictionary *)m width:(CGFloat)width;
@end

@implementation FYAIBubbleCell
- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid
{
    self = [super initWithStyle:style reuseIdentifier:rid];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = [FYTheme canvas];
        _avatar = [[UILabel alloc] initWithFrame:CGRectMake(10, 10, 28, 28)];
        [_avatar addSubview:[FYIconView icon:FYIconSparkles tint:[UIColor whiteColor] frame:CGRectMake(4, 4, 20, 20)]];
        _avatar.backgroundColor = [FYTheme accent];
        _avatar.textAlignment = NSTextAlignmentCenter;
        _avatar.layer.cornerRadius = 14;
        _avatar.layer.masksToBounds = YES;
        [self.contentView addSubview:_avatar];
        _reasonL = [[UITextView alloc] initWithFrame:CGRectZero];
        _reasonL.font = [FYTheme fontSub];
        _reasonL.textColor = [FYTheme inkSub];
        _reasonL.backgroundColor = [UIColor colorWithRed:0.925 green:0.937 blue:0.965 alpha:1];
        _reasonL.layer.cornerRadius = 8;
        _reasonL.layer.masksToBounds = YES;
        _reasonL.editable = NO;
        _reasonL.scrollEnabled = YES;
        _reasonL.contentInset = UIEdgeInsetsZero;
        _reasonL.showsVerticalScrollIndicator = YES;
        [self.contentView addSubview:_reasonL];
        _bubble = [[UILabel alloc] initWithFrame:CGRectZero];
        _bubble.numberOfLines = 0;
        _bubble.font = [FYTheme fontBody];
        _bubble.layer.cornerRadius = [FYTheme radius];
        _bubble.layer.masksToBounds = YES;
        [self.contentView addSubview:_bubble];
        _sourcesL = [[UILabel alloc] initWithFrame:CGRectZero];
        _sourcesL.numberOfLines = 0;
        _sourcesL.font = [UIFont systemFontOfSize:11];
        _sourcesL.textColor = [FYTheme accent];
        _sourcesL.backgroundColor = [UIColor clearColor];
        [self.contentView addSubview:_sourcesL];
        _imgViews = [[NSMutableArray alloc] init];
    }
    return self;
}
+ (CGFloat)heightForMessage:(NSDictionary *)m width:(CGFloat)width
{
    NSString *text = FYAIStr([m objectForKey:@"text"], @"");
    NSString *reason = FYAIStr([m objectForKey:@"reason"], @"");
    NSString *sources = FYAIStr([m objectForKey:@"sources"], @"");
    NSArray *refs = FYAIMsgImageRefs(m);
    CGFloat maxW = width - 92;
    CGFloat h = 10;
    if (reason.length) {
        // 深度思考固定区域 112pt，内部可滚动查看完整思考内容
        h += 112 + 6;
    }
    if (refs.count) h += FYAIImageGridHeight((NSInteger)refs.count, maxW) + 6;
    if (text.length) {
        NSString *plain = [FYRichText plainText:text];
        CGSize s = [plain sizeWithFont:[FYTheme fontBody] constrainedToSize:CGSizeMake(maxW - 24, 3000)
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
    NSString *text = FYAIStr([m objectForKey:@"text"], @"");
    NSString *reason = FYAIStr([m objectForKey:@"reason"], @"");
    NSString *sources = FYAIStr([m objectForKey:@"sources"], @"");
    NSArray *refs = FYAIMsgImageRefs(m);
    CGFloat maxW = width - 92;
    CGFloat y = 10;
    if (!_mine && reason.length) {
        _reasonL.frame = CGRectMake(44, y, maxW, 112);
        _reasonL.text = [NSString stringWithFormat:@"深度思考\n%@", reason];
        _reasonL.hidden = NO;
        y += 112 + 6;
    } else {
        _reasonL.hidden = YES;
        _reasonL.text = nil;
    }
    for (UIView *ov in _imgViews) [ov removeFromSuperview];
    [_imgViews removeAllObjects];
    NSInteger nimg = (NSInteger)refs.count;
    if (nimg == 1) {
        UIImage *im = FYAIDisplayImage([refs objectAtIndex:0]);
        if (im) {
            CGFloat ih = MIN(150, maxW * 0.75);
            CGFloat iw = MIN(maxW, ih * im.size.width / MAX(1, im.size.height));
            UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectMake(_mine ? width - 12 - iw : 44, y, iw, ih)];
            iv.contentMode = UIViewContentModeScaleAspectFit;
            iv.layer.cornerRadius = 10;
            iv.layer.masksToBounds = YES;
            iv.image = im;
            [self.contentView addSubview:iv];
            [_imgViews addObject:iv];
            [iv release];
        }
        y += FYAIImageGridHeight(1, maxW) + 6;
    } else if (nimg > 1) {
        CGFloat side = MIN(96, floor((maxW - 8) / 3));
        CGFloat x0 = _mine ? (width - 12 - 3 * side - 8) : 44;
        for (NSInteger i = 0; i < nimg; i++) {
            NSInteger row = i / 3, col = i % 3;
            UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectMake(x0 + col * (side + 4), y + row * (side + 4), side, side)];
            iv.contentMode = UIViewContentModeScaleAspectFill;
            iv.clipsToBounds = YES;
            iv.layer.cornerRadius = 8;
            iv.layer.masksToBounds = YES;
            iv.backgroundColor = [FYTheme canvas];
            iv.image = FYAIDisplayImage([refs objectAtIndex:i]);
            [self.contentView addSubview:iv];
            [_imgViews addObject:iv];
            [iv release];
        }
        y += FYAIImageGridHeight(nimg, maxW) + 6;
    }
    if (text.length) {
        NSString *plain = [FYRichText plainText:text];
        CGSize s = [plain sizeWithFont:[FYTheme fontBody] constrainedToSize:CGSizeMake(maxW - 24, 3000)
                        lineBreakMode:NSLineBreakByWordWrapping];
        CGFloat bw = MIN(maxW, s.width + 24);
        _bubble.frame = CGRectMake(_mine ? width - 12 - bw : 44, y, bw, s.height + 20);
        _bubble.attributedText = [FYRichText attributedText:text font:[FYTheme fontBody]
                                                       color:(_mine ? [UIColor whiteColor] : [FYTheme ink])
                                                  linkColor:(_mine ? [UIColor whiteColor] : [FYTheme accent])];
        _bubble.backgroundColor = _mine ? [FYTheme accent] : [FYTheme surface];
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
- (void)dealloc { [_bubble release]; [_avatar release]; [_imgViews release]; [_reasonL release]; [_sourcesL release]; [super dealloc]; }
@end


// 模型选择页：独立列表（可滚动，标注视觉/推理/免费，当前模型打勾），替代过长的 UIActionSheet
@interface FYModelPickerVC : UITableViewController
@property (nonatomic, copy) void (^onPick)(NSString *model);
@property (nonatomic, copy) NSString *current;
@end

@implementation FYModelPickerVC
@synthesize onPick = _onPick;
@synthesize current = _current;
- (id)init
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) self.title = @"选择模型";
    return self;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [FYTheme canvas];
    self.tableView.backgroundColor = [FYTheme canvas];
    self.tableView.rowHeight = 58;
    self.tableView.separatorColor = [FYTheme line];
}
- (void)viewWillAppear:(BOOL)a
{
    [super viewWillAppear:a];
    [FYTopBarView installOn:self];
    [self.tableView reloadData];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 1; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s
{
    return (NSInteger)[FYAI_MODELS count];
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"fymodelcell";
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:idn] autorelease];
    NSString *m = [FYAI_MODELS objectAtIndex:ip.row];
    BOOL vis = [FYAI_VISION containsObject:m];
    BOOL rsn = [FYAI_REASON containsObject:m];
    NSMutableArray *tags = [NSMutableArray array];
    if (vis) [tags addObject:@"支持视觉"];
    if (rsn) [tags addObject:@"支持推理"];
    [tags addObject:@"免费"];
    c.textLabel.text = m;
    c.textLabel.font = [UIFont systemFontOfSize:14];
    c.textLabel.textColor = [FYTheme ink];
    c.textLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    c.detailTextLabel.text = [tags componentsJoinedByString:@" · "];
    c.detailTextLabel.font = [UIFont systemFontOfSize:11];
    c.detailTextLabel.textColor = [FYTheme inkSub];
    c.backgroundColor = [FYTheme surface];
    BOOL on = (self.current.length && [m isEqualToString:self.current]);
    c.accessoryType = on ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    c.selectionStyle = UITableViewCellSelectionStyleGray;
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    if (ip.row < 0 || ip.row >= (NSInteger)[FYAI_MODELS count]) return;
    NSString *m = [FYAI_MODELS objectAtIndex:ip.row];
    if (self.onPick) self.onPick(m);
    [self.navigationController popViewControllerAnimated:YES];
}
- (void)dealloc { [_onPick release]; [_current release]; [super dealloc]; }
@end

@interface FYAIVC ()
- (void)applyModelString:(NSString *)m;
@end

@implementation FYAIVC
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
    NSMutableArray *_pendingImgs;   // 待发送图片（文件名数组，最多 6 张）
    FYInlineProgress *_streamBar;
    UIScrollView *_pendingStrip;    // 待发送图片缩略条
    CGFloat _kbH;
    CGFloat _top;
}

- (id)init
{
    self = [super init];
    if (self) {
        self.title = @"枫灵Ai";
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        NSArray *saved = [ud arrayForKey:@"fyai_sessions"];
        _sessions = saved ? [[NSMutableArray alloc] initWithArray:saved] : [[NSMutableArray alloc] init];
        if (!_sessions.count) [self newSession];
        _cur = 0;
        _model = [[_sessions objectAtIndex:0] objectForKey:@"model"] ?: @"kilo-auto/free";
        _model = [_model copy];
        _msgs = [[[_sessions objectAtIndex:0] objectForKey:@"msgs"] mutableCopy];
        _pendingImgs = [[NSMutableArray alloc] init];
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
    return [[NSUserDefaults standardUserDefaults] stringForKey:@"fyai_user"] ?: @"";
}

- (void)saveSessions
{
    if (_cur >= 0 && _cur < (NSInteger)_sessions.count) {
        NSMutableDictionary *s = [NSMutableDictionary dictionaryWithDictionary:[_sessions objectAtIndex:_cur]];
        [s setObject:[NSArray arrayWithArray:_msgs] forKey:@"msgs"];
        [_sessions replaceObjectAtIndex:_cur withObject:s];
    }
    [[NSUserDefaults standardUserDefaults] setObject:_sessions forKey:@"fyai_sessions"];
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
                                [NSURL URLWithString:[NSString stringWithFormat:@"%@/api/chat/sync", FYAI_SHARED_BASE]]];
    [req setHTTPMethod:@"POST"];
    [req setHTTPBody:[body dataUsingEncoding:NSUTF8StringEncoding]];
    [req setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    [req setTimeoutInterval:20];
    [FYNetwork asyncRequest:req completion:^(NSData *data, NSError *e) {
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
                [[NSUserDefaults standardUserDefaults] setObject:_sessions forKey:@"fyai_sessions"];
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
    self.view.backgroundColor = [FYTheme canvas];
    CGFloat vw = self.view.bounds.size.width, vh = self.view.bounds.size.height;
    CGFloat top = 0;
    // 坐标系已归一（壳层钉在状态栏下方），这里不需要再额外下移 20pt
    _top = top;

    // 顶栏：≡ / 枫灵Ai + 模型 / ＋
    UIView *nav = [[[UIView alloc] initWithFrame:CGRectMake(0, top, vw, 52)] autorelease];
    nav.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    nav.backgroundColor = [FYTheme surface];
    UIView *nl = [[[UIView alloc] initWithFrame:CGRectMake(0, 51, vw, 1)] autorelease];
    nl.backgroundColor = [FYTheme line];
    [nav addSubview:nl];
    BOOL canBack = self.navigationController.viewControllers.count > 1;
    CGFloat leftW = canBack ? 64 : 52;
    if (canBack) {
        UIButton *back = [UIButton buttonWithType:UIButtonTypeCustom];
        back.frame = CGRectMake(0, 0, 64, 52);
        back.backgroundColor = [UIColor clearColor];
        [back setTitle:@"返回" forState:UIControlStateNormal];
        [back setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
        back.titleLabel.font = [FYTheme fontBody];
        back.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        back.titleEdgeInsets = UIEdgeInsetsMake(0, 28, 0, 0);
        [back addSubview:[FYIconView icon:FYIconBack tint:[FYTheme accent] frame:CGRectMake(6, 16, 18, 18)]];
        [back addTarget:self action:@selector(aiGoBack) forControlEvents:UIControlEventTouchUpInside];
        [nav addSubview:back];
    }
    UIButton *menuB = [UIButton buttonWithType:UIButtonTypeCustom];
    menuB.frame = CGRectMake(canBack ? vw - 104 : 0, 0, 52, 52);
    [menuB addSubview:[FYIconView icon:FYIconMenu tint:[FYTheme accent] frame:CGRectMake(15, 15, 22, 22)]];
    [menuB addTarget:self action:@selector(toggleDrawer) forControlEvents:UIControlEventTouchUpInside];
    [nav addSubview:menuB];
    UIButton *modelB = [UIButton buttonWithType:UIButtonTypeCustom];
    modelB.frame = CGRectMake(leftW + 4, 4, vw - leftW - (canBack ? 160 : 112), 44);
    modelB.backgroundColor = [UIColor clearColor];
    [modelB addTarget:self action:@selector(pickModel) forControlEvents:UIControlEventTouchUpInside];
    UILabel *t = [[[UILabel alloc] initWithFrame:CGRectMake(0, 2, vw - 120, 22)] autorelease];
    t.text = @"枫灵Ai";
    t.font = [FYTheme fontTitle];
    t.textColor = [FYTheme ink];
    t.textAlignment = NSTextAlignmentCenter;
    t.backgroundColor = [UIColor clearColor];
    [modelB addSubview:t];
    _modelL = [[UILabel alloc] initWithFrame:CGRectMake(0, 24, vw - 120, 16)];
    _modelL.text = [NSString stringWithFormat:@"%@ ›", _model];
    _modelL.font = [FYTheme fontSub];
    _modelL.textColor = [FYTheme accent];
    _modelL.textAlignment = NSTextAlignmentCenter;
    _modelL.backgroundColor = [UIColor clearColor];
    [modelB addSubview:_modelL];
    [nav addSubview:modelB];
    UIButton *plusB = [UIButton buttonWithType:UIButtonTypeCustom];
    plusB.frame = CGRectMake(vw - 52, 0, 52, 52);
    [plusB addSubview:[FYIconView icon:FYIconPlus tint:[FYTheme accent] frame:CGRectMake(15, 15, 22, 22)]];
    [plusB addTarget:self action:@selector(newChat) forControlEvents:UIControlEventTouchUpInside];
    [nav addSubview:plusB];
    [self.view addSubview:nav];

    // 内嵌细进度条：流式传输时显示，不弹窗、不遮罩
    _streamBar = [[FYInlineProgress alloc] initWithFrame:CGRectMake(0, top + 52, vw, 3)];
    _streamBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _streamBar.hidden = YES;
    [self.view addSubview:_streamBar];

    _tv = [[UITableView alloc] initWithFrame:CGRectMake(0, top + 52, vw, vh - top - 52 - 100) style:UITableViewStylePlain];
    _tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _tv.dataSource = self; _tv.delegate = self;
    _tv.backgroundColor = [FYTheme canvas];
    _tv.separatorStyle = UITableViewCellSeparatorStyleNone;
    [self.view addSubview:_tv];

    // 底部输入区：工具条（深度思考/智能搜索/图片）+ 输入行
    UIView *bar = [[[UIView alloc] initWithFrame:CGRectMake(0, vh - 100, vw, 100)] autorelease];
    bar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    bar.backgroundColor = [FYTheme surface];
    UIView *bl = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, vw, 1)] autorelease];
    bl.backgroundColor = [FYTheme line];
    [bar addSubview:bl];
    _deepB = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _deepB.frame = CGRectMake(10, 6, 96, 26);
    [_deepB setTitle:@"深度思考" forState:UIControlStateNormal];
    _deepB.titleLabel.font = [UIFont systemFontOfSize:12];
    _deepB.titleEdgeInsets = UIEdgeInsetsMake(0, 18, 0, 0);
    FYIconView *di = [FYIconView icon:FYIconBrain tint:[FYTheme accent] frame:CGRectMake(8, 5, 16, 16)];
    di.tag = 951;
    [_deepB addSubview:di];
    [_deepB addTarget:self action:@selector(toggleDeep) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:_deepB];
    _searchB = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _searchB.frame = CGRectMake(114, 6, 96, 26);
    [_searchB setTitle:@"智能搜索" forState:UIControlStateNormal];
    _searchB.titleLabel.font = [UIFont systemFontOfSize:12];
    _searchB.titleEdgeInsets = UIEdgeInsetsMake(0, 18, 0, 0);
    FYIconView *si = [FYIconView icon:FYIconGlobe tint:[FYTheme accent] frame:CGRectMake(8, 5, 16, 16)];
    si.tag = 952;
    [_searchB addSubview:si];
    [_searchB addTarget:self action:@selector(toggleSearch) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:_searchB];
    [self refreshToolButtons];

    // 图片入口：左下角加号，可多次点选追加多张（最多 6 张）；已选图片在上方缩略条显示，点缩略图可移除
    UIButton *pic = [UIButton buttonWithType:UIButtonTypeCustom];
    pic.frame = CGRectMake(8, 48, 40, 40);
    pic.backgroundColor = [FYTheme canvas];
    pic.layer.cornerRadius = 20;
    pic.tag = 964;
    [pic addSubview:[FYIconView icon:FYIconPlus tint:[FYTheme accent] frame:CGRectMake(10, 10, 20, 20)]];
    [pic addTarget:self action:@selector(pickImage) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:pic];
    _pendingStrip = [[UIScrollView alloc] initWithFrame:CGRectMake(216, 4, vw - 224, 30)];
    _pendingStrip.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _pendingStrip.showsHorizontalScrollIndicator = NO;
    _pendingStrip.backgroundColor = [UIColor clearColor];
    [bar addSubview:_pendingStrip];
    _input = [[UITextView alloc] initWithFrame:CGRectMake(56, 46, vw - 122, 44)];
    _input.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _input.font = [FYTheme fontBody];
    _input.textColor = [FYTheme ink];
    _input.backgroundColor = [FYTheme canvas];
    _input.layer.cornerRadius = 12;
    _input.layer.borderWidth = 1;
    _input.layer.borderColor = [[FYTheme line] CGColor];
    _input.delegate = self;
    [bar addSubview:_input];
    UIButton *send = [UIButton buttonWithType:UIButtonTypeCustom];
    send.frame = CGRectMake(vw - 60, 48, 52, 40);
    send.backgroundColor = [FYTheme accent];
    send.layer.cornerRadius = 12;
    [send setTitle:@"发送" forState:UIControlStateNormal];
    [send setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    send.titleLabel.font = [UIFont systemFontOfSize:12];
    send.titleEdgeInsets = UIEdgeInsetsMake(0, 16, 0, 0);
    [send addSubview:[FYIconView icon:FYIconSend tint:[UIColor whiteColor] frame:CGRectMake(7, 10, 18, 18)]];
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
    _drawer.backgroundColor = [FYTheme surface];
    _drawer.autoresizingMask = UIViewAutoresizingFlexibleHeight;
    UIView *ah = [[[UIView alloc] initWithFrame:CGRectMake(0, top, 250, 92)] autorelease];
    ah.backgroundColor = [FYTheme canvas];
    _accountB = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _accountB.frame = CGRectMake(12, 8, 226, 36);
    _accountB.backgroundColor = [FYTheme accent];
    _accountB.layer.cornerRadius = 10;
    _accountB.titleLabel.font = [FYTheme fontBody];
    [_accountB setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [_accountB addTarget:self action:@selector(accountAction) forControlEvents:UIControlEventTouchUpInside];
    [ah addSubview:_accountB];
    UILabel *hint = [[[UILabel alloc] initWithFrame:CGRectMake(12, 48, 226, 36)] autorelease];
    hint.text = @"与枫阅共用账号\n对话记录可同步 · 体验可能改善";
    hint.numberOfLines = 2;
    hint.font = [UIFont systemFontOfSize:11];
    hint.textColor = [FYTheme inkSub];
    hint.backgroundColor = [UIColor clearColor];
    [ah addSubview:hint];
    [_drawer addSubview:ah];
    [self refreshAccountButton];
    _drawerTV = [[UITableView alloc] initWithFrame:CGRectMake(0, top + 92, 250, vh - top - 92) style:UITableViewStylePlain];
    _drawerTV.autoresizingMask = UIViewAutoresizingFlexibleHeight;
    _drawerTV.dataSource = self; _drawerTV.delegate = self;
    _drawerTV.backgroundColor = [FYTheme surface];
    _drawerTV.separatorStyle = UITableViewCellSeparatorStyleSingleLine;
    UIView *foot = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, 250, 48)] autorelease];
    UIButton *aboutB = [UIButton buttonWithType:UIButtonTypeCustom];
    aboutB.frame = CGRectMake(12, 8, 226, 32);
    aboutB.backgroundColor = [FYTheme canvas];
    aboutB.layer.cornerRadius = 8;
    [aboutB setTitle:@"应用介绍" forState:UIControlStateNormal];
    [aboutB setTitleColor:[FYTheme inkSub] forState:UIControlStateNormal];
    aboutB.titleLabel.font = [FYTheme fontSub];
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
}
- (void)viewWillAppear:(BOOL)a
{
    [super viewWillAppear:a];
    [self scrollBottom];
}

- (void)refreshToolButtons
{
    _deepB.backgroundColor = _deep ? [FYTheme accent] : [FYTheme canvas];
    [_deepB setTitleColor:_deep ? [UIColor whiteColor] : [FYTheme accent] forState:UIControlStateNormal];
    _deepB.layer.cornerRadius = 13;
    _deepB.layer.borderWidth = _deep ? 0 : 1;
    _deepB.layer.borderColor = [[FYTheme line] CGColor];
    FYIconView *di = (FYIconView *)[_deepB viewWithTag:951];
    if ([di isKindOfClass:[FYIconView class]]) [di setTint:_deep ? [UIColor whiteColor] : [FYTheme accent]];
    _searchB.backgroundColor = _search ? [FYTheme accent] : [FYTheme canvas];
    [_searchB setTitleColor:_search ? [UIColor whiteColor] : [FYTheme accent] forState:UIControlStateNormal];
    _searchB.layer.cornerRadius = 13;
    _searchB.layer.borderWidth = _search ? 0 : 1;
    _searchB.layer.borderColor = [[FYTheme line] CGColor];
    FYIconView *si = (FYIconView *)[_searchB viewWithTag:952];
    if ([si isKindOfClass:[FYIconView class]]) [si setTint:_search ? [UIColor whiteColor] : [FYTheme accent]];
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
    FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"枫灵Ai · 应用介绍"
        message:@"枫灵Ai 是一款面向移动端对话场景的 AI 助手客户端，定位为轻量概念验证，整体设计简洁清爽，方便用户在手机上随时进行问答、写作与资料查询。应用支持多款免费模型切换、深度思考、智能搜索与图片输入，对话以流式方式逐字呈现，并可按会话分类保存；登录后可与枫阅共用账号，实现对话记录云端同步。它不作复杂扩展，重点放在基础对话体验上，适合希望随时体验轻量 AI 助手的用户。"
        delegate:nil cancelButtonTitle:@"知道了" otherButtonTitles:nil];
    [a show]; [a release];
}
- (void)accountAction
{
    if ([self sharedUser].length) {
        FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"与枫阅共用同一账号，退出仅影响本机登录态"
                                        delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:@"退出登录"
                                        otherButtonTitles:nil];
        s.tag = 51;
        [s showInView:self.view];
        [s release];
        return;
    }
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"与枫阅共用账号\n登录后对话可云端同步"
                                    delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
                                    otherButtonTitles:@"登录", @"注册", nil];
    s.tag = 50;
    [s showInView:self.view];
    [s release];
}
- (void)doAuth:(BOOL)reg
{
    FYAlertView *a = [[FYAlertView alloc] initWithTitle:(reg ? @"注册共用账号" : @"登录共用账号")
        message:@"与枫阅共用账号 · 体验可能改善" delegate:self
        cancelButtonTitle:@"取消" otherButtonTitles:(reg ? @"注册" : @"登录"), nil];
    a.alertViewStyle = UIAlertViewStyleLoginAndPasswordInput;
    a.tag = reg ? 602 : 601;
    [a show]; [a release];
}
- (void)alertView:(UIAlertView *)a clickedButtonAtIndex:(NSInteger)b
{
    if (b == 0) return;
    if (a.tag != 601 && a.tag != 602) return;
    NSString *u = [[a textFieldAtIndex:0] text];
    NSString *p = [[a textFieldAtIndex:1] text];
    if (!u.length || !p.length) return;
    NSString *path = (a.tag == 602) ? @"/api/auth/register" : @"/api/auth/login";
    NSString *body = [NSString stringWithFormat:@"username=%@&password=%@", [self urlEncode:u], [self urlEncode:p]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:
                                [NSURL URLWithString:[NSString stringWithFormat:@"%@%@", FYAI_SHARED_BASE, path]]];
    [req setHTTPMethod:@"POST"];
    [req setHTTPBody:[body dataUsingEncoding:NSUTF8StringEncoding]];
    [req setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    [req setTimeoutInterval:20];
    [FYNetwork asyncRequest:req completion:^(NSData *data, NSError *e) {
        NSDictionary *j = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if (e || ![j isKindOfClass:[NSDictionary class]] || [[j objectForKey:@"code"] integerValue] != 0) {
            FYAlertView *err = [[FYAlertView alloc] initWithTitle:@"登录失败"
                message:[[j objectForKey:@"msg"] isKindOfClass:[NSString class]] ? [j objectForKey:@"msg"] : @"网络异常，请稍后重试"
                delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
            [err show]; [err release];
            return;
        }
        [[NSUserDefaults standardUserDefaults] setObject:u forKey:@"fyai_user"];
        [[NSUserDefaults standardUserDefaults] synchronize];
        [self refreshAccountButton];
        [self syncCloud:YES];
        FYAlertView *ok = [[FYAlertView alloc] initWithTitle:@"已登录"
            message:@"已与枫阅共用同一账号，对话记录将自动云端同步" delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
        [ok show]; [ok release];
    }];
}
- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)b
{
    if (s.tag == 50) {
        if (b == 1) [self doAuth:NO];
        else if (b == 2) [self doAuth:YES];
    } else if (s.tag == 51 && b == 0) {
        [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"fyai_user"];
        [[NSUserDefaults standardUserDefaults] synchronize];
        [self refreshAccountButton];
    } else if (s.tag == 1 && b >= 0 && b < (NSInteger)[FYAI_MODELS count]) {
        [_model release];
        _model = [[FYAI_MODELS objectAtIndex:b] copy];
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
    FYModelPickerVC *vc = [[FYModelPickerVC alloc] init];
    vc.current = _model;
    FYAIVC *me = self;
    vc.onPick = ^(NSString *m) { [me applyModelString:m]; };
    [self.navigationController pushViewController:vc animated:YES];
    [vc release];
}
- (void)applyModelString:(NSString *)m
{
    if (![m isKindOfClass:[NSString class]] || !m.length) return;
    [_model release];
    _model = [m copy];
    _modelL.text = [NSString stringWithFormat:@"%@ ›", _model];
    if (_cur >= 0 && _cur < (NSInteger)_sessions.count) {
        NSMutableDictionary *d = [NSMutableDictionary dictionaryWithDictionary:[_sessions objectAtIndex:_cur]];
        [d setObject:_model forKey:@"model"];
        [_sessions replaceObjectAtIndex:_cur withObject:d];
        [self saveSessions];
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
    if (_drawerOpen) { [self refreshAccountButton]; [_drawerTV reloadData]; }
}
- (void)pickImage
{
    if (_pendingImgs.count >= FYAI_MAX_IMGS) {
        [FYToast showInView:self.view text:[NSString stringWithFormat:@"最多一次发送 %d 张图片", FYAI_MAX_IMGS]];
        return;
    }
    if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypePhotoLibrary]) return;
    UIImagePickerController *p = [[[UIImagePickerController alloc] init] autorelease];
    p.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
    p.delegate = self;
    [self presentViewController:p animated:NO completion:nil];
}
- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary *)info
{
    UIImage *im = [info objectForKey:UIImagePickerControllerOriginalImage];
    NSString *ref = FYAISaveImage(im);
    if (ref.length && _pendingImgs.count < FYAI_MAX_IMGS) [_pendingImgs addObject:ref];
    [self refreshPendingStrip];
    [self dismissViewControllerAnimated:NO completion:nil];
    [FYToast showInView:self.view text:[NSString stringWithFormat:@"已选 %lu/%d 张 · 可再点＋添加 · 点缩略图移除", (unsigned long)_pendingImgs.count, FYAI_MAX_IMGS]];
}
- (void)refreshPendingStrip
{
    if (!_pendingStrip) return;
    for (UIView *v in [_pendingStrip.subviews copy]) [v removeFromSuperview];
    CGFloat x = 0;
    for (NSUInteger i = 0; i < _pendingImgs.count; i++) {
        NSString *ref = [_pendingImgs objectAtIndex:i];
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(x, 1, 28, 28);
        b.backgroundColor = [FYTheme canvas];
        b.layer.cornerRadius = 6;
        b.layer.masksToBounds = YES;
        UIImage *im = FYAIDisplayImage(ref);
        if (im) [b setBackgroundImage:im forState:UIControlStateNormal];
        b.tag = 1200 + (NSInteger)i;
        [b addTarget:self action:@selector(tapPendingThumb:) forControlEvents:UIControlEventTouchUpInside];
        [_pendingStrip addSubview:b];
        UILabel *xL = [[[UILabel alloc] initWithFrame:CGRectMake(18, -1, 11, 11)] autorelease];
        xL.text = @"×";
        xL.font = [UIFont boldSystemFontOfSize:9];
        xL.textAlignment = NSTextAlignmentCenter;
        xL.textColor = [UIColor whiteColor];
        xL.backgroundColor = [UIColor colorWithWhite:0.15 alpha:0.85];
        xL.layer.cornerRadius = 5;
        xL.layer.masksToBounds = YES;
        xL.userInteractionEnabled = NO;
        [b addSubview:xL];
        x += 32;
    }
    _pendingStrip.contentSize = CGSizeMake(MAX(0, x), 30);
}
- (void)tapPendingThumb:(UIButton *)b
{
    NSInteger i = b.tag - 1200;
    if (i < 0 || i >= (NSInteger)_pendingImgs.count) return;
    [_pendingImgs removeObjectAtIndex:(NSUInteger)i];
    [self refreshPendingStrip];
}
- (void)aiGoBack
{
    [self.navigationController popViewControllerAnimated:YES];
}
- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker
{
    [self dismissViewControllerAnimated:NO completion:nil];
}

- (void)send
{
    if (_streaming) return;
    NSString *text = [_input.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSArray *imgs = [NSArray arrayWithArray:_pendingImgs ?: @[]];
    if (!text.length && !imgs.count) return;
    if (imgs.count && ![FYAI_VISION containsObject:_model ?: @""]) {
        [FYToast showInView:self.view text:@"当前模型不支持图片，请在顶部切换带「支持视觉」的模型" duration:2.6];
        return;
    }
    [_input resignFirstResponder];
    NSMutableDictionary *um = [NSMutableDictionary dictionaryWithObjectsAndKeys:
                               @"user", @"role", text, @"text", @"", @"img",
                               imgs, @"imgs", nil];
    [_msgs addObject:um];
    if (_msgs.count == 1) {
        NSMutableDictionary *s = [NSMutableDictionary dictionaryWithDictionary:[_sessions objectAtIndex:_cur]];
        [s setObject:[text length] ? [text substringToIndex:MIN(20, text.length)] : @"图片对话" forKey:@"title"];
        [_sessions replaceObjectAtIndex:_cur withObject:s];
    }
    [_pendingImgs removeAllObjects];
    [self refreshPendingStrip];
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
                                     [NSURL URLWithString:[NSString stringWithFormat:@"%@/api/ai/search", FYAI_SHARED_BASE]]];
        [sreq setHTTPMethod:@"POST"];
        [sreq setHTTPBody:[sbody dataUsingEncoding:NSUTF8StringEncoding]];
        [sreq setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
        [sreq setTimeoutInterval:10];
        __block BOOL aiStarted = NO;
        [FYNetwork asyncRequest:sreq completion:^(NSData *sdata, NSError *serr) {
            if (aiStarted) return;
            aiStarted = YES;
            NSString *ws = @"";
            NSDictionary *sj = (!serr && sdata) ? [NSJSONSerialization JSONObjectWithData:sdata options:0 error:nil] : nil;
            NSArray *results = [sj objectForKey:@"results"];
            if ([results isKindOfClass:[NSArray class]] && results.count) {
                NSMutableString *ctx = [NSMutableString stringWithString:@"以下是实时联网检索到的参考资料，请结合回答并注明来源：\n"];
                NSMutableArray *urls = [NSMutableArray array];
                int n = 0;
                for (NSDictionary *r in results) {
                    if (++n > 5) break;
                    [ctx appendFormat:@"[%d] %@\n%@\n来源：%@\n", n,
                        FYAIStr([r objectForKey:@"title"], @""), FYAIStr([r objectForKey:@"snippet"], @""),
                        FYAIStr([r objectForKey:@"url"], @"")];
                    NSString *u = FYAIStr([r objectForKey:@"url"], @"");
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
        // 联网检索最多等 6 秒；超时就直接开始回答，不能因为检索接口慢/失败导致整条消息发不出去
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (aiStarted) return;
            aiStarted = YES;
            [apiMsgs addObject:@{@"role": @"system",
                                 @"content": @"你无法访问实时网络；若问题涉及时效信息，请如实说明无法确认。"}];
            [self startStreamWithMessages:apiMsgs webSources:@""];
        });
    } else {
        [self startStreamWithMessages:apiMsgs webSources:@""];
    }
}

- (void)startStreamWithMessages:(NSMutableArray *)apiMsgs webSources:(NSString *)webSources
{
    for (NSDictionary *m in _msgs) {
        NSString *role = [m objectForKey:@"role"];
        NSString *tx = [m objectForKey:@"text"] ?: @"";
        if ([role isEqualToString:@"assistant"]) continue;
        NSArray *refs = FYAIMsgImageRefs(m);
        if (refs.count && [FYAI_VISION containsObject:_model ?: @""]) {
            NSMutableArray *parts = [NSMutableArray array];
            [parts addObject:@{@"type": @"text", @"text": tx.length ? tx : @"请看图片"}];
            NSInteger n = 0;
            for (NSString *ref in refs) {
                if (n++ >= FYAI_MAX_IMGS) break;
                NSString *b64 = FYAIImageBase64(ref);
                if (!b64.length) continue;
                NSString *uri = [NSString stringWithFormat:@"data:image/jpeg;base64,%@", b64];
                [parts addObject:@{@"type": @"image_url", @"image_url": @{@"url": uri}}];
            }
            if (parts.count > 1) [apiMsgs addObject:@{@"role": role, @"content": parts}];
            else [apiMsgs addObject:@{@"role": role, @"content": tx}];
        } else {
            [apiMsgs addObject:@{@"role": role, @"content": tx.length ? tx : (refs.count ? @"[图片]" : @"")}];
        }
    }
    _streaming = YES;
    NSInteger aiRow = _msgs.count - 1;
    __block FYAIVC *me = self;
    [_streamBar setProgress:-1];
    _streamBar.hidden = NO;
    [FYNetwork streamChat:apiMsgs model:_model deepThinking:_deep smartSearch:_search
                    delta:^(NSString *chunk) {
        me->_streamBar.hidden = YES;
        if (aiRow < 0 || aiRow >= (NSInteger)me->_msgs.count) return;
        NSMutableDictionary *d = [me->_msgs objectAtIndex:aiRow];
        NSString *cur = [d objectForKey:@"text"] ?: @"";
        if ([cur isEqualToString:@"正在回答…"] || [cur isEqualToString:@"正在深度思考…"]) cur = @"";
        [d setObject:[cur stringByAppendingString:chunk] forKey:@"text"];
        [me->_tv reloadRowsAtIndexPaths:[NSArray arrayWithObject:[NSIndexPath indexPathForRow:aiRow inSection:0]]
                   withRowAnimation:UITableViewRowAnimationNone];
        [me scrollBottom];
    } reasoning:^(NSString *chunk) {
        me->_streamBar.hidden = YES;
        if (aiRow < 0 || aiRow >= (NSInteger)me->_msgs.count) return;
        NSMutableDictionary *d = [me->_msgs objectAtIndex:aiRow];
        NSString *cur = [d objectForKey:@"reason"] ?: @"";
        [d setObject:[cur stringByAppendingString:chunk] forKey:@"reason"];
        [me->_tv reloadRowsAtIndexPaths:[NSArray arrayWithObject:[NSIndexPath indexPathForRow:aiRow inSection:0]]
                   withRowAnimation:UITableViewRowAnimationNone];
        [me scrollBottom];
    } complete:^(NSString *full, NSString *sources, NSError *err) {
        me->_streamBar.hidden = YES;
        me->_streaming = NO;
        if (aiRow < 0 || aiRow >= (NSInteger)me->_msgs.count) { [me saveSessions]; return; }
        NSMutableDictionary *d = [me->_msgs objectAtIndex:aiRow];
        NSString *curText = FYAIStr([d objectForKey:@"text"], @"");
        // 此前只判断 length：一旦网关报错/无正文，占位「正在回答…」永远留在气泡里，看起来就是「AI 用不了」
        if ([curText isEqualToString:@"正在回答…"] || [curText isEqualToString:@"正在深度思考…"]) curText = @"";
        NSString *curReason = FYAIStr([d objectForKey:@"reason"], @"");
        if (err) {
            curText = full.length ? full : [NSString stringWithFormat:@"请求失败：%@", FYAIErrorText(err)];
        } else if (!curText.length) {
            curText = curReason.length ? @"（模型只返回了思考内容，没有给出正文回答，可换个模型重试）"
                                       : @"（模型没有返回内容，可换个模型重试）";
        }
        [d setObject:curText forKey:@"text"];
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

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s
{
    return tv == _drawerTV ? (NSInteger)_sessions.count : (NSInteger)_msgs.count;
}
- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip
{
    if (tv == _drawerTV) return 48;
    return [FYAIBubbleCell heightForMessage:[_msgs objectAtIndex:ip.row] width:tv.bounds.size.width];
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    if (tv == _drawerTV) {
        static NSString *idn = @"dcell";
        UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:idn];
        if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
        NSDictionary *s = [_sessions objectAtIndex:ip.row];
        c.textLabel.text = [s objectForKey:@"title"] ?: @"新对话";
        c.textLabel.font = [FYTheme fontBody];
        c.textLabel.textColor = (ip.row == _cur) ? [FYTheme accent] : [FYTheme ink];
        c.backgroundColor = [FYTheme surface];
        return c;
    }
    static NSString *idn = @"bcell";
    FYAIBubbleCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYAIBubbleCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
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
    [_modelL release]; [_drawer release]; [_drawerTV release]; [_mask release]; [_pendingImgs release];
    [_deepB release]; [_searchB release]; [_accountB release];
    [_streamBar release]; [_pendingStrip release];
    [super dealloc];
}
@end
