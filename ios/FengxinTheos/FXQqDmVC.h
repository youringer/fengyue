#import <UIKit/UIKit.h>
#import "FXChatRoomVC.h"

@interface FXQqDmVC : NSObject <FXChatRoomDelegate>
{
    NSString *_peerQQ;
    NSString *_peerName;
}
- (id)initWithPeerQQ:(NSString *)peerQQ name:(NSString *)name;
- (FXChatRoomVC *)makeVC;
@end
