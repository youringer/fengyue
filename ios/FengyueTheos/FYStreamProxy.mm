#import "FYStreamProxy.h"
#import "FYNetwork.h"
#import "LNKMediaStream.h"
#import "FYTheme.h"
#import <sys/socket.h>
#import <netinet/in.h>
#import <arpa/inet.h>
#import <unistd.h>
#import <errno.h>
#import <signal.h>

static int FYWSendAll(int fd, const void *buf, size_t len)
{
    const char *p = (const char *)buf;
    size_t left = len;
    while (left > 0) {
        ssize_t n = send(fd, p, left, 0);
        if (n > 0) { p += n; left -= (size_t)n; continue; }
        if (n < 0 && errno == EINTR) continue;
        return -1;
    }
    return 0;
}

@implementation FYStreamProxy
{
    int _listenFd;
    UInt16 _port;
}

+ (instancetype)sharedProxy
{
    static FYStreamProxy *s = nil;
    if (!s) s = [[FYStreamProxy alloc] init];
    return s;
}

- (id)init
{
    self = [super init];
    if (self) {
        _listenFd = -1;
        _port = 0;
        [self startServer];
    }
    return self;
}

- (void)startServer
{
    if (_listenFd >= 0) return;
    signal(SIGPIPE, SIG_IGN);  // 客户端断开时 send 不能杀进程（听书页过段时间随机闪退）
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return;
    int yes = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
    struct sockaddr_in addr;
    bzero(&addr, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    addr.sin_port = 0;
    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0 || listen(fd, 16) < 0) {
        close(fd);
        return;
    }
    socklen_t alen = sizeof(addr);
    getsockname(fd, (struct sockaddr *)&addr, &alen);
    _listenFd = fd;
    _port = ntohs(addr.sin_port);
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        while (YES) {
            int c = accept(fd, NULL, NULL);
            if (c < 0) break;
            int nz = 1;
            setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &nz, sizeof(nz));
            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                [self handleClient:c];
            });
        }
    });
}

- (NSString *)proxyURLForRemote:(NSString *)remoteURL
{
    if (!remoteURL.length) return nil;
    if (_listenFd < 0) [self startServer];
    if (_listenFd < 0) return remoteURL;
    // 必须把 ? & = : / 也编码，否则嵌套音频 URL 会破坏本地代理的查询参数
    NSMutableString *enc = [NSMutableString string];
    for (int i = 0; i < (int)remoteURL.length; i++) {
        unichar c = [remoteURL characterAtIndex:i];
        if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') ||
            c == '-' || c == '_' || c == '.' || c == '~') {
            [enc appendFormat:@"%C", c];
        } else {
            [enc appendFormat:@"%%%02X", (unsigned int)c];
        }
    }
    return [NSString stringWithFormat:@"http://127.0.0.1:%d/s?u=%@", (int)_port, enc];
}

static NSString *FYHeaderValue(NSString *request, NSString *name)
{
    NSArray *lines = [request componentsSeparatedByString:@"\r\n"];
    NSString *prefix = [name stringByAppendingString:@":"];
    for (NSString *l in lines) {
        if ([l hasPrefix:prefix]) {
            return [[l substringFromIndex:prefix.length] stringByTrimmingCharactersInSet:
                    [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        }
    }
    return nil;
}

- (void)handleClient:(int)fd
{
    NSMutableData *buf = [NSMutableData data];
    char tmp[2048];
    NSData *marker = [@"\r\n\r\n" dataUsingEncoding:NSASCIIStringEncoding];
    while (buf.length < 16384) {
        ssize_t n = recv(fd, tmp, sizeof(tmp), 0);
        if (n <= 0) break;
        [buf appendBytes:tmp length:(NSUInteger)n];
        if ([buf rangeOfData:marker options:0 range:NSMakeRange(0, buf.length)].location != NSNotFound) break;
    }
    NSString *raw = [[[NSString alloc] initWithData:buf encoding:NSASCIIStringEncoding] autorelease];
    if (!raw.length) { close(fd); return; }
    NSString *first = [[raw componentsSeparatedByString:@"\r\n"] objectAtIndex:0];
    NSRange q = [first rangeOfString:@"?u="];
    if (q.location == NSNotFound) { close(fd); return; }
    NSString *rest = [first substringFromIndex:q.location + 3];
    NSRange sp = [rest rangeOfString:@" "];
    NSString *encURL = sp.location == NSNotFound ? rest : [rest substringToIndex:sp.location];
    NSString *remote = [encURL stringByReplacingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
    if (!remote.length) { close(fd); return; }
    NSString *range = FYHeaderValue(raw, @"Range");

    __block id stream = nil;
    __block BOOL closed = NO;
    id s = [FYNetwork mediaStreamForURL:remote range:range
        onResponse:^(LNKMediaResponse *resp) {
            @synchronized (self) {
                if (closed) return;
                NSInteger status = resp.statusCode;
                NSString *ct = resp.contentType.length ? resp.contentType : @"audio/mp4";
                NSString *cr = resp.contentRange.length ? resp.contentRange : nil;
                long long cl = resp.contentLength;
                NSMutableString *hdr = [NSMutableString stringWithFormat:
                    @"HTTP/1.1 %ld %@\r\nContent-Type: %@\r\nAccept-Ranges: bytes\r\n",
                    (long)status, (status == 206 ? @"Partial Content" : @"OK"), ct];
                if (cr.length) [hdr appendFormat:@"Content-Range: %@\r\n", cr];
                if (cl >= 0) [hdr appendFormat:@"Content-Length: %lld\r\n", cl];
                [hdr appendString:@"Cache-Control: no-store\r\nConnection: close\r\n\r\n"];
                NSData *hd = [hdr dataUsingEncoding:NSASCIIStringEncoding];
                if (FYWSendAll(fd, hd.bytes, hd.length) < 0) [stream cancel];
            }
        }
        onData:^(NSData *chunk) {
            @synchronized (self) {
                if (closed || !chunk.length) return;
                if (FYWSendAll(fd, chunk.bytes, chunk.length) < 0) [stream cancel];
            }
        }
        onComplete:^(NSError *error) {
            (void)error;
            id st = nil;
            @synchronized (self) {
                if (closed) return;
                closed = YES;
                st = stream;
                stream = nil;
                close(fd);
            }
            [st release];
        }];
    @synchronized (self) {
        if (!closed) stream = [s retain];  // 若 onComplete 已同步触发，s 由 autorelease 回收
    }
}

- (void)dealloc
{
    if (_listenFd >= 0) close(_listenFd);
    [super dealloc];
}
@end
