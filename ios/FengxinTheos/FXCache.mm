#import "FXCache.h"
#import "FXStore.h"

static FXCache *_inst = nil;

@implementation FXCache
+ (FXCache *)shared
{
    if (!_inst) _inst = [[FXCache alloc] init];
    return _inst;
}
- (id)init
{
    self = [super init];
    if (self) {
        _contacts = [[NSMutableArray alloc] init];
        _messages = [[NSMutableArray alloc] init];
    }
    return self;
}
- (NSArray *)contacts { return [[_contacts copy] autorelease]; }
- (void)setContacts:(NSArray *)items
{
    [_contacts removeAllObjects];
    if ([items isKindOfClass:[NSArray class]]) [_contacts addObjectsFromArray:items];
    [[NSNotificationCenter defaultCenter] postNotificationName:FX_DATA_CHANGED object:nil];
}
- (NSArray *)messagesWith:(NSString *)peerQQ
{
    NSString *me = [[NSUserDefaults standardUserDefaults] stringForKey:@"fx_qq"] ?: @"";
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *m in _messages) {
        NSString *f = [m objectForKey:@"from_qq"] ?: @"";
        NSString *t = [m objectForKey:@"to_qq"] ?: @"";
        if (([f isEqualToString:me] && [t isEqualToString:peerQQ]) ||
            ([f isEqualToString:peerQQ] && [t isEqualToString:me])) [out addObject:m];
    }
    return out;
}
- (NSArray *)peerQQs
{
    NSString *me = [FXStore qq];
    NSMutableSet *peers = [NSMutableSet set];
    for (NSDictionary *m in _messages) {
        NSString *f = [m objectForKey:@"from_qq"] ?: @"";
        NSString *t = [m objectForKey:@"to_qq"] ?: @"";
        if ([f isEqualToString:me] && t.length) [peers addObject:t];
        if ([t isEqualToString:me] && f.length) [peers addObject:f];
    }
    return [peers allObjects];
}
- (void)addMessages:(NSArray *)msgs
{
    if (![msgs isKindOfClass:[NSArray class]] || !msgs.count) return;
    NSMutableSet *seen = [NSMutableSet set];
    for (NSDictionary *m in _messages) {
        id mid = [m objectForKey:@"id"];
        if (mid) [seen addObject:[mid stringValue]];
    }
    BOOL added = NO;
    for (NSDictionary *m in msgs) {
        id mid = [m objectForKey:@"id"];
        if (!mid) continue;
        NSString *key = [mid stringValue];
        if ([seen containsObject:key]) continue;
        [seen addObject:key];
        [_messages addObject:m];
        added = YES;
    }
    if (added) {
        [_messages sortUsingComparator:^NSComparisonResult(id a, id b) {
            return [[a objectForKey:@"id"] compare:[b objectForKey:@"id"]];
        }];
        NSInteger last = [self lastId];
        if (last > 0) [[NSUserDefaults standardUserDefaults] setInteger:last forKey:@"fx_last_id"];
        [[NSNotificationCenter defaultCenter] postNotificationName:FX_DATA_CHANGED object:nil];
    }
}
- (NSInteger)lastId
{
    NSInteger mx = [[NSUserDefaults standardUserDefaults] integerForKey:@"fx_last_id"];
    for (NSDictionary *m in _messages) {
        NSInteger i = [[m objectForKey:@"id"] integerValue];
        if (i > mx) mx = i;
    }
    return mx;
}
- (void)clear
{
    [_contacts removeAllObjects];
    [_messages removeAllObjects];
    [[NSUserDefaults standardUserDefaults] setInteger:0 forKey:@"fx_last_id"];
    [[NSNotificationCenter defaultCenter] postNotificationName:FX_DATA_CHANGED object:nil];
}
- (void)dealloc
{
    [_contacts release]; [_messages release];
    [super dealloc];
}
@end
