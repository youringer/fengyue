#import <UIKit/UIKit.h>

// fqapp 风格富文本：Markdown / LaTeX / 安全 HTML 轻量渲染（iOS6 兼容）
@interface FYRichText : NSObject

// 去掉 Markdown / LaTeX / HTML 标记，返回纯文本（用于 iOS6 精确计算行高）
+ (NSString *)plainText:(NSString *)s;

// 渲染为 NSAttributedString：支持粗体、斜体、等宽代码、标题、链接与数学符号
+ (NSAttributedString *)attributedText:(NSString *)s
                                  font:(UIFont *)font
                                 color:(UIColor *)color
                            linkColor:(UIColor *)linkColor;

@end
