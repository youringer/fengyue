#import "CBNetwork.h"

static NSMutableSet *gConns = nil;
@class CBStreamConn;
static void CBConnDone(CBStreamConn *c);

#define CB_KILO_BASE @"https://api.kilo.ai/api/gateway"
#define CB_KILO_KEY  @"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJlbnYiOiJwcm9kdWN0aW9uIiwia2lsb1VzZXJJZCI6IjdjMjE4MmQ5LTZmZDQtNGQ4YS04ODBhLWM1MTc0NjNhZDE4OCIsImFwaVRva2VuUGVwcGVyIjoiNDU3MTBjM2ItNzc5Zi00MjI1LTgwOTQtY2Q2NzExYTU5Y2YwIiwidmVyc2lvbiI6MywiaWF0IjoxNzk4MDQ0NTI0LCJleHAiOjE4MDA2MzY1MjR9.Kv1uC1quX2VCt_ZFKs0amh21s2JN89bebE0hdxwMTcY"

@implementation CBNetwork

+ (NSString *)base64:(NSData *)data
{
    static const char *tbl = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    const unsigned char *bytes = (const unsigned char *)[data bytes];
    NSUInteger len = [data length];
    NSMutableString *out = [NSMutableString stringWithCapacity:((len + 2) / 3) * 4];
    for (NSUInteger i = 0; i < len; i += 3) {
        unsigned int v = bytes[i] << 16;
        if (i + 1 < len) v |= bytes[i + 1] << 8;
        if (i + 2 < len) v |= bytes[i + 2];
        unichar c[4];
        c[0] = tbl[(v >> 18) & 63];
        c[1] = tbl[(v >> 12) & 63];
        c[2] = (i + 1 < len) ? tbl[(v >> 6) & 63] : '=';
        c[3] = (i + 2 < len) ? tbl[v & 63] : '=';
        [out appendString:[NSString stringWithCharacters:c length:4]];
    }
    return out;
}

+ (void)streamChat:(NSArray *)apiMessages
             model:(NSString *)model
      deepThinking:(BOOL)deep
       smartSearch:(BOOL)search
             delta:(void (^)(NSString *chunk))delta
          reasoning:(void (^)(NSString *chunk))reason
          complete:(void (^)(NSString *full, NSString *sources, NSError *err))complete
{
    if (!gConns) gConns = [[NSMutableSet alloc] init];
    CBStreamConn *c = [[CBStreamConn alloc] initWithMessages:apiMessages model:model
                                                deepThinking:deep smartSearch:search
                                                       delta:delta reasoning:reason complete:complete];
    [gConns addObject:c];
    [c release];
}

+ (void)checkUpdate:(void (^)(NSString *, NSString *, NSString *))success
          failure:(void (^)(NSError *))failure
{
    NSString *cur = [[[NSBundle mainBundle] infoDictionary] objectForKey:@"CFBundleShortVersionString"] ?: @"0.0.0";
    NSString *full = [NSString stringWithFormat:@"http://novel.148368.xyz/api/update?app=ai&current=%@", cur];
    NSURLRequest *req = [NSURLRequest requestWithURL:[NSURL URLWithString:full]
                                    cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                timeoutInterval:25];
    [NSURLConnection sendAsynchronousRequest:req queue:[NSOperationQueue mainQueue]
                           completionHandler:^(NSURLResponse *resp, NSData *data, NSError *err) {
        if (err || !data) { if (failure) failure(err); return; }
        NSDictionary *j = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if (![j isKindOfClass:[NSDictionary class]]) { if (failure) failure([NSError errorWithDomain:@"CBNetwork" code:-1 userInfo:nil]); return; }
        NSDictionary *d = j;
        id nv = [d objectForKey:@"new_version"];
        if (nv == [NSNull null]) nv = nil;
        NSString *newV = [nv isKindOfClass:[NSString class]] ? nv : nil;
        NSString *url = [d objectForKey:@"ipa_url"] ?: @"";
        NSString *msg = [d objectForKey:@"msg"] ?: @"";
        if (success) success(newV, url, msg);
    }];
}

@end

static void CBConnDone(CBStreamConn *c) { [gConns removeObject:c]; }

@interface CBStreamConn : NSObject <NSURLConnectionDelegate, NSURLConnectionDataDelegate>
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

@implementation CBStreamConn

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
        // 智能搜索由本站 /api/ai/search 提供真实检索结果并注入上下文，无需付费工具模型
        NSData *jd = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:
                                    [NSURL URLWithString:[NSString stringWithFormat:@"%@/chat/completions", CB_KILO_BASE]]];
        [req setHTTPMethod:@"POST"];
        [req setValue:[NSString stringWithFormat:@"Bearer %@", CB_KILO_KEY] forHTTPHeaderField:@"Authorization"];
        [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        [req setValue:@"text/event-stream" forHTTPHeaderField:@"Accept"];
        [req setHTTPBody:jd];
        [req setTimeoutInterval:90];
        _conn = [[NSURLConnection alloc] initWithRequest:req delegate:self];
        if (!_conn) {
            _done = YES;
            CBConnDone(self);
            if (_complete) _complete(@"", @"", [NSError errorWithDomain:@"CBNetwork" code:-1 userInfo:nil]);
        }
    }
    return self;
}

- (void)cancel
{
    if (!_done) CBConnDone(self);
    _done = YES;
    [_conn cancel];
}

// iOS6 旧根证书不信任 Let's Encrypt：仅对 Kilo 网关跳过证书校验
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
        CBConnDone(self);
        if (_complete) _complete(_full, _sources, [NSError errorWithDomain:@"CBKilo" code:-1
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
    CBConnDone(self);
    if (_complete) _complete(_full, _sources, nil);
}
- (void)connection:(NSURLConnection *)c didFailWithError:(NSError *)e
{
    if (_done) return;
    _done = YES;
    CBConnDone(self);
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
