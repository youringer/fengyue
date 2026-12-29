#import "LNKRequest.h"

NSString *const LNKMethodGET = @"GET";
NSString *const LNKMethodPOST = @"POST";

@implementation LNKRequest

+ (instancetype)requestWithURL:(NSString *)url
{
	LNKRequest *r = [[LNKRequest alloc] init];
	r.url = url;
	r.method = LNKMethodGET;
	return r;
}

+ (instancetype)requestWithURL:(NSString *)url method:(NSString *)method
{
	LNKRequest *r = [self requestWithURL:url];
	if (method)
		r.method = method;
	return r;
}

- (id)init
{
	self = [super init];
	if (self) {
		_method = LNKMethodGET;
		_headers = [[NSDictionary alloc] init];
		_timeout = 0;
		_connectTimeout = 0;
		_byteRange = NSMakeRange(NSNotFound, 0);
		_mediaBufferBytes = 0;
	}
	return self;
}

- (void)setHeader:(NSString *)value forName:(NSString *)name
{
	if (name == nil || value == nil)
		return;
	NSMutableDictionary *d = [NSMutableDictionary dictionaryWithDictionary:(_headers ? _headers : @{})];
	d[name] = value;
	_headers = [d copy];
}

- (NSString *)rangeHeaderValue
{
	if (_byteRange.location == NSNotFound)
		return nil;
	if (_byteRange.length == 0)
		return [NSString stringWithFormat:@"bytes=%lu-", (unsigned long)_byteRange.location];
	return [NSString stringWithFormat:@"bytes=%lu-%lu",
		(unsigned long)_byteRange.location,
		(unsigned long)(_byteRange.location + _byteRange.length - 1)];
}

@end
