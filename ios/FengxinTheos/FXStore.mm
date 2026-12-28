#import "FXStore.h"

static NSString *FXGet(NSString *k) {
    return [[NSUserDefaults standardUserDefaults] stringForKey:k] ?: @"";
}
static void FXSet(NSString *k, NSString *v) {
    [[NSUserDefaults standardUserDefaults] setObject:(v ?: @"") forKey:k];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

@implementation FXStore
+ (NSString *)user { return FXGet(@"fx_user"); }
+ (void)setUser:(NSString *)u { FXSet(@"fx_user", u); }
+ (NSString *)password { return FXGet(@"fx_pw"); }
+ (void)setPassword:(NSString *)pw { FXSet(@"fx_pw", pw); }
+ (NSString *)qq { return FXGet(@"fx_qq"); }
+ (void)setQQ:(NSString *)qq { FXSet(@"fx_qq", qq); }
+ (NSString *)nick { return FXGet(@"fx_nick"); }
+ (void)setNick:(NSString *)nick { FXSet(@"fx_nick", nick); }
+ (NSString *)token { return FXGet(@"fx_token"); }
+ (void)setToken:(NSString *)token { FXSet(@"fx_token", token); }
+ (NSString *)botQQ {
    NSString *b = FXGet(@"fx_bot_qq");
    return b.length ? b : @"3870092769";
}
+ (void)setBotQQ:(NSString *)qq { FXSet(@"fx_bot_qq", qq); }
+ (NSString *)defaultGroup { return @"175622735"; }
+ (NSString *)groupQQ {
    NSString *g = FXGet(@"fx_group_qq");
    return g.length ? g : @"175622735";
}
+ (void)setGroupQQ:(NSString *)qq { FXSet(@"fx_group_qq", qq); }
+ (NSString *)serverURL {
    NSString *u = FXGet(@"fx_server");
    return u.length ? u : @"http://novel.148368.xyz";
}
+ (void)setServerURL:(NSString *)url { FXSet(@"fx_server", url); }
+ (BOOL)registered { return [self user].length > 0 && [self password].length > 0; }
+ (void)clearSession {
    [self setUser:nil]; [self setPassword:nil];
    [self setQQ:nil]; [self setNick:nil]; [self setToken:nil];
    [self setLastMsgId:0]; [self setLastGroupMsgId:0];
}
+ (NSInteger)lastMsgId {
    return [[NSUserDefaults standardUserDefaults] integerForKey:@"fx_last_id"];
}
+ (void)setLastMsgId:(NSInteger)mid {
    [[NSUserDefaults standardUserDefaults] setInteger:mid forKey:@"fx_last_id"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}
+ (NSInteger)lastGroupMsgId {
    return [[NSUserDefaults standardUserDefaults] integerForKey:@"fx_g_last_id"];
}
+ (void)setLastGroupMsgId:(NSInteger)mid {
    [[NSUserDefaults standardUserDefaults] setInteger:mid forKey:@"fx_g_last_id"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}
@end
