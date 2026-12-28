#import "FXStore.h"

static NSString *FXGet(NSString *k) {
    return [[NSUserDefaults standardUserDefaults] stringForKey:k] ?: @"";
}
static void FXSet(NSString *k, NSString *v) {
    [[NSUserDefaults standardUserDefaults] setObject:(v ?: @"") forKey:k];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

@implementation FXStore
+ (NSString *)qq { return FXGet(@"fx_qq"); }
+ (void)setQQ:(NSString *)qq { FXSet(@"fx_qq", qq); }
+ (NSString *)nick { return FXGet(@"fx_nick"); }
+ (void)setNick:(NSString *)nick { FXSet(@"fx_nick", nick); }
+ (NSString *)token { return FXGet(@"fx_token"); }
+ (void)setToken:(NSString *)token { FXSet(@"fx_token", token); }
+ (NSString *)botQQ { return FXGet(@"fx_bot_qq"); }
+ (void)setBotQQ:(NSString *)qq { FXSet(@"fx_bot_qq", qq); }
+ (NSString *)groupQQ { return FXGet(@"fx_group_qq"); }
+ (void)setGroupQQ:(NSString *)qq { FXSet(@"fx_group_qq", qq); }
+ (NSString *)serverURL {
    NSString *u = FXGet(@"fx_server");
    return u.length ? u : @"http://novel.148368.xyz";
}
+ (void)setServerURL:(NSString *)url { FXSet(@"fx_server", url); }
+ (BOOL)registered { return [self qq].length > 0 && [self token].length > 0; }
+ (void)clearSession {
    [self setQQ:nil]; [self setNick:nil]; [self setToken:nil]; [self setLastMsgId:0];
}
+ (NSInteger)lastMsgId {
    return [[NSUserDefaults standardUserDefaults] integerForKey:@"fx_last_id"];
}
+ (void)setLastMsgId:(NSInteger)mid {
    [[NSUserDefaults standardUserDefaults] setInteger:mid forKey:@"fx_last_id"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}
@end
