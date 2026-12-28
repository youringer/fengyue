#import <UIKit/UIKit.h>

@protocol FXOnboardDelegate <NSObject>
- (void)onboardDidRegister;
@end

@interface FXOnboardVC : UITableViewController <UITextFieldDelegate>
{
    UITextField *_qqF;
    UITextField *_nickF;
    UITextField *_botF;
    UITextField *_groupF;
    id<FXOnboardDelegate> _delegate;
}
- (id)initWithDelegate:(id<FXOnboardDelegate>)delegate;
@end
