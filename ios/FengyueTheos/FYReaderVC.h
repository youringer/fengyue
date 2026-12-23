#import <UIKit/UIKit.h>

@interface FYReaderVC : UIViewController <UIGestureRecognizerDelegate, UIActionSheetDelegate, UIAlertViewDelegate, UIScrollViewDelegate>
- (id)initWithBookId:(NSString *)bid chapters:(NSArray *)chapters index:(NSInteger)idx offline:(BOOL)offline;
@end
