#import <Foundation/Foundation.h>

@interface FXStore : NSObject
+ (NSString *)qq;
+ (void)setQQ:(NSString *)qq;
+ (NSString *)nick;
+ (void)setNick:(NSString *)nick;
+ (NSString *)token;
+ (void)setToken:(NSString *)token;
+ (NSString *)botQQ;
+ (void)setBotQQ:(NSString *)qq;
+ (NSString *)groupQQ;
+ (void)setGroupQQ:(NSString *)qq;
+ (NSString *)serverURL;
+ (void)setServerURL:(NSString *)url;
+ (BOOL)registered;
+ (void)clearSession;
+ (NSInteger)lastMsgId;
+ (void)setLastMsgId:(NSInteger)mid;
@end
