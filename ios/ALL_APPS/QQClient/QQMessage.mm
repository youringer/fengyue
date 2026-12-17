#import "QQMessage.h"

@implementation QQMessage

- (instancetype)initWithEvent:(NSDictionary *)event isSelf:(BOOL)selfMsg
{
    self = [super init];
    if (self) {
        id _midObj = [event objectForKey:@"message_id"];
        _messageId = _midObj ? [_midObj integerValue] : 0;
        _senderId = [event objectForKey:@"user_id"] ?: @"";
        _senderName = [event objectForKey:@"sender"] ?: @"";
        if ([_senderId isKindOfClass:[NSDictionary class]]) {
            _senderName = [(NSDictionary *)_senderId objectForKey:@"nickname"] ?: @"";
            _senderId = [(NSDictionary *)_senderId objectForKey:@"user_id"] ?: @"";
        }
        id raw = [event objectForKey:@"message"];
        _rawMessage = [raw isKindOfClass:[NSString class]] ? raw : @"";
        _message = _rawMessage; // CQ 码原样保留，显示时可进一步解析
        _time = [NSDate date];
        _isSelf = selfMsg;

        id postType = [event objectForKey:@"post_type"];
        id messageType = [event objectForKey:@"message_type"];
        _isGroup = ([messageType isEqualToString:@"group"]);
        _groupId = [event objectForKey:@"group_id"] ?: @"";
        _groupName = @"";
    }
    return self;
}

@end
