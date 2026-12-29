#import "LNKTask.h"

NSString *const LNKErrorDomain = @"com.you.legacynetworkkit";
NSString *const LNKTLSErrorCodeKey = @"LNKTLSErrorCode";
NSString *const LNKTLSErrorReasonKey = @"LNKTLSErrorReason";

@interface LNKTask ()
@property (nonatomic, readwrite, copy) NSString *taskID;
@property (nonatomic, readwrite, assign) NSInteger tlsErrorCode;
@end

@implementation LNKTask {
	// Guarded by @synchronized(self): cancel may arrive from any thread while
	// the network thread is finishing the same transfer.
	BOOL _cancelled;
	BOOL _finished;
}

- (id)init
{
	self = [super init];
	if (self) {
		static volatile long long counter = 0;
		long long n = __sync_add_and_fetch(&counter, 1);
		_taskID = [[NSString alloc] initWithFormat:@"lnk-%lld", n];
		_tlsErrorCode = 0;
	}
	return self;
}

- (void)cancel
{
	@synchronized (self) {
		if (_finished)
			return;
		_cancelled = YES;
	}
}

- (BOOL)isCancelled
{
	@synchronized (self) { return _cancelled; }
}

- (BOOL)isFinished
{
	@synchronized (self) { return _finished; }
}

// --- internal, called by LNKClient on the network thread -------------------

- (BOOL)lnk_begin
{
	@synchronized (self) {
		if (_cancelled || _finished)
			return NO;
		return YES;
	}
}

- (BOOL)lnk_shouldStop
{
	@synchronized (self) { return _cancelled || _finished; }
}

- (void)lnk_finish
{
	@synchronized (self) { _finished = YES; }
}

- (void)lnk_setTLSErrorCode:(NSInteger)code
{
	self.tlsErrorCode = code;
}

@end
