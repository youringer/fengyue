#import "FXAppGroupVC.h"
#import "FXNetwork.h"
#import "FXStore.h"

@implementation FXAppGroupVC
- (id)initWithCode:(NSString *)code name:(NSString *)name
{
    self = [super init];
    if (self) {
        _code = [code copy];
        _name = [name copy];
    }
    return self;
}
- (FXChatRoomVC *)makeVC
{
    NSString *hint = [NSString stringWithFormat:@"群号 %@ · 仅 App 端用户可加入，支持文字与图片", _code];
    return [[[FXChatRoomVC alloc] initWithTitle:(_name.length ? _name : _code) hint:hint delegate:self] autorelease];
}
- (void)chatRoomFetchSince:(NSInteger)since completion:(void (^)(NSArray *, NSError *))cb
{
    [FXNetwork appGroupMessages:_code since:since completion:cb];
}
- (void)chatRoomSendText:(NSString *)text image:(NSString *)b64
              completion:(void (^)(NSDictionary *, NSError *))cb
{
    [FXNetwork appGroupSend:_code user:[FXStore user] password:[FXStore password]
                       text:text image:b64 completion:cb];
}
- (NSString *)chatRoomDisplayText:(NSDictionary *)m
{
    return [m objectForKey:@"text"] ?: @"";
}
- (NSString *)chatRoomSender:(NSDictionary *)m
{
    return [m objectForKey:@"sender_user"] ?: @"群友";
}
- (NSString *)chatRoomTag:(NSDictionary *)m { return @"App群"; }
- (BOOL)chatRoomIsMine:(NSDictionary *)m
{
    return [[m objectForKey:@"sender_user"] isEqualToString:[FXStore user]];
}
- (NSInteger)chatRoomLastId
{
    return [[NSUserDefaults standardUserDefaults] integerForKey:[@"fx_ag_last_" stringByAppendingString:_code]];
}
- (void)chatRoomSaveLastId:(NSInteger)mid
{
    [[NSUserDefaults standardUserDefaults] setInteger:mid
                                               forKey:[@"fx_ag_last_" stringByAppendingString:_code]];
    [[NSUserDefaults standardUserDefaults] synchronize];
}
- (void)dealloc { [_code release]; [_name release]; [super dealloc]; }
@end
