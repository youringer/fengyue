#import "LNKResponse.h"

@implementation LNKMetrics

- (id)init
{
	self = [super init];
	if (self) {
		_dns = -1; _connect = -1; _tls = -1; _firstByte = -1; _total = -1;
		_bytesReceived = 0;
		_bytesSent = 0;
	}
	return self;
}

- (NSString *)description
{
	return [NSString stringWithFormat:
		@"total=%.0fms dns=%.0f connect=%.0f tls=%.0f firstByte=%.0f rx=%lld tx=%lld",
		_total * 1000.0, _dns * 1000.0, _connect * 1000.0, _tls * 1000.0,
		_firstByte * 1000.0, _bytesReceived, _bytesSent];
}

@end

@implementation LNKResponse

- (NSString *)headerNamed:(NSString *)name
{
	if (!name || !_headers)
		return nil;
	return _headers[[name lowercaseString]];
}

- (NSString *)description
{
	return [NSString stringWithFormat:@"<%ld %@ %@>",
		(long)_statusCode, _httpVersion ? _httpVersion : @"?", _finalURL ? _finalURL : @"?"];
}

@end
