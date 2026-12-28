#import <UIKit/UIKit.h>

@protocol FXChatRoomDelegate <NSObject>
- (void)chatRoomFetchSince:(NSInteger)since completion:(void (^)(NSArray *items, NSError *err))cb;
- (void)chatRoomSendText:(NSString *)text image:(NSString *)b64 completion:(void (^)(NSDictionary *json, NSError *err))cb;
- (NSString *)chatRoomDisplayText:(NSDictionary *)m;
- (NSString *)chatRoomSender:(NSDictionary *)m;
- (NSString *)chatRoomTag:(NSDictionary *)m;
- (BOOL)chatRoomIsMine:(NSDictionary *)m;
- (NSInteger)chatRoomLastId;
- (void)chatRoomSaveLastId:(NSInteger)mid;
@end

@interface FXChatRoomVC : UIViewController <UITableViewDataSource, UITableViewDelegate,
    UITextViewDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate>
{
    id<FXChatRoomDelegate> _room;
    NSString *_hint;
    UITableView *_tv;
    UIView *_bar;
    UITextView *_input;
    NSTimer *_timer;
    NSMutableArray *_msgs;
    NSInteger _lastId;
    CGFloat _kbH;
}
- (id)initWithTitle:(NSString *)title hint:(NSString *)hint delegate:(id<FXChatRoomDelegate>)delegate;
@end
