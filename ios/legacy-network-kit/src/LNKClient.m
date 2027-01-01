//
// LNKClient.m — one network thread drives every transfer through curl_multi.
//
// Design notes that matter for iOS 6:
//  * one thread, one multi handle: no per-request threads
//  * redirects are followed by hand (CURLOPT_FOLLOWLOCATION=0) so each hop is
//    re-verified and can drop credentials on a cross-origin move
//  * verification is never disabled; there is no switch that turns it off
//

#import "LNKClient.h"
#import "LNKRequest.h"
#import "LNKResponse.h"
#import "LNKTaskInternal.h"
#import "LNKTask.h"
#import "LNKMediaStreamInternal.h"

#include <pthread.h>
#include <string.h>
#include <stdlib.h>
#include <strings.h>
#include <stdarg.h>
#include <unistd.h>
#include <stdio.h>
#include <sys/stat.h>

#include <curl/curl.h>
#include <curl/multi.h>
#include <openssl/x509_vfy.h>

#include "lnk_tls.h"

static const long kLNKMaxRedirects = 20;
static const NSTimeInterval kLNKDefaultConnect = 15.0;
static const NSTimeInterval kLNKDefaultTotal = 60.0;
static const size_t kLNKMaxBody = 32u * 1024u * 1024u;

// Keep /var/mobile/LNK.timing.log bounded on old devices: when it grows
// past the cap, roll it to .1 (overwriting any previous .1). Gated by the
// same marker file that enables the timing log, so a normal build stays quiet.
static const long long kLNKTtLogRotationBytes = 512 * 1024;
static void lnk_timing_rotate_if_needed(void) {
	struct stat stbuf;
	if (stat("/var/mobile/LNK.timing.log", &stbuf) == 0 && stbuf.st_size >= kLNKTtLogRotationBytes) {
		unlink("/var/mobile/LNK.timing.log.1");
		rename("/var/mobile/LNK.timing.log", "/var/mobile/LNK.timing.log.1");
	}
}

static BOOL gLNKLogEnabled = NO;

// Debug sink. stderr is not reachable over SSH on this device, so diagnostics
// go to a file next to the app log. Enabled by the presence of a marker file,
// which keeps a normal build quiet without needing an environment variable
// (uiopen does not forward the host environment to the app).
// Diagnostics to a file. stderr is not reachable over SSH on this device, so a
// file is the only way to see inside the transfer state machine on real
// hardware. Compiled out unless LNK_ENABLE_DEBUG is defined.
#ifdef LNK_ENABLE_DEBUG
static void lnk_debug(const char *fmt, ...)
{
	va_list ap;
	va_start(ap, fmt);
	char buf[512];
	vsnprintf(buf, sizeof(buf), fmt, ap);
	va_end(ap);
	FILE *f = fopen("/var/mobile/LNKPoC.debug.log", "a");
	if (f) {
		fprintf(f, "%s\n", buf);
		fclose(f);
	}
}
#else
static inline void lnk_debug(const char *fmt, ...) { (void)fmt; }
#endif

#pragma mark - shared DNS / SSL-session cache (CURLSH)

// Per-share mutex array indexed by curl_lock_data. CURLSHOPT_LOCKFUNC/UNLOCKFUNC
// callbacks are invoked on the network thread today, but the mutexes make the
// shared DNS and TLS session caches safe regardless of caller thread.
typedef struct {
	pthread_mutex_t locks[CURL_LOCK_DATA_LAST];
} lnk_share_locks;

static void lnk_share_lock_cb(CURL *handle, curl_lock_data data, curl_lock_access access, void *userptr)
{
	(void)handle; (void)access;
	lnk_share_locks *sl = (lnk_share_locks *)userptr;
	int d = (int)data;
	if (sl && d >= 0 && d < CURL_LOCK_DATA_LAST)
		pthread_mutex_lock(&sl->locks[d]);
}

static void lnk_share_unlock_cb(CURL *handle, curl_lock_data data, curl_lock_access access, void *userptr)
{
	(void)handle; (void)access;
	lnk_share_locks *sl = (lnk_share_locks *)userptr;
	int d = (int)data;
	if (sl && d >= 0 && d < CURL_LOCK_DATA_LAST)
		pthread_mutex_unlock(&sl->locks[d]);
}


#pragma mark - transfer object

typedef NS_ENUM(NSInteger, LNKMode) {
	LNKModeBuffer = 0,
	LNKModeDownload,
	LNKModeStream,
	LNKModeMediaStream
};

@class LNKClient;

@interface LNKTransfer : NSObject
@property (nonatomic, strong) LNKTask *task;
@property (nonatomic, strong) LNKRequest *request;
@property (nonatomic, strong) LNKCompletionBlock completion;
@property (nonatomic, strong) LNKProgressBlock progressBlock;
@property (nonatomic, copy)   void (^onData)(NSData *);
@property (nonatomic, copy)   void (^onLine)(NSString *);
@property (nonatomic, copy)   void (^onStreamComplete)(NSError *);
@property (nonatomic, assign) LNKMode mode;
@property (nonatomic, copy)   NSString *downloadPath;
@property (nonatomic, assign) long long resumeFrom;
@property (nonatomic, assign) NSTimeInterval startedAt;
@property (nonatomic, assign) NSInteger redirects;
// Set-Cookie values accumulated across same-origin redirect hops. Cleared when a
// hop crosses origins, kept otherwise, and published as LNKResponse.setCookieHeaders.
@property (nonatomic, strong) NSMutableArray *cookieAccumulator;

// media stream (LNKModeMediaStream)
@property (nonatomic, unsafe_unretained) LNKClient *client;
@property (nonatomic, strong) LNKMediaStream *mediaStream;
@property (nonatomic, assign) BOOL headersDelivered;
@property (nonatomic, assign) BOOL rangeRequested;
@property (nonatomic, assign) long long rangeStart;
@property (nonatomic, assign) long long rangeEnd;
@property (nonatomic, assign) BOOL rangeSatisfied;
@property (nonatomic, assign) BOOL encodingUnsupported;
@property (nonatomic, assign) BOOL pausedByBuffer;
@property (nonatomic, assign) BOOL pausedByApp;

// mutable, used while the transfer runs
@property (nonatomic, assign) void *state;
@property (nonatomic, assign) void *easy;
@property (nonatomic, assign) void *slist;
@property (nonatomic, assign) BOOL done;
@end

@implementation LNKTransfer
@end

#pragma mark - per handle state

typedef struct {
	LNKTransfer *__unsafe_unretained transfer;
	char *body;
	size_t body_len;
	size_t body_cap;
	FILE *file;
	BOOL file_opened;
	NSMutableString *lineBuffer;
	BOOL lineBufferReady;
	BOOL in_headers;
	long status;
	char http_version[16];
	char *location;
	char **header_names;
	char **header_values;
	size_t header_count;
	lnk_tls_capture tls;
	NSTimeInterval connectDone;
	NSTimeInterval tlsDone;
	NSTimeInterval firstByteDone;
	BOOL headersComplete;
	BOOL encodingUnsupported;
} lnk_state;

static const char *lnk_header_value(lnk_state *st, const char *name)
{
	if (!st) return NULL;
	for (size_t i = 0; i < st->header_count; i++) {
		if (st->header_names[i] && strcasecmp(st->header_names[i], name) == 0) {
			return st->header_values[i];
		}
	}
	return NULL;
}

static void lnk_headers_free(lnk_state *st)
{
	if (!st->header_names)
		return;
	for (size_t i = 0; i < st->header_count; i++) {
		free(st->header_names[i]);
		free(st->header_values[i]);
	}
	free(st->header_names);
	free(st->header_values);
	st->header_names = NULL;
	st->header_values = NULL;
	st->header_count = 0;
}

static void lnk_add_header(lnk_state *st, const char *line, size_t len)
{
	const char *colon = memchr(line, ':', len);
	if (!colon)
		return;
	size_t name_len = (size_t)(colon - line);
	size_t vs = name_len + 1;
	while (vs < len && (line[vs] == ' ' || line[vs] == '\t'))
		vs++;
	size_t vl = len - vs;

	char **names = realloc(st->header_names, sizeof(char *) * (st->header_count + 1));
	char **values = realloc(st->header_values, sizeof(char *) * (st->header_count + 1));
	if (!names || !values) {
		if (names) st->header_names = names;
		if (values) st->header_values = values;
		return;
	}
	st->header_names = names;
	st->header_values = values;

	char *n = malloc(name_len + 1);
	char *v = malloc(vl + 1);
	if (!n || !v) { free(n); free(v); return; }
	memcpy(n, line, name_len);
	n[name_len] = '\0';
	memcpy(v, line + vs, vl);
	v[vl] = '\0';
	st->header_names[st->header_count] = n;
	st->header_values[st->header_count] = v;
	st->header_count++;
}

// Forward declaration so the C write callback can call back into the client
// without a "method not found" warning (this file is built with -Werror).
@interface LNKClient (LNKMediaForward)
- (void)lnk_deliverMediaHeadersIfNeeded:(LNKTransfer *)t state:(lnk_state *)st;
@end

static size_t lnk_write_cb(char *ptr, size_t size, size_t nmemb, void *userdata)
{
	lnk_state *st = (lnk_state *)userdata;
	size_t n = size * nmemb;
	LNKTransfer *t = st->transfer;

	if (!t || [t.task lnk_shouldStop])
		return 0;

	if (st->firstByteDone == 0)
		st->firstByteDone = [NSDate timeIntervalSinceReferenceDate];

	switch (t.mode) {
	case LNKModeBuffer: {
		if (st->body_len + n + 1 > st->body_cap) {
			size_t cap = st->body_cap ? st->body_cap : 16384;
			while (cap < st->body_len + n + 1)
				cap *= 2;
			if (cap > kLNKMaxBody)
				return 0;
			char *nb = realloc(st->body, cap);
			if (!nb)
				return 0;
			st->body = nb;
			st->body_cap = cap;
		}
		memcpy(st->body + st->body_len, ptr, n);
		st->body_len += n;
		st->body[st->body_len] = '\0';
		return n;
	}
	case LNKModeDownload:
		return st->file ? fwrite(ptr, 1, n, st->file) : 0;
	case LNKModeStream: {
		if (t.onData)
			t.onData([NSData dataWithBytes:ptr length:n]);
		if (t.onLine) {
			NSString *text = [[NSString alloc] initWithBytes:ptr
				length:n encoding:NSISOLatin1StringEncoding];
			if (text) {
				if (!st->lineBuffer) {
					st->lineBuffer = [[NSMutableString alloc] init];
				}
				[st->lineBuffer appendString:text];
				NSArray *parts = [[st->lineBuffer description] componentsSeparatedByString:@"\n"];
				NSUInteger complete = [parts count] - 1;
				for (NSUInteger i = 0; i < complete; i++) {
					NSString *line = parts[i];
					if ([line hasSuffix:@"\r"])
						line = [line substringToIndex:[line length] - 1];
					t.onLine(line);
				}
				NSString *tail = [parts lastObject];
				[st->lineBuffer setString:tail ? tail : @""];
			}
		}
		return n;
	}
	case LNKModeMediaStream: {
		if (st->encodingUnsupported) {
			return 0; // abort: upstream content-encoding is not identity
		}
		// Redirect bodies are never delivered: the client re-opens the next hop
		// and only the final response should reach the caller.
		if (st->status >= 300 && st->status < 400) {
			return n;
		}
		if (t.client != nil) {
			[t.client lnk_deliverMediaHeadersIfNeeded:t state:st];
		}
		NSData *chunk = [NSData dataWithBytes:ptr length:n];
		if (![t.mediaStream lnk_enqueueData:chunk]) {
			// Bounded buffer full: do NOT enqueue; libcurl re-delivers this chunk
			// after resume, so there is no duplication.
			t.pausedByBuffer = YES;
			[t.mediaStream lnk_noteUpstreamPaused];
			return CURL_WRITEFUNC_PAUSE;
		}
		return n;
	}
	}
	return n;
}

static size_t lnk_header_cb(char *ptr, size_t size, size_t nmemb, void *userdata)
{
	lnk_state *st = (lnk_state *)userdata;
	size_t n = size * nmemb;

	if (n >= 5 && strncmp(ptr, "HTTP/", 5) == 0) {
		lnk_headers_free(st);
		st->status = 0;
		st->headersComplete = NO;
		st->encodingUnsupported = NO;
		size_t i = 0;
		char ver[16];
		while (i < n && ptr[i] != ' ' && i < sizeof(ver) - 1) {
			ver[i] = ptr[i];
			i++;
		}
		ver[i] = '\0';
		snprintf(st->http_version, sizeof(st->http_version), "%s", ver);
		long code = 0;
		while (i < n && (ptr[i] < '0' || ptr[i] > '9'))
			i++;
		while (i < n && ptr[i] >= '0' && ptr[i] <= '9') {
			code = code * 10 + (ptr[i] - '0');
			i++;
		}
		st->status = code;
		st->in_headers = YES;
		return n;
	}
	if (st->in_headers && (n <= 2) && (ptr[0] == '\r' || ptr[0] == '\n')) {
		st->in_headers = NO;
		st->headersComplete = YES;
		const char *ce = lnk_header_value(st, "Content-Encoding");
		if (ce && strcasecmp(ce, "identity") != 0) {
			st->encodingUnsupported = YES;
		}
		// When resuming, if the server ignores Range and responds with 200 OK,
		// rewind and truncate the output file before body bytes arrive so we do
		// not append the full payload onto an existing partial file.
		if (st->transfer && st->transfer.mode == LNKModeDownload &&
			st->transfer.resumeFrom > 0 && st->status == 200 && st->file) {
			fflush(st->file);
			fseek(st->file, 0, SEEK_SET);
			if (ftruncate(fileno(st->file), 0) != 0) {
				// Best effort fallback if ftruncate fails
				rewind(st->file);
			}
			st->transfer.resumeFrom = 0;
		}
		return n;
	}
	if (st->in_headers) {
		size_t len = n;
		if (len > 0 && ptr[len - 1] == '\n') len--;
		if (len > 0 && ptr[len - 1] == '\r') len--;
		if (len > 9 && strncasecmp(ptr, "Location:", 9) == 0) {
			size_t s = 9;
			while (s < len && (ptr[s] == ' ' || ptr[s] == '\t')) s++;
			size_t vl = len - s;
			char *loc = malloc(vl + 1);
			if (loc) {
				memcpy(loc, ptr + s, vl);
				loc[vl] = '\0';
				free(st->location);
				st->location = loc;
			}
		}
		lnk_add_header(st, ptr, len);
		// Preserve every Set-Cookie value (the header dict collapses duplicates).
		if (st->transfer && len > 11 && strncasecmp(ptr, "Set-Cookie:", 11) == 0) {
			size_t cs = 11;
			while (cs < len && (ptr[cs] == ' ' || ptr[cs] == '\t')) cs++;
			if (cs < len) {
				NSString *cv = [[NSString alloc] initWithBytes:ptr + cs
					length:(len - cs) encoding:NSISOLatin1StringEncoding];
				if (cv) {
					NSMutableArray *acc = [st->transfer cookieAccumulator];
					if (!acc) {
						acc = [NSMutableArray array];
						[st->transfer setCookieAccumulator:acc];
					}
					[acc addObject:cv];
				}
			}
		}
	}
	return n;
}

static int lnk_progress_cb(void *clientp, curl_off_t dltotal, curl_off_t dlnow,
                           curl_off_t ultotal, curl_off_t ulnow)
{
	lnk_state *st = (lnk_state *)clientp;
	(void)ultotal; (void)ulnow;
	LNKTransfer *t = st->transfer;
	if (!t)
		return 0;
	if (t.progressBlock)
		t.progressBlock((long long)dlnow, (long long)dltotal > 0 ? (long long)dltotal : -1);
	if ([t.task lnk_shouldStop])
		return 1;
	return 0;
}

#pragma mark - client

static void *lnk_thread_main(void *arg);

@interface LNKClient ()
- (void)networkLoop;
- (void)lnk_pumpOnce;
- (void)lnk_deliverMediaHeadersIfNeeded:(LNKTransfer *)t state:(lnk_state *)st;
- (LNKMediaResponse *)lnk_mediaResponseForTransfer:(LNKTransfer *)t state:(lnk_state *)st;
- (NSError *)lnk_makeError:(NSInteger)code message:(NSString *)message;
- (void)lnk_finishMediaIfNeeded:(LNKTransfer *)t error:(NSError *)error;
@end

@implementation LNKClient {
	pthread_t _thread;
	pthread_mutex_t _lock;
	pthread_cond_t _cond;
	BOOL _started;
	BOOL _stop;
	NSMutableArray *_queue;
	NSMutableArray *_active;
	CURLSH *_share;
	void *_shareLocks;
	CURLM *_multi;
	BOOL _curlReady;
}

+ (void)setLogEnabled:(BOOL)enabled
{
	static BOOL v = NO;
	@synchronized ([LNKClient class]) { v = enabled; gLNKLogEnabled = enabled; }
}

+ (BOOL)lnk_logEnabled { return gLNKLogEnabled; }

+ (instancetype)sharedClient
{
	static LNKClient *shared = nil;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		shared = [[LNKClient alloc] init];
		[shared start];
	});
	return shared;
}

+ (instancetype)clientWithCABundlePath:(NSString *)path
{
	LNKClient *c = [[LNKClient alloc] init];
	if (path)
		c.caBundlePath = path;
	[c start];
	return c;
}

- (id)init
{
	self = [super init];
	if (self) {
		_queue = [[NSMutableArray alloc] init];
		_active = [[NSMutableArray alloc] init];
		pthread_mutex_init(&_lock, NULL);
		pthread_cond_init(&_cond, NULL);
		_defaultConnectTimeout = kLNKDefaultConnect;
		_defaultTimeout = kLNKDefaultTotal;
		NSString *p = [[NSBundle mainBundle] pathForResource:@"ca-bundle" ofType:@"crt"];
		if (p)
			_caBundlePath = [p copy];
	}
	return self;
}

- (void)dealloc
{
	pthread_mutex_lock(&_lock);
	_stop = YES;
	pthread_cond_broadcast(&_cond);
	pthread_mutex_unlock(&_lock);
	if (_started) {
		pthread_join(_thread, NULL);
		_started = NO;
	}
	if (_multi) {
		curl_multi_cleanup(_multi);
		_multi = NULL;
	}
	if (_share) {
		curl_share_cleanup(_share);
		_share = NULL;
	}
	if (_shareLocks) {
		lnk_share_locks *sl = (lnk_share_locks *)_shareLocks;
		for (int _i = 0; _i < CURL_LOCK_DATA_LAST; _i++) pthread_mutex_destroy(&sl->locks[_i]);
		free(sl);
		_shareLocks = NULL;
	}
	pthread_mutex_destroy(&_lock);
	pthread_cond_destroy(&_cond);
}

- (void)start
{
	pthread_mutex_lock(&_lock);
	if (_started) {
		pthread_mutex_unlock(&_lock);
		return;
	}
	_stop = NO;
	pthread_mutex_unlock(&_lock);

	if (!_curlReady) {
		curl_global_init(CURL_GLOBAL_DEFAULT);
		_curlReady = YES;
	}
	if (!_multi) {
		_multi = curl_multi_init();
	}
	if (!_share) {
		lnk_share_locks *sl = (lnk_share_locks *)calloc(1, sizeof(lnk_share_locks));
		if (sl) {
			pthread_mutexattr_t _lattr;
			pthread_mutexattr_init(&_lattr);
			pthread_mutexattr_settype(&_lattr, PTHREAD_MUTEX_RECURSIVE);
			for (int _i = 0; _i < CURL_LOCK_DATA_LAST; _i++) pthread_mutex_init(&sl->locks[_i], &_lattr);
			pthread_mutexattr_destroy(&_lattr);
			_shareLocks = sl;
			_share = curl_share_init();
			if (_share) {
				curl_share_setopt(_share, CURLSHOPT_SHARE, CURL_LOCK_DATA_DNS);
				// SSL_SESSION sharing intentionally NOT enabled: lnk_tls.c installs a per-handle
				// CURLOPT_SSL_CTX_FUNCTION (fresh SSL_CTX per easy handle) for cert-error capture;
				// reusing an SSL_SESSION created under a different SSL_CTX deadlocks/aborts the
				// handshake on this OpenSSL 3.5.8 build. DNS sharing + curl_multi keep-alive reuse
				curl_share_setopt(_share, CURLSHOPT_LOCKFUNC, lnk_share_lock_cb);
				curl_share_setopt(_share, CURLSHOPT_UNLOCKFUNC, lnk_share_unlock_cb);
				curl_share_setopt(_share, CURLSHOPT_USERDATA, sl);
			}
		}
	}
	if (_multi) {
		curl_multi_setopt(_multi, CURLMOPT_MAXCONNECTS, 8L);
	}

	if (pthread_create(&_thread, NULL, lnk_thread_main, (__bridge void *)self) == 0)
		_started = YES;
}

#pragma mark - public api

- (LNKTask *)sendRequest:(LNKRequest *)request completion:(LNKCompletionBlock)completion
{
	LNKTransfer *t = [[LNKTransfer alloc] init];
	t.task = [[LNKTask alloc] init];
	t.request = request ? request : [LNKRequest requestWithURL:@""];
	t.completion = completion;
	t.mode = LNKModeBuffer;
	[self lnk_enqueue:t];
	return t.task;
}

- (LNKTask *)GET:(NSString *)url completion:(LNKCompletionBlock)completion
{
	return [self sendRequest:[LNKRequest requestWithURL:url] completion:completion];
}

- (LNKTask *)GETJSON:(NSString *)url completion:(void (^)(id, NSError *))completion
{
	return [self sendRequest:[LNKRequest requestWithURL:url]
		completion:^(LNKResponse *response, NSData *data, NSError *error) {
			if (error) {
				if (completion) completion(nil, error);
				return;
			}
			NSError *jsonError = nil;
			id parsed = nil;
			if (data && [data length] > 0) {
				parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError];
			}
			if (jsonError) {
				if (completion) completion(nil, jsonError);
				return;
			}
			if (completion) completion(parsed, nil);
		}];
}

- (LNKTask *)downloadRequest:(LNKRequest *)request
                      toPath:(NSString *)path
                  resumeFrom:(long long)resumeFrom
                    progress:(LNKProgressBlock)progress
                  completion:(void (^)(NSString *, NSError *))completion
{
	LNKTransfer *t = [[LNKTransfer alloc] init];
	t.task = [[LNKTask alloc] init];
	t.request = request ? request : [LNKRequest requestWithURL:@""];
	t.mode = LNKModeDownload;
	t.downloadPath = path;
	t.resumeFrom = resumeFrom;
	t.progressBlock = progress;
	NSString *p = [path copy];
	t.completion = ^(LNKResponse *r, NSData *d, NSError *e) {
		if (completion) completion(p, e);
	};
	[self lnk_enqueue:t];
	return t.task;
}

- (LNKTask *)streamRequest:(LNKRequest *)request
                    onData:(void (^)(NSData *))onData
                    onLine:(void (^)(NSString *))onLine
                onComplete:(void (^)(NSError *))onComplete
{
	LNKTransfer *t = [[LNKTransfer alloc] init];
	t.task = [[LNKTask alloc] init];
	t.request = request ? request : [LNKRequest requestWithURL:@""];
	t.mode = LNKModeStream;
	t.onData = onData;
	t.onLine = onLine;
	t.onStreamComplete = onComplete;
	[self lnk_enqueue:t];
	return t.task;
}

- (LNKMediaStream *)mediaStreamRequest:(LNKRequest *)request
							onResponse:(LNKMediaHeadersBlock)onResponse
								onData:(LNKMediaDataBlock)onData
							onComplete:(LNKMediaCompleteBlock)onComplete
{
	LNKTransfer *t = [[LNKTransfer alloc] init];
	t.request = request ? request : [LNKRequest requestWithURL:@""];
	t.mode = LNKModeMediaStream;
	t.client = self;

	__block void *multiPtr = (void *)_multi;
	NSUInteger cap = request.mediaBufferBytes > 0 ? request.mediaBufferBytes : (256 * 1024);
	NSUInteger low = cap / 4;
	LNKMediaStream *stream = [[LNKMediaStream alloc] initWithOnResponse:onResponse
															   onData:onData
														   onComplete:onComplete
															 maxBytes:cap
															 lowWater:low
														  wakeupBlock:^{
		if (multiPtr != NULL) {
			curl_multi_wakeup((CURLM *)multiPtr);
		}
	}];
	t.mediaStream = stream;
	t.task = stream.task;
	[self lnk_enqueue:t];
	return stream;
}

- (void)lnk_enqueue:(LNKTransfer *)t
{
	pthread_mutex_lock(&_lock);
	[_queue addObject:t];
	pthread_cond_signal(&_cond);
	pthread_mutex_unlock(&_lock);
}

#pragma mark - network thread

static void *lnk_thread_main(void *arg)
{
	@autoreleasepool {
		LNKClient *client = (__bridge LNKClient *)arg;
		[client networkLoop];
	}
	return NULL;
}

- (void)networkLoop
{
	while (YES) {
		pthread_mutex_lock(&_lock);
		while ([_queue count] == 0 && [_active count] == 0 && !_stop)
			pthread_cond_wait(&_cond, &_lock);
		if (_stop && [_queue count] == 0 && [_active count] == 0) {
			pthread_mutex_unlock(&_lock);
			break;
		}
		NSArray *pending = [_queue copy];
		[_queue removeAllObjects];
		pthread_mutex_unlock(&_lock);

		@autoreleasepool {
			// Start every newly queued transfer, then do exactly one pump step.
			// Looping here means a long-running media stream no longer starves
			// transfers that arrive while it is active.
			for (LNKTransfer *t in pending) {
				[self lnk_startTransfer:t];
			}
			if ([_active count] > 0) {
				[self lnk_pumpOnce];
			}
		}
	}
}

#pragma mark - start one transfer

- (void)lnk_deliver:(LNKCompletionBlock)block response:(LNKResponse *)r data:(NSData *)d error:(NSError *)e
{
	if (!block)
		return;
	dispatch_async(dispatch_get_main_queue(), ^{
		block(r, d, e);
	});
	lnk_debug("deliver queued to main thread");
}

- (void)lnk_finishTransfer:(LNKTransfer *)t
{	if (t.done)
		return;
	t.done = YES;

	if (t.easy) {
		CURL *easy = (CURL *)t.easy;
		curl_multi_remove_handle(_multi, easy);
		curl_easy_cleanup(easy);
		t.easy = NULL;
	}
	if (t.slist) {
		curl_slist_free_all((struct curl_slist *)t.slist);
		t.slist = NULL;
	}
	if (t.state) {
		lnk_state *st = (lnk_state *)t.state;
		if (st->file) {
			fclose(st->file);
			st->file = NULL;
		}
		lnk_headers_free(st);
		free(st->body);
		free(st->location);
		free(st);
		t.state = NULL;
	}
	[_active removeObject:t];
	[t.task lnk_finish];
}

- (NSError *)lnk_errorForCurl:(CURLcode)code transfer:(LNKTransfer *)t state:(lnk_state *)st
{
	if ([t.task lnk_shouldStop]) {
		return [NSError errorWithDomain:LNKErrorDomain code:LNKErrorCodeCancelled
			userInfo:@{NSLocalizedDescriptionKey: @"cancelled"}];
	}
	switch (code) {
	case CURLE_PEER_FAILED_VERIFICATION: {
		int tls_code = st->tls.code ? st->tls.code : LNK_TLS_OTHER;
		if (code == CURLE_SSL_PEER_CERTIFICATE && tls_code == LNK_TLS_NONE)
			tls_code = LNK_TLS_HOSTNAME_MISMATCH;
		NSString *reason = st->tls.reason[0] ? [NSString stringWithUTF8String:st->tls.reason] : nil;
		NSMutableDictionary *ui = [NSMutableDictionary dictionary];
		ui[NSLocalizedDescriptionKey] = [NSString stringWithFormat:@"TLS verification failed%@",
			reason ? [NSString stringWithFormat:@": %@", reason] : @""];
		ui[LNKTLSErrorCodeKey] = @(tls_code);
		if (reason)
			ui[LNKTLSErrorReasonKey] = reason;
		NSError *e = [NSError errorWithDomain:LNKErrorDomain code:LNKErrorCodeTLS userInfo:ui];
		[t.task lnk_setTLSErrorCode:tls_code];		return e;
	}
	case CURLE_OPERATION_TIMEDOUT:
		return [NSError errorWithDomain:LNKErrorDomain code:LNKErrorCodeTimeout
			userInfo:@{NSLocalizedDescriptionKey: @"timeout"}];
	case CURLE_URL_MALFORMAT:
		return [NSError errorWithDomain:LNKErrorDomain code:LNKErrorCodeInvalidURL
			userInfo:@{NSLocalizedDescriptionKey: @"malformed url"}];
	default:
		return [NSError errorWithDomain:LNKErrorDomain code:LNKErrorCodeTransport
			userInfo:@{NSLocalizedDescriptionKey:
				[NSString stringWithUTF8String:curl_easy_strerror(code)]}];
	}
}

- (void)lnk_startTransfer:(LNKTransfer *)t
{
	if (![t.task lnk_begin]) {
		if (t.completion) {
			[self lnk_deliver:t.completion response:nil data:nil error:[NSError errorWithDomain:LNKErrorDomain
				code:LNKErrorCodeCancelled
				userInfo:@{NSLocalizedDescriptionKey: @"cancelled before start"}]];
		}
		if (t.onStreamComplete) t.onStreamComplete(nil);
		if (t.mode == LNKModeMediaStream && t.mediaStream != nil) {
			[t.mediaStream lnk_finishWithError:[self lnk_makeError:LNKErrorCodeCancelled
														   message:@"cancelled before start"]];
		}
		[t.task lnk_finish];
		return;
	}
	[_active addObject:t];
	t.startedAt = [NSDate timeIntervalSinceReferenceDate];
	t.redirects = 0;
	[self lnk_openRequest:t url:t.request.url];
}

- (void)lnk_openRequest:(LNKTransfer *)t url:(NSString *)url
{
	if (!url || [url length] == 0) {
		NSError *uerr = [NSError errorWithDomain:LNKErrorDomain
			code:LNKErrorCodeInvalidURL userInfo:@{NSLocalizedDescriptionKey: @"empty url"}];
		[self lnk_finishMediaIfNeeded:t error:uerr];
		[self lnk_finishTransfer:t];
		if (t.completion)
			[self lnk_deliver:t.completion response:nil data:nil error:uerr];
		return;
	}

	CURL *easy = curl_easy_init();
	if (!easy) {
		NSError *cerr = [NSError errorWithDomain:LNKErrorDomain
			code:LNKErrorCodeTransport userInfo:@{NSLocalizedDescriptionKey: @"curl_easy_init failed"}];
		[self lnk_finishMediaIfNeeded:t error:cerr];
		[self lnk_finishTransfer:t];
		if (t.completion)
			[self lnk_deliver:t.completion response:nil data:nil error:cerr];
		return;
	}

	lnk_state *st = calloc(1, sizeof(lnk_state));
	st->transfer = t;
	t.state = st;
	t.easy = easy;

	// curl_multi_info_read hands back the easy handle; CURLOPT_PRIVATE is how
	// the pump finds the transfer that owns it. Without this the completed
	// transfer is invisible and the loop would spin until the timeout.
	curl_easy_setopt(easy, CURLOPT_PRIVATE, st);
	if (_share) curl_easy_setopt(easy, CURLOPT_SHARE, _share);

	if (t.mode == LNKModeDownload) {
		FILE *f = fopen([t.downloadPath fileSystemRepresentation],
			t.resumeFrom > 0 ? "ab" : "wb");
		if (!f) {
			[self lnk_finishTransfer:t];
			if (t.completion)
				[self lnk_deliver:t.completion response:nil data:nil error:[NSError errorWithDomain:LNKErrorDomain
					code:LNKErrorCodeFileIO
					userInfo:@{NSLocalizedDescriptionKey: @"cannot open the download file"}]];
			return;
		}
		st->file = f;
		st->file_opened = YES;
	}

	LNKRequest *req = t.request;

	// Record what range (if any) was requested so the final response can be validated.
	t.rangeRequested = NO;
	t.rangeStart = -1;
	t.rangeEnd = -1;
	if (req.byteRange.location != NSNotFound) {
		t.rangeRequested = YES;
		t.rangeStart = (long long)req.byteRange.location;
		t.rangeEnd = (req.byteRange.length > 0)
			? (long long)(req.byteRange.location + req.byteRange.length - 1) : -1;
	}
	BOOL hasExplicitRange = NO;
	for (NSString *hn in req.headers) {
		if ([hn caseInsensitiveCompare:@"Range"] == NSOrderedSame) {
			hasExplicitRange = YES;
			break;
		}
	}
	if (hasExplicitRange) {
		t.rangeRequested = YES;
		if (req.byteRange.location == NSNotFound) {
			t.rangeStart = -2; // header-only range (e.g. bytes=-100); 206 accepted, bytes compared by caller
			t.rangeEnd = -1;
		}
	}

	curl_easy_setopt(easy, CURLOPT_URL, [url UTF8String]);
	curl_easy_setopt(easy, CURLOPT_NOSIGNAL, 1L);
	curl_easy_setopt(easy, CURLOPT_FOLLOWLOCATION, 0L);
	if (t.mode == LNKModeMediaStream) {
		// Media Range must keep raw byte offsets: no automatic decompression,
		// and we send "Accept-Encoding: identity" ourselves below.
		curl_easy_setopt(easy, CURLOPT_HTTP_CONTENT_DECODING, 0L);
	} else {
		curl_easy_setopt(easy, CURLOPT_ACCEPT_ENCODING, "");
	}
	curl_easy_setopt(easy, CURLOPT_SSL_VERIFYPEER, 1L);
	curl_easy_setopt(easy, CURLOPT_SSL_VERIFYHOST, 2L);
	if (_caBundlePath)
		curl_easy_setopt(easy, CURLOPT_CAINFO, [_caBundlePath fileSystemRepresentation]);
	lnk_tls_install(easy, &st->tls);

	NSTimeInterval ct = req.connectTimeout > 0 ? req.connectTimeout : _defaultConnectTimeout;
	NSTimeInterval tt = req.timeout > 0 ? req.timeout : _defaultTimeout;
	curl_easy_setopt(easy, CURLOPT_CONNECTTIMEOUT, (long)ct);
	curl_easy_setopt(easy, CURLOPT_LOW_SPEED_LIMIT, 1L);
	curl_easy_setopt(easy, CURLOPT_LOW_SPEED_TIME, (long)tt);

	curl_easy_setopt(easy, CURLOPT_WRITEFUNCTION, lnk_write_cb);
	curl_easy_setopt(easy, CURLOPT_WRITEDATA, st);
	curl_easy_setopt(easy, CURLOPT_HEADERFUNCTION, lnk_header_cb);
	curl_easy_setopt(easy, CURLOPT_HEADERDATA, st);
	curl_easy_setopt(easy, CURLOPT_NOPROGRESS, 0L);
	curl_easy_setopt(easy, CURLOPT_XFERINFOFUNCTION, lnk_progress_cb);
	curl_easy_setopt(easy, CURLOPT_XFERINFODATA, st);

	BOOL isPost = [req.method isEqualToString:LNKMethodPOST];
	if (t.resumeFrom > 0) {
		// a resumed download is always a GET with a Range header
		isPost = NO;
	}
	if (isPost) {
		curl_easy_setopt(easy, CURLOPT_POST, 1L);
		if (req.body) {
			curl_easy_setopt(easy, CURLOPT_POSTFIELDS, [req.body bytes]);
			curl_easy_setopt(easy, CURLOPT_POSTFIELDSIZE_LARGE, (curl_off_t)[req.body length]);
		} else {
			curl_easy_setopt(easy, CURLOPT_POSTFIELDS, "");
			curl_easy_setopt(easy, CURLOPT_POSTFIELDSIZE_LARGE, 0LL);
		}
	} else if (![req.method isEqualToString:LNKMethodGET]) {
		curl_easy_setopt(easy, CURLOPT_CUSTOMREQUEST, [req.method UTF8String]);
		if (req.body) {
			curl_easy_setopt(easy, CURLOPT_POSTFIELDS, [req.body bytes]);
			curl_easy_setopt(easy, CURLOPT_POSTFIELDSIZE_LARGE, (curl_off_t)[req.body length]);
		}
	}

	struct curl_slist *hdrs = NULL;
	NSString *range = [req rangeHeaderValue];
	if (range)
		hdrs = curl_slist_append(hdrs, [[NSString stringWithFormat:@"Range: %@", range] UTF8String]);
	if (t.resumeFrom > 0) {
		hdrs = curl_slist_append(hdrs, [[NSString stringWithFormat:@"Range: bytes=%lld-",
			t.resumeFrom] UTF8String]);
	}
	if (t.mode == LNKModeMediaStream) {
		hdrs = curl_slist_append(hdrs, "Accept-Encoding: identity");
	}
	// Suppress libcurl's automatic "Expect: 100-continue" for requests with a
	// body: servers that ignore the interim response otherwise stall every
	// POST larger than 1 KB by a full round trip.
	if (isPost || req.body != nil) {
		BOOL callerSetExpect = NO;
		for (NSString *n in req.headers) {
			if ([n caseInsensitiveCompare:@"Expect"] == NSOrderedSame) { callerSetExpect = YES; break; }
		}
		if (!callerSetExpect)
			hdrs = curl_slist_append(hdrs, "Expect:");
	}
	for (NSString *name in req.headers) {
		if (t.mode == LNKModeMediaStream && [name caseInsensitiveCompare:@"Accept-Encoding"] == NSOrderedSame) {
			continue; // media forces identity; never let a caller enable compression
		}
		NSString *value = req.headers[name];
		hdrs = curl_slist_append(hdrs, [[NSString stringWithFormat:@"%@: %@", name, value] UTF8String]);
	}
	if (hdrs) {
		curl_easy_setopt(easy, CURLOPT_HTTPHEADER, hdrs);
		t.slist = hdrs;
	}

	curl_multi_add_handle(_multi, easy);

	lnk_debug("opened %s method=%s", [url UTF8String], [req.method UTF8String]);
}

static BOOL LNKParseContentRange(NSString *cr, long long *start, long long *end, long long *total)
{
	if (![cr isKindOfClass:[NSString class]]) {
		return NO;
	}
	NSString *lower = [cr lowercaseString];
	if (![lower hasPrefix:@"bytes "]) {
		return NO;
	}
	NSString *rest = [cr substringFromIndex:6];
	NSArray *parts = [rest componentsSeparatedByString:@"/"];
	if ([parts count] != 2) {
		return NO;
	}
	NSArray *se = [[parts objectAtIndex:0] componentsSeparatedByString:@"-"];
	if ([se count] != 2) {
		return NO;
	}
	*start = [[se objectAtIndex:0] longLongValue];
	*end = [[se objectAtIndex:1] longLongValue];
	NSString *tot = [parts objectAtIndex:1];
	*total = [tot isEqualToString:@"*"] ? -1 : [tot longLongValue];
	return YES;
}

- (NSError *)lnk_makeError:(NSInteger)code message:(NSString *)message
{
	return [NSError errorWithDomain:LNKErrorDomain code:code
		userInfo:@{NSLocalizedDescriptionKey: message ?: @"media stream error"}];
}

// Make sure a media stream never hangs when the transfer ends before a normal
// completion path (redirect failure, URL failure, curl init failure, ...).
- (void)lnk_finishMediaIfNeeded:(LNKTransfer *)t error:(NSError *)error
{
	if (t.mode == LNKModeMediaStream && t.mediaStream != nil) {
		[t.mediaStream lnk_finishWithError:error];
	}
}

- (LNKMediaResponse *)lnk_mediaResponseForTransfer:(LNKTransfer *)t state:(lnk_state *)st
{
	LNKMediaResponse *r = [[LNKMediaResponse alloc] init];
	r.statusCode = st->status;
	char *eff = NULL;
	if (t.easy) {
		curl_easy_getinfo((CURL *)t.easy, CURLINFO_EFFECTIVE_URL, &eff);
	}
	r.finalURL = eff ? [NSString stringWithUTF8String:eff] : t.request.url;

	NSMutableDictionary *h = [NSMutableDictionary dictionary];
	for (size_t i = 0; i < st->header_count; i++) {
		NSString *name = [[NSString stringWithUTF8String:st->header_names[i]] lowercaseString];
		NSString *value = [NSString stringWithUTF8String:st->header_values[i]];
		if (name && value) {
			h[name] = value;
		}
	}
	r.headers = h;
	r.contentType = h[@"content-type"];
	NSString *cl = h[@"content-length"];
	r.contentLength = cl ? [cl longLongValue] : -1;
	r.contentRange = h[@"content-range"];
	r.contentEncoding = h[@"content-encoding"];
	NSString *ar = h[@"accept-ranges"];
	r.acceptsRanges = (ar != nil && [ar caseInsensitiveCompare:@"bytes"] == NSOrderedSame);
	// Stage timings, captured at header arrival (total is up to this point).
	LNKMetrics *mm = [[LNKMetrics alloc] init];
	double mdns = -1, mconn = -1, mtls = -1, mfirst = -1;
	curl_off_t mrx = 0, mtx = 0;
	if (t.easy) {
		curl_easy_getinfo((CURL *)t.easy, CURLINFO_NAMELOOKUP_TIME, &mdns);
		curl_easy_getinfo((CURL *)t.easy, CURLINFO_CONNECT_TIME, &mconn);
		curl_easy_getinfo((CURL *)t.easy, CURLINFO_APPCONNECT_TIME, &mtls);
		curl_easy_getinfo((CURL *)t.easy, CURLINFO_STARTTRANSFER_TIME, &mfirst);
		curl_easy_getinfo((CURL *)t.easy, CURLINFO_SIZE_DOWNLOAD_T, &mrx);
		curl_easy_getinfo((CURL *)t.easy, CURLINFO_SIZE_UPLOAD_T, &mtx);
	}
	mm.dns = mdns; mm.connect = mconn; mm.tls = mtls; mm.firstByte = mfirst;
	if (t.startedAt > 0)
		mm.total = [NSDate timeIntervalSinceReferenceDate] - t.startedAt;
	mm.bytesReceived = (long long)mrx; mm.bytesSent = (long long)mtx;
	r.metrics = mm;

	r.rangeRequested = t.rangeRequested;

	if (!t.rangeRequested) {
		r.rangeSatisfied = YES;
	} else if (st->status == 206) {
		if (t.rangeStart == -2) {
			r.rangeSatisfied = YES;
		} else {
			long long s = 0, e = 0, total = -1;
			if (LNKParseContentRange(r.contentRange, &s, &e, &total) && s == t.rangeStart && e >= s) {
				if (t.rangeEnd < 0) {
					r.rangeSatisfied = YES;
				} else {
					r.rangeSatisfied = (e <= t.rangeEnd);
				}
			} else {
				r.rangeSatisfied = NO;
			}
		}
	} else {
		r.rangeSatisfied = NO;
	}
	return r;
}

- (void)lnk_deliverMediaHeadersIfNeeded:(LNKTransfer *)t state:(lnk_state *)st
{
	if (t.headersDelivered) {
		return;
	}
	if (st == NULL || !st->headersComplete) {
		return;
	}
	if (st->status >= 300 && st->status < 400) {
		return; // wait for the redirect target; never expose an intermediate hop
	}
	t.headersDelivered = YES;
	LNKMediaResponse *r = [self lnk_mediaResponseForTransfer:t state:st];
	t.rangeSatisfied = r.rangeSatisfied;
	if (r.contentEncoding.length > 0 &&
		[r.contentEncoding caseInsensitiveCompare:@"identity"] != NSOrderedSame) {
		t.encodingUnsupported = YES;
	}
	if (t.mediaStream != nil) {
		[t.mediaStream lnk_setResponse:r];
	}
}

#pragma mark - the pump

- (void)lnk_pumpOnce
{
	if ([_active count] == 0)
		return;

	// 1) Network-thread-only housekeeping: cancel, timeout, pause, resume.
	NSArray *snap = [_active copy];
	for (LNKTransfer *t in snap) {
		if (t.done) {
			continue;
		}
		if (_stop || [t.task lnk_shouldStop]) {
			[self lnk_completeTransfer:t curlResult:CURLE_ABORTED_BY_CALLBACK];
			continue;
		}
		NSTimeInterval ttl = (t.request.timeout > 0) ? t.request.timeout : _defaultTimeout;
		// A media stream is a *live* transfer: the socket legitimately stays open
		// for the whole track, and for as long as the user has it paused. Applying
		// the 605 s wall-clock cap to it killed playback of any track (or any
		// pause) longer than ten minutes. Stall detection for media is done by
		// curl's own low-speed limits plus the transfer's idle heuristics.
		if (t.mode != LNKModeMediaStream &&
			t.startedAt > 0 && ([NSDate timeIntervalSinceReferenceDate] - t.startedAt) > ttl + 5.0) {
			[self lnk_completeTransfer:t curlResult:CURLE_OPERATION_TIMEDOUT];
			continue;
		}
		if (t.mode == LNKModeMediaStream && t.mediaStream != nil && t.easy != NULL) {
			BOOL appPaused = [t.mediaStream lnk_appPaused];
			if (appPaused && !t.pausedByApp) {
				curl_easy_pause((CURL *)t.easy, CURLPAUSE_RECV);
				t.pausedByApp = YES;
				[t.mediaStream lnk_noteUpstreamPaused];
			} else if (!appPaused && t.pausedByApp) {
				t.pausedByApp = NO;
				if (!t.pausedByBuffer) {
					curl_easy_pause((CURL *)t.easy, CURLPAUSE_RECV_CONT);
					[t.mediaStream lnk_noteUpstreamResumed];
				}
			}
			if ([t.mediaStream lnk_takeResumeRequest] && t.pausedByBuffer) {
				t.pausedByBuffer = NO;
				if (!t.pausedByApp) {
					curl_easy_pause((CURL *)t.easy, CURLPAUSE_RECV_CONT);
					[t.mediaStream lnk_noteUpstreamResumed];
				}
			}
		}
	}
	if ([_active count] == 0) {
		return;
	}

	lnk_debug("pump start active=%lu", (unsigned long)[_active count]);

	NSTimeInterval pumpStart = [NSDate timeIntervalSinceReferenceDate];

	for (int _once = 0; _once < 1 && [_active count] > 0; _once++) {
		int running = 0;
		CURLMcode mc = curl_multi_perform(_multi, &running);
		lnk_debug("perform mc=%d running=%d active=%lu", (int)mc, running,
			(unsigned long)[_active count]);

		int queued = 0;
		CURLMsg *msg = NULL;
		while ((msg = curl_multi_info_read(_multi, &queued)) != NULL) {
			if (msg->msg != CURLMSG_DONE)
				continue;
			CURL *easy = msg->easy_handle;
			void *priv = NULL;
			curl_easy_getinfo(easy, CURLINFO_PRIVATE, &priv);
			lnk_state *st = (lnk_state *)priv;
			LNKTransfer *t = st ? st->transfer : nil;
			if (!t) {
				curl_multi_remove_handle(_multi, easy);
				curl_easy_cleanup(easy);
				continue;
			}
			[self lnk_completeTransfer:t curlResult:msg->data.result];
		}

		if (mc != CURLM_OK && mc != CURLM_CALL_MULTI_PERFORM)
			break;
		if ([_active count] == 0)
			break;

		// timeout guard for the whole batch: per-handle timeouts are low-speed limits,
		// this is the hard stop. 用「当前活动请求里最大的 req.timeout」而不是全局默认值，
		// 否则 req.timeout=300 的大文件下载会在默认 60s 就被误杀（真机 prefetch 实测踩到）。
		// Media streams are excluded: they are intentionally long-lived (see above).
		NSTimeInterval maxTO = _defaultTimeout;
		BOOL onlyMedia = YES;
		for (LNKTransfer *t in _active) {
			if (t.mode != LNKModeMediaStream) onlyMedia = NO;
			NSTimeInterval tt = (t.request.timeout > 0) ? t.request.timeout : _defaultTimeout;
			if (tt > maxTO) maxTO = tt;
		}
		NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
		if (!onlyMedia && now > pumpStart + maxTO + 5.0) {
			NSArray *snapshot = [_active copy];
			for (LNKTransfer *t in snapshot) {
				// Never expire a live media stream here; its own idle handling owns it.
				if (t.mode == LNKModeMediaStream) continue;
				[self lnk_completeTransfer:t curlResult:CURLE_OPERATION_TIMEDOUT];
			}
			break;
		}

		curl_multi_wait(_multi, NULL, 0, 50, NULL);
	}
}

- (void)lnk_completeTransfer:(LNKTransfer *)t curlResult:(CURLcode)result
{
	lnk_state *st = (lnk_state *)t.state;
	if (!st || t.done)
		return;

	lnk_debug("complete result=%d status=%ld bytes=%zu", (int)result, st->status, st->body_len);

	BOOL cancelled = [t.task lnk_shouldStop];

	// --- redirect handling: decide before tearing the handle down ---
	if (result == CURLE_OK && !cancelled) {
		long status = st->status;
		BOOL isRedirect = (status == 301 || status == 302 || status == 303 ||
			status == 307 || status == 308);
		if (isRedirect && st->location) {
			if (t.redirects >= kLNKMaxRedirects) {
				NSError *rerr = [NSError errorWithDomain:LNKErrorDomain
					code:LNKErrorCodeTooManyRedirects
					userInfo:@{NSLocalizedDescriptionKey: @"too many redirects"}];
				[self lnk_finishMediaIfNeeded:t error:rerr];
				[self lnk_teardownHandle:t];
				[self lnk_finishTransfer:t];
				if (t.completion)
					[self lnk_deliver:t.completion response:nil data:nil error:rerr];
				return;
			}

			NSString *loc = [NSString stringWithUTF8String:st->location];
			NSString *next = [self lnk_resolveRedirect:loc against:t.request.url];
			if (!next) {
				NSError *rerr = [NSError errorWithDomain:LNKErrorDomain
					code:LNKErrorCodeRedirectNotAllowed
					userInfo:@{NSLocalizedDescriptionKey: @"redirect target not allowed"}];
				[self lnk_finishMediaIfNeeded:t error:rerr];
				[self lnk_teardownHandle:t];
				[self lnk_finishTransfer:t];
				if (t.completion)
					[self lnk_deliver:t.completion response:nil data:nil error:rerr];
				return;
			}

			BOOL cross = ![self lnk_sameOrigin:t.request.url other:next];
			// An HTTPS -> HTTP downgrade is a cross-origin move even when the host
			// matches: everything that was confidential on the wire is no longer
			// confidential, so the same scrubbing rules apply.
			BOOL downgrade = ([t.request.url.lowercaseString hasPrefix:@"https://"] &&
				[next.lowercaseString hasPrefix:@"http://"]);
			BOOL scrub = (cross || downgrade);
			if (scrub)
				[t.cookieAccumulator removeAllObjects];
			LNKRequest *r = [[LNKRequest alloc] init];
			r.url = next;
			r.timeout = t.request.timeout;
			r.connectTimeout = t.request.connectTimeout;
			r.byteRange = t.request.byteRange;

			NSMutableDictionary *hdrs = [NSMutableDictionary dictionary];
			for (NSString *name in t.request.headers) {
				NSString *lower = [name lowercaseString];
				// cross-origin / downgraded hops never carry credentials or a referer
				if (scrub && ([lower isEqualToString:@"authorization"] ||
					[lower isEqualToString:@"cookie"] ||
					[lower isEqualToString:@"origin"] ||
					[lower isEqualToString:@"referer"]))
					continue;
				hdrs[name] = t.request.headers[name];
			}

			NSString *method = t.request.method;
			NSData *body = t.request.body;
			if (status == 303 ||
				((status == 301 || status == 302) && [method isEqualToString:LNKMethodPOST])) {
				method = LNKMethodGET;
				body = nil;
				[hdrs removeObjectForKey:@"Content-Type"];
				[hdrs removeObjectForKey:@"Content-Length"];
			} else if (scrub && body != nil && [body length] > 0) {
				// 307/308 preserve the method *and* the body by definition, but
				// re-sending an encrypted/credentialed payload to an origin we do
				// not trust hands that payload to whoever redirected us. Refuse
				// rather than silently replaying it.
				NSError *rerr = [NSError errorWithDomain:LNKErrorDomain
					code:LNKErrorCodeRedirectNotAllowed
					userInfo:@{NSLocalizedDescriptionKey:
						@"refusing to replay request body across untrusted redirect"}];
				[self lnk_finishMediaIfNeeded:t error:rerr];
				[self lnk_teardownHandle:t];
				[self lnk_finishTransfer:t];
				if (t.completion)
					[self lnk_deliver:t.completion response:nil data:nil error:rerr];
				return;
			}
			r.method = method;
			r.body = body;
			r.headers = hdrs;

			[self lnk_teardownHandle:t];
			t.redirects++;
			t.request = r;
			// a fresh handle per hop: a new handshake, so the new peer is
			// verified independently
			[self lnk_openRequest:t url:next];
			return;
		}
	}

	// --- normal completion ---
	LNKResponse *response = [[LNKResponse alloc] init];
	response.statusCode = st->status;
	response.httpVersion = st->http_version[0] ? [NSString stringWithUTF8String:st->http_version] : nil;

	char *eff = NULL;
	curl_easy_getinfo((CURL *)t.easy, CURLINFO_EFFECTIVE_URL, &eff);
	response.finalURL = eff ? [NSString stringWithUTF8String:eff] : t.request.url;

	NSMutableDictionary *headers = [NSMutableDictionary dictionary];
	for (size_t i = 0; i < st->header_count; i++) {
		NSString *name = [[NSString stringWithUTF8String:st->header_names[i]] lowercaseString];
		NSString *value = [NSString stringWithUTF8String:st->header_values[i]];
		if (name && value)
			headers[name] = value;
	}
	response.headers = headers;
	response.setCookieHeaders = [t.cookieAccumulator copy];

	// timings
	LNKMetrics *m = [[LNKMetrics alloc] init];
	double dns_t = -1, conn_t = -1, tls_t = -1, start_t = -1;
	curl_easy_getinfo((CURL *)t.easy, CURLINFO_NAMELOOKUP_TIME, &dns_t);
	curl_easy_getinfo((CURL *)t.easy, CURLINFO_CONNECT_TIME, &conn_t);
	curl_easy_getinfo((CURL *)t.easy, CURLINFO_APPCONNECT_TIME, &tls_t);
	curl_easy_getinfo((CURL *)t.easy, CURLINFO_STARTTRANSFER_TIME, &start_t);
	m.dns = dns_t;
	m.connect = conn_t;
	m.tls = tls_t;
	m.firstByte = start_t;
	m.total = [NSDate timeIntervalSinceReferenceDate] - t.startedAt;
	curl_off_t rx = 0, tx = 0;
	curl_easy_getinfo((CURL *)t.easy, CURLINFO_SIZE_DOWNLOAD_T, &rx);
	curl_easy_getinfo((CURL *)t.easy, CURLINFO_SIZE_UPLOAD_T, &tx);
	m.bytesReceived = (long long)rx;
	m.bytesSent = (long long)tx;
	response.metrics = m;

	NSData *body = nil;
	if (t.mode == LNKModeBuffer && st->body && st->body_len > 0)
		body = [NSData dataWithBytes:st->body length:st->body_len];
	response.body = body;

	NSError *error = (result == CURLE_OK && !cancelled)
		? nil
		: [self lnk_errorForCurl:(cancelled ? CURLE_ABORTED_BY_CALLBACK : result)
			transfer:t state:st];

	// 下载模式：HTTP 4xx/5xx（尤其断点续传越界的 416）绝不能当成功。
	// 否则会把错误响应体（HTML）写进音频文件。这里统一抬成 NSError 并带上状态码，
	// 由上层缓存层识别 416 后删除残留分片、去掉 Range 重新整份下载。
	if (t.mode == LNKModeDownload && response.statusCode >= 400) {
		error = [NSError errorWithDomain:@"LNKHTTPErrorDomain"
			code:(NSInteger)response.statusCode
			userInfo:@{NSLocalizedDescriptionKey:
				[NSString stringWithFormat:@"下载失败 HTTP %ld", (long)response.statusCode],
				@"LNKHTTPStatus": @((NSInteger)response.statusCode)}];
	}

	// Media stream: final headers + explicit completion classification.
	if (t.mode == LNKModeMediaStream) {
		[self lnk_deliverMediaHeadersIfNeeded:t state:st];
		NSError *merr = nil;
		if (cancelled) {
			merr = [self lnk_makeError:LNKErrorCodeCancelled message:@"cancelled"];
		} else if (st->encodingUnsupported) {
			merr = [self lnk_makeError:LNKErrorCodeContentEncoding
							   message:@"upstream Content-Encoding is not identity"];
		} else if (error != nil) {
			merr = error;
		} else if (st->status >= 400) {
			merr = [self lnk_makeError:LNKErrorCodeHTTPStatus
							   message:[NSString stringWithFormat:@"HTTP %ld", (long)st->status]];
		} else if (t.rangeRequested && !t.rangeSatisfied) {
			merr = [self lnk_makeError:LNKErrorCodeRangeMismatch
							   message:@"range not satisfied by upstream"];
		}
		if (t.mediaStream != nil) {
			[t.mediaStream lnk_finishWithError:merr];
		}
	}

	[self lnk_teardownHandle:t];
	[self lnk_finishTransfer:t];

	if (gLNKLogEnabled) {
		lnk_timing_rotate_if_needed();
		FILE *lnk_tf = fopen("/var/mobile/LNK.timing.log", "a");
		if (lnk_tf) {
			NSString *lnk_host = @"";
			if (response.finalURL) { NSURL *lnk_u = [NSURL URLWithString:response.finalURL]; if (lnk_u.host) lnk_host = lnk_u.host; }
			fprintf(lnk_tf, "lnk %ld total=%.0f dns=%.0f connect=%.0f tls=%.0f firstByte=%.0f rx=%lld host=%s\n",
				(long)response.statusCode, (response.metrics.total) * 1000.0,
				dns_t < 0 ? -1.0 : dns_t * 1000.0, conn_t < 0 ? -1.0 : conn_t * 1000.0,
				tls_t < 0 ? -1.0 : tls_t * 1000.0, start_t < 0 ? -1.0 : start_t * 1000.0,
				(long long)rx, [lnk_host UTF8String]);
			fclose(lnk_tf);
		}
		fprintf(stderr, "lnk: %ld %s %.0fms total dns=%.0f connect=%.0f tls=%.0f firstByte=%.0f rx=%lld %s\n",
			(long)response.statusCode,
			response.httpVersion ? [response.httpVersion UTF8String] : "?",
			(response.metrics.total) * 1000.0,
			dns_t < 0 ? -1.0 : dns_t * 1000.0,
			conn_t < 0 ? -1.0 : conn_t * 1000.0,
			tls_t < 0 ? -1.0 : tls_t * 1000.0,
			start_t < 0 ? -1.0 : start_t * 1000.0,
			(long long)rx,
			response.finalURL ? [response.finalURL UTF8String] : "?");
	}

	if (t.mode == LNKModeMediaStream) {
		// Delivered already through LNKMediaStream on its consumer thread.
	} else if (t.mode == LNKModeStream) {
		// Streaming callbacks stay on the network thread on purpose: an SSE
		// consumer wants the chunks as they arrive, not queued behind UI work.
		// HTTP 4xx/5xx 也必须以 NSError 报给调用方（此前只对下载/媒体流判状态码，
		// 流式请求收到 429/503 时回调 error=nil + 空正文，上层无法区分「无回复」和「失败」）。
		NSError *serr = error;
		if (!serr && st->status >= 400) {
			serr = [self lnk_makeError:LNKErrorCodeHTTPStatus
				message:[NSString stringWithFormat:@"HTTP %ld", (long)st->status]];
		}
		if (t.onStreamComplete) {
			void (^cb)(NSError *) = t.onStreamComplete;
			cb(serr);
		}
	} else if (t.completion) {
		// Completion blocks always run on the main thread, so callers can touch
		// UIKit and their own state without a hop of their own.
		LNKCompletionBlock cb = t.completion;
		LNKResponse *resp = response;
		NSData *bodyCopy = body;
		NSError *errCopy = error;
		dispatch_async(dispatch_get_main_queue(), ^{
			cb(resp, bodyCopy, errCopy);
		});
	}
}

- (void)lnk_teardownHandle:(LNKTransfer *)t
{
	lnk_tls_clear_thread_capture();
	if (t.easy) {
		CURL *easy = (CURL *)t.easy;
		curl_multi_remove_handle(_multi, easy);
		curl_easy_cleanup(easy);
		t.easy = NULL;
	}
	if (t.slist) {
		curl_slist_free_all((struct curl_slist *)t.slist);
		t.slist = NULL;
	}
	if (t.state) {
		lnk_state *st = (lnk_state *)t.state;
		if (st->file) {
			fclose(st->file);
			st->file = NULL;
		}
		lnk_headers_free(st);
		free(st->body);
		free(st->location);
		free(st);
		t.state = NULL;
	}
}

#pragma mark - url helpers

- (NSString *)lnk_originOf:(NSString *)url
{
	NSRange schemeEnd = [url rangeOfString:@"://"];
	if (schemeEnd.location == NSNotFound)
		return nil;
	NSString *scheme = [[url substringToIndex:schemeEnd.location] lowercaseString];
	NSUInteger hostStart = schemeEnd.location + 3;
	NSString *rest = [url substringFromIndex:hostStart];
	NSRange slash = [rest rangeOfString:@"/"];
	NSString *authority = (slash.location == NSNotFound) ? rest : [rest substringToIndex:slash.location];
	return [NSString stringWithFormat:@"%@://%@", scheme, [authority lowercaseString]];
}

- (BOOL)lnk_sameOrigin:(NSString *)a other:(NSString *)b
{
	NSString *oa = [self lnk_originOf:a];
	NSString *ob = [self lnk_originOf:b];
	return (oa && ob && [oa isEqualToString:ob]);
}

- (NSString *)lnk_resolveRedirect:(NSString *)location against:(NSString *)base
{
	if (!location || [location length] == 0)
		return nil;
	NSString *lower = [location lowercaseString];
	if ([lower hasPrefix:@"http://"] || [lower hasPrefix:@"https://"])
		return location;
	NSString *origin = [self lnk_originOf:base];
	if (!origin)
		return nil;
	if ([location hasPrefix:@"//"]) {
		// Protocol-relative: keep the scheme of the base, not "http:" literally.
		// The old code sliced the first 5 characters of the base ("https" for an
		// https base) and appended ":" + "//host/path", producing "https://host"
		// only by luck of the prefix length; over anything else it emitted
		// "http:://host/path", which curl rejects.
		NSString *scheme = [origin rangeOfString:@"://"].location != NSNotFound
			? [[origin substringToIndex:[origin rangeOfString:@"://"].location] lowercaseString]
			: @"https";
		return [NSString stringWithFormat:@"%@:%@", scheme, location];
	}
	if ([location hasPrefix:@"/"])
		return [origin stringByAppendingString:location];
	// relative path: resolve against the base directory
	NSRange last = [base rangeOfString:@"/" options:NSBackwardsSearch];
	if (last.location == NSNotFound)
		return [origin stringByAppendingFormat:@"/%@", location];
	return [[base substringToIndex:last.location + 1] stringByAppendingString:location];
}

@end
