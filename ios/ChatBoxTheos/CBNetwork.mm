#import "CBNetwork.h"

// ===== iOS6 现代 HTTPS 适配层（静态 OpenSSL 3.5.8 + libcurl 8.23）=====
#import "LNKClient.h"
#import "LNKRequest.h"
#import "LNKMediaStream.h"

static LNKClient *CBModernClient(void)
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

static LNKRequest *CBLNKRequestFromURLRequest(NSURLRequest *req)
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

static void CBAsyncRequest(NSURLRequest *req, void (^done)(NSHTTPURLResponse *resp, NSData *data, NSError *err))
{
    LNKRequest *r = CBLNKRequestFromURLRequest(req);
    NSURL *u = [req URL];
    [CBModernClient() sendRequest:r completion:^(LNKResponse *resp, NSData *data, NSError *error) {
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

static NSMutableSet *gConns = nil;
@class CBStreamConn;
static void CBConnDone(CBStreamConn *c);

#define CB_KILO_BASE @"https://api.kilo.ai/api/gateway"
#define CB_KILO_KEY  @"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJlbnYiOiJwcm9kdWN0aW9uIiwia2lsb1VzZXJJZCI6IjdjMjE4MmQ5LTZmZDQtNGQ4YS04ODBhLWM1MTc0NjNhZDE4OCIsImFwaVRva2VuUGVwcGVyIjoiNDU3MTBjM2ItNzc5Zi00MjI1LTgwOTQtY2Q2NzExYTU5Y2YwIiwidmVyc2lvbiI6MywiaWF0IjoxNzk4MDQ0NTI0LCJleHAiOjE4MDA2MzY1MjR9.Kv1uC1quX2VCt_ZFKs0amh21s2JN89bebE0hdxwMTcY"

@implementation CBNetwork

+ (void)asyncRequest:(NSURLRequest *)req completion:(void (^)(NSData *data, NSError *err))completion
{
    CBAsyncRequest(req, ^(NSHTTPURLResponse *resp, NSData *data, NSError *err) {
        if (completion) completion(data, err);
    });
}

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
    CBAsyncRequest(req, ^(NSHTTPURLResponse *resp, NSData *data, NSError *err) {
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
    });
}

@end

static void CBConnDone(CBStreamConn *c) { [gConns removeObject:c]; }

@interface CBStreamConn : NSObject
{
    LNKTask *_task;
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
        LNKRequest *lr = CBLNKRequestFromURLRequest(req);
        lr.timeout = 90;
        __block CBStreamConn *keep = self;
        _task = [[CBModernClient() streamRequest:lr
                                         onData:^(NSData *chunk) {
            NSData *cp = [chunk copy];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (keep->_done) { [cp release]; return; }
                [keep->_buf appendData:cp];
                NSString *piece = [[[NSString alloc] initWithData:cp encoding:NSUTF8StringEncoding] autorelease];
                [cp release];
                if (!piece) return;
                [keep->_partial appendString:piece];
                while (YES) {
                    NSRange r = [keep->_partial rangeOfString:@"\n"];
                    if (r.location == NSNotFound) break;
                    NSString *line = [keep->_partial substringToIndex:r.location];
                    [keep->_partial deleteCharactersInRange:NSMakeRange(0, r.location + 1)];
                    [keep handleLine:line];
                    if (keep->_done) return;
                }
            });
        } onLine:nil onComplete:^(NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (keep->_done) return;
                if (keep->_partial.length && !error) [keep handleLine:keep->_partial];
                keep->_done = YES;
                if (keep->_complete) keep->_complete(keep->_full, keep->_sources, error);
                CBConnDone(keep);
                keep = nil;
            });
        }] retain];
        if (!_task) {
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
    [_task cancel];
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

- (void)dealloc
{
    [self cancel];
    [_task release]; [_buf release]; [_partial release]; [_full release]; [_sources release];
    [_delta release]; [_reason release]; [_complete release];
    [super dealloc];
}
@end
