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
             delta:(void (^)(NSString *chunk))delta
          complete:(void (^)(NSString *full, NSError *err))complete
{
    if (!gConns) gConns = [[NSMutableSet alloc] init];
    CBStreamConn *c = [[CBStreamConn alloc] initWithMessages:apiMessages model:model delta:delta complete:complete];
    [gConns addObject:c];
    [c release];
}

@end

static void CBConnDone(CBStreamConn *c) { [gConns removeObject:c]; }

@interface CBStreamConn : NSObject <NSURLConnectionDelegate, NSURLConnectionDataDelegate>
{
    NSURLConnection *_conn;
    NSMutableData *_buf;
    NSMutableString *_partial;
    NSMutableString *_full;
    void (^_delta)(NSString *);
    void (^_complete)(NSString *, NSError *);
    BOOL _done;
}
- (id)initWithMessages:(NSArray *)msgs model:(NSString *)model
                 delta:(void (^)(NSString *))delta complete:(void (^)(NSString *, NSError *))complete;
- (void)cancel;
@end

@implementation CBStreamConn

- (id)initWithMessages:(NSArray *)msgs model:(NSString *)model
                 delta:(void (^)(NSString *))delta complete:(void (^)(NSString *, NSError *))complete
{
    self = [super init];
    if (self) {
        _delta = [delta copy];
        _complete = [complete copy];
        _full = [[NSMutableString alloc] init];
        _partial = [[NSMutableString alloc] init];
        _buf = [[NSMutableData alloc] init];
        NSDictionary *body = @{@"model": model ?: @"kilo-auto/free",
                               @"messages": msgs,
                               @"stream": [NSNumber numberWithBool:YES],
                               @"max_tokens": @2048};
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
            if (_complete) _complete(@"", [NSError errorWithDomain:@"CBNetwork" code:-1 userInfo:nil]);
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

- (void)handleLine:(NSString *)line
{
    line = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!line.length || [line hasPrefix:@":"] || [line isEqualToString:@"[DONE]"]) return;
    if ([line hasPrefix:@"data:"]) line = [[line substringFromIndex:5] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (!line.length) return;
    NSDictionary *j = [NSJSONSerialization JSONObjectWithData:[line dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    if (![j isKindOfClass:[NSDictionary class]]) return;
    if (j[@"error"]) {
        _done = YES;
        CBConnDone(self);
        if (_complete) _complete(_full, [NSError errorWithDomain:@"CBKilo" code:-1
                                                         userInfo:@{NSLocalizedDescriptionKey: [[j objectForKey:@"error"] objectForKey:@"message"] ?: @"模型请求失败"}]);
        return;
    }
    NSArray *cs = [j objectForKey:@"choices"];
    if (![cs isKindOfClass:[NSArray class]] || !cs.count) return;
    NSDictionary *first = [cs objectAtIndex:0];
    NSDictionary *msg = [first objectForKey:@"delta"] ?: [first objectForKey:@"message"];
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
    if (_complete) _complete(_full, nil);
}
- (void)connection:(NSURLConnection *)c didFailWithError:(NSError *)e
{
    if (_done) return;
    _done = YES;
    CBConnDone(self);
    if (_complete) _complete(_full, e);
}
- (void)dealloc
{
    [self cancel];
    [_conn release]; [_buf release]; [_partial release]; [_full release];
    [_delta release]; [_complete release];
    [super dealloc];
}
@end

