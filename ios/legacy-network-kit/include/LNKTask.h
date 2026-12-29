#import <Foundation/Foundation.h>

@class LNKResponse;
@class LNKTask;

// received/expected are bytes; expected is -1 when the server sent no length.
typedef void (^LNKProgressBlock)(long long received, long long expected);
typedef void (^LNKCompletionBlock)(LNKResponse *response, NSData *data, NSError *error);

// Domain of every NSError this library produces.
extern NSString *const LNKErrorDomain;

typedef NS_ENUM(NSInteger, LNKErrorCode) {
	LNKErrorCodeCancelled = 1,
	LNKErrorCodeTimeout,
	LNKErrorCodeTLS,
	LNKErrorCodeTooManyRedirects,
	LNKErrorCodeRedirectNotAllowed,
	LNKErrorCodeTransport,
	LNKErrorCodeInvalidURL,
	LNKErrorCodeFileIO,
	// Appended for the experimental media stream (backward compatible).
	LNKErrorCodeHTTPStatus,
	LNKErrorCodeRangeMismatch,
	LNKErrorCodeContentEncoding,
	LNKErrorCodeInternal
};

@interface LNKTask : NSObject

@property (nonatomic, readonly, copy) NSString *taskID;
@property (nonatomic, copy) LNKProgressBlock progress;
// Set by the library when a TLS failure is classified; read it from the
// error's userInfo instead when you only have the NSError.
@property (nonatomic, readonly, assign) NSInteger tlsErrorCode;

// Thread safe; safe to call from any thread, any number of times.
// The completion block is still delivered (with an error) unless it already ran.
- (void)cancel;

- (BOOL)isCancelled;
- (BOOL)isFinished;

@end

// userInfo key holding the LNKTLSError value (as NSNumber) on LNKErrorCodeTLS.
extern NSString *const LNKTLSErrorCodeKey;
// userInfo key holding the OpenSSL X509 verify error string, when there is one.
extern NSString *const LNKTLSErrorReasonKey;
