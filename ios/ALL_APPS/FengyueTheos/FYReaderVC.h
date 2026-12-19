#import <UIKit/UIKit.h>

@interface FYReaderVC : UIViewController <UIGestureRecognizerDelegate, UIActionSheetDelegate>
- (id)initWithBookId:(NSString *)bid index:(NSInteger)idx offline:(BOOL)offline singleChapter:(NSDictionary *)singleChapter;
@end
