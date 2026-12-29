#import "QQNetwork.h"
#import "LNKClient.h"
#import "LNKRequest.h"

static LNKClient *QQModernClient(void)
{
    static LNKClient *c = nil;
    if (!c) {
        NSString *ca = [[NSBundle mainBundle] pathForResource:@"ca-bundle" ofType:@"crt"];
        c = [[LNKClient clientWithCABundlePath:ca] retain];
        c.defaultConnectTimeout = 10;
        c.defaultTimeout = 25;
    }
    return c;
}

static void QQAsyncRequest(NSURLRequest *req, void (^done)(NSHTTPURLResponse *resp, NSData *data, NSError *err))
{
    LNKRequest *r = [LNKRequest requestWithURL:[[req URL] absoluteString]];
    r.method = [req HTTPMethod] ?: LNKMethodGET;
    r.body = [req HTTPBody];
    r.timeout = [req timeoutInterval] > 0 ? [req timeoutInterval] : 25;
    r.headers = [req allHTTPHeaderFields];
    NSURL *u = [req URL];
    [QQModernClient() sendRequest:r completion:^(LNKResponse *resp, NSData *data, NSError *error) {
        NSHTTPURLResponse *http = resp ? [[[NSHTTPURLResponse alloc] initWithURL:u
                                             statusCode:resp.statusCode HTTPVersion:resp.httpVersion ?: @"HTTP/1.1"
                                                          headerFields:resp.headers] autorelease] : nil;
        NSError *e = error;
        if (!e && (!resp || resp.statusCode < 200 || resp.statusCode >= 300)) {
            e = [NSError errorWithDomain:@"QQHTTP" code:resp.statusCode userInfo:nil];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (done) done(http, data, e);
        });
    }];
}

static NSString *const kDefaultHost = @"ls.148368.xyz";
static NSInteger const kDefaultPort = 3001;
static NSString *const kDefaultToken = @"Hi03VDYw4rXSmfmnQ6mOTEtXewSqR1_sfYZICYzGeSw";
static NSString *const kDefaultPath = @"/";

// iOS6 兼容的 base64 编码（NSData 的 base64EncodedStringWithOptions 是 iOS7+）
static NSString *QQBase64Encode(NSData *data)
{
    static const char tbl[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    const Byte *b = (const Byte *)[data bytes];
    NSUInteger n = [data length];
    NSMutableString *out = [NSMutableString stringWithCapacity:(n + 2) / 3 * 4];
    NSUInteger i = 0;
    while (i + 3 <= n) {
        uint32_t v = ((uint32_t)b[i] << 16) | ((uint32_t)b[i+1] << 8) | b[i+2];
        [out appendFormat:@"%c%c%c%c", tbl[(v >> 18) & 63], tbl[(v >> 12) & 63], tbl[(v >> 6) & 63], tbl[v & 63]];
        i += 3;
    }
    NSUInteger rem = n - i;
    if (rem == 1) {
        uint32_t v = ((uint32_t)b[i] << 16);
        [out appendFormat:@"%c%c==", tbl[(v >> 18) & 63], tbl[(v >> 12) & 63]];
    } else if (rem == 2) {
        uint32_t v = ((uint32_t)b[i] << 16) | ((uint32_t)b[i+1] << 8);
        [out appendFormat:@"%c%c%c=", tbl[(v >> 18) & 63], tbl[(v >> 12) & 63], tbl[(v >> 6) & 63]];
    }
    return out;
}

@implementation QQNetwork
{
    CFReadStreamRef  _readStream;
    CFWriteStreamRef _writeStream;
    NSMutableData   *_buffer;
    NSMutableData   *_writeQueue;
    BOOL            _handshakeDone;
    QQMsgBlock      _msgBlock;
    NSTimer        *_heartbeatTimer;
    NSTimer        *_reconnectTimer;
    NSInteger       _reconnectAttempts;
}

@synthesize host = _host;
@synthesize port = _port;
@synthesize token = _token;
@synthesize path = _path;
@synthesize connected = _connected;

+ (instancetype)shared
{
    static QQNetwork *s = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        s = [[QQNetwork alloc] init];
    });
    return s;
}

- (instancetype)init
{
    self = [super init];
    if (self) {
        _host = kDefaultHost;
        _port = kDefaultPort;
        _token = kDefaultToken;
        _path = kDefaultPath;
        // 修复：ivar 必须持有对象，用 alloc/init 而非 autorelease 的 convenience 构造器，
        // 否则自动释放池一drain就野指针，dealloc 再 release 会过度释放崩溃
        _buffer = [[NSMutableData alloc] init];
        _writeQueue = [[NSMutableData alloc] init];
        _handshakeDone = NO;
        _connected = NO;
        _reconnectAttempts = 0;
    }
    return self;
}

- (void)dealloc
{
    [self stopHeartbeat];
    [self stopReconnectTimer];
    [self disconnect];
    [_buffer release];
    [_writeQueue release];
    [super dealloc];
}

- (void)stopReconnectTimer
{
    if (_reconnectTimer) {
        [_reconnectTimer invalidate];
        _reconnectTimer = nil;
    }
}

- (void)scheduleReconnect
{
    [self stopReconnectTimer];
    _reconnectAttempts++;
    NSInteger delay = MIN(5 * _reconnectAttempts, 30); // 最多等30秒
    _reconnectTimer = [NSTimer scheduledTimerWithTimeInterval:delay
                                                       target:self
                                                     selector:@selector(_reconnectTimerFired:)
                                                     userInfo:nil
                                                      repeats:NO];
    NSLog(@"QQNetwork: 将在 %ld 秒后尝试重连（第%ld次）", (long)delay, (long)_reconnectAttempts);
}

- (void)_reconnectTimerFired:(NSTimer *)timer
{
    _reconnectTimer = nil;
    [self connect];
}

- (void)connect
{
    [self disconnect];

    CFStreamCreatePairWithSocketToHost(NULL, (CFStringRef)_host, _port,
                                       &_readStream, &_writeStream);
    if (!_readStream || !_writeStream) {
        return;
    }

    CFStreamClientContext ctx = { 0, (__bridge void *)self, NULL, NULL, NULL };
    CFReadStreamSetClient(_readStream, kCFStreamEventHasBytesAvailable |
                                   kCFStreamEventErrorOccurred |
                                   kCFStreamEventEndEncountered,
                          QQReadStreamCallback, &ctx);
    CFWriteStreamSetClient(_writeStream, kCFStreamEventCanAcceptBytes |
                                    kCFStreamEventErrorOccurred,
                           QQWriteStreamCallback, &ctx);

    CFReadStreamScheduleWithRunLoop(_readStream, CFRunLoopGetCurrent(), kCFRunLoopCommonModes);
    CFWriteStreamScheduleWithRunLoop(_writeStream, CFRunLoopGetCurrent(), kCFRunLoopCommonModes);

    CFReadStreamOpen(_readStream);
    CFWriteStreamOpen(_writeStream);
    // 修复：OneBot 正向 WebSocket 必须先发送 HTTP Upgrade 握手，
    // 否则服务端不会返回 101，_handshakeDone 永远为 NO，收不到任何事件。
    [self _sendWebSocketHandshake];
    [self startHeartbeat];
}

- (void)_sendWebSocketHandshake
{
    // 生成 Sec-WebSocket-Key（16 字节随机 base64）
    UInt8 keyBytes[16];
    for (int i = 0; i < 16; i++) keyBytes[i] = (UInt8)(arc4random() & 0xFF);
    NSData *keyData = [NSData dataWithBytes:keyBytes length:16];
    NSString *b64 = QQBase64Encode(keyData);
    NSString *reqPath = (_path.length && ![_path isEqualToString:@"/"]) ? _path : @"/";
    NSString *handshake = [NSString stringWithFormat:
        @"GET %@ HTTP/1.1\r\n"
        @"Host: %@:%ld\r\n"
        @"Upgrade: websocket\r\n"
        @"Connection: Upgrade\r\n"
        @"Sec-WebSocket-Key: %@\r\n"
        @"Sec-WebSocket-Version: 13\r\n\r\n",
        reqPath, _host, (long)_port, b64];
    NSData *d = [handshake dataUsingEncoding:NSUTF8StringEncoding];
    [_writeQueue appendData:d];
    [self _flushWriteQueue];
}

- (void)disconnect
{
    [self stopHeartbeat];
    if (_readStream) {
        CFReadStreamSetClient(_readStream, 0, NULL, NULL);
        CFReadStreamUnscheduleFromRunLoop(_readStream, CFRunLoopGetCurrent(), kCFRunLoopCommonModes);
        CFReadStreamClose(_readStream);
        CFRelease(_readStream);
        _readStream = NULL;
    }
    if (_writeStream) {
        CFWriteStreamSetClient(_writeStream, 0, NULL, NULL);
        CFWriteStreamUnscheduleFromRunLoop(_writeStream, CFRunLoopGetCurrent(), kCFRunLoopCommonModes);
        CFWriteStreamClose(_writeStream);
        CFRelease(_writeStream);
        _writeStream = NULL;
    }
    _connected = NO;
    _handshakeDone = NO;
    [_buffer setLength:0];
    [_writeQueue setLength:0];
}

- (void)sendTextFrame:(NSString *)text
{
    if (!_connected || !_writeStream) return;
    NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
    // 简单 WebSocket 文本帧：0x81 + 长度 + payload
    NSMutableData *frame = [NSMutableData data];
    [frame appendBytes:"\x81" length:1];
    NSUInteger len = data.length;
    if (len <= 125) {
        Byte b = (Byte)len;
        [frame appendBytes:&b length:1];
    } else if (len <= 0xFFFF) {
        Byte b = 126;
        [frame appendBytes:&b length:1];
        Byte hb = (Byte)(len >> 8);
        Byte lb = (Byte)(len & 0xFF);
        [frame appendBytes:&hb length:1];
        [frame appendBytes:&lb length:1];
    }
    [frame appendData:data];
    [_writeQueue appendData:frame];
    [self _flushWriteQueue];
}

- (void)httpPost:(NSString *)action params:(NSDictionary *)params
          success:(QQNetBlock)success failure:(QQNetErrorBlock)failure
{
    // OneBot HTTP API：http://host:port/{path}
    NSString *urlStr = [NSString stringWithFormat:@"http://%@:%ld%@%@",
                        _host, (long)_port, _path, action];
    NSMutableURLRequest *req = [[NSMutableURLRequest alloc] initWithURL:[NSURL URLWithString:urlStr]];
    req.HTTPMethod = @"POST";
    req.timeoutInterval = 15;
    [req setValue:@"application/json; charset=utf-8" forHTTPHeaderField:@"Content-Type"];
    if (_token.length) {
        [req setValue:[NSString stringWithFormat:@"Bearer %@", _token]
           forHTTPHeaderField:@"Authorization"];
    }
    if (params) {
        NSError *e = nil;
        NSData *body = [NSJSONSerialization dataWithJSONObject:params options:0 error:&e];
        if (body) req.HTTPBody = body;
    }

    QQAsyncRequest(req, ^(NSHTTPURLResponse *resp, NSData *data, NSError *err) {
                           [req release]; // 修复：alloc 出来的 request 需释放，避免每次请求泄漏
                           if (err || !data) {
                               if (failure) failure(err ?: [NSError errorWithDomain:@"QQNetwork" code:-1 userInfo:nil]);
                               return;
                           }
                           NSHTTPURLResponse *http = (NSHTTPURLResponse *)resp;
                           if (http.statusCode >= 400) {
                               if (failure) failure([NSError errorWithDomain:@"QQNetwork"
                                                             code:http.statusCode
                                                         userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"HTTP %ld", (long)http.statusCode]}]);
                               return;
                           }
                           id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                           if (success) success(json ?: data);
                       });
}

- (void)onMessage:(QQMsgBlock)block
{
    _msgBlock = [block copy];
}

#pragma mark - 发送队列

- (void)_flushWriteQueue
{
    if (!_writeStream || !_connected || _writeQueue.length == 0) return;
    CFIndex written = CFWriteStreamWrite(_writeStream, (const UInt8 *)[_writeQueue bytes], (CFIndex)_writeQueue.length);
    if (written > 0) {
        [_writeQueue replaceBytesInRange:NSMakeRange(0, (NSUInteger)written)
                               withBytes:NULL length:0];
    }
}

#pragma mark - CFStream 回调（C 函数，iOS6 兼容）

static void QQReadStreamCallback(CFReadStreamRef stream, CFStreamEventType type, void *info)
{
    QQNetwork *self = (__bridge QQNetwork *)info;
    switch (type) {
        case kCFStreamEventHasBytesAvailable: {
            UInt8 buf[4096];
            CFIndex n = CFReadStreamRead(stream, buf, 4096);
            if (n > 0) {
                [self->_buffer appendBytes:buf length:(NSUInteger)n];
                [self _processBuffer];
            }
            break;
        }
        case kCFStreamEventErrorOccurred:
        case kCFStreamEventEndEncountered:
            self->_connected = NO;
            self->_handshakeDone = NO;
            [self scheduleReconnect];
            break;
        default:
            break;
    }
}

static void QQWriteStreamCallback(CFWriteStreamRef stream, CFStreamEventType type, void *info)
{
    QQNetwork *self = (__bridge QQNetwork *)info;
    if (type == kCFStreamEventCanAcceptBytes) {
        [self _flushWriteQueue];
    } else if (type == kCFStreamEventErrorOccurred) {
        self->_connected = NO;
    }
}

#pragma mark - 私有解析

- (void)_processBuffer
{
    // 尚未完成 WebSocket 握手：先解析 HTTP 响应头
    if (!self->_handshakeDone) {
        NSString *head = [[NSString alloc] initWithData:self->_buffer
                                              encoding:NSUTF8StringEncoding];
        NSRange crlf = [head rangeOfString:@"\r\n\r\n"];
        if (crlf.location == NSNotFound) return;
        // 握手成功视为已连接（OneBot V11 正向连接建立即可收事件）
        self->_handshakeDone = YES;
        self->_connected = YES;
        // 去掉响应头部分，保留后续可能的 WebSocket 帧
        NSRange end = NSMakeRange(crlf.location + crlf.length, self->_buffer.length - (NSUInteger)(crlf.location + crlf.length));
        if (end.length > 0) {
            NSData *rest = [self->_buffer subdataWithRange:end];
            [self->_buffer setData:rest];
        } else {
            [self->_buffer setLength:0];
        }
        [head release];
        // 发送 OneBot 心跳/心跳确认（空文本帧，保持连接）
        [self sendTextFrame:@""];
        return;
    }

    // 已连接：逐帧解析 WebSocket 数据帧（简单版，未处理分片/掩码，OneBot 服务端帧不掩码）
    while (self->_buffer.length >= 2) {
        const Byte *bytes = (const Byte *)[self->_buffer bytes];
        Byte b0 = bytes[0];
        Byte b1 = bytes[1];
        BOOL fin = (b0 & 0x80) != 0;
        Byte opcode = b0 & 0x0F;
        BOOL masked = (b1 & 0x80) != 0;
        NSUInteger payloadLen = b1 & 0x7F;
        NSUInteger offset = 2;
        if (payloadLen == 126) {
            if (self->_buffer.length < 4) return;
            payloadLen = ((NSUInteger)bytes[2] << 8) | bytes[3];
            offset = 4;
        } else if (payloadLen == 127) {
            // 64 位长度暂不支持（OneBot 消息不会这么大）
            return;
        }
        if (masked) {
            offset += 4; // 掩码键（客户端->服务端需要，服务端->客户端不需要，这里跳过）
        }
        if (self->_buffer.length < offset + payloadLen) return;

        NSData *payload = [self->_buffer subdataWithRange:NSMakeRange(offset, (NSUInteger)payloadLen)];
        [self->_buffer replaceBytesInRange:NSMakeRange(0, offset + payloadLen) withBytes:NULL length:0];

        if (opcode == 0x1 && !masked) { // 文本帧，来自服务端
            NSString *text = [[NSString alloc] initWithData:payload encoding:NSUTF8StringEncoding];
            if (self->_msgBlock) {
                NSError *e = nil;
                NSData *jdata = [text dataUsingEncoding:NSUTF8StringEncoding];
                id json = [NSJSONSerialization JSONObjectWithData:jdata options:0 error:&e];
                if (json) {
                    self->_msgBlock(json);
                }
            }
            [text release];
        } else if (opcode == 0x8) {
            // 关闭帧
            [self disconnect];
            return;
        }
    }
}

- (void)sendPing
{
    if (!_connected || !_writeStream) return;
    // WebSocket Ping 帧：0x89 + 长度 0
    Byte ping[] = {0x89, 0x00};
    [_writeQueue appendBytes:ping length:2];
    [self _flushWriteQueue];
}

- (void)startHeartbeat
{
    [self stopHeartbeat];
    _heartbeatTimer = [NSTimer scheduledTimerWithTimeInterval:20
                                                       target:self
                                                     selector:@selector(_heartbeatFired:)
                                                     userInfo:nil
                                                      repeats:YES];
}

- (void)stopHeartbeat
{
    if (_heartbeatTimer) {
        [_heartbeatTimer invalidate];
        _heartbeatTimer = nil;
    }
}

- (void)_heartbeatFired:(NSTimer *)timer
{
    if (!_connected) {
        [self scheduleReconnect];
        return;
    }
    [self sendPing];
}

@end
