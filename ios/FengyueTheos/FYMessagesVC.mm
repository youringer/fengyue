#import "FYMessagesVC.h"
#import "FYTheme.h"
#import "FYDialog.h"
#import "FYNetwork.h"
#import "FYOfflineStore.h"
#import "FYTopBarView.h"
#import <QuartzCore/QuartzCore.h>
#include <time.h>

// ===== iOS6 兼容 Base64（NSData 的 base64EncodedStringWithOptions 是 iOS7+）=====
static NSString *FYB64Encode(NSData *data)
{
    if (!data.length) return @"";
    static const char tbl[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    const unsigned char *bytes = (const unsigned char *)data.bytes;
    NSUInteger len = data.length;
    NSMutableData *out = [NSMutableData dataWithCapacity:((len + 2) / 3) * 4];
    char buf[4];
    for (NSUInteger i = 0; i < len; i += 3) {
        NSUInteger n = len - i;
        unsigned int v = ((unsigned int)bytes[i]) << 16;
        if (n > 1) v |= ((unsigned int)bytes[i + 1]) << 8;
        if (n > 2) v |= (unsigned int)bytes[i + 2];
        buf[0] = tbl[(v >> 18) & 0x3F];
        buf[1] = tbl[(v >> 12) & 0x3F];
        buf[2] = (n > 1) ? tbl[(v >> 6) & 0x3F] : '=';
        buf[3] = (n > 2) ? tbl[v & 0x3F] : '=';
        [out appendBytes:buf length:4];
    }
    return [[[NSString alloc] initWithData:out encoding:NSASCIIStringEncoding] autorelease];
}

static NSString *FYMStr(id v, NSString *def)
{
    return [v isKindOfClass:[NSString class]] ? v : (def ?: @"");
}

// 图片地址补全（服务端存的是相对路径 /msgimg/xxx）
static NSString *FYMImageURL(NSString *path)
{
    if (!path.length) return @"";
    if ([path hasPrefix:@"http://"] || [path hasPrefix:@"https://"]) return path;
    NSString *base = [FYNetwork siteURL] ?: @"http://novel.148368.xyz";
    if ([base hasSuffix:@"/"]) base = [base substringToIndex:base.length - 1];
    return [NSString stringWithFormat:@"%@/%@", base, [path hasPrefix:@"/"] ? [path substringFromIndex:1] : path];
}

static const CGFloat FYMBubblePad = 10;
static const CGFloat FYMThumb = 72;
static const CGFloat FYMGap = 4;

// ===== 气泡单元格 =====
@interface FYMsgCell : UITableViewCell
{
    UIView *_bubble;
    UILabel *_lbl;
    UILabel *_metaL;     // 时间 + 已读/未读（用户消息）
    NSMutableArray *_imgBtns;
    NSArray *_imgs;
    NSInteger _row;
}
+ (CGFloat)heightForMessage:(NSDictionary *)m width:(CGFloat)w;
- (void)setMessage:(NSDictionary *)m width:(CGFloat)w target:(id)t action:(SEL)a row:(NSInteger)row;
@end

@implementation FYMsgCell
- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid
{
    self = [super initWithStyle:style reuseIdentifier:rid];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = [UIColor clearColor];
        self.contentView.backgroundColor = [UIColor clearColor];
        _bubble = [[UIView alloc] initWithFrame:CGRectZero];
        _bubble.layer.cornerRadius = 12;
        _bubble.layer.masksToBounds = YES;
        [self.contentView addSubview:_bubble];
        _lbl = [[UILabel alloc] initWithFrame:CGRectZero];
        _lbl.numberOfLines = 0;
        _lbl.font = [UIFont systemFontOfSize:14];
        _lbl.backgroundColor = [UIColor clearColor];
        _lbl.lineBreakMode = NSLineBreakByWordWrapping;
        [_bubble addSubview:_lbl];
        _metaL = [[UILabel alloc] initWithFrame:CGRectZero];
        _metaL.font = [UIFont systemFontOfSize:10];
        _metaL.textColor = [FYTheme inkSub];
        _metaL.backgroundColor = [UIColor clearColor];
        _metaL.textAlignment = NSTextAlignmentRight;
        [self.contentView addSubview:_metaL];
        _imgBtns = [[NSMutableArray alloc] init];
        _imgs = [[NSArray alloc] init];
    }
    return self;
}

+ (CGFloat)textHeight:(NSString *)text width:(CGFloat)tw
{
    if (!text.length) return 0;
    CGSize sz = [text sizeWithFont:[UIFont systemFontOfSize:14]
                 constrainedToSize:CGSizeMake(tw, 4000)
                     lineBreakMode:NSLineBreakByWordWrapping];
    return ceil(sz.height);
}

+ (void)layoutMetricsForMessage:(NSDictionary *)m width:(CGFloat)w
                          textW:(CGFloat *)outTW bubbleW:(CGFloat *)outBW
                         textH:(CGFloat *)outTH imgH:(CGFloat *)outIH
                          cols:(NSInteger *)outCols count:(NSInteger)outN
{
    NSString *text = FYMStr([m objectForKey:@"text"], @"");
    NSArray *imgs = [m objectForKey:@"images"];
    NSInteger n = [imgs isKindOfClass:[NSArray class]] ? (NSInteger)imgs.count : 0;
    CGFloat maxBubble = floor(w * 0.78);
    CGFloat innerMax = maxBubble - FYMBubblePad * 2;
    CGFloat th = [self textHeight:text width:innerMax];
    CGFloat tw = innerMax;
    if (th > 0) {
        CGSize one = [text sizeWithFont:[UIFont systemFontOfSize:14]
                      constrainedToSize:CGSizeMake(innerMax, 4000)
                          lineBreakMode:NSLineBreakByWordWrapping];
        // 单行短文按实际宽度收紧气泡
        NSString *firstLine = [[text componentsSeparatedByString:@"\n"] objectAtIndex:0];
        if (th <= 20 && firstLine.length) {
            CGFloat lw = [firstLine sizeWithFont:[UIFont systemFontOfSize:14]].width;
            tw = MIN(innerMax, MAX(24, lw + 2));
            tw = MIN(tw, one.width + 2);
        }
    }
    NSInteger cols = MIN(3, MAX(1, (NSInteger)((innerMax + FYMGap) / (FYMThumb + FYMGap))));
    NSInteger rows = n > 0 ? (n + cols - 1) / cols : 0;
    CGFloat ih = rows > 0 ? rows * FYMThumb + (rows - 1) * FYMGap : 0;
    CGFloat iw = n > 0 ? MIN(n, cols) * FYMThumb + (MIN(n, cols) - 1) * FYMGap : 0;
    CGFloat bw = MAX(tw, iw) + FYMBubblePad * 2;
    bw = MIN(maxBubble, MAX(44, ceil(bw)));
    if (outTW) *outTW = tw;
    if (outBW) *outBW = bw;
    if (outTH) *outTH = th;
    if (outIH) *outIH = ih;
    if (outCols) *outCols = cols;
}

+ (CGFloat)heightForMessage:(NSDictionary *)m width:(CGFloat)w
{
    CGFloat bw = 0, th = 0, ih = 0;
    [self layoutMetricsForMessage:m width:w textW:NULL bubbleW:&bw textH:&th imgH:&ih cols:NULL count:0];
    CGFloat innerH = FYMBubblePad * 2 + th + ((th > 0 && ih > 0) ? 6 : 0) + ih;
    return 4 + ceil(MAX(38, innerH)) + 15;
}

- (void)setMessage:(NSDictionary *)m width:(CGFloat)w target:(id)t action:(SEL)a row:(NSInteger)row
{
    NSString *_row_unused = nil; (void)_row_unused;
    _row = row;
    BOOL isUser = [[FYMStr([m objectForKey:@"role"], @"") lowercaseString] isEqualToString:@"user"];
    NSString *text = FYMStr([m objectForKey:@"text"], @"");
    NSArray *imgs = [m objectForKey:@"images"];
    if (![imgs isKindOfClass:[NSArray class]]) imgs = @[];
    [_imgs release]; _imgs = [imgs copy];
    for (UIView *v in _imgBtns) [v removeFromSuperview];
    [_imgBtns removeAllObjects];

    CGFloat tw = 0, bw = 0, th = 0, ih = 0;
    NSInteger cols = 1;
    [[self class] layoutMetricsForMessage:m width:w textW:&tw bubbleW:&bw textH:&th imgH:&ih cols:&cols count:0];
    CGFloat innerH = FYMBubblePad * 2 + th + ((th > 0 && ih > 0) ? 6 : 0) + ih;
    CGFloat bh = ceil(MAX(38, innerH));
    CGFloat bx = isUser ? (w - 10 - bw) : 10;
    _bubble.frame = CGRectMake(bx, 4, bw, bh);
    _bubble.backgroundColor = isUser
        ? [UIColor colorWithRed:0xEF/255.0 green:0x50/255.0 blue:0x38/255.0 alpha:1]
        : [FYTheme surface];
    _bubble.layer.borderWidth = isUser ? 0 : 1;
    _bubble.layer.borderColor = [[FYTheme line] CGColor];

    _lbl.text = text;
    _lbl.textColor = isUser ? [UIColor whiteColor] : [FYTheme ink];
    _lbl.frame = CGRectMake(FYMBubblePad, FYMBubblePad, tw > 0 ? MIN(tw, bw - FYMBubblePad * 2) : (bw - FYMBubblePad * 2), th);
    _lbl.hidden = (text.length == 0);

    CGFloat iy = FYMBubblePad + th + (th > 0 ? 6 : 0);
    CGFloat innerW = bw - FYMBubblePad * 2;
    for (NSInteger i = 0; i < (NSInteger)_imgs.count; i++) {
        NSInteger col = i % cols, r = i / cols;
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(FYMBubblePad + col * (FYMThumb + FYMGap), iy + r * (FYMThumb + FYMGap), FYMThumb, FYMThumb);
        b.backgroundColor = [FYTheme canvas];
        b.clipsToBounds = YES;
        b.layer.cornerRadius = 6;
        b.imageView.contentMode = UIViewContentModeScaleAspectFill;
        b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentFill;
        b.contentVerticalAlignment = UIControlContentVerticalAlignmentFill;
        b.tag = row * 100 + i;
        [b addTarget:t action:a forControlEvents:UIControlEventTouchUpInside];
        [_bubble addSubview:b];
        [_imgBtns addObject:b];
        NSString *path = FYMStr([_imgs objectAtIndex:i], @"");
        NSString *url = FYMImageURL(path);
        if (url.length) {
            [FYNetwork loadCover:url targetSize:CGSizeMake(160, 160) completion:^(UIImage *img) {
                if (img) [b setImage:img forState:UIControlStateNormal];
            }];
        }
    }
    (void)innerW;

    // 时间 + 已读/未读（用户消息显示助手是否已读；助手消息只显示时间）
    id tv = [m objectForKey:@"time"];
    NSString *timeStr = @"";
    if ([tv isKindOfClass:[NSNumber class]] || [tv isKindOfClass:[NSString class]]) {
        time_t tt = (time_t)[tv longLongValue];
        struct tm tmv;
        if (tt > 0 && localtime_r(&tt, &tmv)) {
            timeStr = [NSString stringWithFormat:@"%02d:%02d", tmv.tm_hour, tmv.tm_min];
        }
    }
    NSString *meta = timeStr;
    if (isUser) {
        BOOL rd = [[m objectForKey:@"read"] integerValue] != 0;
        NSString *flag = rd ? @"✓已读" : @"·未读";
        meta = timeStr.length ? [NSString stringWithFormat:@"%@  %@", timeStr, flag] : flag;
        _metaL.textAlignment = NSTextAlignmentRight;
        _metaL.frame = CGRectMake(bx + bw - 120, 4 + bh + 1, 120, 12);
    } else {
        _metaL.textAlignment = NSTextAlignmentLeft;
        _metaL.frame = CGRectMake(bx, 4 + bh + 1, 120, 12);
    }
    _metaL.text = meta;
    _metaL.hidden = (meta.length == 0);
}

- (void)dealloc
{
    [_bubble release]; [_lbl release]; [_metaL release]; [_imgBtns release]; [_imgs release];
    [super dealloc];
}
@end

// ===== 消息中心页 =====
@interface FYMessagesVC ()
{
    UITableView *_tv;
    NSArray *_msgs;
    UITextField *_input;
    UIView *_bar;
    UIButton *_imgBtn;
    UIButton *_sendBtn;
    UIScrollView *_pre;
    NSMutableArray *_pending;   // 待发送图片 dataURL
    NSTimer *_poll;
    NSInteger _lastId;
    BOOL _sending;
    BOOL _keyboardUp;
    CGFloat _kbH;
    UIView *_viewer;
    UIImageView *_viewerImg;
}
- (void)loadMessages;
@end

@implementation FYMessagesVC

- (id)init
{
    self = [super init];
    if (self) self.title = @"消息中心";
    return self;
}

- (NSString *)chatUser
{
    NSString *u = [FYOfflineStore userName];
    return u.length ? u : @"guest";
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [FYTheme canvas];
    CGFloat w = self.view.bounds.size.width, h = self.view.bounds.size.height;
    _pending = [[NSMutableArray alloc] init];
    _msgs = [[NSArray alloc] init];

    _tv = [[UITableView alloc] initWithFrame:CGRectMake(0, 44, w, h - 44 - 50) style:UITableViewStylePlain];
    _tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _tv.backgroundColor = [FYTheme canvas];
    _tv.separatorStyle = UITableViewCellSeparatorStyleNone;
    _tv.dataSource = self;
    _tv.delegate = self;
    [self.view addSubview:_tv];

    // 底部输入条
    _bar = [[UIView alloc] initWithFrame:CGRectMake(0, h - 50, w, 50)];
    _bar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    _bar.backgroundColor = [FYTheme surface];
    UIView *line = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 1)] autorelease];
    line.tag = 71;
    line.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    line.backgroundColor = [FYTheme line];
    [_bar addSubview:line];
    [self.view addSubview:_bar];

    _imgBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    _imgBtn.frame = CGRectMake(6, 6, 42, 38);
    _imgBtn.backgroundColor = [FYTheme canvas];
    _imgBtn.layer.cornerRadius = 8;
    _imgBtn.layer.borderWidth = 1;
    _imgBtn.layer.borderColor = [[FYTheme line] CGColor];
    [_imgBtn setTitle:@"图" forState:UIControlStateNormal];
    [_imgBtn setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
    _imgBtn.titleLabel.font = [UIFont systemFontOfSize:14];
    [_imgBtn addTarget:self action:@selector(pickImage) forControlEvents:UIControlEventTouchUpInside];
    [_bar addSubview:_imgBtn];

    CGFloat inputX = 54;
    CGFloat sendW = 56;
    _input = [[UITextField alloc] initWithFrame:CGRectMake(inputX, 7, w - inputX - sendW - 12, 36)];
    _input.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _input.placeholder = @"输入消息…";
    _input.font = [UIFont systemFontOfSize:14];
    _input.textColor = [FYTheme ink];
    _input.backgroundColor = [FYTheme canvas];
    _input.borderStyle = UITextBorderStyleNone;
    _input.layer.cornerRadius = 16;
    _input.layer.borderWidth = 1;
    _input.layer.borderColor = [[FYTheme line] CGColor];
    _input.returnKeyType = UIReturnKeySend;
    _input.delegate = self;
    UIView *pad = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, 12, 36)] autorelease];
    _input.leftView = pad;
    _input.leftViewMode = UITextFieldViewModeAlways;
    _input.clearButtonMode = UITextFieldViewModeWhileEditing;
    [_bar addSubview:_input];

    _sendBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    _sendBtn.frame = CGRectMake(w - sendW - 6, 6, sendW, 38);
    _sendBtn.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    _sendBtn.backgroundColor = [FYTheme accent];
    _sendBtn.layer.cornerRadius = 8;
    [_sendBtn setTitle:@"发送" forState:UIControlStateNormal];
    [_sendBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    _sendBtn.titleLabel.font = [UIFont systemFontOfSize:14];
    [_sendBtn addTarget:self action:@selector(sendTapped) forControlEvents:UIControlEventTouchUpInside];
    [_bar addSubview:_sendBtn];

    // 待发送图片预览条（在输入条上方）
    _pre = [[UIScrollView alloc] initWithFrame:CGRectMake(0, h - 50 - 56, w, 56)];
    _pre.backgroundColor = [FYTheme surface];
    _pre.hidden = YES;
    _pre.showsHorizontalScrollIndicator = NO;
    _pre.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    UIView *pl = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 1)] autorelease];
    pl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    pl.backgroundColor = [FYTheme line];
    [_pre addSubview:pl];
    [self.view addSubview:_pre];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(kbShow:) name:UIKeyboardWillShowNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(kbHide:) name:UIKeyboardWillHideNotification object:nil];
    [self loadMessages];
}

- (void)viewWillAppear:(BOOL)a
{
    [super viewWillAppear:a];
    [FYTopBarView installOn:self];
}

- (void)viewDidAppear:(BOOL)a
{
    [super viewDidAppear:a];
    if (!_poll) {
        _poll = [[NSTimer scheduledTimerWithTimeInterval:4.0 target:self selector:@selector(pollTick) userInfo:nil repeats:YES] retain];
    }
}

- (void)viewWillDisappear:(BOOL)a
{
    [super viewWillDisappear:a];
    [_poll invalidate]; [_poll release]; _poll = nil;
    [_input resignFirstResponder];
}

- (void)pollTick
{
    if (_sending) return;
    [self loadMessages];
}

- (void)loadMessages
{
    NSString *u = [self chatUser];
    [FYNetwork fetchMessages:u success:^(NSArray *ms) {
        NSArray *arr = [ms isKindOfClass:[NSArray class]] ? ms : @[];
        NSInteger mx = _lastId;
        for (NSDictionary *m in arr) {
            if (![m isKindOfClass:[NSDictionary class]]) continue;
            NSInteger mid = [[m objectForKey:@"id"] integerValue];
            if (mid > mx) mx = mid;
        }
        BOOL changed = (arr.count != _msgs.count) || (mx != _lastId);
        [_msgs release]; _msgs = [arr copy];
        _lastId = mx;
        if (mx > 0) [FYNetwork markMessagesRead:[self chatUser] upto:mx];
        if (changed) {
            [_tv reloadData];
            [self scrollBottom];
        }
    } failure:^(NSError *e) {
        if (!_msgs.count) {
            // 首次失败不弹窗打扰，静默等待下一次轮询
        }
    }];
}

- (void)scrollBottom
{
    NSInteger n = (NSInteger)_msgs.count;
    if (n <= 0) return;
    [_tv layoutIfNeeded];
    [_tv scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:n - 1 inSection:0]
                  atScrollPosition:UITableViewScrollPositionBottom animated:NO];
}

- (void)kbShow:(NSNotification *)n
{
    CGRect r = [[[n userInfo] objectForKey:UIKeyboardFrameEndUserInfoKey] CGRectValue];
    _kbH = MIN(r.size.width, r.size.height);
    _keyboardUp = YES;
    [self layoutBars];
    [self scrollBottom];
}
- (void)kbHide:(NSNotification *)n
{
    _keyboardUp = NO;
    [self layoutBars];
}

- (void)layoutBars
{
    CGFloat w = self.view.bounds.size.width, h = self.view.bounds.size.height;
    CGFloat kb = _keyboardUp ? _kbH : 0;
    CGFloat barY = h - 50 - kb;
    _bar.frame = CGRectMake(0, barY, w, 50);
    CGFloat preH = _pre.hidden ? 0 : 56;
    _pre.frame = CGRectMake(0, barY - preH, w, preH);
    _tv.frame = CGRectMake(0, 44, w, MAX(60, barY - preH - 44));
}

#pragma mark - 图片选择与发送

- (void)pickImage
{
    if (_pending.count >= 6) {
        [FYToast showInView:self.view text:@"最多发送 6 张图片"];
        return;
    }
    if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypePhotoLibrary]) {
        [FYToast showInView:self.view text:@"当前设备不支持相册选择"];
        return;
    }
    [_input resignFirstResponder];
    UIImagePickerController *p = [[UIImagePickerController alloc] init];
    p.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
    p.allowsEditing = NO;
    p.delegate = self;
    [self presentViewController:p animated:YES completion:nil];
    [p release];
}

- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary *)info
{
    UIImage *img = [info objectForKey:UIImagePickerControllerOriginalImage];
    [picker dismissViewControllerAnimated:YES completion:nil];
    if (!img) return;
    NSString *dataURL = [self dataURLForImage:img];
    if (!dataURL.length) {
        [FYToast showInView:self.view text:@"图片处理失败，请重试"];
        return;
    }
    if (_pending.count >= 6) {
        [FYToast showInView:self.view text:@"最多发送 6 张图片"];
        return;
    }
    [_pending addObject:dataURL];
    [self refreshPre];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker
{
    [picker dismissViewControllerAnimated:YES completion:nil];
}

// 压缩到最长边 900px、JPEG ≤ ~900KB，返回 data URL
- (NSString *)dataURLForImage:(UIImage *)img
{
    if (!img) return @"";
    CGFloat maxSide = 900;
    CGSize sz = img.size;
    CGFloat scale = 1.0;
    if (MAX(sz.width, sz.height) > maxSide) scale = maxSide / MAX(sz.width, sz.height);
    CGFloat tw = MAX(1, floor(sz.width * scale)), th = MAX(1, floor(sz.height * scale));
    UIImage *small = img;
    if (scale < 0.999) {
        UIGraphicsBeginImageContext(CGSizeMake(tw, th));
        [img drawInRect:CGRectMake(0, 0, tw, th)];
        small = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
    }
    NSData *d = UIImageJPEGRepresentation(small, 0.72);
    if (d.length > 900 * 1024) d = UIImageJPEGRepresentation(small, 0.5);
    if (!d.length) return @"";
    return [@"data:image/jpeg;base64," stringByAppendingString:FYB64Encode(d)];
}

- (void)refreshPre
{
    for (UIView *v in [_pre subviews]) {
        if (v.tag == 7) [v removeFromSuperview];
    }
    CGFloat x = 8;
    for (NSInteger i = 0; i < (NSInteger)_pending.count; i++) {
        NSString *du = [_pending objectAtIndex:i];
        NSRange rng = [du rangeOfString:@";base64,"];
        UIImage *img = nil;
        if (rng.location != NSNotFound) {
            NSString *b64 = [du substringFromIndex:rng.location + rng.length];
            NSData *d = [[[NSData alloc] initWithBase64Encoding:b64] autorelease];   // iOS6 可用（iOS7+ 仍兼容）
            img = [UIImage imageWithData:d];
        }
        UIView *box = [[[UIView alloc] initWithFrame:CGRectMake(x, 6, 44, 44)] autorelease];
        box.tag = 7;
        box.backgroundColor = [FYTheme canvas];
        box.layer.cornerRadius = 6;
        box.clipsToBounds = YES;
        if (img) {
            UIImageView *iv = [[[UIImageView alloc] initWithFrame:box.bounds] autorelease];
            iv.image = img;
            iv.contentMode = UIViewContentModeScaleAspectFill;
            iv.clipsToBounds = YES;
            [box addSubview:iv];
        }
        UIButton *del = [UIButton buttonWithType:UIButtonTypeCustom];
        del.frame = CGRectMake(28, -2, 18, 18);
        del.tag = 600 + i;
        del.backgroundColor = [UIColor colorWithRed:0.9 green:0.22 blue:0.2 alpha:1];
        del.layer.cornerRadius = 9;
        [del setTitle:@"×" forState:UIControlStateNormal];
        [del setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        del.titleLabel.font = [UIFont systemFontOfSize:12];
        [del addTarget:self action:@selector(removePending:) forControlEvents:UIControlEventTouchUpInside];
        [box addSubview:del];
        [_pre addSubview:box];
        x += 50;
    }
    _pre.hidden = (_pending.count == 0);
    _pre.contentSize = CGSizeMake(x + 8, 56);
    [self layoutBars];
}

- (void)removePending:(UIButton *)b
{
    NSInteger idx = b.tag - 600;
    if (idx >= 0 && idx < (NSInteger)_pending.count) {
        [_pending removeObjectAtIndex:idx];
        [self refreshPre];
    }
}

- (void)sendTapped
{
    [self doSend];
}

- (BOOL)textFieldShouldReturn:(UITextField *)tf
{
    [self doSend];
    return YES;
}

- (void)doSend
{
    if (_sending) return;
    NSString *text = [_input.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
    if (!text.length && !_pending.count) return;
    _sending = YES;
    NSArray *imgs = [NSArray arrayWithArray:_pending];
    NSString *user = [self chatUser];
    __block FYMessagesVC *me = self;
    [FYNetwork sendMessage:text images:imgs user:user success:^{
        me->_sending = NO;
        me->_input.text = @"";
        [me->_pending removeAllObjects];
        [me refreshPre];
        [me loadMessages];
    } failure:^(NSError *e) {
        me->_sending = NO;
        [FYToast showInView:me.view text:@"发送失败，请检查网络后重试"];
    }];
}

#pragma mark - 图片查看

- (void)openImage:(UIButton *)b
{
    NSInteger row = b.tag / 100, idx = b.tag % 100;
    if (row < 0 || row >= (NSInteger)_msgs.count) return;
    NSDictionary *m = [_msgs objectAtIndex:row];
    NSArray *imgs = [m objectForKey:@"images"];
    if (![imgs isKindOfClass:[NSArray class]] || idx < 0 || idx >= (NSInteger)imgs.count) return;
    NSString *url = FYMImageURL(FYMStr([imgs objectAtIndex:idx], @""));
    if (!_viewer) {
        _viewer = [[UIView alloc] initWithFrame:self.view.bounds];
        _viewer.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _viewer.backgroundColor = [UIColor colorWithWhite:0 alpha:0.92];
        _viewer.hidden = YES;
        UITapGestureRecognizer *tg = [[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(closeViewer)] autorelease];
        [_viewer addGestureRecognizer:tg];
        _viewerImg = [[UIImageView alloc] initWithFrame:CGRectInset(_viewer.bounds, 16, 50)];
        _viewerImg.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _viewerImg.contentMode = UIViewContentModeScaleAspectFit;
        [_viewer addSubview:_viewerImg];
        [self.view addSubview:_viewer];
    }
    _viewer.frame = self.view.bounds;
    _viewerImg.frame = CGRectInset(_viewer.bounds, 16, 50);
    _viewerImg.image = nil;
    _viewer.hidden = NO;
    [self.view bringSubviewToFront:_viewer];
    [FYNetwork loadCover:url targetSize:CGSizeMake(900, 900) completion:^(UIImage *img) {
        if (img) _viewerImg.image = img;
    }];
}

- (void)closeViewer
{
    _viewer.hidden = YES;
}

#pragma mark - 列表数据源

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s
{
    return (NSInteger)_msgs.count;
}

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip
{
    if (ip.row < 0 || ip.row >= (NSInteger)_msgs.count) return 44;
    NSDictionary *m = [_msgs objectAtIndex:ip.row];
    if (![m isKindOfClass:[NSDictionary class]]) return 44;
    return [FYMsgCell heightForMessage:m width:tv.bounds.size.width];
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *rid = @"fymsgcell";
    FYMsgCell *c = (FYMsgCell *)[tv dequeueReusableCellWithIdentifier:rid];
    if (!c) c = [[[FYMsgCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:rid] autorelease];
    NSDictionary *m = (ip.row < (NSInteger)_msgs.count) ? [_msgs objectAtIndex:ip.row] : @{};
    if (![m isKindOfClass:[NSDictionary class]]) m = @{};
    [c setMessage:m width:tv.bounds.size.width target:self action:@selector(openImage:) row:ip.row];
    return c;
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_poll invalidate]; [_poll release];
    [_tv release]; [_msgs release]; [_input release]; [_bar release]; [_imgBtn release];
    [_sendBtn release]; [_pre release]; [_pending release];
    [_viewer release]; [_viewerImg release];
    [super dealloc];
}
@end
