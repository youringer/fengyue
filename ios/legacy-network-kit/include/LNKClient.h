#import <Foundation/Foundation.h>
#import "LNKTask.h"
#import "LNKMediaStream.h"

@class LNKRequest;
@class LNKMediaStream;

@interface LNKClient : NSObject

// One shared client: one network thread, one curl_multi event loop.
+ (instancetype)sharedClient;
+ (instancetype)clientWithCABundlePath:(NSString *)path;

// Path of the root bundle. Defaults to ca-bundle.crt in the main bundle;
// without a bundle no HTTPS request can verify, and they will all fail.
@property (nonatomic, copy) NSString *caBundlePath;

// Optional. Empty means the library default (15 s connect, 60 s total).
@property (nonatomic, assign) NSTimeInterval defaultConnectTimeout;
@property (nonatomic, assign) NSTimeInterval defaultTimeout;

// Prints one line per finished request with the stage timings. Off by default.
+ (void)setLogEnabled:(BOOL)enabled;

- (void)start;

// --- request shapes -------------------------------------------------------

- (LNKTask *)sendRequest:(LNKRequest *)request completion:(LNKCompletionBlock)completion;

- (LNKTask *)GET:(NSString *)url completion:(LNKCompletionBlock)completion;

// Parses the body as JSON (object or array) on success.
- (LNKTask *)GETJSON:(NSString *)url
          completion:(void (^)(id json, NSError *error))completion;

// Writes the body to a file, atomically at the end. resumeFrom > 0 sends
// "Range: bytes=resumeFrom-" and appends instead of truncating.
- (LNKTask *)downloadRequest:(LNKRequest *)request
                      toPath:(NSString *)path
                  resumeFrom:(long long)resumeFrom
                    progress:(LNKProgressBlock)progress
                  completion:(void (^)(NSString *savedPath, NSError *error))completion;

// Streaming: onData for every received chunk (network thread! copy before use
// across threads), onLine for every complete newline-terminated line, onComplete
// at the end. Suitable for SSE and long polling.
- (LNKTask *)streamRequest:(LNKRequest *)request
                   onData:(void (^)(NSData *chunk))onData
                   onLine:(void (^)(NSString *line))onLine
               onComplete:(void (^)(NSError *error))onComplete;

// Experimental media stream: exposes the final response headers, delivers
// bounded/backpressured chunks on a dedicated consumer thread, and supports
// pause/resume/cancel. Identity encoding is enforced for media so Range byte
// offsets stay valid. Does not change the four APIs above.
- (LNKMediaStream *)mediaStreamRequest:(LNKRequest *)request
                            onResponse:(LNKMediaHeadersBlock)onResponse
                                onData:(LNKMediaDataBlock)onData
                            onComplete:(LNKMediaCompleteBlock)onComplete;

@end
