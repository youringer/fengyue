#import <UIKit/UIKit.h>

@interface FYReaderVC : UIViewController <UIGestureRecognizerDelegate, UIActionSheetDelegate, UIAlertViewDelegate, UITextViewDelegate, UIPageViewControllerDataSource, UIPageViewControllerDelegate>
- (id)initWithBookId:(NSString *)bid chapters:(NSArray *)chapters index:(NSInteger)idx offline:(BOOL)offline;
- (id)initWithBookId:(NSString *)bid chapters:(NSArray *)chapters index:(NSInteger)idx offline:(BOOL)offline forceIndex:(BOOL)force;
- (void)updateChapters:(NSArray *)chapters index:(NSInteger)idx;
@end
