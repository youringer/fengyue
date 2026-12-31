#import <UIKit/UIKit.h>

// 全局主题工具：fqapp 配色 + 省电（墨水屏）模式
@interface FYTheme : NSObject

+ (BOOL)powerSaveEnabled;
+ (void)setPowerSave:(BOOL)on;

// 阅读偏好（持久化到 NSUserDefaults）
+ (NSInteger)fontSize;
+ (void)setFontSize:(NSInteger)s;
// 阅读字体：0=系统 1=宋体 2=楷体 3=黑体
+ (NSInteger)fontFamilyIdx;
+ (void)setFontFamilyIdx:(NSInteger)i;
+ (NSString *)fontFamilyLabel;
+ (UIFont *)readerFontOfSize:(CGFloat)s;
+ (CGFloat)lineSpacing;
+ (void)setLineSpacing:(CGFloat)s;
+ (NSUInteger)textAlignment; // 0 左对齐 1 首行缩进
+ (void)setTextAlignment:(NSUInteger)a;
+ (BOOL)nightMode;
+ (void)setNightMode:(BOOL)on;
// 阅读页背景主题：0=纸白 1=夜间 2=sepia护眼 3=绿色（对齐网页版 4 主题）
+ (NSInteger)readTheme;
+ (void)setReadTheme:(NSInteger)t;
+ (UIColor *)readBackground;
+ (UIColor *)readForeground;

// palette
+ (UIColor *)accent;        // #EF5038，省电模式返回黑
+ (UIColor *)accentStrong;  // #C73D29
+ (UIColor *)canvas;        // #F4F3EF，省电白
+ (UIColor *)surface;       // 卡片底色
+ (UIColor *)ink;           // 主文字
+ (UIColor *)inkSub;        // 次要文字
+ (UIColor *)line;          // 分隔线
+ (UIColor *)coverColorForIndex:(NSInteger)i;
+ (UIColor *)coverShadeForIndex:(NSInteger)i;
+ (UIColor *)cardShadow;
+ (UIColor *)tagBackground;
+ (UIImage *)coverImageForName:(NSString *)name index:(NSInteger)i size:(CGSize)size;
+ (UIImage *)mastheadImage;

// 转场动画时长：省电模式为 0
+ (NSTimeInterval)transitionDuration;
// 是否允许动画（省电模式关闭所有 CAAnimation）
+ (BOOL)animationsEnabled;

// 统一 fqapp 设计系统（4s 紧凑布局）
+ (CGFloat)pad;            // 统一内边距 12
+ (CGFloat)radius;         // 统一卡片圆角 12（fqapp）
+ (CGFloat)rowH;           // 统一列表行高 48（fqapp）
+ (UIFont *)fontTitle;     // 17 粗
+ (UIFont *)fontBody;      // 14
+ (UIFont *)fontSub;       // 12
+ (UIFont *)fontCaption;   // 11
+ (UIColor *)cardBorder;   // 卡片细边框

// 给 view 应用统一背景
+ (void)applyCanvasToView:(UIView *)view;

@end

// 统一风格的基础列表单元格：消除系统默认蓝字/白底/蓝色选中与自绘卡片的不协调
@interface FYBaseCell : UITableViewCell
// 全自绘文本与右箭头，彻底消除系统 textLabel / detailTextLabel / 蓝色 accessory 的原生观感
- (void)fySetTitle:(NSString *)title subtitle:(NSString *)subtitle accessory:(BOOL)arrow;
- (void)fySetTitleFont:(UIFont *)font color:(UIColor *)color;
- (void)fySetSubtitleFont:(UIFont *)font color:(UIColor *)color;
- (UILabel *)fyTitleLabel;
@end
