#import "FYTheme.h"

static NSString *kPowerSaveKey = @"fy_power_save_v1";
static NSString *kFontSizeKey = @"fy_font_v1";
static NSString *kLineKey = @"fy_line_v1";
static NSString *kAlignKey = @"fy_align_v1";
static NSString *kNightKey = @"fy_night_v1";
static NSString *kReadThemeKey = @"fy_read_theme_v1";

@implementation FYTheme

+ (BOOL)powerSaveEnabled
{
    return [[NSUserDefaults standardUserDefaults] boolForKey:kPowerSaveKey];
}

+ (void)setPowerSave:(BOOL)on
{
    [[NSUserDefaults standardUserDefaults] setBool:on forKey:kPowerSaveKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

+ (NSInteger)defaultFontSize
{
    CGFloat w = [UIScreen mainScreen].bounds.size.width;
    NSInteger s = (NSInteger)floor(w / 16.0 + 0.5);   // 320→20、375→23、414→26（对齐掌阅 iReader 更饱满的默认字号）
    return MAX(17, MIN(26, s));
}
+ (NSInteger)fontSize
{
    NSInteger v = [[NSUserDefaults standardUserDefaults] integerForKey:kFontSizeKey];
    if (v <= 0) return [self defaultFontSize];
    // 仅做上下限裁剪，不再把 >26 的值重置为 22（旧逻辑导致 A+ 到 27 后突然跳回 22，看起来像设置无效）
    return MAX(13, MIN(30, v));
}
+ (void)setFontSize:(NSInteger)s { [[NSUserDefaults standardUserDefaults] setInteger:MAX(13, MIN(30,s)) forKey:kFontSizeKey]; [[NSUserDefaults standardUserDefaults] synchronize]; }
+ (NSInteger)fontFamilyIdx
{
    NSInteger v = [[NSUserDefaults standardUserDefaults] integerForKey:@"fy_font_family_v1"];
    return MAX(0, MIN(3, v));
}
+ (void)setFontFamilyIdx:(NSInteger)i
{
    [[NSUserDefaults standardUserDefaults] setInteger:MAX(0, MIN(3, i)) forKey:@"fy_font_family_v1"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}
+ (NSString *)fontFamilyLabel
{
    NSArray *names = [NSArray arrayWithObjects:@"系统", @"宋体", @"楷体", @"黑体", nil];
    return [names objectAtIndex:MIN(3, MAX(0, [self fontFamilyIdx]))];
}
+ (UIFont *)readerFontOfSize:(CGFloat)s
{
    NSInteger idx = [self fontFamilyIdx];
    if (idx == 0) return [UIFont systemFontOfSize:s];
    NSArray *cands = nil;
    if (idx == 1) cands = [NSArray arrayWithObjects:@"STSongti-SC-Regular", @"Songti SC", @"STSong", nil];
    else if (idx == 2) cands = [NSArray arrayWithObjects:@"STKaitiSC-Regular", @"Kaiti SC", @"STKaiti", nil];
    else cands = [NSArray arrayWithObjects:@"STHeitiSC-Medium", @"Heiti SC", @"STHeitiSC-Light", nil];
    for (NSString *n in cands) {
        UIFont *f = [UIFont fontWithName:n size:s];
        if (f && f.fontName && ![f.fontName isEqualToString:@".SFUI-Regular"]) return f;
    }
    if (idx == 3) return [UIFont boldSystemFontOfSize:s];
    return [UIFont systemFontOfSize:s];
}
+ (CGFloat)lineSpacing { return [[NSUserDefaults standardUserDefaults] floatForKey:kLineKey] ?: 1.55; }
+ (void)setLineSpacing:(CGFloat)s { [[NSUserDefaults standardUserDefaults] setFloat:MAX(1.2, MIN(3.0,s)) forKey:kLineKey]; [[NSUserDefaults standardUserDefaults] synchronize]; }
+ (NSUInteger)textAlignment { return [[NSUserDefaults standardUserDefaults] integerForKey:kAlignKey] ?: 1; }
+ (void)setTextAlignment:(NSUInteger)a { [[NSUserDefaults standardUserDefaults] setInteger:a forKey:kAlignKey]; [[NSUserDefaults standardUserDefaults] synchronize]; }
+ (BOOL)nightMode { return [[NSUserDefaults standardUserDefaults] boolForKey:kNightKey]; }
+ (void)setNightMode:(BOOL)on { [[NSUserDefaults standardUserDefaults] setBool:on forKey:kNightKey]; [[NSUserDefaults standardUserDefaults] synchronize]; }

// 阅读页 4 主题（对齐网页版 normal/night/sepia/green）
+ (NSInteger)readTheme
{
    NSInteger t = [[NSUserDefaults standardUserDefaults] integerForKey:kReadThemeKey];
    return MAX(0, MIN(3, t));
}
+ (void)setReadTheme:(NSInteger)t
{
    [[NSUserDefaults standardUserDefaults] setInteger:MAX(0, MIN(3, t)) forKey:kReadThemeKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}
+ (UIColor *)readBackground
{
    if ([self powerSaveEnabled]) return [UIColor whiteColor];
    switch ([self readTheme]) {
        case 1: return [UIColor colorWithRed:0x17/255.0 green:0x17/255.0 blue:0x17/255.0 alpha:1];  // 夜间(fqapp)
        case 2: return [UIColor colorWithRed:0xF3/255.0 green:0xE4/255.0 blue:0xC2/255.0 alpha:1];  // 羊皮纸(fqapp)
        case 3: return [UIColor colorWithRed:0xE8/255.0 green:0xF1/255.0 blue:0xDF/255.0 alpha:1];  // 护眼绿(fqapp)
        default: return [UIColor colorWithRed:0xF4/255.0 green:0xF3/255.0 blue:0xEF/255.0 alpha:1]; // 纸白(对齐fqapp)
    }
}
+ (UIColor *)readForeground
{
    if ([self powerSaveEnabled]) return [UIColor blackColor];
    switch ([self readTheme]) {
        case 1: return [UIColor colorWithRed:0xD2/255.0 green:0xD2/255.0 blue:0xD2/255.0 alpha:1];  // 夜间(fqapp)
        case 2: return [UIColor colorWithRed:0.32 green:0.26 blue:0.18 alpha:1];  // sepia
        case 3: return [UIColor colorWithRed:0.15 green:0.28 blue:0.15 alpha:1];  // 绿色
        default: return [UIColor colorWithRed:0x2B/255.0 green:0x2A/255.0 blue:0x27/255.0 alpha:1]; // 纸白(fqapp)
    }
}

+ (UIColor *)accent
{
    if ([self powerSaveEnabled]) return [UIColor blackColor];
    return [UIColor colorWithRed:0xEF/255.0 green:0x50/255.0 blue:0x38/255.0 alpha:1];
}

+ (UIColor *)accentStrong
{
    if ([self powerSaveEnabled]) return [UIColor blackColor];
    return [UIColor colorWithRed:0xC7/255.0 green:0x3D/255.0 blue:0x29/255.0 alpha:1];
}

+ (UIColor *)canvas
{
    if ([self powerSaveEnabled]) return [UIColor whiteColor];
    // 纸质书米白，更护眼、更有阅读APP质感
    return [UIColor colorWithRed:0xF4/255.0 green:0xF3/255.0 blue:0xEF/255.0 alpha:1];
}

+ (UIColor *)surface
{
    if ([self powerSaveEnabled]) return [UIColor whiteColor];
    // 卡片底色略带暖色，区别于纯白背景
    return [UIColor colorWithRed:0xFF/255.0 green:0xFF/255.0 blue:0xFE/255.0 alpha:1];
}

+ (UIColor *)ink
{
    if ([self powerSaveEnabled]) return [UIColor blackColor];
    return [UIColor colorWithRed:0x2B/255.0 green:0x2A/255.0 blue:0x27/255.0 alpha:1];
}

+ (UIColor *)inkSub
{
    if ([self powerSaveEnabled]) return [UIColor colorWithWhite:0.35 alpha:1];
    return [UIColor colorWithRed:0x75/255.0 green:0x70/255.0 blue:0x6A/255.0 alpha:1];
}

+ (UIColor *)line
{
    if ([self powerSaveEnabled]) return [UIColor colorWithWhite:0.85 alpha:1];
    return [UIColor colorWithRed:0xE8/255.0 green:0xE4/255.0 blue:0xDE/255.0 alpha:1];
}

+ (UIColor *)coverColorForIndex:(NSInteger)i
{
    if ([self powerSaveEnabled]) {
        return (i % 2 == 0) ? [UIColor whiteColor] : [UIColor colorWithWhite:0.94 alpha:1];
    }
    // fqapp 风格封面色板：更饱和的渐变基底
    NSArray *cols = [NSArray arrayWithObjects:
        [UIColor colorWithRed:0xE8/255.0 green:0x4C/255.0 blue:0x34/255.0 alpha:1],
        [UIColor colorWithRed:0x3E/255.0 green:0x6A/255.0 blue:0x72/255.0 alpha:1],
        [UIColor colorWithRed:0x8A/255.0 green:0x6A/255.0 blue:0x52/255.0 alpha:1],
        [UIColor colorWithRed:0x6B/255.0 green:0x7A/255.0 blue:0x9A/255.0 alpha:1],
        [UIColor colorWithRed:0xA0/255.0 green:0x6A/255.0 blue:0x8A/255.0 alpha:1],
        [UIColor colorWithRed:0xA0/255.0 green:0x8A/255.0 blue:0x4A/255.0 alpha:1],
        [UIColor colorWithRed:0x4A/255.0 green:0x7A/255.0 blue:0x6A/255.0 alpha:1],
        [UIColor colorWithRed:0x7A/255.0 green:0x5A/255.0 blue:0x8A/255.0 alpha:1], nil];
    return [cols objectAtIndex:i % cols.count];
}

// 封面渐变：返回底部深色（做竖向渐变）
+ (UIColor *)coverShadeForIndex:(NSInteger)i
{
    if ([self powerSaveEnabled]) return [UIColor colorWithWhite:0.9 alpha:1];
    NSArray *cols = [NSArray arrayWithObjects:
        [UIColor colorWithRed:0xB8/255.0 green:0x30/255.0 blue:0x20/255.0 alpha:1],
        [UIColor colorWithRed:0x28/255.0 green:0x4A/255.0 blue:0x52/255.0 alpha:1],
        [UIColor colorWithRed:0x6A/255.0 green:0x4C/255.0 blue:0x38/255.0 alpha:1],
        [UIColor colorWithRed:0x48/255.0 green:0x56/255.0 blue:0x76/255.0 alpha:1],
        [UIColor colorWithRed:0x78/255.0 green:0x48/255.0 blue:0x68/255.0 alpha:1],
        [UIColor colorWithRed:0x78/255.0 green:0x68/255.0 blue:0x30/255.0 alpha:1],
        [UIColor colorWithRed:0x30/255.0 green:0x5A/255.0 blue:0x4C/255.0 alpha:1],
        [UIColor colorWithRed:0x5A/255.0 green:0x3C/255.0 blue:0x6A/255.0 alpha:1], nil];
    return [cols objectAtIndex:i % cols.count];
}

// 卡片阴影/分割底色
+ (UIColor *)cardShadow
{
    if ([self powerSaveEnabled]) return [UIColor colorWithWhite:0.9 alpha:1];
    return [UIColor colorWithRed:0.89 green:0.85 blue:0.82 alpha:1];
}

// 胶囊标签底色（评分/在读）
+ (UIColor *)tagBackground
{
    if ([self powerSaveEnabled]) return [UIColor colorWithWhite:0.95 alpha:1];
    return [UIColor colorWithRed:0.99 green:0.96 blue:0.94 alpha:1];
}

// 绘制封面图（纯色 + 书首字，省电模式黑白）——用 v0.2.1 已真机验证的简单绘制，
// 去掉 CGGradient/CGColorGetComponents 等较重调用，规避 iOS 6 上的兼容风险
+ (UIImage *)coverImageForName:(NSString *)name index:(NSInteger)i size:(CGSize)size
{
    UIGraphicsBeginImageContext(size);
    UIColor *c = [self coverColorForIndex:i];
    [c setFill];
    UIRectFill(CGRectMake(0, 0, size.width, size.height));
    if ([self powerSaveEnabled]) {
        [[UIColor blackColor] setStroke];
        CGContextRef ctx = UIGraphicsGetCurrentContext();
        CGContextSetLineWidth(ctx, 1.5);
        CGContextStrokeRect(ctx, CGRectMake(1, 1, size.width - 2, size.height - 2));
        [[UIColor blackColor] setFill];
    } else {
        [[UIColor whiteColor] setFill];
    }
    // 类型加固：name 若非 NSString（如 NSNull）一律回退，避免 length 触发 unrecognized selector
    NSString *safeName = [name isKindOfClass:[NSString class]] ? name : nil;
    NSString *first = (safeName.length) ? [safeName substringToIndex:1] : @"书";
    [first drawInRect:CGRectMake(0, size.height/2 - 18, size.width, 32)
             withFont:[UIFont boldSystemFontOfSize:24] lineBreakMode:NSLineBreakByClipping alignment:NSTextAlignmentCenter];
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

// 书城顶部 Masthead 背景（纯色 + 分隔线，v0.2.1 已验证的简单绘制）
+ (UIImage *)mastheadImage
{
    CGFloat w = [[UIScreen mainScreen] bounds].size.width;
    CGRect r = CGRectMake(0, 0, w, 96);
    UIGraphicsBeginImageContext(r.size);
    if ([self powerSaveEnabled]) {
        [[UIColor whiteColor] setFill]; UIRectFill(r);
        [[UIColor blackColor] setFill]; UIRectFill(CGRectMake(0, 95, w, 1));
    } else {
        [[self accent] setFill]; UIRectFill(r);
    }
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

+ (NSTimeInterval)transitionDuration
{
    // 打开页面转场与切 Tab 过渡动画（用户反馈「动画全没了」）
    return 0.24;
}

+ (BOOL)animationsEnabled
{
    return YES;
}

+ (void)applyCanvasToView:(UIView *)view
{
    view.backgroundColor = [self canvas];
}

+ (CGFloat)pad { return 12; }
+ (CGFloat)radius { return 12; }
+ (CGFloat)rowH { return 48; }
+ (UIFont *)fontTitle { return [UIFont boldSystemFontOfSize:17]; }
+ (UIFont *)fontBody { return [UIFont systemFontOfSize:14]; }
+ (UIFont *)fontSub { return [UIFont systemFontOfSize:12]; }
+ (UIFont *)fontCaption { return [UIFont systemFontOfSize:11]; }
+ (UIColor *)cardBorder { return [self line]; }


@end

#pragma mark - FYBaseCell

@interface FYChevronView : UIView
{
    BOOL _check;
}
- (void)setCheck:(BOOL)check;
@end
@implementation FYChevronView
- (void)setCheck:(BOOL)check { _check = check; [self setNeedsDisplay]; }
- (void)drawRect:(CGRect)r
{
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGContextSetLineWidth(c, 1.8);
    CGContextSetLineCap(c, kCGLineCapRound);
    CGContextSetLineJoin(c, kCGLineJoinRound);
    CGContextSetStrokeColorWithColor(c, [_check ? [FYTheme accent] : [FYTheme inkSub] CGColor]);
    if (_check) {
        CGContextMoveToPoint(c, 3, 8);
        CGContextAddLineToPoint(c, 6.5, 11.5);
        CGContextAddLineToPoint(c, 12, 4);
        CGContextStrokePath(c);
    } else {
        CGContextMoveToPoint(c, 4, 3);
        CGContextAddLineToPoint(c, 9, 8);
        CGContextAddLineToPoint(c, 4, 13);
        CGContextStrokePath(c);
    }
}
@end

@implementation FYBaseCell
{
    UILabel *_fyTitle;
    UILabel *_fySub;
    FYChevronView *_fyArrow;
    NSString *_fySubtitle;
    UIFont *_fyTitleFont;
    UIColor *_fyTitleColor;
    UIFont *_fySubFont;
    UIColor *_fySubColor;
    UITableViewCellAccessoryType _fyAcc;
    UIFont *_sysTitleFont;
   UIColor *_sysTitleColor;
}
- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier
{
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        // 记录系统默认字体/颜色，用来区分「老代码显式改了 textLabel.font/color」和「没改」
        _sysTitleFont = [self.textLabel.font retain];
        _sysTitleColor = [self.textLabel.textColor retain];
        _fyTitleFont = [[FYTheme fontBody] retain];       // 默认 14pt，不再继承系统 18pt
        _fyTitleColor = [[FYTheme ink] retain];
        _fySubFont = [[FYTheme fontSub] retain];
        _fySubColor = [[FYTheme inkSub] retain];
        _fyAcc = UITableViewCellAccessoryNone;
        [super setAccessoryType:UITableViewCellAccessoryNone];   // 系统箭头一律不用，只画自绘箭头
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = [FYTheme canvas];
        self.contentView.backgroundColor = [UIColor clearColor];
        self.textLabel.hidden = YES;
        self.detailTextLabel.hidden = YES;

        _fyTitle = [[UILabel alloc] initWithFrame:CGRectZero];
        _fyTitle.backgroundColor = [UIColor clearColor];
        _fyTitle.font = _fyTitleFont;
        _fyTitle.textColor = _fyTitleColor;
        _fyTitle.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:_fyTitle];

        _fySub = [[UILabel alloc] initWithFrame:CGRectZero];
        _fySub.backgroundColor = [UIColor clearColor];
        _fySub.font = _fySubFont;
        _fySub.textColor = _fySubColor;
        _fySub.lineBreakMode = NSLineBreakByTruncatingTail;
        _fySub.numberOfLines = 1;
        [self.contentView addSubview:_fySub];

        _fyArrow = [[FYChevronView alloc] initWithFrame:CGRectZero];
        _fyArrow.backgroundColor = [UIColor clearColor];
        _fyArrow.hidden = YES;
        [self.contentView addSubview:_fyArrow];

        UIView *line = [[[UIView alloc] initWithFrame:CGRectZero] autorelease];
        line.tag = 8896;
        line.backgroundColor = [FYTheme line];
        [self.contentView addSubview:line];
    }
    return self;
}
- (UILabel *)fyTitleLabel { return _fyTitle; }
- (void)fySetTitle:(NSString *)title subtitle:(NSString *)subtitle accessory:(BOOL)arrow
{
    self.textLabel.text = title ?: @"";
    [_fySubtitle release];
    _fySubtitle = [subtitle copy];
    if (self.detailTextLabel) self.detailTextLabel.text = subtitle;
    _fyAcc = arrow ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    [super setAccessoryType:UITableViewCellAccessoryNone];   // 关键：不交给系统画箭头，否则与自绘箭头叠成「»」
    [self setNeedsLayout];
}
// 拦截老代码直接设置 accessoryType 的写法：统一转成自绘箭头/勾选，系统箭头恒为 None
- (void)setAccessoryType:(UITableViewCellAccessoryType)t
{
    _fyAcc = t;
    [super setAccessoryType:UITableViewCellAccessoryNone];
    [self setNeedsLayout];
}
- (UITableViewCellAccessoryType)accessoryType { return _fyAcc; }
- (void)fySetTitleFont:(UIFont *)font color:(UIColor *)color
{
    UIFont *f = font ?: [FYTheme fontBody];
    UIColor *c = color ?: [FYTheme ink];
    [_fyTitleFont release]; _fyTitleFont = [f retain];
    [_fyTitleColor release]; _fyTitleColor = [c retain];
    _fyTitle.font = f; _fyTitle.textColor = c;
    self.textLabel.font = f; self.textLabel.textColor = c;
}
- (void)fySetSubtitleFont:(UIFont *)font color:(UIColor *)color
{
    UIFont *f = font ?: [FYTheme fontSub];
    UIColor *c = color ?: [FYTheme inkSub];
    [_fySubFont release]; _fySubFont = [f retain];
    [_fySubColor release]; _fySubColor = [c retain];
    _fySub.font = f; _fySub.textColor = c;
    self.detailTextLabel.font = f; self.detailTextLabel.textColor = c;
}
- (void)layoutSubviews
{
    [super layoutSubviews];
    self.contentView.backgroundColor = [UIColor clearColor];
    // 1) 同步老代码直接写在系统 label 上的文本 / 字体 / 颜色
    _fyTitle.text = self.textLabel.text ?: @"";
    UIFont *tf = self.textLabel.font;
    if (tf && _sysTitleFont && ![tf isEqual:_sysTitleFont]) {
        [_fyTitleFont release]; _fyTitleFont = [tf retain];
    }
    UIColor *tc = self.textLabel.textColor;
    if (tc && _sysTitleColor && ![tc isEqual:_sysTitleColor]) {
        [_fyTitleColor release]; _fyTitleColor = [tc retain];
    }
    NSString *sub = _fySubtitle;
    if (!sub.length) sub = self.detailTextLabel.text;
    _fySub.text = sub ?: @"";
    _fyTitle.font = _fyTitleFont;
    _fyTitle.textColor = _fyTitleColor;
    _fySub.font = _fySubFont;
    _fySub.textColor = _fySubColor;
    if (self.textLabel.numberOfLines != 1) _fyTitle.numberOfLines = self.textLabel.numberOfLines;
    self.textLabel.hidden = YES;
    self.detailTextLabel.hidden = YES;

    BOOL hasArrow = (_fyAcc != UITableViewCellAccessoryNone);
    _fyArrow.hidden = !hasArrow;
    [_fyArrow setCheck:(_fyAcc == UITableViewCellAccessoryCheckmark)];

    CGFloat w = self.contentView.bounds.size.width;
    CGFloat h = self.contentView.bounds.size.height;
    BOOL hasSub = (_fySub.text.length > 0) && (_fyTitle.numberOfLines == 1);
    CGFloat right = hasArrow ? 28 : 12;
    if (hasSub) {
        _fyTitle.frame = CGRectMake(12, 7, w - right - 12, 20);
        _fySub.frame = CGRectMake(12, 27, w - right - 12, 16);
    } else if (_fyTitle.numberOfLines != 1) {
        _fyTitle.frame = CGRectMake(12, 6, w - right - 12, h - 12);
    } else {
        _fyTitle.frame = CGRectMake(12, 0, w - right - 12, h);
        if (_fySub.text.length && _fyTitle.numberOfLines == 1) _fySub.frame = CGRectZero;
    }
    _fyArrow.frame = CGRectMake(w - 22, (h - 16) / 2, 13, 16);
    UIView *line = [self.contentView viewWithTag:8896];
    if (line) line.frame = CGRectMake(12, h - 1, w - 24, 1);
}
- (void)setSelected:(BOOL)selected animated:(BOOL)animated
{
    // 不显示系统蓝色选中态
}
- (void)dealloc
{
    [_fyTitle release]; [_fySub release]; [_fyArrow release];
    [_fySubtitle release]; [_fyTitleFont release]; [_fyTitleColor release];
    [_fySubFont release]; [_fySubColor release];
    [_sysTitleFont release]; [_sysTitleColor release];
    [super dealloc];
}
@end
