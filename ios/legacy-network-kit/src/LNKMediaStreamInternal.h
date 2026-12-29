// Internal interface between LNKClient and LNKMediaStream. Not public.
#import "LNKMediaStream.h"

@interface LNKMediaStream (LNKInternal)

- (instancetype)initWithOnResponse:(LNKMediaHeadersBlock)onResponse
                            onData:(LNKMediaDataBlock)onData
                        onComplete:(LNKMediaCompleteBlock)onComplete
                          maxBytes:(NSUInteger)maxBytes
                          lowWater:(NSUInteger)lowWater
                       wakeupBlock:(dispatch_block_t)wakeupBlock;

// Network thread: returns NO when the chunk does not fit (caller must pause the
// upstream transfer and re-deliver the same bytes on resume).
- (BOOL)lnk_enqueueData:(NSData *)data;

// Network thread: publish the final response headers (before any data). 
- (void)lnk_setResponse:(LNKMediaResponse *)response;

// Network thread: stream ended (error nil = clean).
- (void)lnk_finishWithError:(NSError *)error;

- (BOOL)lnk_isCancelled;
- (BOOL)lnk_appPaused;
- (BOOL)lnk_takeResumeRequest;   // returns YES once if a resume was requested
- (void)lnk_noteUpstreamPaused;
- (void)lnk_noteUpstreamResumed;

@end
