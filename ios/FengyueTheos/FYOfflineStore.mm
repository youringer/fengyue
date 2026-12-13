#import "FYOfflineStore.h"

@implementation FYOfflineStore

+ (NSString *)docsDir
{
    static NSString *dir = nil;
    if (!dir) {
        dir = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) objectAtIndex:0];
        dir = [[dir stringByAppendingPathComponent:@"fybooks"] retain];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    }
    return dir;
}

+ (NSString *)dirForBook:(NSString *)bid
{
    NSString *d = [[self docsDir] stringByAppendingPathComponent:bid];
    [[NSFileManager defaultManager] createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:nil];
    return d;
}

+ (NSString *)metaPathForBook:(NSString *)bid
{
    return [[self dirForBook:bid] stringByAppendingPathComponent:@"meta.plist"];
}

+ (BOOL)hasOfflineBook:(NSString *)bid
{
    return [[NSFileManager defaultManager] fileExistsAtPath:[self metaPathForBook:bid]];
}

+ (void)saveBook:(NSString *)bid title:(NSString *)title chapters:(NSArray *)chapters
{
    NSString *dir = [self dirForBook:bid];
    NSMutableArray *index = [NSMutableArray array];
    for (NSDictionary *c in chapters) {
        NSString *iid = [c objectForKey:@"iid"] ?: @"";
        NSString *fn = [iid stringByAppendingPathExtension:@"txt"];
        NSString *content = [c objectForKey:@"content"] ?: @"";
        [content writeToFile:[dir stringByAppendingPathComponent:fn] atomically:YES encoding:NSUTF8StringEncoding error:nil];
        [index addObject:@{@"iid": iid,
                           @"title": [c objectForKey:@"title"] ?: @"未命名",
                           @"file": fn}];
    }
    NSMutableDictionary *meta = [NSMutableDictionary dictionary];
    [meta setObject:title ?: @"未知" forKey:@"title"];
    [meta setObject:index forKey:@"chapters"];
    [meta writeToFile:[self metaPathForBook:bid] atomically:YES];
}

+ (NSArray *)chaptersOfBook:(NSString *)bid
{
    NSDictionary *meta = [NSDictionary dictionaryWithContentsOfFile:[self metaPathForBook:bid]];
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *e in ([meta objectForKey:@"chapters"] ?: @[])) {
        NSString *path = [[self dirForBook:bid] stringByAppendingPathComponent:[e objectForKey:@"file"]];
        NSString *content = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] ?: @"";
        [out addObject:@{@"iid": [e objectForKey:@"iid"], @"title": [e objectForKey:@"title"], @"content": content}];
    }
    return out;
}

+ (NSString *)titleOfBook:(NSString *)bid
{
    NSDictionary *meta = [NSDictionary dictionaryWithContentsOfFile:[self metaPathForBook:bid]];
    return [meta objectForKey:@"title"] ?: @"未知";
}

+ (NSArray *)offlineBookIds
{
    NSMutableArray *out = [NSMutableArray array];
    NSArray *all = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:[self docsDir] error:nil];
    for (NSString *d in all) {
        if ([self hasOfflineBook:d]) [out addObject:d];
    }
    return out;
}

+ (void)removeBook:(NSString *)bid
{
    [[NSFileManager defaultManager] removeItemAtPath:[self dirForBook:bid] error:nil];
}

#pragma mark - 阅读进度
+ (NSString *)progressKey { return @"fy_progress_v1"; }

+ (void)setProgress:(NSString *)iid forBook:(NSString *)bid chapterTitle:(NSString *)t
{
    NSMutableDictionary *p = [NSMutableDictionary dictionaryWithDictionary:
                              [[NSUserDefaults standardUserDefaults] dictionaryForKey:[self progressKey]]];
    [p setObject:@{@"iid": iid ?: @"", @"title": t ?: @"", @"at": [NSNumber numberWithDouble:[[NSDate date] timeIntervalSince1970]]} forKey:bid];
    [[NSUserDefaults standardUserDefaults] setObject:p forKey:[self progressKey]];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

+ (NSDictionary *)progressOfBook:(NSString *)bid
{
    NSDictionary *p = [[NSUserDefaults standardUserDefaults] dictionaryForKey:[self progressKey]];
    return [p objectForKey:bid] ?: @{};
}

+ (NSString *)lastChapterOfBook:(NSString *)bid
{
    return [[self progressOfBook:bid] objectForKey:@"iid"];
}

+ (NSString *)lastChapterTitleOfBook:(NSString *)bid
{
    return [[self progressOfBook:bid] objectForKey:@"title"];
}

#pragma mark - 书架
+ (NSString *)favKey { return @"fy_favs_v1"; }

+ (NSArray *)favorites
{
    return [[NSUserDefaults standardUserDefaults] arrayForKey:[self favKey]] ?: @[];
}

+ (void)addFavorite:(NSString *)bid name:(NSString *)name
{
    NSMutableArray *f = [NSMutableArray arrayWithArray:[self favorites]];
    for (NSDictionary *d in f) {
        if ([[d objectForKey:@"bid"] isEqualToString:bid]) return;
    }
    [f addObject:@{@"bid": bid, @"name": name ?: @"未知"}];
    [[NSUserDefaults standardUserDefaults] setObject:f forKey:[self favKey]];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

+ (void)removeFavorite:(NSString *)bid
{
    NSMutableArray *f = [NSMutableArray array];
    for (NSDictionary *d in [self favorites]) {
        if (![[d objectForKey:@"bid"] isEqualToString:bid]) [f addObject:d];
    }
    [[NSUserDefaults standardUserDefaults] setObject:f forKey:[self favKey]];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

+ (BOOL)isFavorite:(NSString *)bid
{
    for (NSDictionary *d in [self favorites]) {
        if ([[d objectForKey:@"bid"] isEqualToString:bid]) return YES;
    }
    return NO;
}

@end
