#import <UIKit/UIKit.h>

@interface QQChatVC : UIViewController <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate>

@property (nonatomic, copy) NSString *targetId;
@property (nonatomic, copy) NSString *targetName;
@property (nonatomic, assign) BOOL isGroup;

@end
