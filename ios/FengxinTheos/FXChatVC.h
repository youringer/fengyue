#import <UIKit/UIKit.h>

@interface FXChatVC : UIViewController <UITableViewDataSource, UITableViewDelegate, UITextViewDelegate>
- (id)initWithPeerQQ:(NSString *)peerQQ nick:(NSString *)nick native:(BOOL)native;
@end
