#import <UIKit/UIKit.h>

@interface FYReaderVC : UIViewController <UIGestureRecognizerDelegate, UIActionSheetDelegate, UIAlertViewDelegate>
- (id)initWithBookId:(NSString *)bid chapters:(NSArray *)chapters index:(NSInteger)idx offline:(BOOL)offline;
@end
