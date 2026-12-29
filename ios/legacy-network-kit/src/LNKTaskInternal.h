// Internal interface shared by LNKClient and LNKTask. Not public.

#import "LNKTask.h"

@interface LNKTask (LNKInternal)

- (BOOL)lnk_begin;
- (BOOL)lnk_shouldStop;
- (void)lnk_finish;
- (void)lnk_setTLSErrorCode:(NSInteger)code;

@end
