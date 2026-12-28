#import <UIKit/UIKit.h>
#import "FXChatRoomVC.h"

@interface FXAppGroupVC : NSObject <FXChatRoomDelegate>
{
    NSString *_code;
    NSString *_name;
}
- (id)initWithCode:(NSString *)code name:(NSString *)name;
- (FXChatRoomVC *)makeVC;
@end
