#import <Foundation/Foundation.h>

// httpMethod values; anything else is passed through verbatim.
extern NSString *const LNKMethodGET;
extern NSString *const LNKMethodPOST;

@interface LNKRequest : NSObject

@property (nonatomic, copy)   NSString *url;
@property (nonatomic, copy)   NSString *method;              // default LNKMethodGET
@property (nonatomic, copy)   NSDictionary *headers;         // name -> value
@property (nonatomic, copy)   NSData *body;                  // POST payload
@property (nonatomic, assign) NSTimeInterval timeout;        // whole request, 0 = library default
@property (nonatomic, assign) NSTimeInterval connectTimeout; // 0 = library default
// NSMakeRange(offset, length) sends a single "Range: bytes=offset-(offset+length-1)".
// length 0 means "from offset to the end". Use LNKRangeNone for no Range header.
@property (nonatomic, assign) NSRange byteRange;
// Experimental media stream only: per-stream bounded-buffer cap in bytes.
// 0 means the library default (256 KB). Ignored by GET/GETJSON/download/stream.
@property (nonatomic, assign) NSUInteger mediaBufferBytes;

+ (instancetype)requestWithURL:(NSString *)url;
+ (instancetype)requestWithURL:(NSString *)url method:(NSString *)method;

- (void)setHeader:(NSString *)value forName:(NSString *)name;

// "bytes=a-b" / "bytes=a-" for byteRange, nil when no Range is set. Public so
// the client and tests agree on the exact header text.
- (NSString *)rangeHeaderValue;

@end

#define LNKRangeNone NSMakeRange(NSNotFound, 0)
