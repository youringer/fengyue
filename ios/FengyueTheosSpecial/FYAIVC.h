#import <UIKit/UIKit.h>

// 枫灵Ai 内置AI页：与 ChatBox 共用同一套 Kilo 网关、共用账号、专业对话体验
@interface FYAIVC : UIViewController <UITableViewDataSource, UITableViewDelegate,
    UITextViewDelegate, UIActionSheetDelegate, UIAlertViewDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@end
