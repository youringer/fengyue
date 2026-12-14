#import "FYTheme.h"

static NSString *kPowerSaveKey = @"fy_power_save_v1";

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
        // 省电模式：封面纯白底黑框，避免大面积彩色（OLED/墨水屏省电）
        return (i % 2 == 0) ? [UIColor whiteColor] : [UIColor colorWithWhite:0.94 alpha:1];
    }
    NSArray *cols = [NSArray arrayWithObjects:
        [UIColor colorWithRed:0xD9/255.0 green:0x41/255.0 blue:0x2A/255.0 alpha:1],
        [UIColor colorWithRed:0xEF/255.0 green:0x50/255.0 blue:0x38/255.0 alpha:1],
        [UIColor colorWithRed:0x8a/255.0 green:0x9a/255.0 blue:0x6a/255.0 alpha:1],
        [UIColor colorWithRed:0x7a/255.0 green:0x8f/255.0 blue:0xa8/255.0 alpha:1],
        [UIColor colorWithRed:0xa8/255.0 green:0x82/255.0 blue:0x9a/255.0 alpha:1],
        [UIColor colorWithRed:0xa8/255.0 green:0x94/255.0 blue:0x5a/255.0 alpha:1], nil];
    return [cols objectAtIndex:i % cols.count];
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
