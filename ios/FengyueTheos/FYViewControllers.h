#import <UIKit/UIKit.h>
#import "FYGridCell.h"

@protocol FYGridCellDelegate;
// 隐藏不属于 owner 的固定头（书城搜索头/分类条/书架头/继续阅读条），防止双层顶栏
void FYHideFixedHeadsNotOwnedBy(UINavigationController *nc, UIViewController *owner);

@interface FYBookStoreVC : UITableViewController <FYGridCellDelegate, UIActionSheetDelegate>
@end

@interface FYSearchVC : UITableViewController <UITextFieldDelegate, UIActionSheetDelegate>
@end

@interface FYShelfVC : UITableViewController
@end

@interface FYProfileVC : UITableViewController <UIActionSheetDelegate, UIAlertViewDelegate>
@end

// 书籍详情/目录（增强：简介/评分/标签/评论/相关推荐/听书/缓存）
@interface FYBookDetailVC : UITableViewController <UIActionSheetDelegate, UIAlertViewDelegate>
- (id)initWithBookId:(NSString *)bid name:(NSString *)name;
- (id)initWithBookId:(NSString *)bid name:(NSString *)name info:(NSDictionary *)info;
@end

// 账号登录/注册（我的页用 AlertView 弹窗触发，无需单独 VC）
// 阅读历史
@interface FYHistoryVC : UITableViewController
@end

// 书评列表
@interface FYCommentsVC : UITableViewController
- (id)initWithBookId:(NSString *)bid name:(NSString *)name;
@end

// 听书音色选择
@interface FYToneVC : UITableViewController
- (id)initWithBookId:(NSString *)bid chapter:(NSString *)iid;
@end

// 排行榜
@interface FYRanksVC : UITableViewController
@end

// 阅读统计 / 离线缓存管理 / 分类页（声明见各自头文件）
#import "FYStatsVC.h"
#import "FYOfflineBooksVC.h"
#import "FYCategoryVC.h"
