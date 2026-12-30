#import <UIKit/UIKit.h>

// 对齐 fqapp author_page：作者信息头 + 全部作品列表
@interface FYAuthorVC : UITableViewController
- (id)initWithAuthorId:(NSString *)authorId name:(NSString *)fallbackName;
@end
