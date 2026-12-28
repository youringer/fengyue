#import "FXNetwork.h"
#import "FXStore.h"

@implementation FXNetwork

+ (NSString *)baseURL
{
    NSString *u = [FXStore serverURL];
    return [u hasSuffix:@"/"] ? [u substringToIndex:u.length - 1] : u;
}

static NSString *FXEncode(NSString *s)
{
    return [[s description] stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
}

+ (void)request:(NSString *)path
         method:(NSString *)method
         params:(NSDictionary *)params
     completion:(void (^)(NSDictionary *json, NSError *err))completion
{
    NSString *urlStr = [self baseURL];
    NSMutableString *qs = [NSMutableString string];
    NSMutableString *body = [NSMutableString string];
    for (NSString *k in params) {
        NSString *v = FXEncode([params objectForKey:k] ?: @"");
        NSString *pair = [NSString stringWithFormat:@"%@=%@", FXEncode(k), v];
        if ([method isEqualToString:@"POST"]) {
            if (body.length) [body appendString:@"&"];
            [body appendString:pair];
        } else {
            if (qs.length) [qs appendString:@"&"];
            [qs appendString:pair];
        }
    }
    if (qs.length) urlStr = [urlStr stringByAppendingFormat:@"%@?%@", path, qs];
    else urlStr = [urlStr stringByAppendingString:path];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlStr]
                                                       cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                   timeoutInterval:20];
    [req setValue:@"Fengxin/0.1.1 (iOS6)" forHTTPHeaderField:@"User-Agent"];
    if ([method isEqualToString:@"POST"]) {
        [req setHTTPMethod:@"POST"];
        [req setHTTPBody:[body dataUsingEncoding:NSUTF8StringEncoding]];
        [req setValue:@"application/x-www-form-urlencoded; charset=utf-8" forHTTPHeaderField:@"Content-Type"];
    }
    [NSURLConnection sendAsynchronousRequest:req queue:[NSOperationQueue mainQueue]
                           completionHandler:^(NSURLResponse *resp, NSData *data, NSError *err) {
        if (err || !data) {
            if (completion) completion(nil, err ?: [NSError errorWithDomain:@"Fengxin" code:-1 userInfo:nil]);
            return;
        }
        id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if (![obj isKindOfClass:[NSDictionary class]]) {
            if (completion) completion(nil, [NSError errorWithDomain:@"Fengxin" code:-2 userInfo:nil]);
            return;
        }
        if (completion) completion((NSDictionary *)obj, nil);
    }];
}

+ (void)registerQQ:(NSString *)qq nick:(NSString *)nick botQQ:(NSString *)botQQ groupQQ:(NSString *)groupQQ
        completion:(void (^)(NSDictionary *json, NSError *err))completion
{
    [self request:@"/api/fengxin/register" method:@"POST"
           params:[NSDictionary dictionaryWithObjectsAndKeys:qq ?: @"", @"qq", nick ?: @"", @"nick",
                   botQQ ?: @"", @"bot_qq", groupQQ ?: @"", @"group_qq", nil]
       completion:completion];
}

+ (void)status:(NSString *)qq completion:(void (^)(NSDictionary *json, NSError *err))completion
{
    [self request:@"/api/fengxin/status" method:@"GET"
           params:[NSDictionary dictionaryWithObject:qq ?: @"" forKey:@"qq"]
       completion:completion];
}

+ (void)contacts:(NSString *)qq completion:(void (^)(NSArray *items, NSError *err))completion
{
    [self request:@"/api/fengxin/contacts" method:@"GET"
           params:[NSDictionary dictionaryWithObject:qq ?: @"" forKey:@"qq"]
       completion:^(NSDictionary *json, NSError *err) {
        if (completion) {
            NSArray *arr = [[json objectForKey:@"contacts"] isKindOfClass:[NSArray class]]
                         ? [json objectForKey:@"contacts"] : [NSArray array];
            completion(arr, err);
        }
    }];
}

+ (void)friendReq:(NSString *)qq peerQQ:(NSString *)peerQQ peerNick:(NSString *)peerNick
       completion:(void (^)(NSDictionary *json, NSError *err))completion
{
    [self request:@"/api/fengxin/friend_req" method:@"POST"
           params:[NSDictionary dictionaryWithObjectsAndKeys:qq ?: @"", @"qq", peerQQ ?: @"", @"peer_qq",
                   peerNick ?: @"", @"peer_nick", nil]
       completion:completion];
}

+ (void)sendFrom:(NSString *)fromQQ to:(NSString *)toQQ text:(NSString *)text
      completion:(void (^)(NSDictionary *json, NSError *err))completion
{
    [self request:@"/api/fengxin/send" method:@"POST"
           params:[NSDictionary dictionaryWithObjectsAndKeys:fromQQ ?: @"", @"from_qq",
                   toQQ ?: @"", @"to_qq", text ?: @"", @"text", nil]
       completion:completion];
}

+ (void)pull:(NSString *)qq since:(NSInteger)since completion:(void (^)(NSArray *items, NSError *err))completion
{
    [self request:@"/api/fengxin/pull" method:@"GET"
           params:[NSDictionary dictionaryWithObjectsAndKeys:qq ?: @"", @"qq",
                   [NSString stringWithFormat:@"%ld", (long)since], @"since", nil]
       completion:^(NSDictionary *json, NSError *err) {
        if (completion) {
            NSArray *arr = [[json objectForKey:@"messages"] isKindOfClass:[NSArray class]]
                         ? [json objectForKey:@"messages"] : [NSArray array];
            completion(arr, err);
        }
    }];
}

+ (void)configWithCompletion:(void (^)(NSDictionary *json, NSError *err))completion
{
    [self request:@"/api/fengxin/config" method:@"GET" params:nil completion:completion];
}

+ (void)accountRegisterUser:(NSString *)user password:(NSString *)pw qq:(NSString *)qq
                 completion:(void (^)(NSDictionary *json, NSError *err))completion
{
    [self request:@"/api/fengxin/account_register" method:@"POST"
           params:[NSDictionary dictionaryWithObjectsAndKeys:user ?: @"", @"user",
                   pw ?: @"", @"password", qq ?: @"", @"qq", nil]
       completion:completion];
}

+ (void)accountLoginUser:(NSString *)user password:(NSString *)pw
              completion:(void (^)(NSDictionary *json, NSError *err))completion
{
    [self request:@"/api/fengxin/account_login" method:@"POST"
           params:[NSDictionary dictionaryWithObjectsAndKeys:user ?: @"", @"user",
                   pw ?: @"", @"password", nil]
       completion:completion];
}

+ (void)groupSendUser:(NSString *)user password:(NSString *)pw text:(NSString *)text
           completion:(void (^)(NSDictionary *json, NSError *err))completion
{
    [self request:@"/api/fengxin/group_send" method:@"POST"
           params:[NSDictionary dictionaryWithObjectsAndKeys:user ?: @"", @"user",
                   pw ?: @"", @"password", text ?: @"", @"text", nil]
       completion:completion];
}

+ (void)groupMessagesSince:(NSInteger)since completion:(void (^)(NSArray *items, NSError *err))completion
{
    [self request:@"/api/fengxin/group_messages" method:@"GET"
           params:[NSDictionary dictionaryWithObject:[NSString stringWithFormat:@"%ld", (long)since]
                                               forKey:@"since"]
       completion:^(NSDictionary *json, NSError *err) {
        if (completion) {
            NSArray *arr = [[json objectForKey:@"messages"] isKindOfClass:[NSArray class]]
                         ? [json objectForKey:@"messages"] : [NSArray array];
            completion(arr, err);
        }
    }];
}

@end
