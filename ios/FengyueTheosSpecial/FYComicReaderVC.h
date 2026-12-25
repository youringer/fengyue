#import <UIKit/UIKit.h>

// 漫画阅读器（对齐 fqapp comic_reader_page）：纵向连续大图 + 章末无缝接下一章
@interface FYComicReaderVC : UIViewController <UIScrollViewDelegate, UIActionSheetDelegate>
- (id)initWithBookId:(NSString *)bid chapters:(NSArray *)chapters index:(NSInteger)idx;
@end
