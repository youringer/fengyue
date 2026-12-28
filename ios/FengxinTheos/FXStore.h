#import <Foundation/Foundation.h>

@interface FXStore : NSObject
+ (NSString *)user;
+ (void)setUser:(NSString *)user;
+ (NSString *)password;
+ (void)setPassword:(NSString *)pw;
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
+ (NSString *)defaultGroup;
+ (NSString *)serverURL;
+ (void)setServerURL:(NSString *)url;
+ (BOOL)registered;
+ (void)clearSession;
+ (NSInteger)lastMsgId;
+ (void)setLastMsgId:(NSInteger)mid;
+ (NSInteger)lastGroupMsgId;
+ (void)setLastGroupMsgId:(NSInteger)mid;
@end
