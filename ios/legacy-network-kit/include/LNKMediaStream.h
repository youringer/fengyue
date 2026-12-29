#import <Foundation/Foundation.h>
#import "LNKResponse.h"

@class LNKTask;

// Final response description for a media stream (after redirects).
@interface LNKMediaResponse : NSObject
@property (nonatomic, assign) NSInteger statusCode;
@property (nonatomic, copy)   NSString *finalURL;
@property (nonatomic, copy)   NSDictionary *headers;      // lowercased names
@property (nonatomic, copy)   NSString *contentType;
@property (nonatomic, assign) long long contentLength;    // -1 when unknown
@property (nonatomic, copy)   NSString *contentRange;
@property (nonatomic, assign) BOOL acceptsRanges;
@property (nonatomic, copy)   NSString *contentEncoding;
@property (nonatomic, assign) BOOL rangeRequested;
@property (nonatomic, assign) BOOL rangeSatisfied;
// Stage timings captured when the final response headers arrive. `total` and
// the byte counters are as of that moment, not of the whole body.
@property (nonatomic, strong) LNKMetrics *metrics;
- (NSString *)headerNamed:(NSString *)name;
@end

typedef void (^LNKMediaHeadersBlock)(LNKMediaResponse *response);
typedef void (^LNKMediaDataBlock)(NSData *chunk);
typedef void (^LNKMediaCompleteBlock)(NSError *error);

// A bounded, backpressured media stream. onResponse/onData/onComplete are
// delivered serially on the stream's own consumer thread, never on the libcurl
// network thread.
@interface LNKMediaStream : NSObject

@property (nonatomic, readonly) LNKTask *task;
@property (nonatomic, readonly) NSUInteger bufferedBytes;
@property (nonatomic, readonly) NSInteger pauseCount;   // upstream paused for backpressure
@property (nonatomic, readonly) NSInteger resumeCount;

- (void)pause;    // stop receiving from upstream
- (void)resume;
- (void)cancel;

@end
