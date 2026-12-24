#import "CBTheme.h"

@implementation CBTheme
+ (UIColor *)blue { return [UIColor colorWithRed:0.302 green:0.420 blue:0.996 alpha:1]; }
+ (UIColor *)blueDark { return [UIColor colorWithRed:0.220 green:0.320 blue:0.860 alpha:1]; }
+ (UIColor *)bg { return [UIColor colorWithRed:0.969 green:0.973 blue:0.980 alpha:1]; }
+ (UIColor *)card { return [UIColor whiteColor]; }
+ (UIColor *)ink { return [UIColor colorWithRed:0.125 green:0.145 blue:0.185 alpha:1]; }
+ (UIColor *)inkSub { return [UIColor colorWithRed:0.470 green:0.510 blue:0.580 alpha:1]; }
+ (UIColor *)line { return [UIColor colorWithRed:0.890 green:0.905 blue:0.930 alpha:1]; }
+ (UIFont *)fontTitle { return [UIFont boldSystemFontOfSize:17]; }
+ (UIFont *)fontBody { return [UIFont systemFontOfSize:15]; }
+ (UIFont *)fontSub { return [UIFont systemFontOfSize:12]; }
+ (CGFloat)pad { return 12; }
+ (CGFloat)radius { return 16; }
@end
