#import <UIKit/UIKit.h>

// fqapp 风格书卡片：左侧封面（网络封面，失败回退彩色首字），右侧书名/作者/进度
@interface FYBookCell : UITableViewCell
- (void)setName:(NSString *)name author:(NSString *)author index:(NSInteger)index progress:(NSString *)progress;
// coverURL 为网络封面地址（可为空），传 nil 时只用本地占位图
- (void)setName:(NSString *)name author:(NSString *)author index:(NSInteger)index progress:(NSString *)progress coverURL:(NSString *)coverURL;
@end
