#import <UIKit/UIKit.h>

// 消息中心（对齐网页版 /messages）：文字 + 多张图片，4 秒轮询，无需登录
@interface FYMessagesVC : UIViewController <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate, UIActionSheetDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@end
