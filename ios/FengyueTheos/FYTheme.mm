#import "FYTheme.h"

static NSString *kPowerSaveKey = @"fy_power_save_v1";
static NSString *kFontSizeKey = @"fy_font_v1";
static NSString *kLineKey = @"fy_line_v1";
static NSString *kAlignKey = @"fy_align_v1";
static NSString *kNightKey = @"fy_night_v1";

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

+ (NSInteger)fontSize { return [[NSUserDefaults standardUserDefaults] integerForKey:kFontSizeKey] ?: 18; }
+ (void)setFontSize:(NSInteger)s { [[NSUserDefaults standardUserDefaults] setInteger:MAX(12, MIN(40,s)) forKey:kFontSizeKey]; [[NSUserDefaults standardUserDefaults] synchronize]; }
+ (CGFloat)lineSpacing { return [[NSUserDefaults standardUserDefaults] floatForKey:kLineKey] ?: 1.7; }
+ (void)setLineSpacing:(CGFloat)s { [[NSUserDefaults standardUserDefaults] setFloat:MAX(1.2, MIN(3.0,s)) forKey:kLineKey]; [[NSUserDefaults standardUserDefaults] synchronize]; }
+ (NSUInteger)textAlignment { return [[NSUserDefaults standardUserDefaults] integerForKey:kAlignKey] ?: 1; }
+ (void)setTextAlignment:(NSUInteger)a { [[NSUserDefaults standardUserDefaults] setInteger:a forKey:kAlignKey]; [[NSUserDefaults standardUserDefaults] synchronize]; }
+ (BOOL)nightMode { return [[NSUserDefaults standardUserDefaults] boolForKey:kNightKey]; }
+ (void)setNightMode:(BOOL)on { [[NSUserDefaults standardUserDefaults] setBool:on forKey:kNightKey]; [[NSUserDefaults standardUserDefaults] synchronize]; }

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
    return [UIColor colorWithRed:0xF4/255.0 green:0xF3/255.0 blue:0xEF/255.0 alpha:1];
}

+ (UIColor *)surface
{
    if ([self powerSaveEnabled]) return [UIColor whiteColor];
    return [UIColor whiteColor];
}

+ (UIColor *)ink
{
    if ([self powerSaveEnabled]) return [UIColor blackColor];
    return [UIColor colorWithRed:0x24/255.0 green:0x22/255.0 blue:0x1F/255.0 alpha:1];
}

+ (UIColor *)inkSub
{
    if ([self powerSaveEnabled]) return [UIColor colorWithWhite:0.35 alpha:1];
    return [UIColor colorWithRed:0x55/255.0 green:0x4E/255.0 blue:0x47/255.0 alpha:1];
}

+ (UIColor *)line
{
    if ([self powerSaveEnabled]) return [UIColor colorWithWhite:0.85 alpha:1];
    return [UIColor colorWithRed:0xE5/255.0 green:0xE2/255.0 blue:0xDC/255.0 alpha:1];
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

// 绘制渐变封面图（书名字 + 底部装饰线，省电模式黑白）
+ (UIImage *)coverImageForName:(NSString *)name index:(NSInteger)i size:(CGSize)size
{
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    UIColor *top = [self coverColorForIndex:i];
    UIColor *bottom = [self coverShadeForIndex:i];
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGFloat locs[2] = {0.0, 1.0};
    CGFloat comps[8] = {
        CGColorGetComponents([top CGColor])[0], CGColorGetComponents([top CGColor])[1], CGColorGetComponents([top CGColor])[2], 1,
        CGColorGetComponents([bottom CGColor])[0], CGColorGetComponents([bottom CGColor])[1], CGColorGetComponents([bottom CGColor])[2], 1
    };
    CGGradientRef grad = CGGradientCreateWithColorComponents(cs, comps, locs, 2);
    CGContextDrawLinearGradient(ctx, grad, CGPointMake(0, 0), CGPointMake(0, size.height), 0);
    CGGradientRelease(grad); CGColorSpaceRelease(cs);
    if ([self powerSaveEnabled]) {
        [[UIColor blackColor] setStroke];
        CGContextSetLineWidth(ctx, 1.5);
        CGContextStrokeRect(ctx, CGRectMake(1, 1, size.width - 2, size.height - 2));
    }
    // 书首字：半透明白底圆
    NSString *first = name.length ? [name substringToIndex:1] : @"书";
    [[UIColor colorWithWhite:1 alpha:0.18] setFill];
    CGContextFillEllipseInRect(ctx, CGRectMake(size.width/2 - 18, size.height/2 - 26, 36, 36));
    [[UIColor whiteColor] setFill];
    [first drawInRect:CGRectMake(0, size.height/2 - 24, size.width, 32)
             withFont:[UIFont boldSystemFontOfSize:22] lineBreakMode:NSLineBreakByClipping alignment:NSTextAlignmentCenter];
    // 底部装饰线
    [[UIColor colorWithWhite:1 alpha:0.5] setFill];
    CGContextFillRect(ctx, CGRectMake(10, size.height - 14, size.width - 20, 1));
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

// 书城顶部 Masthead 渐变背景
+ (UIImage *)mastheadImage
{
    CGRect r = CGRectMake(0, 0, 320, 96);
    UIGraphicsBeginImageContextWithOptions(r.size, NO, 0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if ([self powerSaveEnabled]) {
        [[UIColor whiteColor] setFill]; CGContextFillRect(ctx, r);
        [[UIColor blackColor] setFill]; CGContextFillRect(ctx, CGRectMake(0, 95, 320, 1));
    } else {
        UIColor *a = [UIColor colorWithRed:0xEF/255.0 green:0x50/255.0 blue:0x38/255.0 alpha:1];
        UIColor *b = [UIColor colorWithRed:0xD9/255.0 green:0x41/255.0 blue:0x2A/255.0 alpha:1];
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGFloat locs[2] = {0, 1};
        CGFloat comps[8] = {
            CGColorGetComponents([a CGColor])[0], CGColorGetComponents([a CGColor])[1], CGColorGetComponents([a CGColor])[2], 1,
            CGColorGetComponents([b CGColor])[0], CGColorGetComponents([b CGColor])[1], CGColorGetComponents([b CGColor])[2], 1};
        CGGradientRef g = CGGradientCreateWithColorComponents(cs, comps, locs, 2);
        CGContextDrawLinearGradient(ctx, g, CGPointMake(0, 0), CGPointMake(320, 96), 0);
        CGGradientRelease(g); CGColorSpaceRelease(cs);
    }
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

+ (NSTimeInterval)transitionDuration
{
    return [self powerSaveEnabled] ? 0.0 : 0.25;
}

+ (BOOL)animationsEnabled
{
    return ![self powerSaveEnabled];
}

+ (void)applyCanvasToView:(UIView *)view
{
    view.backgroundColor = [self canvas];
}

@end
