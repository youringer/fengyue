#import "LNKMediaStreamInternal.h"

#import "LNKTask.h"
#import <pthread.h>

// Global backpressure budget across every media stream (approximate atomic).
static volatile long sGlobalBuffered = 0;
static long sGlobalMax = 2 * 1024 * 1024; // 2 MB

@implementation LNKMediaResponse

- (NSString *)headerNamed:(NSString *)name
{
	if (!name || !_headers) {
		return nil;
	}
	return _headers[[name lowercaseString]];
}

@end

@interface LNKMediaStream () {
	NSCondition *_cond;
	NSMutableArray *_queue;      // NSData chunks, FIFO
	NSUInteger _queued;          // bytes currently in _queue
	NSUInteger _maxBytes;        // per-stream cap
	NSUInteger _lowWater;        // resume threshold
	BOOL _finished;
	BOOL _cancelled;
	BOOL _pausedForFull;
	volatile int _resumeRequested;
	volatile int _appPaused;
	LNKMediaResponse *_response;
	NSError *_finishError;
	LNKMediaHeadersBlock _onResponse;
	LNKMediaDataBlock _onData;
	LNKMediaCompleteBlock _onComplete;
	dispatch_block_t _wakeup;
	NSInteger _pauseCount;
	NSInteger _resumeCount;
}
@property (nonatomic, strong, readwrite) LNKTask *task;
@end

@implementation LNKMediaStream

- (instancetype)initWithOnResponse:(LNKMediaHeadersBlock)onResponse
							onData:(LNKMediaDataBlock)onData
						onComplete:(LNKMediaCompleteBlock)onComplete
						  maxBytes:(NSUInteger)maxBytes
						  lowWater:(NSUInteger)lowWater
					   wakeupBlock:(dispatch_block_t)wakeupBlock
{
	self = [super init];
	if (self) {
		_cond = [[NSCondition alloc] init];
		_queue = [NSMutableArray array];
		_maxBytes = maxBytes > 0 ? maxBytes : (256 * 1024);
		_lowWater = lowWater > 0 ? lowWater : (_maxBytes / 4);
		_onResponse = [onResponse copy];
		_onData = [onData copy];
		_onComplete = [onComplete copy];
		_wakeup = [wakeupBlock copy];
		_task = [[LNKTask alloc] init];
		[NSThread detachNewThreadSelector:@selector(consumerMain) toTarget:self withObject:nil];
	}
	return self;
}

- (NSUInteger)bufferedBytes
{
	[_cond lock];
	NSUInteger v = _queued;
	[_cond unlock];
	return v;
}

- (NSInteger)pauseCount
{
	[_cond lock];
	NSInteger v = _pauseCount;
	[_cond unlock];
	return v;
}

- (NSInteger)resumeCount
{
	[_cond lock];
	NSInteger v = _resumeCount;
	[_cond unlock];
	return v;
}

- (BOOL)lnk_enqueueData:(NSData *)data
{
	if (data == nil) {
		return YES;
	}
	NSUInteger len = [data length];
	[_cond lock];
	if (_finished || _cancelled) {
		[_cond unlock];
		return YES; // drop silently, transfer is over
	}
	long globalNow = __sync_add_and_fetch(&sGlobalBuffered, 0);
	if (_queued + len > _maxBytes || globalNow + (long)len > sGlobalMax) {
		_pausedForFull = YES;
		[_cond unlock];
		return NO; // caller returns CURL_WRITEFUNC_PAUSE, same bytes come back later
	}
	[_queue addObject:data];
	_queued += len;
	__sync_add_and_fetch(&sGlobalBuffered, (long)len);
	[_cond signal];
	[_cond unlock];
	return YES;
}

- (void)lnk_setResponse:(LNKMediaResponse *)response
{
	[_cond lock];
	_response = response;
	[_cond signal];
	[_cond unlock];
}

- (void)lnk_finishWithError:(NSError *)error
{
	[_cond lock];
	if (_finished) {
		[_cond unlock];
		return;
	}
	_finished = YES;
	_finishError = [error copy];
	[_cond signal];
	[_cond unlock];
}

- (BOOL)lnk_isCancelled
{
	[_cond lock];
	BOOL v = _cancelled;
	[_cond unlock];
	return v;
}

- (BOOL)lnk_appPaused
{
	return _appPaused != 0;
}

- (BOOL)lnk_takeResumeRequest
{
	if (_resumeRequested != 0) {
		_resumeRequested = 0;
		return YES;
	}
	return NO;
}

- (void)lnk_noteUpstreamPaused
{
	[_cond lock];
	_pauseCount += 1;
	[_cond unlock];
}

- (void)lnk_noteUpstreamResumed
{
	[_cond lock];
	_resumeCount += 1;
	[_cond unlock];
}

- (void)pause
{
	_appPaused = 1;
}

- (void)resume
{
	_appPaused = 0;
	_resumeRequested = 1;
	dispatch_block_t w = _wakeup;
	if (w) {
		w();
	}
}

- (void)cancel
{
	[_cond lock];
	if (_cancelled) {
		[_cond unlock];
		return;
	}
	_cancelled = YES;
	_finished = YES;
	NSUInteger drained = _queued;
	[_queue removeAllObjects];
	_queued = 0;
	[_cond signal];
	[_cond unlock];
	if (drained > 0) {
		__sync_sub_and_fetch(&sGlobalBuffered, (long)drained);
	}
	[self.task cancel];
	dispatch_block_t w = _wakeup;
	if (w) {
		w();
	}
}

- (void)consumerMain
{
	@autoreleasepool {
		[_cond lock];
		while (_response == nil && !_finished && !_cancelled) {
			[_cond wait];
		}
		LNKMediaResponse *resp = _response;
		[_cond unlock];

		if (resp != nil && _onResponse) {
			_onResponse(resp);
		}

		for (;;) {
			[_cond lock];
			while ([_queue count] == 0 && !_finished && !_cancelled) {
				[_cond wait];
			}
			if ([_queue count] == 0) {
				[_cond unlock];
				break;
			}
			NSData *chunk = [_queue objectAtIndex:0];
			[_queue removeObjectAtIndex:0];
			NSUInteger len = [chunk length];
			_queued = (_queued >= len) ? (_queued - len) : 0;
			__sync_sub_and_fetch(&sGlobalBuffered, (long)len);
			BOOL resume = (_pausedForFull && _queued <= _lowWater);
			if (resume) {
				_pausedForFull = NO;
				_resumeRequested = 1;
			}
			[_cond unlock];

			if (resume) {
				dispatch_block_t w = _wakeup;
				if (w) {
					w();
				}
			}
			if (_onData) {
				_onData(chunk);
			}
		}

		[_cond lock];
		NSError *err = _finishError;
		BOOL cancelled = _cancelled;
		[_cond unlock];
		if (cancelled && err == nil) {
			err = [NSError errorWithDomain:@"com.you.legacynetworkkit"
									  code:LNKErrorCodeCancelled
								  userInfo:@{NSLocalizedDescriptionKey: @"cancelled"}];
		}
		if (_onComplete) {
			_onComplete(err);
		}
		// Release caller-captured blocks so the stream (and any object they
		// retain, e.g. the proxy connection) can be deallocated. This runs on
		// the consumer thread after every callback has been delivered, so it can
		// never race a callback that is still executing.
		[_cond lock];
		_onResponse = nil;
		_onData = nil;
		_onComplete = nil;
		_wakeup = nil;
		[_cond unlock];
	}
}

@end
