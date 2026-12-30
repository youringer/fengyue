#import <Foundation/Foundation.h>

// iOS6 现代 TLS 流式播放代理：
// AVPlayer 只支持 TLS1.0，无法直连 v11-fq-tts.fqnovelvod.com 等 HTTPS CDN。
// 本类在 127.0.0.1 随机端口建立本地 HTTP 流服务，收到 AVPlayer 的 Range 请求后，
// 用静态 OpenSSL/libcurl 的 LNKMediaStream 逐块转发，实现真正的边下边播与拖动 seek。
@interface FYStreamProxy : NSObject
+ (instancetype)sharedProxy;
- (NSString *)proxyURLForRemote:(NSString *)remoteURL;
@end
