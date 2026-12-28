#import <UIKit/UIKit.h>

@protocol FXOnboardDelegate <NSObject>
- (void)onboardDidRegister;
@end

@interface FXOnboardVC : UITableViewController <UITextFieldDelegate>
{
    UITextField *_userF;
    UITextField *_pwF;
    UITextField *_qqF;
    id<FXOnboardDelegate> _delegate;
}
- (id)initWithDelegate:(id<FXOnboardDelegate>)delegate;
@end
