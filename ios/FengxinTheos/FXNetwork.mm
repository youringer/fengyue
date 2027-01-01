#import "FXNetwork.h"
#import "FXStore.h"

// ===== iOS6 现代 HTTPS 适配层（静态 OpenSSL 3.5.8 + libcurl 8.23）=====
#import "LNKClient.h"
#import "LNKRequest.h"
#import "LNKMediaStream.h"

static LNKClient *FXModernClient(void)
{
    static LNKClient *c = nil;
    if (!c) {
        NSString *ca = [[NSBundle mainBundle] pathForResource:@"ca-bundle" ofType:@"crt"];
        c = [[LNKClient clientWithCABundlePath:ca] retain];
        c.defaultConnectTimeout = 12;
        c.defaultTimeout = 35;
    }
    return c;
}

static LNKRequest *FXLNKRequestFromURLRequest(NSURLRequest *req)
{
    LNKRequest *r = [LNKRequest requestWithURL:[[req URL] absoluteString]];
    r.method = [req HTTPMethod] ?: LNKMethodGET;
    r.body = [req HTTPBody];
    r.timeout = [req timeoutInterval] > 0 ? [req timeoutInterval] : 35;
    NSMutableDictionary *h = [NSMutableDictionary dictionary];
    NSDictionary *src = [req allHTTPHeaderFields];
    for (NSString *k in src) [h setObject:[src objectForKey:k] forKey:k];
    if (![h objectForKey:@"Accept-Encoding"]) [h setObject:@"gzip" forKey:@"Accept-Encoding"];
    r.headers = h;
    return r;
}

static void FXAsyncRequest(NSURLRequest *req, void (^done)(NSHTTPURLResponse *resp, NSData *data, NSError *err))
{
    LNKRequest *r = FXLNKRequestFromURLRequest(req);
    NSURL *u = [req URL];
    [FXModernClient() sendRequest:r completion:^(LNKResponse *resp, NSData *data, NSError *error) {
        NSHTTPURLResponse *http = nil;
        if (resp) {
            http = [[[NSHTTPURLResponse alloc] initWithURL:u
                                                 statusCode:resp.statusCode
                                                HTTPVersion:resp.httpVersion ?: @"HTTP/1.1"
                                               headerFields:resp.headers] autorelease];
        }
        NSError *e = error;
        if (!e && (!resp || resp.statusCode < 200 || resp.statusCode >= 300)) {
            e = [NSError errorWithDomain:@"LNKHTTP" code:resp ? resp.statusCode : -1
                             userInfo:[NSDictionary dictionaryWithObject:
                                       [NSString stringWithFormat:@"HTTP %ld", (long)(resp ? resp.statusCode : 0)]
                                                              forKey:NSLocalizedDescriptionKey]];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (done) done(http, data, e);
        });
    }];
}

@implementation FXNetwork

+ (void)asyncRequest:(NSURLRequest *)req completion:(void (^)(NSData *data, NSError *err))completion
{
    FXAsyncRequest(req, ^(NSHTTPURLResponse *resp, NSData *data, NSError *err) {
        if (completion) completion(data, err);
    });
}

+ (NSString *)baseURL
{
    NSString *u = [FXStore serverURL];
    return [u hasSuffix:@"/"] ? [u substringToIndex:u.length - 1] : u;
}

static NSString *FXEncode(NSString *s)
{
    // stringByAddingPercentEscapesUsingEncoding 不会转义 & = + / ? 等表单分隔符，
    // 消息/密码里出现这些字符就会被截断导致「发送失败」；这里按 RFC3986 严格转义。
    NSString *raw = [s description] ?: @"";
    CFStringRef escaped = CFURLCreateStringByAddingPercentEscapes(
        kCFAllocatorDefault,
        (CFStringRef)raw,
        NULL,
        (CFStringRef)@"!*'();:@&=+$,/?%#[]",
        kCFStringEncodingUTF8);
    NSString *out = [(NSString *)escaped stringByReplacingOccurrencesOfString:@"%20" withString:@"+"];
    if (escaped) CFRelease(escaped);
    return out;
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
    [req setValue:@"Fengxin/0.1.42 (iOS6)" forHTTPHeaderField:@"User-Agent"];
    if ([method isEqualToString:@"POST"]) {
        [req setHTTPMethod:@"POST"];
        [req setHTTPBody:[body dataUsingEncoding:NSUTF8StringEncoding]];
        [req setValue:@"application/x-www-form-urlencoded; charset=utf-8" forHTTPHeaderField:@"Content-Type"];
    }
    FXAsyncRequest(req, ^(NSHTTPURLResponse *resp, NSData *data, NSError *err) {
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
    });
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
    [self groupSendUser:user password:pw text:text image:nil completion:completion];
}

+ (void)groupSendUser:(NSString *)user password:(NSString *)pw text:(NSString *)text
                image:(NSString *)imageB64
           completion:(void (^)(NSDictionary *json, NSError *err))completion
{
    [self groupSendUser:user password:pw groupId:[FXStore defaultGroup] text:text image:imageB64 completion:completion];
}

+ (void)groupSendUser:(NSString *)user password:(NSString *)pw groupId:(NSString *)gid
                 text:(NSString *)text image:(NSString *)imageB64
           completion:(void (^)(NSDictionary *json, NSError *err))completion
{
    [self request:@"/api/fengxin/group_send" method:@"POST"
           params:[NSDictionary dictionaryWithObjectsAndKeys:user ?: @"", @"user",
                   pw ?: @"", @"password", gid ?: [FXStore defaultGroup], @"group_id",
                   text ?: @"", @"text", imageB64 ?: @"", @"image_b64", nil]
       completion:completion];
}

+ (void)groupMessagesSince:(NSInteger)since completion:(void (^)(NSArray *items, NSError *err))completion
{
    [self groupMessagesSince:since groupId:[FXStore defaultGroup] completion:completion];
}

+ (void)groupMessagesSince:(NSInteger)since groupId:(NSString *)gid
                completion:(void (^)(NSArray *items, NSError *err))completion
{
    [self request:@"/api/fengxin/group_messages" method:@"GET"
           params:[NSDictionary dictionaryWithObjectsAndKeys:
                   [NSString stringWithFormat:@"%ld", (long)since], @"since",
                   gid ?: [FXStore defaultGroup], @"group_id", nil]
       completion:^(NSDictionary *json, NSError *err) {
        if (completion) {
            NSArray *arr = [[json objectForKey:@"messages"] isKindOfClass:[NSArray class]]
                         ? [json objectForKey:@"messages"] : [NSArray array];
            completion(arr, err);
        }
    }];
}

+ (void)botGroupsWithCompletion:(void (^)(NSArray *items, NSError *err))completion
{
    [self request:@"/api/fengxin/bot_groups" method:@"GET" params:nil
       completion:^(NSDictionary *json, NSError *err) {
        if (completion) completion([[json objectForKey:@"groups"] isKindOfClass:[NSArray class]]
                                    ? [json objectForKey:@"groups"] : [NSArray array], err);
    }];
}

+ (void)groupHistory:(NSString *)gid since:(NSInteger)since
          completion:(void (^)(NSArray *items, NSError *err))completion
{
    [self request:@"/api/fengxin/group_history" method:@"GET"
           params:[NSDictionary dictionaryWithObjectsAndKeys:gid ?: [FXStore defaultGroup], @"group_id",
                   [NSString stringWithFormat:@"%ld", (long)since], @"since", nil]
       completion:^(NSDictionary *json, NSError *err) {
        if (completion) completion([[json objectForKey:@"messages"] isKindOfClass:[NSArray class]]
                                    ? [json objectForKey:@"messages"] : [NSArray array], err);
    }];
}

+ (void)appGroups:(NSString *)user completion:(void (^)(NSArray *items, NSError *err))completion
{
    [self request:@"/api/fengxin/app_groups" method:@"GET"
           params:[NSDictionary dictionaryWithObject:user ?: @"" forKey:@"user"]
       completion:^(NSDictionary *json, NSError *err) {
        if (completion) completion([[json objectForKey:@"groups"] isKindOfClass:[NSArray class]]
                                   ? [json objectForKey:@"groups"] : [NSArray array], err);
    }];
}
+ (void)appGroupCreate:(NSString *)name user:(NSString *)user password:(NSString *)pw
            completion:(void (^)(NSDictionary *json, NSError *err))completion
{
    [self request:@"/api/fengxin/app_group_create" method:@"POST"
           params:[NSDictionary dictionaryWithObjectsAndKeys:name ?: @"", @"name", user ?: @"", @"user",
                   pw ?: @"", @"password", nil] completion:completion];
}
+ (void)appGroupJoin:(NSString *)code user:(NSString *)user password:(NSString *)pw
          completion:(void (^)(NSDictionary *json, NSError *err))completion
{
    [self request:@"/api/fengxin/app_group_join" method:@"POST"
           params:[NSDictionary dictionaryWithObjectsAndKeys:code ?: @"", @"code", user ?: @"", @"user",
                   pw ?: @"", @"password", nil] completion:completion];
}
+ (void)appGroupMembers:(NSString *)code completion:(void (^)(NSArray *items, NSError *err))completion
{
    [self request:@"/api/fengxin/app_group_members" method:@"GET"
           params:[NSDictionary dictionaryWithObject:code ?: @"" forKey:@"code"]
       completion:^(NSDictionary *json, NSError *err) {
        if (completion) completion([[json objectForKey:@"members"] isKindOfClass:[NSArray class]]
                                   ? [json objectForKey:@"members"] : [NSArray array], err);
    }];
}
+ (void)appGroupMessages:(NSString *)code since:(NSInteger)since
              completion:(void (^)(NSArray *items, NSError *err))completion
{
    [self request:@"/api/fengxin/app_group_messages" method:@"GET"
           params:[NSDictionary dictionaryWithObjectsAndKeys:code ?: @"", @"code",
                   [NSString stringWithFormat:@"%ld", (long)since], @"since", nil]
       completion:^(NSDictionary *json, NSError *err) {
        if (completion) completion([[json objectForKey:@"messages"] isKindOfClass:[NSArray class]]
                                   ? [json objectForKey:@"messages"] : [NSArray array], err);
    }];
}
+ (void)appGroupSend:(NSString *)code user:(NSString *)user password:(NSString *)pw
                text:(NSString *)text image:(NSString *)imageB64
          completion:(void (^)(NSDictionary *json, NSError *err))completion
{
    [self request:@"/api/fengxin/app_group_send" method:@"POST"
           params:[NSDictionary dictionaryWithObjectsAndKeys:code ?: @"", @"code", user ?: @"", @"user",
                   pw ?: @"", @"password", text ?: @"", @"text", imageB64 ?: @"", @"image_b64", nil]
       completion:completion];
}
+ (void)qqFriends:(NSString *)user completion:(void (^)(NSArray *items, NSError *err))completion
{
    [self request:@"/api/fengxin/qq_friends" method:@"GET"
           params:[NSDictionary dictionaryWithObjectsAndKeys:user ?: @"", @"user", @"1", @"refresh", nil]
       completion:^(NSDictionary *json, NSError *err) {
        if (completion) completion([[json objectForKey:@"friends"] isKindOfClass:[NSArray class]]
                                   ? [json objectForKey:@"friends"] : [NSArray array], err);
    }];
}
+ (void)qqDmMessages:(NSString *)user peerQQ:(NSString *)peerQQ since:(NSInteger)since
          completion:(void (^)(NSArray *items, NSError *err))completion
{
    [self request:@"/api/fengxin/qq_dm" method:@"GET"
           params:[NSDictionary dictionaryWithObjectsAndKeys:user ?: @"", @"user",
                   peerQQ ?: @"", @"peer_qq", [NSString stringWithFormat:@"%ld", (long)since], @"since", nil]
       completion:^(NSDictionary *json, NSError *err) {
        if (completion) completion([[json objectForKey:@"messages"] isKindOfClass:[NSArray class]]
                                   ? [json objectForKey:@"messages"] : [NSArray array], err);
    }];
}
+ (void)qqDmSend:(NSString *)user password:(NSString *)pw peerQQ:(NSString *)peerQQ
            text:(NSString *)text image:(NSString *)imageB64
      completion:(void (^)(NSDictionary *json, NSError *err))completion
{
    [self request:@"/api/fengxin/qq_dm_send" method:@"POST"
           params:[NSDictionary dictionaryWithObjectsAndKeys:user ?: @"", @"user", pw ?: @"", @"password",
                   peerQQ ?: @"", @"peer_qq", text ?: @"", @"text", imageB64 ?: @"", @"image_b64", nil]
       completion:completion];
}

@end
