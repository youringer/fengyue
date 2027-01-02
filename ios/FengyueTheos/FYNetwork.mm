#import "FYNetwork.h"
#import "FYTheme.h"
#import "FYOfflineStore.h"
#import <UIKit/UIKit.h>
#import <ImageIO/ImageIO.h>

static NSString *gBaseURL = @"";   // 默认空：走 siteURL 的 307 跳转链路

// 服务端热更新配置（小更新）：来自 /api/hotfix，落盘 NSUserDefaults，启动即生效
static NSDictionary *gHotfixConfig = nil;
static NSTimeInterval gHotfixLastFetch = 0;
static NSDictionary *HotfixConfig(void)
{
    if (!gHotfixConfig) {
        NSDictionary *saved = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"fy_hotfix_v1"];
        gHotfixConfig = saved ? [saved copy] : [[NSDictionary alloc] init];
    }
    return gHotfixConfig;
}
static BOOL FYHotfixValidBase(NSString *s)
{
    return s.length > 10 && ([s hasPrefix:@"https://"] || [s hasPrefix:@"http://"]);
}

// API 307/302 重定向地址缓存：path -> 最终落地主机前缀(scheme://host:port)，避免每次打开书/章节都走一次重定向往返
// 注意：变量名与函数名不能同名（否则 "redefinition as different kind of symbol" 编译失败）
static NSMutableDictionary *gRedirectCacheDict = nil;

static NSMutableDictionary *RedirectCache(void)
{
    if (!gRedirectCacheDict) {
        NSDictionary *saved = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"fy_redirect_cache_v1"];
        gRedirectCacheDict = [saved isKindOfClass:[NSDictionary class]]
            ? [[NSMutableDictionary alloc] initWithDictionary:saved]
            : [[NSMutableDictionary alloc] init];
    }
    return gRedirectCacheDict;
}
static void RedirectCacheSave(void)
{
    [[NSUserDefaults standardUserDefaults] setObject:RedirectCache() forKey:@"fy_redirect_cache_v1"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

// 从落地 URL 中提取主机前缀（scheme://host:port），用于后续同 path 请求直连
static NSString *FYURLBasePrefix(NSURL *url)
{
    if (!url) return nil;
    NSString *scheme = url.scheme;
    NSString *host = url.host;
    if (!scheme.length || !host.length) return nil;
    NSNumber *port = url.port;
    if (port) return [NSString stringWithFormat:@"%@://%@:%@", scheme, host, port];
    return [NSString stringWithFormat:@"%@://%@", scheme, host];
}

static id FYJSONSafe(id v)
{
    if (!v || v == [NSNull null]) return nil;
    if ([v isKindOfClass:[NSString class]] || [v isKindOfClass:[NSNumber class]]) return v;
    if ([v isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *o = [NSMutableDictionary dictionary];
        for (id k in (NSDictionary *)v) {
            if (![k isKindOfClass:[NSString class]]) continue;
            id s = FYJSONSafe([(NSDictionary *)v objectForKey:k]);
            if (s) [o setObject:s forKey:k];
        }
        return o;
    }
    if ([v isKindOfClass:[NSArray class]]) {
        NSMutableArray *o = [NSMutableArray array];
        for (id item in (NSArray *)v) {
            id s = FYJSONSafe(item);
            if (s) [o addObject:s];
        }
        return o;
    }
    return nil;
}


// ===== iOS6 现代 HTTPS 适配层（LegacyNetworkKit：静态 OpenSSL 3.5.8 + libcurl 8.23）=====
// iOS6 系统 NSURLConnection 仅支持 TLS 1.0，无法连接现代 HTTPS 站点（Lyfl:9394 / Cloudflare /
// 番茄官方接口），仅跳过证书校验无效。此处统一走静态编入的现代 TLS 栈并校验随包 CA bundle。
#import "LNKClient.h"
#import "LNKRequest.h"
#import "LNKMediaStream.h"

static LNKClient *FYModernClient(void)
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

static LNKRequest *FYLNKRequestFromURLRequest(NSURLRequest *req)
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

// completion 统一切回主线程后再交给调用方（与 NSURLConnection 语义一致）
static void FYAsyncRequest(NSURLRequest *req, void (^done)(NSHTTPURLResponse *resp, NSData *data, NSError *err))
{
    LNKRequest *r = FYLNKRequestFromURLRequest(req);
    NSURL *u = [req URL];
    [FYModernClient() sendRequest:r completion:^(LNKResponse *resp, NSData *data, NSError *error) {
        NSHTTPURLResponse *http = nil;
        if (resp) {
            http = [[[NSHTTPURLResponse alloc] initWithURL:u
                                                 statusCode:resp.statusCode
                                                HTTPVersion:resp.httpVersion ?: @"HTTP/1.1"
                                               headerFields:resp.headers] autorelease];
        }
        NSError *e = error;
        if (!e && (!resp || resp.statusCode < 200 || resp.statusCode >= 300)) {
            e = [NSError errorWithDomain:@"FYHTTP" code:resp ? resp.statusCode : -1
                             userInfo:[NSDictionary dictionaryWithObject:
                                       [NSString stringWithFormat:@"HTTP %ld", (long)(resp ? resp.statusCode : 0)]
                                                              forKey:NSLocalizedDescriptionKey]];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (done) done(http, data, e);
        });
    }];
}

static NSMutableSet *gFYConns = nil;  // FYStreamConn 连接池，供 +streamChat: 使用

@interface FYGetConn : NSObject
{
    LNKTask *_task;
    NSMutableData *_data;
    NSString *_cacheKey;
    void (^_success)(id json);
    void (^_failure)(NSError *);
    BOOL _done;
}
- (id)initWithRequest:(NSURLRequest *)req success:(void (^)(id json))success failure:(void (^)(NSError *))failure;
- (void)start;
- (void)cancel;
@end

@interface FYStreamConn : NSObject
{
    LNKTask *_task;
    NSMutableData *_buf;
    NSMutableString *_full;
    NSMutableString *_sources;
    void (^_delta)(NSString *);
    void (^_reason)(NSString *);
    void (^_complete)(NSString *, NSString *, NSError *);
    BOOL _done;
    BOOL _completed;
    BOOL _gotAny;
}
- (id)initWithMessages:(NSArray *)msgs model:(NSString *)model
          deepThinking:(BOOL)deep smartSearch:(BOOL)search
                 delta:(void (^)(NSString *))delta
              reasoning:(void (^)(NSString *))reason
              complete:(void (^)(NSString *, NSString *, NSError *))complete;
- (void)cancel;
@end

@implementation FYNetwork

+ (void)asyncRequest:(NSURLRequest *)req completion:(void (^)(NSData *data, NSError *err))completion
{
    FYAsyncRequest(req, ^(NSHTTPURLResponse *resp, NSData *data, NSError *err) {
        if (completion) completion(data, err);
    });
}

// ===== 网络封面加载（低内存）=====
// NSCache 会在内存警告时自动丢弃对象；限制总代价，避免 4s 上 OOM
static NSCache *gCoverCache = nil;
static NSCache *CoverCache(void)
{
    if (!gCoverCache) {
        gCoverCache = [[NSCache alloc] init];
        [gCoverCache setTotalCostLimit:8 * 1024 * 1024];  // 最多约 8MB 缩略图
        [gCoverCache setCountLimit:120];
    }
    return gCoverCache;
}

// 从 book dict 取封面 URL（番茄字段：thumb_url / expand_thumb_url / detail_page_thumb_url / cover）
+ (NSString *)coverURLFromBook:(NSDictionary *)b
{
    if (![b isKindOfClass:[NSDictionary class]]) return nil;
    NSArray *keys = @[@"thumb_url", @"expand_thumb_url", @"detail_page_thumb_url", @"cover"];
    for (NSString *k in keys) {
        id v = [b objectForKey:k];
        if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0) return v;
    }
    return nil;
}

// 按 targetSize 降采样（CGImageSource 逐次缩略，不把原图全程解码进内存）
static UIImage *FYDownsample(NSData *data, CGSize targetSize)
{
    if (!data || targetSize.width <= 0 || targetSize.height <= 0) return nil;
    CGFloat scale = [UIScreen mainScreen].scale;
    CGFloat w = targetSize.width * scale, h = targetSize.height * scale;
    NSDictionary *opts = [NSDictionary dictionaryWithObject:(__bridge id)kCFBooleanTrue
                                                     forKey:(__bridge id)kCGImageSourceShouldCache];
    CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)data, (__bridge CFDictionaryRef)opts);
    if (!src) return nil;
    NSDictionary *thumbOpts = [NSDictionary dictionaryWithObjectsAndKeys:
            (__bridge id)kCFBooleanTrue, (__bridge id)kCGImageSourceShouldCache,
            (__bridge id)kCFBooleanTrue, (__bridge id)kCGImageSourceCreateThumbnailFromImageAlways,
            [NSNumber numberWithFloat:MAX(w, h)], (__bridge id)kCGImageSourceThumbnailMaxPixelSize,
            nil];
    CGImageRef cg = CGImageSourceCreateThumbnailAtIndex(src, 0, (__bridge CFDictionaryRef)thumbOpts);
    CFRelease(src);
    if (!cg) return nil;
    UIImage *img = [UIImage imageWithCGImage:cg scale:scale orientation:UIImageOrientationUp];
    CGImageRelease(cg);
    return img;
}

+ (NSDictionary *)hotfixConfig { return HotfixConfig(); }
+ (NSInteger)hotfixVersion
{
    return [[[HotfixConfig() objectForKey:@"config_version"] description] integerValue];
}
+ (BOOL)hotfixFlag:(NSString *)key defaultValue:(BOOL)def
{
    id v = [[HotfixConfig() objectForKey:@"flags"] objectForKey:key];
    return v ? [v boolValue] : def;
}
+ (id)hotfixParam:(NSString *)key defaultValue:(id)def
{
    id v = [[HotfixConfig() objectForKey:@"params"] objectForKey:key];
    return v ? v : def;
}
+ (NSString *)hotfixEndpoint:(NSString *)key
{
    id v = [[HotfixConfig() objectForKey:@"endpoints"] objectForKey:key];
    return [v isKindOfClass:[NSString class]] ? v : key;
}
+ (void)fetchHotfixWithCompletion:(void (^)(NSDictionary *, NSError *))completion
{
    NSString *cur = [[[NSBundle mainBundle] infoDictionary] objectForKey:@"CFBundleShortVersionString"] ?: @"0.0.0";
    NSString *bid = [[NSBundle mainBundle] bundleIdentifier] ?: @"";
    NSString *app = ([bid rangeOfString:@"special"].location == NSNotFound) ? @"reader" : @"special";
    NSInteger cv = [self hotfixVersion];
    [self get:@"/api/hotfix" params:@{@"app": app, @"current": cur, @"v": [NSNumber numberWithInteger:cv]}
      success:^(id j) {
        NSDictionary *d = [j isKindOfClass:[NSDictionary class]] ? j : nil;
        NSDictionary *wrapped = [d objectForKey:@"data"];
        if ([wrapped isKindOfClass:[NSDictionary class]]) d = wrapped;
        if (!d || [[d objectForKey:@"code"] integerValue] != 0) {
            if (completion) completion(nil, [NSError errorWithDomain:@"FYHotfix" code:-1 userInfo:nil]);
            return;
        }
        NSDictionary *fresh = [d copy];
        [gHotfixConfig release];
        gHotfixConfig = fresh;
        [[NSUserDefaults standardUserDefaults] setObject:fresh forKey:@"fy_hotfix_v1"];
        [[NSUserDefaults standardUserDefaults] synchronize];
        gHotfixLastFetch = [[NSDate date] timeIntervalSince1970];
        // 服务端可换落地地址/接口路径：立即生效且清掉旧 307 缓存
        if (FYHotfixValidBase([[fresh objectForKey:@"server_base"] description])) {
            [self setBaseURL:@""];
        }
        if (completion) completion(fresh, nil);
      } failure:^(NSError *e) {
        if (completion) completion(nil, e);
      }];
}
+ (void)refreshHotfixIfNeeded
{
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (now - gHotfixLastFetch < 600) return;
    gHotfixLastFetch = now;
    [self fetchHotfixWithCompletion:nil];
}

+ (void)checkUpdate:(void (^)(NSString *, NSString *, NSString *))success
           failure:(void (^)(NSError *))failure
{
    NSString *cur = [[[NSBundle mainBundle] infoDictionary] objectForKey:@"CFBundleShortVersionString"] ?: @"0.0.0";
    [self get:@"/api/update" params:@{@"current": cur} success:^(id j) {
        NSDictionary *d = [j isKindOfClass:[NSDictionary class]] ? j : @{};
        NSDictionary *wrapped = [d objectForKey:@"data"];
        if ([wrapped isKindOfClass:[NSDictionary class]]) d = wrapped;
        id nv = [d objectForKey:@"new_version"];
        if (nv == [NSNull null]) nv = nil;
        NSString *newV = [nv isKindOfClass:[NSString class]] ? nv : nil;
        NSString *url = [d objectForKey:@"ipa_url"] ?: @"";
        NSString *msg = [d objectForKey:@"msg"] ?: @"";
        if (success) success(newV, url, msg);
    } failure:failure];
}

+ (void)fetchSync:(NSString *)user success:(void (^)(NSArray *, NSDictionary *))success failure:(void (^)(NSError *))failure
{
    [self get:@"/api/sync" params:@{@"user": user ?: @""} success:^(id j) {
        NSDictionary *d = [j isKindOfClass:[NSDictionary class]] ? j : @{};
        if ([[d objectForKey:@"code"] integerValue] != 0) { if (failure) failure(nil); return; }
        NSArray *shelf = [d objectForKey:@"shelf"] ?: @[];
        NSDictionary *prog = [d objectForKey:@"progress"] ?: @{};
        if (success) success(shelf, prog);
    } failure:failure];
}

+ (void)uploadSync:(NSString *)user shelf:(NSArray *)shelf progress:(NSArray *)progress success:(void (^)(void))success failure:(void (^)(NSError *))failure
{
    NSData *sj = [NSJSONSerialization dataWithJSONObject:shelf ?: @[] options:0 error:nil];
    NSData *pj = [NSJSONSerialization dataWithJSONObject:progress ?: @[] options:0 error:nil];
    NSString *ss = sj ? [[NSString alloc] initWithData:sj encoding:NSUTF8StringEncoding] : @"[]";
    NSString *ps = pj ? [[NSString alloc] initWithData:pj encoding:NSUTF8StringEncoding] : @"[]";
    NSString *body = [NSString stringWithFormat:@"user=%@&shelf=%@&progress=%@",
                      [self encode:user ?: @""], [self encode:ss], [self encode:ps]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:[NSString stringWithFormat:@"%@/api/sync", [self siteURL]]]
                                                     cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:25];
    [req setHTTPMethod:@"POST"];
    [req setHTTPBody:[body dataUsingEncoding:NSUTF8StringEncoding]];
    [req setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    FYAsyncRequest(req, ^(NSHTTPURLResponse *resp, NSData *data, NSError *err) {
        if (err || !data) { if (failure) failure(err); return; }
        if (success) success();
    });
}

+ (void)fetchMessages:(NSString *)user success:(void (^)(NSArray *))success failure:(void (^)(NSError *))failure
{
    [self get:@"/api/messages" params:@{@"user": user ?: @"guest"} success:^(id j) {
        NSDictionary *d = [j isKindOfClass:[NSDictionary class]] ? j : @{};
        NSDictionary *wrapped = [d objectForKey:@"data"];
        if ([wrapped isKindOfClass:[NSDictionary class]]) d = wrapped;
        NSArray *ms = [d objectForKey:@"messages"] ?: @[];
        if (success) success(ms);
    } failure:failure];
}

+ (void)sendMessage:(NSString *)text user:(NSString *)user success:(void (^)(void))success failure:(void (^)(NSError *))failure
{
    [self sendMessage:text images:nil user:user success:success failure:failure];
}

// 消息中心发送：JSON POST {text, images:[dataURL...], user}，支持多张图片（iOS6 兼容：手写 JSON）
+ (void)sendMessage:(NSString *)text images:(NSArray *)images user:(NSString *)user success:(void (^)(void))success failure:(void (^)(NSError *))failure
{
    NSMutableArray *quoted = [NSMutableArray array];
    for (id it in images) {
        if (![it isKindOfClass:[NSString class]]) continue;
        NSString *esc = [(NSString *)it stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
        esc = [esc stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
        [quoted addObject:[NSString stringWithFormat:@"\"%@\"", esc]];
    }
    NSString *txt = text ?: @"";
    NSString *escT = [txt stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
    escT = [escT stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
    escT = [escT stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"];
    NSString *escU = [(user ?: @"guest") stringByReplacingOccurrencesOfString:@"\"" withString:@""];
    NSString *json = [NSString stringWithFormat:@"{\"text\":\"%@\",\"images\":[%@],\"user\":\"%@\"}",
                      escT, [quoted componentsJoinedByString:@","], escU];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:[NSString stringWithFormat:@"%@/api/message", [self siteURL]]]
                                                     cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:30];
    [req setHTTPMethod:@"POST"];
    [req setHTTPBody:[json dataUsingEncoding:NSUTF8StringEncoding]];
    [req setValue:@"application/json; charset=utf-8" forHTTPHeaderField:@"Content-Type"];
    FYAsyncRequest(req, ^(NSHTTPURLResponse *resp, NSData *data, NSError *err) {
        if (err || !data) { if (failure) failure(err); return; }
        if (success) success();
    });
}

// 标记用户侧已读：把该会话 <= upto 的助手/编译消息标为已读（打开消息中心/轮询拉到新回复时调用）
+ (void)markMessagesRead:(NSString *)user upto:(NSInteger)upto
{
    if (!user.length || upto <= 0) return;
    NSString *escU = [user stringByReplacingOccurrencesOfString:@"\"" withString:@""];
    NSString *json = [NSString stringWithFormat:@"{\"user\":\"%@\",\"upto\":%ld}", escU, (long)upto];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:[NSString stringWithFormat:@"%@/api/messages/read", [self siteURL]]]
                                                     cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:12];
    [req setHTTPMethod:@"POST"];
    [req setHTTPBody:[json dataUsingEncoding:NSUTF8StringEncoding]];
    [req setValue:@"application/json; charset=utf-8" forHTTPHeaderField:@"Content-Type"];
    FYAsyncRequest(req, ^(NSHTTPURLResponse *resp, NSData *data, NSError *err) {});
}

+ (void)directory:(NSString *)bid success:(void (^)(NSArray *))success failure:(void (^)(NSError *))failure
{
    NSString *path = [NSString stringWithFormat:@"/api/v1/books/%@/directory", bid ?: @""];
    [self get:path params:nil success:^(id j) {
        if (success) success([self extractDirectoryItems:j]);
    } failure:failure];
}
+ (void)comicImages:(NSString *)iid bookId:(NSString *)bid success:(void (^)(NSArray *))success failure:(void (^)(NSError *))failure
{
    if (!iid.length) { if (success) success(@[]); return; }
    NSString *path = [NSString stringWithFormat:@"/api/v1/manga/%@", iid];
    NSMutableDictionary *ps = [NSMutableDictionary dictionary];
    if (bid.length) [ps setObject:bid forKey:@"book_id"];
    [self get:path params:ps success:^(id j) {
        NSMutableArray *urls = [NSMutableArray array];
        NSDictionary *d = [j isKindOfClass:[NSDictionary class]] ? j : @{};
        NSDictionary *wrapped = [d objectForKey:@"data"];
        if ([wrapped isKindOfClass:[NSDictionary class]]) d = wrapped;
        NSString *site = [self siteURL];
        NSArray *imgs = [d objectForKey:@"images"];
        if ([imgs isKindOfClass:[NSArray class]]) {
            for (id u in imgs) {
                NSString *s = [u isKindOfClass:[NSDictionary class]]
                    ? ([u objectForKey:@"url"] ?: [u objectForKey:@"src"] ?: [u objectForKey:@"picUrl"]) : u;
                if (![s isKindOfClass:[NSString class]] || !s.length) continue;
                if ([s hasPrefix:@"http"]) [urls addObject:s];
                else if ([s hasPrefix:@"/"]) [urls addObject:[site stringByAppendingString:s]];
            }
        }
        if (!urls.count) {
            // 兼容 HTML content 中的 <img src="...">
            id cv = [d objectForKey:@"content"];
            NSString *html = [cv isKindOfClass:[NSString class]] ? cv : @"";
            NSScanner *sc = [NSScanner scannerWithString:html];
            while (![sc isAtEnd]) {
                [sc scanUpToString:@"<img" intoString:nil];
                if ([sc isAtEnd]) break;
                [sc scanString:@"<img" intoString:nil];
                [sc scanUpToString:@"src=\"" intoString:nil];
                if ([sc isAtEnd]) break;
                [sc scanString:@"src=\"" intoString:nil];
                NSString *u = nil;
                [sc scanUpToString:@"\"" intoString:&u];
                if (!u.length) continue;
                if ([u hasPrefix:@"http"]) [urls addObject:u];
                else if ([u hasPrefix:@"/"]) [urls addObject:[site stringByAppendingString:u]];
            }
        }
        if (success) success(urls);
    } failure:failure];
}
+ (void)bookMeta:(NSArray *)bids success:(void (^)(NSDictionary *))success failure:(void (^)(NSError *))failure
{
    if (!bids.count) { if (success) success(@{}); return; }
    NSArray *lim = [bids subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)30, bids.count))];
    NSString *joined = [lim componentsJoinedByString:@","];
    [self get:@"/api/bookmeta" params:@{@"ids": joined} success:^(id j) {
        NSDictionary *d = [j isKindOfClass:[NSDictionary class]] ? j : @{};
        NSDictionary *wrapped = [d objectForKey:@"data"];
        if ([wrapped isKindOfClass:[NSDictionary class]]) d = wrapped;
        NSDictionary *meta = [d objectForKey:@"meta"] ?: @{};
        if (success) success(meta);
    } failure:failure];
}

+ (void)paraComments:(NSString *)bid iid:(NSString *)iid para:(NSInteger)para
            success:(void (^)(NSArray *))success failure:(void (^)(NSError *))failure
{
    [self get:@"/api/parac" params:@{@"bid": bid ?: @"", @"iid": iid ?: @"", @"para": [NSNumber numberWithInteger:para]}
      success:^(id j) {
        NSDictionary *d = [j isKindOfClass:[NSDictionary class]] ? j : @{};
        NSDictionary *wrapped = [d objectForKey:@"data"];
        if ([wrapped isKindOfClass:[NSDictionary class]]) d = wrapped;
        NSArray *cs = [d objectForKey:@"comments"] ?: @[];
        if (success) success(cs);
      } failure:failure];
}

+ (void)importFQShelf:(NSString *)cookie proxy:(NSString *)proxy
              success:(void (^)(NSArray *))success failure:(void (^)(NSError *))failure
{
    NSString *body = [NSString stringWithFormat:@"cookie=%@&resource=history&proxy=%@",
                      [self encode:cookie ?: @""], [self encode:proxy ?: @""]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:[NSString stringWithFormat:@"%@/api/fq/import", [self siteURL]]]
                                                     cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:40];
    [req setHTTPMethod:@"POST"];
    [req setHTTPBody:[body dataUsingEncoding:NSUTF8StringEncoding]];
    [req setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    FYAsyncRequest(req, ^(NSHTTPURLResponse *resp, NSData *data, NSError *err) {
        if (err || !data) { if (failure) failure(err); return; }
        NSDictionary *j = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if (![j isKindOfClass:[NSDictionary class]] || [[j objectForKey:@"code"] integerValue] != 0) {
            NSError *e = [NSError errorWithDomain:@"FYImport" code:-1
                                         userInfo:@{NSLocalizedDescriptionKey: [j objectForKey:@"msg"] ?: @"导入失败"}];
            if (failure) failure(e);
            return;
        }
        NSArray *bs = [j objectForKey:@"books"];
        if (success) success([bs isKindOfClass:[NSArray class]] ? bs : @[]);
    });
}

+ (void)sendParaComment:(NSString *)bid iid:(NSString *)iid para:(NSInteger)para text:(NSString *)text
                success:(void (^)(void))success failure:(void (^)(NSError *))failure
{
    NSString *body = [NSString stringWithFormat:@"bid=%@&iid=%@&para=%ld&text=%@",
                      [self encode:bid ?: @""], [self encode:iid ?: @""],
                      (long)para, [self encode:text ?: @""]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:[NSString stringWithFormat:@"%@/api/parac", [self siteURL]]]
                                                     cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:20];
    [req setHTTPMethod:@"POST"];
    [req setHTTPBody:[body dataUsingEncoding:NSUTF8StringEncoding]];
    [req setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    FYAsyncRequest(req, ^(NSHTTPURLResponse *resp, NSData *data, NSError *err) {
        if (err || !data) { if (failure) failure(err); return; }
        if (success) success();
    });
}


+ (void)loadCoverInto:(UIImageView *)iv url:(NSString *)url placeholderName:(NSString *)name index:(NSInteger)idx size:(CGSize)size
{
    if (![iv isKindOfClass:[UIImageView class]]) return;
    NSString *pn = [name isKindOfClass:[NSString class]] && [(NSString *)name length] ? name : @"书";
    iv.image = [FYTheme coverImageForName:pn index:idx size:size];
    if (![url isKindOfClass:[NSString class]] || ![(NSString *)url length]) return;
    UIImageView *target = iv;
    [self loadCover:url targetSize:size completion:^(UIImage *img) {
        if (img) target.image = img;
    }];
}

+ (void)loadCover:(NSString *)url targetSize:(CGSize)size
       completion:(void (^)(UIImage *img))completion
{
    if (!completion) return;
    if (![url isKindOfClass:[NSString class]] || !url.length) { completion(nil); return; }
    // 缓存 key 用 URL，value 是降采样后的小图；签名 URL 变了会重新下，但图片可复用
    UIImage *cached = [CoverCache() objectForKey:url];
    if (cached) { completion(cached); return; }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]
                                                     cachePolicy:NSURLRequestUseProtocolCachePolicy
                                                 timeoutInterval:12];
    [req setHTTPShouldUsePipelining:YES];
    FYAsyncRequest(req, ^(NSHTTPURLResponse *resp, NSData *data, NSError *err) {
        UIImage *img = (err || !data) ? nil : FYDownsample(data, size);
        if (img) {
            [CoverCache() setObject:img forKey:url cost:img.size.width * img.size.height * 4];
        }
        completion(img);
    });
}

// 从目录接口返回中容错提取章节列表（兼容 item_data_list / items / chapters / list / data）
+ (NSArray *)extractDirectoryItems:(id)dirJson
{
    if (![dirJson isKindOfClass:[NSDictionary class]]) return @[];
    NSArray *keys = @[@"item_data_list", @"items", @"chapters", @"list", @"data"];
    for (NSString *k in keys) {
        NSArray *v = [dirJson objectForKey:k];
        if ([v isKindOfClass:[NSArray class]] && v.count) return v;
    }
    NSDictionary *data = [dirJson objectForKey:@"data"];
    if ([data isKindOfClass:[NSDictionary class]]) {
        for (NSString *k in keys) {
            NSArray *v = [data objectForKey:k];
            if ([v isKindOfClass:[NSArray class]] && v.count) return v;
        }
    }
    return @[];
}

+ (NSString *)baseURL { return gBaseURL; }
+ (NSString *)siteURL
{
    NSString *sb = [[HotfixConfig() objectForKey:@"server_base"] description];
    if (FYHotfixValidBase(sb)) return sb;
    return @"http://novel.148368.xyz";
}
// 现代 TLS 媒体流（Range 透传，供 iOS6 本地代理边下边播）
+ (id)mediaStreamForURL:(NSString *)url range:(NSString *)range
             onResponse:(FYMediaResponseBlock)onResponse
                 onData:(void (^)(NSData *chunk))onData
             onComplete:(void (^)(NSError *error))onComplete
{
    LNKRequest *r = [LNKRequest requestWithURL:url];
    r.method = LNKMethodGET;
    r.timeout = 300;
    r.mediaBufferBytes = 256 * 1024;
    NSMutableDictionary *h = [NSMutableDictionary dictionary];
    [h setObject:@"identity" forKey:@"Accept-Encoding"];
    if (range.length) [h setObject:range forKey:@"Range"];
    r.headers = h;
    return [FYModernClient() mediaStreamRequest:r
                                     onResponse:(LNKMediaHeadersBlock)onResponse
                                         onData:(LNKMediaDataBlock)onData
                                     onComplete:(LNKMediaCompleteBlock)onComplete];
}

+ (void)clearRedirectCache
{
    [RedirectCache() removeAllObjects];
    RedirectCacheSave();
}
+ (NSDictionary *)redirectCacheSnapshot
{
    return [NSDictionary dictionaryWithDictionary:RedirectCache()];
}
+ (void)setBaseURL:(NSString *)url
{
    [gBaseURL release];
    gBaseURL = url.length ? [url copy] : @"";
    // 切换基址时必须清空重定向缓存，否则关闭体验优化后仍会命中旧 HTTPS 主机
    [RedirectCache() removeAllObjects];
}

+ (NSString *)encode:(NSString *)s
{
    if (!s) return @"";
    NSString *e = [s stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
    e = [e stringByReplacingOccurrencesOfString:@"&" withString:@"%26"];
    e = [e stringByReplacingOccurrencesOfString:@"=" withString:@"%3D"];
    e = [e stringByReplacingOccurrencesOfString:@"+" withString:@"%2B"];
    return e;
}

+ (NSString *)queryString:(NSDictionary *)params
{
    NSMutableString *qs = [NSMutableString string];
    NSUInteger i = 0;
    for (NSString *k in params) {
        id v = [params objectForKey:k];
        [qs appendFormat:@"%@%@=%@", i++ ? @"&" : @"?", k, [self encode:[NSString stringWithFormat:@"%@", v]]];
    }
    return qs;
}

+ (void)getOnce:(NSString *)path params:(NSDictionary *)params base:(NSString *)base
         success:(void (^)(id json))success failure:(void (^)(NSError *error))failure
{
    NSString *full = [NSString stringWithFormat:@"%@%@%@", base, path, [self queryString:params]];
    // 漫画章节首次需要在服务端解密整章图片、听书可能后台 edge-tts 合成，放宽到 60 秒，避免 25 秒被误杀
    NSTimeInterval to = ([path hasPrefix:@"/api/v1/manga/"] || [path hasPrefix:@"/api/tts"]) ? 60 : 25;
    id hto = [[HotfixConfig() objectForKey:@"params"] objectForKey:@"request_timeout"];
    if ([hto respondsToSelector:@selector(doubleValue)] && [hto doubleValue] > 0) to = [hto doubleValue];
    NSURLRequest *req = [NSURLRequest requestWithURL:[NSURL URLWithString:full]
                                    cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                timeoutInterval:to];
    FYGetConn *conn = [[FYGetConn alloc] initWithRequest:req success:^(id json) {
        if (success) success(json);
    } failure:failure];
    [conn start];
    [conn release];
}
+ (void)get:(NSString *)path params:(NSDictionary *)params
    success:(void (^)(id json))success failure:(void (^)(NSError *error))failure
{
    // 所有请求统一从 siteURL(http://novel.148368.xyz) 发起，由服务端 307 决定落地域名/端口；
    // 体验优化开启时缓存 307 落地前缀，同路径直连加速。
    // 关键修复：命中缓存前缀的请求一旦失败（落地主机/端口变更、旧缓存失效、瞬时超时），
    // 自动清缓存并改走 siteURL 重新 307 重试一次，避免「搜索/某路径一直失败」。
    BOOL canCache = [path hasPrefix:@"/api/v1/"] || [path hasPrefix:@"/api/drama/"] ||
                    [path hasPrefix:@"/api/auth/"] || [path hasPrefix:@"/api/chat/"];
    NSString *cached = (canCache && [FYOfflineStore optimizationEnabled]) ? [RedirectCache() objectForKey:path] : nil;
    BOOL wasCached = (cached.length && !gBaseURL.length);
    NSString *base = wasCached ? cached : (gBaseURL.length ? gBaseURL : [self siteURL]);
    [self getOnce:path params:params base:base success:success failure:^(NSError *e) {
        if (wasCached) { [RedirectCache() removeObjectForKey:path]; RedirectCacheSave(); }
        if (wasCached && !gBaseURL.length) {
            // 缓存前缀失效：立刻改用 siteURL 重试一次
            [self getOnce:path params:params base:[self siteURL] success:success failure:failure];
            return;
        }
        if (failure) failure(e);
    }];
}

+ (void)getData:(NSString *)path params:(NSDictionary *)params
        success:(void (^)(id data))success failure:(void (^)(NSError *error))failure
{
    [self get:path params:params success:^(id json) {
        NSDictionary *d = json;
        if ([d isKindOfClass:[NSDictionary class]]) {
            id code = [d objectForKey:@"code"];
            if (code && ![code isEqual:@0] && ![code isEqual:@200]) {
                if (failure) failure([NSError errorWithDomain:@"FYNetwork" code:[code intValue] userInfo:nil]);
                return;
            }
            id data = [d objectForKey:@"data"];
            if (success) success(data ?: d);
        } else if (success) success(json);
    } failure:failure];
}

+ (NSDictionary *)bookDataFromItem:(id)item
{
    if (![item isKindOfClass:[NSDictionary class]]) return nil;
    NSArray *bds = [item objectForKey:@"book_data"];
    if (bds.count) return [bds objectAtIndex:0];
    if ([item objectForKey:@"book_id"]) return item;
    return nil;
}


+ (NSString *)plainTextFromChapterHTML:(NSString *)html
{
    NSMutableString *s = [NSMutableString stringWithString:html ?: @""];
    NSRange ha = [s rangeOfString:@"<header" options:NSCaseInsensitiveSearch];
    if (ha.location != NSNotFound) {
        NSRange hb = [s rangeOfString:@"</header>" options:NSCaseInsensitiveSearch
                               range:NSMakeRange(ha.location, s.length - ha.location)];
        if (hb.location != NSNotFound) [s deleteCharactersInRange:NSMakeRange(ha.location, NSMaxRange(hb) - ha.location)];
    }
    // 保留正文插图：转成 [[IMG:url]] 行标记，供阅读器渲染（不再被纯文本化吞掉）
    {
        NSMutableString *kept = [NSMutableString string];
        NSScanner *sc = [NSScanner scannerWithString:s];
        [sc setCaseSensitive:NO];
        while (![sc isAtEnd]) {
            NSString *before = nil;
            [sc scanUpToString:@"<img" intoString:&before];
            if (before) [kept appendString:before];
            if ([sc isAtEnd]) break;
            [sc scanString:@"<img" intoString:nil];
            NSString *tag = nil;
            [sc scanUpToString:@">" intoString:&tag];
            [sc scanString:@">" intoString:nil];
            NSScanner *ts = [NSScanner scannerWithString:tag ?: @""];
            [ts scanUpToString:@"src=" intoString:nil];
            NSString *src = nil;
            if (![ts isAtEnd]) {
                [ts scanString:@"src=" intoString:nil];
                if (![ts scanString:@"\"" intoString:nil]) [ts scanString:@"'" intoString:nil];
                [ts scanUpToString:@"\"" intoString:&src];
                if (!src) [ts scanUpToString:@"'" intoString:&src];
            }
            if (src.length) {
                if ([src hasPrefix:@"//"]) src = [@"https:" stringByAppendingString:src];
                [kept appendFormat:@"\n[[IMG:%@]]\n", src];
            }
        }
        s = kept;
    }
    [s replaceOccurrencesOfString:@"<br/>" withString:@"\n" options:NSCaseInsensitiveSearch range:NSMakeRange(0, s.length)];
    [s replaceOccurrencesOfString:@"<br>" withString:@"\n" options:NSCaseInsensitiveSearch range:NSMakeRange(0, s.length)];
    [s replaceOccurrencesOfString:@"</p>" withString:@"\n" options:NSCaseInsensitiveSearch range:NSMakeRange(0, s.length)];
    [s replaceOccurrencesOfString:@"</div>" withString:@"\n" options:NSCaseInsensitiveSearch range:NSMakeRange(0, s.length)];
    [s replaceOccurrencesOfString:@"</article>" withString:@"\n" options:NSCaseInsensitiveSearch range:NSMakeRange(0, s.length)];
    NSRange r = NSMakeRange(0, s.length);
    while (1) {
        NSRange a = [s rangeOfString:@"<" options:0 range:r];
        if (a.location == NSNotFound) break;
        NSRange b = [s rangeOfString:@">" options:0 range:NSMakeRange(a.location, s.length - a.location)];
        if (b.location == NSNotFound) break;
        [s deleteCharactersInRange:NSMakeRange(a.location, NSMaxRange(b) - a.location)];
        r = NSMakeRange(a.location, s.length - a.location);
    }
    [s replaceOccurrencesOfString:@"&nbsp;" withString:@" " options:0 range:NSMakeRange(0, s.length)];
    [s replaceOccurrencesOfString:@"&lt;" withString:@"<" options:0 range:NSMakeRange(0, s.length)];
    [s replaceOccurrencesOfString:@"&gt;" withString:@">" options:0 range:NSMakeRange(0, s.length)];
    [s replaceOccurrencesOfString:@"&quot;" withString:@"\"" options:0 range:NSMakeRange(0, s.length)];
    [s replaceOccurrencesOfString:@"&#39;" withString:@"'" options:0 range:NSMakeRange(0, s.length)];
    [s replaceOccurrencesOfString:@"&amp;" withString:@"&" options:0 range:NSMakeRange(0, s.length)];
    return s;
}

+ (void)chapterContent:(NSString *)iid
            completion:(void (^)(NSString *content, NSString *title))completion
{
    if (!iid.length) { if (completion) completion(@"", @""); return; }
    NSArray *paths = [NSArray arrayWithObjects:
                      [NSString stringWithFormat:@"/api/v1/chapters/%@/novel", iid],
                      [NSString stringWithFormat:@"/api/v1/chapters/%@/toutiao", iid], nil];
    __block NSInteger idx = 0;
    __block void (^tryNext)(void);
    tryNext = [^{
        if (idx >= (NSInteger)paths.count) {
            if (completion) completion(@"", @"");
            return;
        }
        NSString *path = [paths objectAtIndex:idx++];
        [self getData:path params:nil success:^(id json) {
            NSDictionary *d = [json isKindOfClass:[NSDictionary class]] ? json : @{};
            NSDictionary *data = [d objectForKey:@"data"];
            if (![data isKindOfClass:[NSDictionary class]]) data = d;
            NSString *html = [data objectForKey:@"content"] ?: @"";
            NSString *title = [data objectForKey:@"title"] ?: @"";
            if (!html.length) { tryNext(); return; }
            // 从 <div class="tt-title"> 提取章节标题
            NSRange ta = [html rangeOfString:@"tt-title\""];
            if (ta.location != NSNotFound) {
                NSRange tb = [html rangeOfString:@">" options:0 range:NSMakeRange(ta.location, html.length - ta.location)];
                NSRange tc = [html rangeOfString:@"</div>" options:0 range:NSMakeRange(tb.location + 1, html.length - tb.location - 1)];
                if (tb.location != NSNotFound && tc.location != NSNotFound) {
                    NSString *t = [self plainTextFromChapterHTML:[html substringWithRange:NSMakeRange(tb.location + 1, tc.location - tb.location - 1)]];
                    if (t.length) title = t;
                }
            }
            NSString *plain = [self plainTextFromChapterHTML:html];
            if (completion) completion(plain, title ?: @"");
        } failure:^(NSError *e) {
            tryNext();
        }];
    } copy];
    tryNext();
}

+ (void)search:(NSString *)keyword success:(void (^)(NSArray *))success failure:(void (^)(NSError *))failure
{
    [self search:keyword offset:0 success:success failure:failure];
}
+ (void)search:(NSString *)keyword offset:(NSInteger)offset success:(void (^)(NSArray *))success failure:(void (^)(NSError *))failure
{
    [self search:keyword offset:offset tabType:@"3" success:success failure:failure];
}
+ (void)search:(NSString *)keyword offset:(NSInteger)offset tabType:(NSString *)tabType success:(void (^)(NSArray *))success failure:(void (^)(NSError *))failure
{
    [self get:@"/api/v1/search"
       params:@{@"query": keyword, @"offset": [NSNumber numberWithInteger:offset], @"tab_type": tabType ?: @"3", @"count": @"20"}
      success:^(id json) {
        NSDictionary *jd = [json isKindOfClass:[NSDictionary class]] ? json : @{};
        id code = [jd objectForKey:@"code"];
        if (code && ![code isEqual:@0] && ![code isEqual:@200]) {
            if (failure) failure([NSError errorWithDomain:@"FYNetwork" code:[code intValue]
                                                 userInfo:@{NSLocalizedDescriptionKey:
                                                     [jd objectForKey:@"message"] ?: @"搜索失败"}]);
            return;
        }
        NSArray *tabs = [jd objectForKey:@"search_tabs"] ?: [[jd objectForKey:@"data"] objectForKey:@"search_tabs"] ?: @[];
        NSArray *books = @[];
        NSString *want = [NSString stringWithFormat:@"%@", tabType ?: @"3"];
        NSString *wantTitle = [want isEqualToString:@"8"] ? @"漫画" :
                              ([want isEqualToString:@"11"] ? @"短剧" : @"书籍");
        // 先按请求的 tab_type 精确匹配，避免漫画频道误取 tab_type=3 的书籍列表导致一直空结果
        for (NSDictionary *t in tabs) {
            if ([[NSString stringWithFormat:@"%@", [t objectForKey:@"tab_type"]] isEqualToString:want]) {
                books = [t objectForKey:@"data"] ?: @[];
                break;
            }
        }
        if (!books.count) {
            for (NSDictionary *t in tabs) {
                if ([[t objectForKey:@"title"] isEqualToString:wantTitle]) {
                    books = [t objectForKey:@"data"] ?: @[];
                    break;
                }
            }
        }
        if (!books.count && tabs.count) {
            for (NSDictionary *t in tabs) {
                NSArray *d = [t objectForKey:@"data"];
                if (d.count) { books = d; break; }
            }
        }
        NSMutableArray *out = [NSMutableArray array];
        for (id item in books) {
            NSDictionary *b = [self bookDataFromItem:item];
            if (b) [out addObject:b];
        }
        if (success) success(out);
      }
      failure:failure];
}

+ (void)searchSuggest:(NSString *)keyword success:(void (^)(NSArray *))success failure:(void (^)(NSError *))failure
{
    [self getData:@"/api/v1/search/suggest" params:@{@"query": keyword} success:^(id data) {
        NSMutableArray *out = [NSMutableArray array];
        if ([data isKindOfClass:[NSArray class]]) {
            for (id it in (NSArray *)data) {
                NSString *w = [it isKindOfClass:[NSString class]] ? it : [it objectForKey:@"word"] ?: [it objectForKey:@"query"];
                if (w.length) [out addObject:w];
            }
        } else if ([data isKindOfClass:[NSDictionary class]]) {
            NSArray *ws = [data objectForKey:@"suggest_words"] ?: [data objectForKey:@"data"] ?: @[];
            for (id it in ws) {
                NSString *w = [it isKindOfClass:[NSString class]] ? it : [it objectForKey:@"word"];
                if (w.length) [out addObject:w];
            }
        }
        if (success) success(out);
    } failure:^(NSError *e) {
        if (success) success([NSArray array]);
    }];
}

+ (void)hotSearch:(void (^)(NSArray *))success failure:(void (^)(NSError *))failure
{
    [self getData:@"/api/v1/search/hot" params:nil success:^(id data) {
        NSMutableArray *out = [NSMutableArray array];
        NSArray *cells = [data isKindOfClass:[NSArray class]] ? data : @[];
        for (NSDictionary *cell in cells) {
            NSArray *tags = [cell objectForKey:@"search_tag_data"] ?: @[];
            for (NSDictionary *t in tags) {
                if (![t isKindOfClass:[NSDictionary class]]) continue;
                // 接口实际字段为 tag_title（旧版曾用 word/query），缺一个都会导致热搜整页空白
                NSString *w = [t objectForKey:@"tag_title"] ?: [t objectForKey:@"word"];
                if (!w.length) w = [t objectForKey:@"query"] ?: [t objectForKey:@"search_word"];
                if (![w isKindOfClass:[NSString class]] || !w.length) continue;
                id hot = [t objectForKey:@"tag_attached"] ?: @"";
                if (![hot isKindOfClass:[NSString class]]) hot = @"";
                NSString *badge = @"";
                NSArray *dt = [t objectForKey:@"display_tag"];
                if ([dt isKindOfClass:[NSArray class]] && dt.count &&
                    [[dt objectAtIndex:0] isKindOfClass:[NSDictionary class]]) {
                    id bt = [[dt objectAtIndex:0] objectForKey:@"text"];
                    if ([bt isKindOfClass:[NSString class]]) badge = bt;
                }
                [out addObject:@{@"word": w, @"hot": hot, @"badge": badge}];
                if (out.count >= 30) break;
            }
            if (out.count >= 30) break;
        }
        if (success) success(out);
    } failure:^(NSError *e) {
        if (success) success([NSArray array]);
    }];
}

+ (NSArray *)booksFromCells:(id)data
{
    NSMutableArray *out = [NSMutableArray array];
    NSArray *tabItems = @[];
    if ([data isKindOfClass:[NSDictionary class]]) {
        NSDictionary *d = (NSDictionary *)data;
        NSArray *tabs = [d objectForKey:@"tab_item"] ?: @[];
        tabItems = tabs;
    }
    for (NSDictionary *tab in tabItems) {
        NSArray *cells = [tab objectForKey:@"cell_data"] ?: @[];
        for (NSDictionary *cell in cells) {
            // 排行榜 cell：cell_data -> item -> book_data
            NSArray *items = [cell objectForKey:@"cell_data"] ?: @[];
            for (id it in items) {
                NSDictionary *b = [self bookDataFromItem:it];
                if (b && ![out containsObject:b]) [out addObject:b];
            }
        }
        break; // 只取第一个 tab，避免重复
    }
    return out;
}

+ (void)homeRecommend:(void (^)(NSDictionary *))success failure:(void (^)(NSError *))failure
{
    [self getData:@"/api/v1/recommend/homepage" params:nil success:^(id data) {
        NSArray *tabItems = [data isKindOfClass:[NSDictionary class]] ? ([data objectForKey:@"tab_item"] ?: @[]) : @[];
        NSMutableArray *rank = [NSMutableArray array], *rec = [NSMutableArray array];
        NSArray *cells = tabItems.count ? [[tabItems objectAtIndex:0] objectForKey:@"cell_data"] ?: @[] : @[];
        for (NSDictionary *cell in cells) {
            NSString *name = [cell objectForKey:@"cell_name"] ?: @"";
            NSArray *items = [cell objectForKey:@"cell_data"] ?: @[];
            NSMutableArray *books = [NSMutableArray array];
            for (id it in items) {
                NSArray *inner = [it isKindOfClass:[NSDictionary class]] ? ([it objectForKey:@"cell_data"] ?: @[]) : @[];
                if (inner.count) {
                    for (id i2 in inner) { NSDictionary *b = [self bookDataFromItem:i2]; if (b) [books addObject:b]; }
                } else {
                    NSDictionary *b = [self bookDataFromItem:it]; if (b) [books addObject:b];
                }
            }
            if ([name rangeOfString:@"排行"].location != NSNotFound) [rank addObjectsFromArray:books];
            else if ([name rangeOfString:@"猜你喜欢"].location != NSNotFound ||
                     [name rangeOfString:@":"].location != NSNotFound) [rec addObjectsFromArray:books];
            else [rec addObjectsFromArray:books];
        }
        if (success) success(@{@"rank": rank, @"recommend": rec});
    } failure:failure];
}

+ (void)rankBooks:(void (^)(NSArray *))success failure:(void (^)(NSError *))failure
{
    // 复用首页排行榜区块
    [self homeRecommend:^(NSDictionary *s) {
        if (success) success([s objectForKey:@"rank"] ?: @[]);
    } failure:failure];
}

+ (void)bookDetail:(NSString *)bid success:(void (^)(NSDictionary *))success failure:(void (^)(NSError *))failure
{
    [self getData:[NSString stringWithFormat:@"/api/v1/books/%@", bid] params:nil success:^(id data) {
        if (success) success([data isKindOfClass:[NSDictionary class]] ? data : @{});
    } failure:failure];
}

+ (void)bookComments:(NSString *)bid success:(void (^)(NSArray *))success failure:(void (^)(NSError *))failure
{
    [self get:@"/api/shortreviews" params:@{@"bid": bid ?: @"", @"count": @20} success:^(id j) {
        NSArray *rs = [j isKindOfClass:[NSDictionary class]] ? ([j objectForKey:@"reviews"] ?: @[]) : @[];
        if ([rs isKindOfClass:[NSArray class]] && rs.count) {
            if (success) success(rs);
            return;
        }
        [self fetchLegacyBookComments:bid success:success failure:failure];
    } failure:^(NSError *e) {
        [self fetchLegacyBookComments:bid success:success failure:failure];
    }];
}
+ (void)fetchLegacyBookComments:(NSString *)bid success:(void (^)(NSArray *))success failure:(void (^)(NSError *))failure
{
    [self getData:[NSString stringWithFormat:@"/api/v1/books/%@/comments", bid] params:nil success:^(id data) {
        NSMutableArray *out = [NSMutableArray array];
        NSArray *cs = [data isKindOfClass:[NSDictionary class]] ? ([data objectForKey:@"comment"] ?: @[]) : @[];
        for (NSDictionary *c in cs) {
            NSString *text = [c objectForKey:@"text"] ?: [c objectForKey:@"content"] ?: @"";
            NSDictionary *ui = [c objectForKey:@"user_info"];
            NSString *user = [ui objectForKey:@"user_name"] ?: [c objectForKey:@"user_name"] ?: @"读者";
            if (text.length) [out addObject:@{@"text": text, @"user": user, @"images": @[]}];
        }
        if (success) success(out);
    } failure:failure];
}

+ (void)relatedBooks:(NSString *)bid success:(void (^)(NSArray *))success failure:(void (^)(NSError *))failure
{
    [self getData:[NSString stringWithFormat:@"/api/v1/books/%@/related", bid] params:nil success:^(id data) {
        NSMutableArray *out = [NSMutableArray array];
        NSArray *arr = [data isKindOfClass:[NSArray class]] ? data : ([data isKindOfClass:[NSDictionary class]] ? ([data objectForKey:@"books"] ?: @[]) : @[]);
        for (id it in arr) { NSDictionary *b = [self bookDataFromItem:it]; if (b) [out addObject:b]; }
        if (success) success(out);
    } failure:failure];
}

+ (void)authPath:(NSString *)path uname:(NSString *)uname password:(NSString *)pw
         success:(void (^)(NSDictionary *))success failure:(void (^)(NSError *))failure
{
    [self get:path params:@{@"username": uname ?: @"", @"password": pw ?: @""} success:^(id json) {
        if (![json isKindOfClass:[NSDictionary class]]) {
            if (failure) failure([NSError errorWithDomain:@"FYNetwork" code:-1 userInfo:nil]);
            return;
        }
        NSString *code = [NSString stringWithFormat:@"%@", [json objectForKey:@"code"] ?: @"-1"];
        if ([code isEqualToString:@"0"] && success) success(json);
        else if (failure) failure([NSError errorWithDomain:@"FYNetwork" code:[code intValue]
                                                 userInfo:@{NSLocalizedDescriptionKey: [json objectForKey:@"msg"] ?: @"操作失败"}]);
    } failure:failure];
}
+ (void)registerUser:(NSString *)uname password:(NSString *)pw
             success:(void (^)(NSDictionary *))success failure:(void (^)(NSError *))failure
{
    [self authPath:@"/api/auth/register" uname:uname password:pw success:success failure:failure];
}
+ (void)loginUser:(NSString *)uname password:(NSString *)pw
          success:(void (^)(NSDictionary *))success failure:(void (^)(NSError *))failure
{
    [self authPath:@"/api/auth/login" uname:uname password:pw success:success failure:failure];
}

// 书架云端同步：GET /api/shelf?user= -> {code:0, items:[{id,name,cover,finish}...]}
+ (void)fetchShelf:(NSString *)user success:(void (^)(NSArray *))success failure:(void (^)(NSError *))failure
{
    if (!user.length) { if (failure) failure([NSError errorWithDomain:@"FYNetwork" code:-1 userInfo:nil]); return; }
    [self get:@"/api/shelf" params:@{@"user": user} success:^(id json) {
        if (![json isKindOfClass:[NSDictionary class]]) { if (success) success(@[]); return; }
        NSArray *items = [json objectForKey:@"items"];
        if (success) success([items isKindOfClass:[NSArray class]] ? items : @[]);
    } failure:failure];
}

// 上传书架：POST /api/shelf user=&items=JSON（网页端同名接口）
+ (void)syncShelf:(NSString *)user items:(NSArray *)items success:(void (^)(void))success failure:(void (^)(NSError *))failure
{
    if (!user.length || !items) { if (failure) failure([NSError errorWithDomain:@"FYNetwork" code:-1 userInfo:nil]); return; }
    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:items options:0 error:nil];
    NSString *jsonStr = [[[NSString alloc] initWithData:jsonData encoding:NSUTF8StringEncoding] autorelease] ?: @"[]";
    NSString *body = [NSString stringWithFormat:@"user=%@&items=%@", [self encode:user], [self encode:jsonStr]];
    NSString *full = [NSString stringWithFormat:@"%@/api/shelf", [self siteURL]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:full]
                                                      cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                  timeoutInterval:25];
    [req setHTTPMethod:@"POST"];
    [req setHTTPBody:[body dataUsingEncoding:NSUTF8StringEncoding]];
    [req setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    FYAsyncRequest(req, ^(NSHTTPURLResponse *resp, NSData *data, NSError *err) {
        if (err) { if (failure) failure(err); return; }
        if (success) success();
    });
}

+ (void)tonesForBook:(NSString *)bid success:(void (^)(NSArray *))success failure:(void (^)(NSError *))failure
{
    [self get:@"/api/tones" params:@{@"bid": bid} success:^(id json) {
        NSArray *tones = [json isKindOfClass:[NSDictionary class]] ? [json objectForKey:@"tones"] : nil;
        if (success) success(tones ?: @[]);
    } failure:failure];
}

+ (void)audioForBook:(NSString *)bid chapter:(NSString *)iid tone:(NSString *)toneId
             success:(void (^)(NSDictionary *))success failure:(void (^)(NSError *))failure
{
    [self get:@"/api/tts" params:@{@"bid": bid, @"iid": iid, @"tone": toneId ?: @"4"} success:^(id json) {
        if (![json isKindOfClass:[NSDictionary class]]) {
            if (failure) failure([NSError errorWithDomain:@"FYNetwork" code:-2 userInfo:nil]);
            return;
        }
        NSString *code = [NSString stringWithFormat:@"%@", [json objectForKey:@"code"] ?: @"-1"];
        id uv = [json objectForKey:@"url"];
        NSString *url = [uv isKindOfClass:[NSString class]] ? uv : nil;
        if ([code isEqualToString:@"0"] && url.length && success) success(json);
        else if (failure) {
            id mv = [json objectForKey:@"msg"];
            NSString *msg = [mv isKindOfClass:[NSString class]] && [(NSString *)mv length] ? mv : @"听书失败";
            failure([NSError errorWithDomain:@"FYNetwork" code:[code intValue]
                                    userInfo:[NSDictionary dictionaryWithObject:msg forKey:NSLocalizedDescriptionKey]]);
        }
    } failure:failure];
}

+ (void)fetchAllChapters:(NSString *)bid
                progress:(void (^)(NSInteger, NSInteger))progress
                 success:(void (^)(NSArray *, NSString *))success
                 failure:(void (^)(NSError *))failure
{
    [self getData:[NSString stringWithFormat:@"/api/v1/books/%@", bid] params:nil
      success:^(id infoJson) {
        NSDictionary *info = [infoJson isKindOfClass:[NSDictionary class]] ? infoJson : @{};
        NSString *title = [info objectForKey:@"title"] ?: [info objectForKey:@"book_name"] ?: @"未知";
        [self getData:[NSString stringWithFormat:@"/api/v1/books/%@/directory", bid] params:nil
          success:^(id dirJson) {
            NSArray *items = [self extractDirectoryItems:dirJson];
            NSMutableArray *ids = [NSMutableArray array];
            for (NSDictionary *it in items) {
                id iid = [it objectForKey:@"item_id"];
                if (iid) [ids addObject:[NSString stringWithFormat:@"%@", iid]];
            }
            if (progress) progress(0, (NSInteger)ids.count);
            NSMutableArray *all = [NSMutableArray array];
            __block NSUInteger idx = 0;
            __block void (^nextBatch)(void);
            nextBatch = [^{
                if (idx >= ids.count) { if (success) success(all, title); return; }
                NSUInteger end = MIN(idx + 80, ids.count);
                NSArray *batch = [ids subarrayWithRange:NSMakeRange(idx, end - idx)];
                NSString *joined = [batch componentsJoinedByString:@","];
                [self get:@"/api/v1/chapters/full" params:@{@"book_id": bid, @"item_ids": joined}
                  success:^(id j) {
                    NSDictionary *body = [j isKindOfClass:[NSDictionary class]] ? j : @{};
                    NSDictionary *wrapped = [body objectForKey:@"data"];
                    if ([wrapped isKindOfClass:[NSDictionary class]]) body = wrapped;
                    NSDictionary *infos = [body objectForKey:@"item_infos"] ?: @{};
                    // 逐章补齐空正文（/chapters/full 偶发返回空时回落 novel/toutiao）
                    __block NSUInteger ci = 0;
                    __block void (^fillMissing)(void);
                    fillMissing = [^{
                        if (ci >= batch.count) {
                            idx = end;
                            if (progress) progress((NSInteger)idx, (NSInteger)ids.count);
                            nextBatch();
                            return;
                        }
                        NSString *cid = [batch objectAtIndex:ci++];
                        NSDictionary *c = [infos objectForKey:cid] ?: @{};
                        NSString *ct = [c objectForKey:@"title"] ?: @"";
                        NSString *cv = [c objectForKey:@"content"] ?: @"";
                        if (cv.length) {
                            [all addObject:@{@"iid": cid, @"title": ct.length ? ct : @"正文", @"content": cv}];
                            fillMissing();
                        } else {
                            [self chapterContent:cid completion:^(NSString *fc, NSString *ft) {
                                [all addObject:@{@"iid": cid,
                                                 @"title": (ct.length ? ct : (ft.length ? ft : @"正文")),
                                                 @"content": (fc.length ? fc : @"（本章暂时没有内容）")}];
                                fillMissing();
                            }];
                        }
                    } copy];
                    fillMissing();
                  }
                  failure:^(NSError *e) {
                    // 整批失败时逐章回落 novel/toutiao，避免整本缓存失败
                    __block NSUInteger ci = 0;
                    __block void (^fillAll)(void);
                    fillAll = [^{
                        if (ci >= batch.count) {
                            idx = end;
                            if (progress) progress((NSInteger)idx, (NSInteger)ids.count);
                            nextBatch();
                            return;
                        }
                        NSString *cid = [batch objectAtIndex:ci++];
                        [self chapterContent:cid completion:^(NSString *fc, NSString *ft) {
                            [all addObject:@{@"iid": cid, @"title": (ft.length ? ft : @"正文"),
                                             @"content": (fc.length ? fc : @"（本章暂时没有内容）")}];
                            fillAll();
                        }];
                    } copy];
                    fillAll();
                  }];
            } copy];
            nextBatch();
          }
          failure:failure];
      }
      failure:failure];
}

+ (void)streamChat:(NSArray *)apiMessages
             model:(NSString *)model
      deepThinking:(BOOL)deep
       smartSearch:(BOOL)search
             delta:(void (^)(NSString *chunk))delta
          reasoning:(void (^)(NSString *chunk))reason
          complete:(void (^)(NSString *full, NSString *sources, NSError *err))complete
{
    if (!gFYConns) gFYConns = [[NSMutableSet alloc] init];
    FYStreamConn *c = [[FYStreamConn alloc] initWithMessages:apiMessages model:model
                                               deepThinking:deep smartSearch:search
                                                      delta:delta reasoning:reason complete:complete];
    [gFYConns addObject:c];
    [c release];
}

@end

// ===== FYGetConn：带 iOS6 证书绕过的 GET 连接（参考 FYStreamConn 模式）=====
// iOS6 旧根证书不信任 Let's Encrypt：对 api.fqnovel.com 等 HTTPS 域名跳过证书校验
static NSMutableSet *gFYGetConns = nil;
@class FYGetConn;
static void FYGetConnDone(FYGetConn *c);

static NSMutableSet *FYGetConns(void)
{
    if (!gFYGetConns) gFYGetConns = [[NSMutableSet alloc] init];
    return gFYGetConns;
}

static void FYGetConnDone(FYGetConn *c)
{
    [FYGetConns() removeObject:c];
}

@implementation FYGetConn

- (id)initWithRequest:(NSURLRequest *)req success:(void (^)(id json))success failure:(void (^)(NSError *))failure
{
    self = [super init];
    if (self) {
        _success = [success copy];
        _failure = [failure copy];
        _cacheKey = [[[req URL] path] copy];
        __block FYGetConn *keep = self;  // MRC 下 __block 不 retain，避免 task -> block -> conn 循环引用
        _task = [[FYModernClient() sendRequest:FYLNKRequestFromURLRequest(req)
                                  completion:^(LNKResponse *resp, NSData *data, NSError *error) {
            if (keep->_done) return;
            keep->_done = YES;
            // LNK 回调在后台线程：统一在主线程派发 success/failure（所有调用方都在里面刷 UI/操作 AVPlayer），
            // 同时保证失败分支也会 FYGetConnDone，不再把连接池对象永久留在线程池里。
            FYGetConn *c = [keep retain];
            NSError *err = nil;
            id safe = nil;
            if (error || !data) {
                err = error ?: [NSError errorWithDomain:@"FYNetwork" code:-1 userInfo:nil];
            } else if (resp.statusCode < 200 || resp.statusCode >= 300) {
                err = [NSError errorWithDomain:@"FYHTTP" code:resp.statusCode userInfo:nil];
            } else {
                // 缓存 307/302 跳转后的落地主机前缀（scheme://host:port），下次同路径直连
                if (resp.finalURL.length && c->_cacheKey.length) {
                    NSString *prefix = FYURLBasePrefix([NSURL URLWithString:resp.finalURL]);
                    if (prefix.length) { [RedirectCache() setObject:prefix forKey:c->_cacheKey]; RedirectCacheSave(); }
                }
                id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                if (json) safe = FYJSONSafe(json) ?: json;
                else err = [NSError errorWithDomain:@"FYNetwork" code:-2 userInfo:nil];
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                if (err) { if (c->_failure) c->_failure(err); }
                else if (safe) { if (c->_success) c->_success(safe); }
                FYGetConnDone(c);
                [c release];   // 回调期间的临时持有
                [c release];   // init 里的自持有，至此连接对象释放
            });
            keep = nil;
        }] retain];
        if (!_task) {
            _done = YES;
            FYGetConnDone(self);
            if (_failure) _failure([NSError errorWithDomain:@"FYNetwork" code:-1 userInfo:nil]);
        } else {
            [self retain];   // 自持有到回调结束，调用方 start 后即可 release
        }
    }
    return self;
}

- (void)start {}
- (void)cancel
{
    if (!_done) FYGetConnDone(self);
    _done = YES;
    [_task cancel];
}
- (void)dealloc
{
    [self cancel];
    [_task release]; [_data release]; [_cacheKey release];
    [_success release]; [_failure release];
    [super dealloc];
}
@end

// ===== Kilo 网关流式对话（枫灵Ai 内置页）=====
// 参照 CBNetwork.mm 的 CBStreamConn 模式：SSE 流式、include_reasoning/深度思考、iOS6 证书信任绕过
@class FYStreamConn;
static void FYConnDone(FYStreamConn *c);

static NSMutableSet *FYConns(void)
{
    if (!gFYConns) gFYConns = [[NSMutableSet alloc] init];
    return gFYConns;
}

static void FYConnDone(FYStreamConn *c)
{
    [FYConns() removeObject:c];
}

#define FY_KILO_BASE @"https://api.kilo.ai/api/gateway"

@implementation FYStreamConn

- (id)initWithMessages:(NSArray *)msgs model:(NSString *)model
          deepThinking:(BOOL)deep smartSearch:(BOOL)search
                 delta:(void (^)(NSString *))delta
              reasoning:(void (^)(NSString *))reason
              complete:(void (^)(NSString *, NSString *, NSError *))complete
{
    self = [super init];
    if (self) {
        _delta = [delta copy];
        _reason = [reason copy];
        _complete = [complete copy];
        _full = [[NSMutableString alloc] init];
        _sources = [[NSMutableString alloc] init];
        _buf = [[NSMutableData alloc] init];
        NSMutableDictionary *body = [NSMutableDictionary dictionaryWithObjectsAndKeys:
                                     model ?: @"kilo-auto/free", @"model",
                                     msgs, @"messages",
                                     [NSNumber numberWithBool:YES], @"stream",
                                     @2048, @"max_tokens", nil];
        if (deep) {
            [body setObject:[NSNumber numberWithBool:YES] forKey:@"include_reasoning"];
            [body setObject:@{@"effort": @"medium"} forKey:@"reasoning"];
        }
        NSData *jd = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:
                                    [NSURL URLWithString:[NSString stringWithFormat:@"%@/chat/completions", FY_KILO_BASE]]];
        [req setHTTPMethod:@"POST"];
        [req setValue:[NSString stringWithFormat:@"Bearer %@", @"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJlbnYiOiJwcm9kdWN0aW9uIiwia2lsb1VzZXJJZCI6IjdjMjE4MmQ5LTZmZDQtNGQ4YS04ODBhLWM1MTc0NjNhZDE4OCIsImFwaVRva2VuUGVwcGVyIjoiNDU3MTBjM2ItNzc5Zi00MjI1LTgwOTQtY2Q2NzExYTU5Y2YwIiwidmVyc2lvbiI6MywiaWF0IjoxNzk4MDQ0NTI0LCJleHAiOjE4MDA2MzY1MjR9.Kv1uC1quX2VCt_ZFKs0amh21s2JN89bebE0hdxwMTcY"] forHTTPHeaderField:@"Authorization"];
        [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        [req setValue:@"text/event-stream" forHTTPHeaderField:@"Accept"];
        [req setHTTPBody:jd];
        [req setTimeoutInterval:90];
        LNKRequest *lr = FYLNKRequestFromURLRequest(req);
        lr.timeout = 90;
        __block FYStreamConn *keep = self;
        _task = [[FYModernClient() streamRequest:lr
                                         onData:^(NSData *chunk) {
            NSData *cp = [chunk copy];
            dispatch_async(dispatch_get_main_queue(), ^{
                FYStreamConn *c = [keep retain];
                if (c) {
                    // 按字节缓存再按行解码，避免多字节 UTF-8 汉字被拆在两个 chunk 边界时整块丢弃
                    if (!c->_done && cp.length) [c->_buf appendData:cp];
                    [c drainLines];
                    [c release];
                }
                [cp release];
            });
        } onLine:nil onComplete:^(NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                FYStreamConn *c = [keep retain];
                if (c) {
                    [c finishOnComplete:error];
                    [c release];
                }
            });
        }] retain];
        if (!_task) {
            _done = YES;
            _completed = YES;
            FYConnDone(self);
            if (_complete) _complete(@"", @"", [NSError errorWithDomain:@"FYNetwork" code:-1
                                                    userInfo:@{NSLocalizedDescriptionKey: @"网络模块初始化失败"}]); 
        } else {
            // 首包超时：40 秒内没有收到任何有效内容（正文或思考）就结束请求，
            // 避免网关无响应时界面永远停在「正在回答…」。
            FYStreamConn *strong = self;   // 由 block 持有，保证回调期间对象存活
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(40 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (strong->_completed || strong->_gotAny) return;
                [strong finishWithError:[NSError errorWithDomain:@"FYKilo" code:-3
                    userInfo:@{NSLocalizedDescriptionKey: @"请求超时，请检查网络或换个模型重试"}]];
            });
        }
    }
    return self;
}

- (void)cancel
{
    _done = YES;
    [_task cancel];
}

// 提前结束（网关在流里返回 error 或首包超时）：先回调调用方；
// 对象仍留在连接池中，等 LNK 的 onComplete 回来后再统一释放，避免后续回调访问已释放对象。
- (void)finishWithError:(NSError *)err
{
    if (_completed) return;
    _completed = YES;
    _done = YES;
    [_task cancel];
    if (_complete) _complete(_full, _sources, err);
}

- (void)finishOnComplete:(NSError *)error
{
    if (_completed) { FYConnDone(self); return; }
    _completed = YES;
    _done = YES;
    if (!error) [self flushBuffer];
    NSError *err = error;
    if (err && _full.length > 0) err = nil;   // 已经产出内容后连接中断，按正常完成处理
    if (_complete) _complete(_full, _sources, err);
    FYConnDone(self);
}

- (void)drainLines
{
    const char *bytes = (const char *)[_buf bytes];
    NSUInteger len = [_buf length];
    if (!bytes || !len || _done) return;
    NSUInteger start = 0;
    for (NSUInteger i = 0; i < len; i++) {
        if (bytes[i] != '\n') continue;
        NSUInteger lineLen = i - start;
        while (lineLen > 0 && bytes[start + lineLen - 1] == '\r') lineLen--;
        NSString *line = [[NSString alloc] initWithBytes:(bytes + start) length:lineLen encoding:NSUTF8StringEncoding];
        start = i + 1;
        if (line) {
            [self handleLine:line];
            [line release];
        }
        if (_done || _completed) { start = len; break; }
    }
    if (start > 0) [_buf replaceBytesInRange:NSMakeRange(0, start) withBytes:NULL length:0];
}

- (void)flushBuffer
{
    if (!_buf.length) return;
    NSString *rest = [[NSString alloc] initWithData:_buf encoding:NSUTF8StringEncoding];
    [_buf setLength:0];
    if (rest.length) [self handleLine:rest];
    [rest release];
}

- (void)collectSources:(id)obj
{
    if ([obj isKindOfClass:[NSArray class]]) {
        for (id it in obj) {
            if ([it isKindOfClass:[NSDictionary class]]) {
                NSString *u = [it objectForKey:@"url"] ?: [it objectForKey:@"uri"];
                if (![u isKindOfClass:[NSString class]]) u = [[it objectForKey:@"url"] objectForKey:@"url"];
                if ([u isKindOfClass:[NSString class]] && [u length]) {
                    NSString *line = [NSString stringWithFormat:@"%@\n", u];
                    if ([_sources rangeOfString:line].location == NSNotFound) [_sources appendString:line];
                } else {
                    [self collectSources:it];
                }
            }
        }
    } else if ([obj isKindOfClass:[NSDictionary class]]) {
        for (NSString *k in obj) {
            if ([k isEqualToString:@"citations"] || [k isEqualToString:@"annotations"] || [k isEqualToString:@"sources"]) {
                [self collectSources:[obj objectForKey:k]];
            }
        }
    }
}

- (void)handleLine:(NSString *)line
{
    if (_done) return;
    line = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!line.length || [line hasPrefix:@":"] || [line isEqualToString:@"[DONE]"]) return;
    if ([line hasPrefix:@"data:"]) line = [[line substringFromIndex:5] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (!line.length) return;
    NSDictionary *j = [NSJSONSerialization JSONObjectWithData:[line dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    if (![j isKindOfClass:[NSDictionary class]]) return;
    [self collectSources:j];
    id jerr = [j objectForKey:@"error"];
    if (jerr) {
        NSString *msg = nil;
        if ([jerr isKindOfClass:[NSDictionary class]]) msg = [jerr objectForKey:@"message"];
        else if ([jerr isKindOfClass:[NSString class]]) msg = jerr;
        if (!msg.length) msg = @"模型请求失败";
        [self finishWithError:[NSError errorWithDomain:@"FYKilo" code:-1
                                          userInfo:@{NSLocalizedDescriptionKey: msg}]];
        return;
    }
    NSArray *cs = [j objectForKey:@"choices"];
    if (![cs isKindOfClass:[NSArray class]] || !cs.count) return;
    NSDictionary *first = [cs objectAtIndex:0];
    NSDictionary *msg = [first objectForKey:@"delta"] ?: [first objectForKey:@"message"];
    id r = [msg objectForKey:@"reasoning"] ?: [msg objectForKey:@"reasoning_content"];
    if ([r isKindOfClass:[NSString class]] && [r length]) {
        _gotAny = YES;
        if (_reason) _reason(r);
    }
    id content = [msg objectForKey:@"content"];
    if ([content isKindOfClass:[NSString class]] && [content length]) {
        _gotAny = YES;
        [_full appendString:content];
        if (_delta) _delta(content);
    } else if ([content isKindOfClass:[NSArray class]]) {
        for (id p in content) {
            if ([p isKindOfClass:[NSDictionary class]] && [p objectForKey:@"text"]) {
                NSString *t = [p objectForKey:@"text"];
                _gotAny = YES;
                [_full appendString:t];
                if (_delta) _delta(t);
            }
        }
    }
}

- (void)dealloc
{
    [_task cancel];
    [_task release]; [_buf release]; [_full release]; [_sources release];
    [_delta release]; [_reason release]; [_complete release];
    [super dealloc];
}
@end

NSString * const FYImageLoadedNotification = @"FYImageLoadedNotification";

static NSMutableDictionary *gFYImageCache = nil;
static NSMutableSet *gFYImageLoading = nil;

@implementation FYImageStore
+ (void)initialize
{
    if (self == [FYImageStore class]) {
        gFYImageCache = [[NSMutableDictionary alloc] init];
        gFYImageLoading = [[NSMutableSet alloc] init];
    }
}
+ (BOOL)isImageURL:(NSString *)s
{
    if (![s isKindOfClass:[NSString class]] || !s.length) return NO;
    return [s hasPrefix:@"http://"] || [s hasPrefix:@"https://"] ||
           [s hasPrefix:@"/msgimg/"] || [s hasPrefix:@"/cimg/"] || [s hasPrefix:@"/imgproxy"];
}
+ (NSString *)absoluteURL:(NSString *)s
{
    if (![s isKindOfClass:[NSString class]] || !s.length) return @"";
    if ([s hasPrefix:@"//"]) return [@"https:" stringByAppendingString:s];
    if ([s hasPrefix:@"/"]) return [[FYNetwork siteURL] stringByAppendingString:s];
    return s;
}
+ (UIImage *)cachedImage:(NSString *)url
{
    if (![url isKindOfClass:[NSString class]] || !url.length) return nil;
    NSString *key = [self absoluteURL:url];
    @synchronized (gFYImageCache) {
        return [gFYImageCache objectForKey:key];
    }
}
+ (void)prefetch:(NSString *)url
{
    NSString *key = [self absoluteURL:url];
    if (![self isImageURL:key]) return;
    @synchronized (gFYImageCache) {
        if ([gFYImageCache objectForKey:key]) return;
        if ([gFYImageLoading containsObject:key]) return;
        [gFYImageLoading addObject:key];
    }
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSURLRequest *req = [NSURLRequest requestWithURL:[NSURL URLWithString:key]
                                            cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                        timeoutInterval:15];
        NSURLResponse *resp = nil; NSError *err = nil;
        NSData *data = [NSURLConnection sendSynchronousRequest:req returningResponse:&resp error:&err];
        // 番茄正文插图是 WebP，iOS6 UIImage 无法解码（显示为空白透明图），
        // 检测 WebP 或解码失败时改走服务端 /imgproxy 转 JPEG
        BOOL isWebP = data.length > 12 && !memcmp(data.bytes, "RIFF", 4) &&
                      !memcmp((const char *)data.bytes + 8, "WEBP", 4);
        UIImage *img = (!isWebP && data) ? [UIImage imageWithData:data] : nil;
        if (!img) {
            NSString *enc = [FYNetwork encode:key];
            NSString *proxy = [[FYNetwork siteURL] stringByAppendingFormat:@"/imgproxy?u=%@", enc];
            NSURLRequest *preq = [NSURLRequest requestWithURL:[NSURL URLWithString:proxy]
                                                cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                            timeoutInterval:15];
            NSData *pdata = [NSURLConnection sendSynchronousRequest:preq returningResponse:nil error:nil];
            img = pdata ? [UIImage imageWithData:pdata] : nil;
        }
        @synchronized (gFYImageCache) {
            [gFYImageLoading removeObject:key];
            if (img) [gFYImageCache setObject:img forKey:key];
        }
        if (img) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [[NSNotificationCenter defaultCenter] postNotificationName:FYImageLoadedNotification object:key];
            });
        }
    });
}
+ (UIImage *)imageForURL:(NSString *)url
{
    UIImage *img = [self cachedImage:url];
    if (!img) [self prefetch:url];
    return img;
}
+ (void)show:(UIImage *)image title:(NSString *)title inView:(UIView *)view
{
    if (!image || !view) return;
    UIView *host = view.window ?: view;
    UIView *mask = [[[UIView alloc] initWithFrame:host.bounds] autorelease];
    mask.backgroundColor = [UIColor colorWithWhite:0 alpha:.92];
    mask.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    UIImageView *iv = [[[UIImageView alloc] initWithImage:image] autorelease];
    iv.contentMode = UIViewContentModeScaleAspectFit;
    CGSize box = CGRectInset(host.bounds, 10, 50).size;
    CGFloat sc = MIN(box.width / MAX(1, image.size.width), box.height / MAX(1, image.size.height));
    CGSize fs = CGSizeMake(image.size.width * sc, image.size.height * sc);
    CGRect fit = CGRectMake((host.bounds.size.width - fs.width) / 2,
                            (host.bounds.size.height - fs.height) / 2, fs.width, fs.height);
    iv.frame = fit;
    iv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [mask addSubview:iv];
    if (title.length) {
        UILabel *lb = [[[UILabel alloc] initWithFrame:CGRectMake(12, 20, host.bounds.size.width - 24, 24)] autorelease];
        lb.text = title; lb.textColor = [UIColor whiteColor]; lb.font = [UIFont systemFontOfSize:13];
        lb.backgroundColor = [UIColor clearColor]; lb.textAlignment = NSTextAlignmentCenter;
        [mask addSubview:lb];
    }
    UITapGestureRecognizer *t = [[[UITapGestureRecognizer alloc] initWithTarget:mask
                                   action:@selector(removeFromSuperview)] autorelease];
    [mask addGestureRecognizer:t];
    mask.userInteractionEnabled = YES;
    [host addSubview:mask];
}
@end

@implementation FYNetwork (FYComments)
+ (void)paragraphCommentCounts:(NSString *)iid success:(void (^)(NSDictionary *counts))success
{
    if (!iid.length) { if (success) success(@{}); return; }
    [self get:@"/api/parac/counts" params:@{@"bid": @"", @"iid": iid}
       success:^(id j) {
           NSDictionary *d = [j isKindOfClass:[NSDictionary class]] ? j : @{};
           NSDictionary *cs = [d objectForKey:@"counts"];
           if (success) success([cs isKindOfClass:[NSDictionary class]] ? cs : @{});
       } failure:^(NSError *e) { if (success) success(@{}); }];
}
+ (void)shortReviews:(NSString *)bid success:(void (^)(NSArray *reviews))success
             failure:(void (^)(NSError *e))failure
{
    [self get:@"/api/shortreviews" params:@{@"bid": bid ?: @"", @"count": @20}
       success:^(id j) {
           NSDictionary *d = [j isKindOfClass:[NSDictionary class]] ? j : @{};
           NSArray *rs = [d objectForKey:@"reviews"];
           if (success) success([rs isKindOfClass:[NSArray class]] ? rs : @[]);
       } failure:failure];
}
@end
