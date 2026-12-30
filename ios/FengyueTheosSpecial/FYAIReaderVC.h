#import <UIKit/UIKit.h>

// 对齐 fqapp ai_reading：使用内置 Kilo 网关密钥的 AI 阅读面板与设置页
@interface FYAIReaderVC : UIViewController
- (id)initWithBookId:(NSString *)bid chapterTitle:(NSString *)title content:(NSString *)content;
@end

@interface FYAISettingsVC : UITableViewController
@end
