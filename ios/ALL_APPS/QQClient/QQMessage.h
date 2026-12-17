#import <Foundation/Foundation.h>

@interface QQMessage : NSObject

@property (nonatomic, assign) NSInteger messageId;
@property (nonatomic, copy) NSString *senderId;
@property (nonatomic, copy) NSString *senderName;
@property (nonatomic, copy) NSString *message;
@property (nonatomic, copy) NSString *rawMessage;     // 原始 CQ 码
@property (nonatomic, copy) NSDate *time;
@property (nonatomic, assign) BOOL isSelf;            // 是否自己发送
@property (nonatomic, assign) BOOL isGroup;           // 是否群消息
@property (nonatomic, copy) NSString *groupId;
@property (nonatomic, copy) NSString *groupName;

- (instancetype)initWithEvent:(NSDictionary *)event isSelf:(BOOL)selfMsg;

@end
