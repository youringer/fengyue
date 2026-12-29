#import <Foundation/Foundation.h>

// A refined classification of a TLS failure. libcurl reports every certificate
// problem as one code (60), so the X.509 reason is captured from OpenSSL while
// the handshake runs and mapped here.
typedef NS_ENUM(NSInteger, LNKTLSError) {
	LNKTLSErrorNone = 0,
	LNKTLSErrorCertExpired,        // X509_V_ERR_CERT_HAS_EXPIRED / CRL_HAS_EXPIRED
	LNKTLSErrorCertNotYetValid,    // X509_V_ERR_CERT_NOT_YET_VALID
	LNKTLSErrorUnknownCA,          // X509_V_ERR_UNABLE_TO_GET_ISSUER / DEPTH_ZERO_SELF_SIGNED / SELF_SIGNED_IN_CHAIN
	LNKTLSErrorHostnameMismatch,   // curl 51, or X509_V_ERR_HOSTNAME_MISMATCH
	LNKTLSErrorChainIncomplete,    // issuer certificate missing from the bundle
	LNKTLSErrorRevoked,            // X509_V_ERR_CERT_REVOKED
	LNKTLSErrorOther               // anything else the verifier rejected
};

// Timing and byte counters for one request. All durations are seconds and are
// -1 when the stage did not happen (for example tls on plain http).
@interface LNKMetrics : NSObject

@property (nonatomic, assign) NSTimeInterval dns;        // name lookup
@property (nonatomic, assign) NSTimeInterval connect;    // TCP connect
@property (nonatomic, assign) NSTimeInterval tls;        // TLS handshake
@property (nonatomic, assign) NSTimeInterval firstByte;  // until the first body byte
@property (nonatomic, assign) NSTimeInterval total;      // whole request
@property (nonatomic, assign) long long bytesReceived;
@property (nonatomic, assign) long long bytesSent;

@end

@interface LNKResponse : NSObject

@property (nonatomic, assign) NSInteger statusCode;
@property (nonatomic, copy)   NSString *finalURL;       // after redirects
@property (nonatomic, copy)   NSDictionary *headers;    // lowercased names
// Every Set-Cookie value seen on the final response and on same-origin hops,
// in arrival order. Duplicate names are preserved (unlike `headers`, which
// keeps only the last value for a name). Cross-origin hops drop earlier ones.
@property (nonatomic, copy)   NSArray *setCookieHeaders;
@property (nonatomic, copy)   NSString *httpVersion;    // "HTTP/1.1", "HTTP/2"
@property (nonatomic, strong) LNKMetrics *metrics;
@property (nonatomic, strong) NSData *body;             // nil for stream/download tasks

- (NSString *)headerNamed:(NSString *)name;

@end
