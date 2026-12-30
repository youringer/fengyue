#import <UIKit/UIKit.h>

// fqapp 风格多列网格书卡：手机两列、iPad 三列，每本 = 竖版封面 + 书名 + 评分。
// 复用 FYNetwork 封面缓存，主线程异步加载，失败回退本地占位图。
@class FYGridCell;

@protocol FYGridCellDelegate <NSObject>
// slotIndex: 0=左, 1=右（VC 自己换算成全局书籍索引）
- (void)gridCell:(FYGridCell *)cell didTapSlot:(NSInteger)slotIndex;
@optional
// 长按二级菜单：加入书架 / 缓存 / 听书 / 分享
- (void)gridCell:(FYGridCell *)cell didLongPressSlot:(NSInteger)slotIndex;
@end

@interface FYGridCell : UITableViewCell
@property (nonatomic, assign) id<FYGridCellDelegate> delegate;
// left/right 传 book dict（含 book_name/score/thumb_url 等），可传 nil 表示空位
- (void)setLeft:(NSDictionary *)left right:(NSDictionary *)right;
// iPad 宽屏三列：books 依次填槽，slotIndex 与数组下标一致
- (void)setBooks:(NSArray *)books;
@end
