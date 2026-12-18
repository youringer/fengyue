#import "QQMessage.h"

// 安全转成 NSString：NSString 原样；NSNumber 转 stringValue；其它(NSNull/字典等)返回空串
static NSString *QQSafeStr(id v)
{
    if ([v isKindOfClass:[NSString class]]) return v;
    if ([v isKindOfClass:[NSNumber class]]) return [v stringValue];
    return @"";
}

@implementation QQMessage

- (instancetype)initWithEvent:(NSDictionary *)event isSelf:(BOOL)selfMsg
{
    self = [super init];
    if (self) {
        id midObj = [event objectForKey:@"message_id"];
        _messageId = [midObj isKindOfClass:[NSNumber class]] ? [midObj integerValue]
                   : [midObj isKindOfClass:[NSString class]] ? [midObj integerValue] : 0;

        id senderObj = [event objectForKey:@"user_id"];
        id senderNameObj = [event objectForKey:@"sender"];
        if ([senderObj isKindOfClass:[NSDictionary class]]) {
            // sender 用户对象：取 nickname / user_id
            _senderName = QQSafeStr([(NSDictionary *)senderObj objectForKey:@"nickname"]);
            _senderId = QQSafeStr([(NSDictionary *)senderObj objectForKey:@"user_id"]);
        } else {
            _senderId = QQSafeStr(senderObj);
            _senderName = QQSafeStr(senderNameObj);
        }
        if (!_senderName.length && [_senderId isKindOfClass:[NSString class]]) {
            _senderName = _senderId;
        }

        id raw = [event objectForKey:@"message"];
        _rawMessage = QQSafeStr(raw);
        _message = _rawMessage; // CQ 码原样保留，显示时可进一步解析
        _time = [NSDate date];
        _isSelf = selfMsg;

        id messageType = [event objectForKey:@"message_type"];
        _isGroup = [messageType isKindOfClass:[NSString class]] && [messageType isEqualToString:@"group"];
        _groupId = QQSafeStr([event objectForKey:@"group_id"]);
        _groupName = @"";
    }
    return self;
}

@end
