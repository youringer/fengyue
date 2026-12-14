#import <UIKit/UIKit.h>

// fqapp 风格书卡片：左侧彩色封面首字，右侧书名/作者/进度
@interface FYBookCell : UITableViewCell
- (void)setName:(NSString *)name author:(NSString *)author index:(NSInteger)index progress:(NSString *)progress;
@end
