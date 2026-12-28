#import "FXQqDmVC.h"
#import "FXNetwork.h"
#import "FXStore.h"

@implementation FXQqDmVC
- (id)initWithPeerQQ:(NSString *)peerQQ name:(NSString *)name
{
    self = [super init];
    if (self) {
        _peerQQ = [peerQQ copy];
        _peerName = [name copy];
    }
    return self;
}
- (FXChatRoomVC *)makeVC
{
    NSString *title = _peerName.length ? _peerName : _peerQQ;
    NSString *hint = [NSString stringWithFormat:@"QQ %@ · 发出显示「%@: 内容」，对方回复同步回来",
                      _peerQQ, [FXStore user]];
    return [[[FXChatRoomVC alloc] initWithTitle:title hint:hint delegate:self] autorelease];
}
- (void)chatRoomFetchSince:(NSInteger)since completion:(void (^)(NSArray *, NSError *))cb
{
    [FXNetwork qqDmMessages:[FXStore user] peerQQ:_peerQQ since:since completion:cb];
}
- (void)chatRoomSendText:(NSString *)text image:(NSString *)b64
              completion:(void (^)(NSDictionary *, NSError *))cb
{
    [FXNetwork qqDmSend:[FXStore user] password:[FXStore password] peerQQ:_peerQQ
                   text:text image:b64 completion:cb];
}
- (NSString *)chatRoomDisplayText:(NSDictionary *)m
{
    NSString *src = [m objectForKey:@"source"] ?: @"app";
    NSString *text = [m objectForKey:@"text"] ?: @"";
    NSString *img = [m objectForKey:@"image_b64"] ?: @"";
    if ([src isEqualToString:@"app"]) {
        NSString *u = [m objectForKey:@"sender_user"] ?: [FXStore user];
        return [NSString stringWithFormat:@"%@: %@%@", u, text, (img.length && !text.length) ? @"[图片]" : @""];
    }
    return text;
}
- (NSString *)chatRoomSender:(NSDictionary *)m
{
    NSString *src = [m objectForKey:@"source"] ?: @"app";
    return [src isEqualToString:@"app"] ? ([m objectForKey:@"sender_user"] ?: [FXStore user]) :
           ([m objectForKey:@"sender_name"] ?: _peerQQ);
}
- (NSString *)chatRoomTag:(NSDictionary *)m
{
    return [[m objectForKey:@"source"] isEqualToString:@"qq"] ? @"QQ" : @"App";
}
- (BOOL)chatRoomIsMine:(NSDictionary *)m
{
    return [[m objectForKey:@"source"] isEqualToString:@"app"] &&
           [[m objectForKey:@"sender_user"] isEqualToString:[FXStore user]];
}
- (NSInteger)chatRoomLastId
{
    return [[NSUserDefaults standardUserDefaults] integerForKey:[@"fx_dm_last_" stringByAppendingString:_peerQQ]];
}
- (void)chatRoomSaveLastId:(NSInteger)mid
{
    [[NSUserDefaults standardUserDefaults] setInteger:mid
                                               forKey:[@"fx_dm_last_" stringByAppendingString:_peerQQ]];
    [[NSUserDefaults standardUserDefaults] synchronize];
}
- (void)dealloc { [_peerQQ release]; [_peerName release]; [super dealloc]; }
@end
