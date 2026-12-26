#import "FYNetwork.h"
#import "FYOfflineStore.h"
#import <UIKit/UIKit.h>
#import <ImageIO/ImageIO.h>

static NSString *gBaseURL = @"";

// API 307/302 重定向地址缓存：path -> 最终落地主机前缀(scheme://host:port)，避免每次打开书/章节都走一次重定向往返
// 注意：变量名与函数名不能同名（否则 "redefinition as different kind of symbol" 编译失败）
static NSMutableDictionary *gRedirectCacheDict = nil;

static NSMutableDictionary *RedirectCache(void)
{
    if (!gRedirectCacheDict) gRedirectCacheDict = [[NSMutableDictionary alloc] init];
    return gRedirectCacheDict;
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

static NSMutableSet *gFYConns = nil;  // FYStreamConn 连接池，供 +streamChat: 使用

@interface FYGetConn : NSObject <NSURLConnectionDelegate, NSURLConnectionDataDelegate>
{
    NSURLConnection *_conn;
    NSMutableData *_data;
    void (^_success)(id json);
    void (^_failure)(NSError *);
    BOOL _done;
}
- (id)initWithRequest:(NSURLRequest *)req success:(void (^)(id json))success failure:(void (^)(NSError *))failure;
- (void)start;
- (void)cancel;
@end

@interface FYStreamConn : NSObject <NSURLConnectionDelegate, NSURLConnectionDataDelegate>
{
    NSURLConnection *_conn;
    NSMutableData *_buf;
    NSMutableString *_partial;
    NSMutableString *_full;
    NSMutableString *_sources;
    void (^_delta)(NSString *);
    void (^_reason)(NSString *);
    void (^_complete)(NSString *, NSString *, NSError *);
    BOOL _done;
}
- (id)initWithMessages:(NSArray *)msgs model:(NSString *)model
          deepThinking:(BOOL)deep smartSearch:(BOOL)search
                 delta:(void (^)(NSString *))delta
              reasoning:(void (^)(NSString *))reason
              complete:(void (^)(NSString *, NSString *, NSError *))complete;
- (void)cancel;
@end

@implementation FYNetwork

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

+ (void)checkUpdate:(void (^)(NSString *, NSString *, NSString *))success
           failure:(void (^)(NSError *))failure
{
    // 特供版：独立纯净版，不做在线更新检查
}

+ (void)fetchSync:(NSString *)user success:(void (^)(NSArray *, NSDictionary *))success failure:(void (^)(NSError *))failure
{
    // 特供版：纯本机存储，不做云端同步
}

+ (void)uploadSync:(NSString *)user shelf:(NSArray *)shelf progress:(NSArray *)progress success:(void (^)(void))success failure:(void (^)(NSError *))failure
{
    // 特供版：纯本机存储，不做云端同步
}

+ (void)fetchMessages:(NSString *)user success:(void (^)(NSArray *))success failure:(void (^)(NSError *))failure
{
    // 特供版：不连接消息中心
}

+ (void)sendMessage:(NSString *)text user:(NSString *)user success:(void (^)(void))success failure:(void (^)(NSError *))failure
{
    // 特供版：不连接消息中心
}

+ (void)directory:(NSString *)bid success:(void (^)(NSArray *))success failure:(void (^)(NSError *))failure
{
    // 特供版：纯本机存储，不走官方 API
    if (success) success(@[]);
}
+ (void)comicImages:(NSString *)iid bookId:(NSString *)bid success:(void (^)(NSArray *))success failure:(void (^)(NSError *))failure
{
    // 特供版：纯本机存储，不走官方 API
    if (success) success(@[]);
}
+ (void)bookMeta:(NSArray *)bids success:(void (^)(NSDictionary *))success failure:(void (^)(NSError *))failure
{
    // 特供版：纯本机存储，不走官方 API
    if (success) success(@{});
}

+ (void)paraComments:(NSString *)bid iid:(NSString *)iid para:(NSInteger)para
            success:(void (^)(NSArray *))success failure:(void (^)(NSError *))failure
{
    // 特供版：纯本机存储，段评在本地
    if (success) success([FYOfflineStore paraCommentsFor:bid iid:iid para:para]);
}

+ (void)importFQShelf:(NSString *)cookie proxy:(NSString *)proxy
          success:(void (^)(NSArray *))success failure:(void (^)(NSError *))failure
{
    // 特供版：纯本机存储，不走官方 API
    if (success) success(@[]);
}

+ (void)sendParaComment:(NSString *)bid iid:(NSString *)iid para:(NSInteger)para text:(NSString *)text
                success:(void (^)(void))success failure:(void (^)(NSError *))failure
{
    // 特供版：段评保存到本地
    [FYOfflineStore addParaComment:text forBook:bid iid:iid para:para];
    if (success) success();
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
    [NSURLConnection sendAsynchronousRequest:req queue:[NSOperationQueue mainQueue]
                           completionHandler:^(NSURLResponse *resp, NSData *data, NSError *err) {
        UIImage *img = (err || !data) ? nil : FYDownsample(data, size);
        if (img) {
            [CoverCache() setObject:img forKey:url cost:img.size.width * img.size.height * 4];
        }
        completion(img);
    }];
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
+ (void)setBaseURL:(NSString *)url { (void)url; }  // 特供版：写死官方直连，忽略任何切换请求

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

+ (void)get:(NSString *)path params:(NSDictionary *)params
    success:(void (^)(id json))success failure:(void (^)(NSError *error))failure
{
    // 优先用缓存的重定向后主机前缀，避免每次打开书/章节都走一次 307 重定向往返
    // 注意：缓存的是主机前缀(scheme://host:port)，不是完整URL，再拼 path 才正确
    NSString *cached = [RedirectCache() objectForKey:path];
    NSString *base = cached ?: gBaseURL;
    NSString *full = [NSString stringWithFormat:@"%@%@%@", base, path, [self queryString:params]];
    NSURLRequest *req = [NSURLRequest requestWithURL:[NSURL URLWithString:full]
                                    cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                timeoutInterval:25];
    FYGetConn *conn = [[FYGetConn alloc] initWithRequest:req success:success failure:failure];
    [conn start];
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
    // 特供版：纯本机存储，不走官方 API
    if (success) success(@[]);
}

+ (void)searchSuggest:(NSString *)keyword success:(void (^)(NSArray *))success failure:(void (^)(NSError *))failure
{
    // 特供版：纯本机存储，不走官方 API
    if (success) success(@[]);
}

+ (void)hotSearch:(void (^)(NSArray *))success failure:(void (^)(NSError *))failure
{
    // 特供版：纯本机存储，不走官方 API
    if (success) success(@[]);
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
    // 特供版：纯本机存储，不走官方 API
    if (success) success(@{@"rank": @[], @"recommend": @[]});
}

+ (void)rankBooks:(void (^)(NSArray *))success failure:(void (^)(NSError *))failure
{
    // 特供版：纯本机存储，不走官方 API
    if (success) success(@[]);
}

+ (void)bookDetail:(NSString *)bid success:(void (^)(NSDictionary *))success failure:(void (^)(NSError *))failure
{
    // 特供版：纯本机存储，不走官方 API
    if (success) success(@{});
}

+ (void)bookComments:(NSString *)bid success:(void (^)(NSArray *))success failure:(void (^)(NSError *))failure
{
    // 特供版：纯本机存储，不走官方 API
    if (success) success(@[]);
}

+ (void)relatedBooks:(NSString *)bid success:(void (^)(NSArray *))success failure:(void (^)(NSError *))failure
{
    // 特供版：纯本机存储，不走官方 API
    if (success) success(@[]);
}

+ (void)authPath:(NSString *)path uname:(NSString *)uname password:(NSString *)pw
         success:(void (^)(NSDictionary *))success failure:(void (^)(NSError *))failure
{
    // 特供版：不连接官方鉴权
    if (failure) failure([NSError errorWithDomain:@"FYNetwork" code:-1 userInfo:@{NSLocalizedDescriptionKey: @"特供版纯本地，不支持登录注册"}]);
}
+ (void)registerUser:(NSString *)uname password:(NSString *)pw
             success:(void (^)(NSDictionary *))success failure:(void (^)(NSError *))failure
{
    // 特供版：不连接官方鉴权
    if (failure) failure([NSError errorWithDomain:@"FYNetwork" code:-1 userInfo:@{NSLocalizedDescriptionKey: @"特供版纯本地，不支持登录注册"}]);
}
+ (void)loginUser:(NSString *)uname password:(NSString *)pw
         success:(void (^)(NSDictionary *))success failure:(void (^)(NSError *))failure
{
    // 特供版：不连接官方鉴权
    if (failure) failure([NSError errorWithDomain:@"FYNetwork" code:-1 userInfo:@{NSLocalizedDescriptionKey: @"特供版纯本地，不支持登录注册"}]);
}

// 书架云端同步：GET /api/shelf?user= -> {code:0, items:[{id,name,cover,finish}...]}
+ (void)fetchShelf:(NSString *)user success:(void (^)(NSArray *))success failure:(void (^)(NSError *))failure
{
    // 特供版：纯本机存储，不走官方 API
    if (success) success(@[]);
}

// 上传书架：POST /api/shelf user=&items=JSON（网页端同名接口）
+ (void)syncShelf:(NSString *)user items:(NSArray *)items success:(void (^)(void))success failure:(void (^)(NSError *))failure
{
    // 特供版：纯本机存储，不做云端同步
}

+ (void)tonesForBook:(NSString *)bid success:(void (^)(NSArray *))success failure:(void (^)(NSError *))failure
{
    // 特供版：纯本机存储，不走官方 API
    if (success) success(@[]);
}

+ (void)audioForBook:(NSString *)bid chapter:(NSString *)iid tone:(NSString *)toneId
             success:(void (^)(NSDictionary *))success failure:(void (^)(NSError *))failure
{
    // 特供版：纯本机存储，不走官方 API
    if (failure) failure([NSError errorWithDomain:@"FYNetwork" code:-1 userInfo:@{NSLocalizedDescriptionKey: @"特供版纯本地，不支持听书"}]);
}

+ (void)fetchAllChapters:(NSString *)bid
                progress:(void (^)(NSInteger, NSInteger))progress
                 success:(void (^)(NSArray *, NSString *))success
                 failure:(void (^)(NSError *))failure
{
    // 特供版：纯本机存储，不走官方 API
    if (progress) progress(0, 0);
    if (success) success(@[], @"未知");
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
        _data = [[NSMutableData alloc] init];
        _conn = [[NSURLConnection alloc] initWithRequest:req delegate:self];
        if (!_conn) {
            _done = YES;
            FYGetConnDone(self);
            if (_failure) _failure([NSError errorWithDomain:@"FYNetwork" code:-1 userInfo:nil]);
        }
    }
    return self;
}

- (void)start
{
    if (!_conn) return;
}

- (void)cancel
{
    if (!_done) FYGetConnDone(self);
    _done = YES;
    [_conn cancel];
}

// iOS6 旧根证书不信任 Let's Encrypt：跳过证书校验，避免 SSL 错误
- (BOOL)connection:(NSURLConnection *)c canAuthenticateAgainstProtectionSpace:(NSURLProtectionSpace *)ps
{
    return [[ps authenticationMethod] isEqualToString:NSURLAuthenticationMethodServerTrust];
}

- (void)connection:(NSURLConnection *)c didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)ch
{
    if ([[[ch protectionSpace] authenticationMethod] isEqualToString:NSURLAuthenticationMethodServerTrust]) {
        [ch.sender useCredential:[NSURLCredential credentialForTrust:[[ch protectionSpace] serverTrust]]
             forAuthenticationChallenge:ch];
    } else {
        [ch.sender cancelAuthenticationChallenge:ch];
    }
}

- (void)connection:(NSURLConnection *)c didReceiveData:(NSData *)data
{
    if (_done) return;
    [_data appendData:data];
}

- (void)connectionDidFinishLoading:(NSURLConnection *)c
{
    if (_done) return;
    _done = YES;
    FYGetConnDone(self);
    id json = [NSJSONSerialization JSONObjectWithData:_data options:0 error:nil];
    if (json) {
        id safe = FYJSONSafe(json);
        if (_success) _success(safe ?: json);
    } else if (_failure) {
        _failure([NSError errorWithDomain:@"FYNetwork" code:-1 userInfo:nil]);
    }
}

- (void)connection:(NSURLConnection *)c didFailWithError:(NSError *)e
{
    if (_done) return;
    _done = YES;
    FYGetConnDone(self);
    if (_failure) _failure(e);
}

- (void)dealloc
{
    [self cancel];
    [_conn release]; [_data release];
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
        _partial = [[NSMutableString alloc] init];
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
        _conn = [[NSURLConnection alloc] initWithRequest:req delegate:self];
        if (!_conn) {
            _done = YES;
            FYConnDone(self);
            if (_complete) _complete(@"", @"", [NSError errorWithDomain:@"FYNetwork" code:-1 userInfo:nil]);
        }
    }
    return self;
}

- (void)cancel
{
    if (!_done) FYConnDone(self);
    _done = YES;
    [_conn cancel];
}

- (BOOL)connection:(NSURLConnection *)c canAuthenticateAgainstProtectionSpace:(NSURLProtectionSpace *)ps
{
    return [[ps authenticationMethod] isEqualToString:NSURLAuthenticationMethodServerTrust];
}

- (void)connection:(NSURLConnection *)c didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)ch
{
    if ([[[ch protectionSpace] authenticationMethod] isEqualToString:NSURLAuthenticationMethodServerTrust]) {
        [ch.sender useCredential:[NSURLCredential credentialForTrust:[[ch protectionSpace] serverTrust]]
             forAuthenticationChallenge:ch];
    } else {
        [ch.sender cancelAuthenticationChallenge:ch];
    }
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
    line = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!line.length || [line hasPrefix:@":"] || [line isEqualToString:@"[DONE]"]) return;
    if ([line hasPrefix:@"data:"]) line = [[line substringFromIndex:5] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (!line.length) return;
    NSDictionary *j = [NSJSONSerialization JSONObjectWithData:[line dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    if (![j isKindOfClass:[NSDictionary class]]) return;
    [self collectSources:j];
    if (j[@"error"]) {
        _done = YES;
        FYConnDone(self);
        if (_complete) _complete(_full, _sources, [NSError errorWithDomain:@"FYKilo" code:-1
                                                             userInfo:@{NSLocalizedDescriptionKey: [[j objectForKey:@"error"] objectForKey:@"message"] ?: @"模型请求失败"}]);
        return;
    }
    NSArray *cs = [j objectForKey:@"choices"];
    if (![cs isKindOfClass:[NSArray class]] || !cs.count) return;
    NSDictionary *first = [cs objectAtIndex:0];
    NSDictionary *msg = [first objectForKey:@"delta"] ?: [first objectForKey:@"message"];
    id r = [msg objectForKey:@"reasoning"] ?: [msg objectForKey:@"reasoning_content"];
    if ([r isKindOfClass:[NSString class]] && [r length] && _reason) _reason(r);
    id content = [msg objectForKey:@"content"];
    if ([content isKindOfClass:[NSString class]] && [content length]) {
        [_full appendString:content];
        if (_delta) _delta(content);
    } else if ([content isKindOfClass:[NSArray class]]) {
        for (id p in content) {
            if ([p isKindOfClass:[NSDictionary class]] && [p objectForKey:@"text"]) {
                NSString *t = [p objectForKey:@"text"];
                [_full appendString:t];
                if (_delta) _delta(t);
            }
        }
    }
}

- (void)connection:(NSURLConnection *)c didReceiveData:(NSData *)data
{
    if (_done) return;
    [_buf appendData:data];
    NSString *chunk = [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] autorelease];
    if (!chunk) return;
    [_partial appendString:chunk];
    while (YES) {
        NSRange r = [_partial rangeOfString:@"\n"];
        if (r.location == NSNotFound) break;
        NSString *line = [_partial substringToIndex:r.location];
        [_partial deleteCharactersInRange:NSMakeRange(0, r.location + 1)];
        [self handleLine:line];
        if (_done) return;
    }
}
- (void)connectionDidFinishLoading:(NSURLConnection *)c
{
    if (_done) return;
    if (_partial.length) [self handleLine:_partial];
    _done = YES;
    FYConnDone(self);
    if (_complete) _complete(_full, _sources, nil);
}
- (void)connection:(NSURLConnection *)c didFailWithError:(NSError *)e
{
    if (_done) return;
    _done = YES;
    FYConnDone(self);
    if (_complete) _complete(_full, _sources, e);
}
- (void)dealloc
{
    [self cancel];
    [_conn release]; [_buf release]; [_partial release]; [_full release]; [_sources release];
    [_delta release]; [_reason release]; [_complete release];
    [super dealloc];
}
@end
