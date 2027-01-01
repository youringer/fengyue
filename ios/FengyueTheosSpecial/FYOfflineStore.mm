#import "FYOfflineStore.h"
#import "FYNetwork.h"

@interface FYOfflineStore (FYPrivate)
+ (void)evictAutoCacheKeepingBook:(NSString *)keepBid iid:(NSString *)keepIid;
@end

static NSString *FYStoreStr(id v, NSString *def) {
    return [v isKindOfClass:[NSString class]] ? v : (def ?: @"");
}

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
    // 只有「整本可用」才返回 YES：旧整本缓存没有 partial 标记，视为整本；
    // 阅读中自动预取只写目录 + 部分章节（partial=YES），不算整本离线书，避免书架点书进入残缺的离线模式。
    NSDictionary *meta = [NSDictionary dictionaryWithContentsOfFile:[self metaPathForBook:bid]];
    if (![meta isKindOfClass:[NSDictionary class]]) return NO;
    if ([[meta objectForKey:@"partial"] boolValue]) return NO;
    return [[meta objectForKey:@"chapters"] isKindOfClass:[NSArray class]] && [(NSArray *)[meta objectForKey:@"chapters"] count] > 0;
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
        [index addObject:[NSMutableDictionary dictionaryWithObjectsAndKeys:
                          iid, @"iid",
                          ([c objectForKey:@"title"] ?: @"未命名"), @"title",
                          fn, @"file",
                          [NSNumber numberWithBool:YES], @"pinned",
                          [NSNumber numberWithLongLong:(long long)[[NSDate date] timeIntervalSince1970]], @"at", nil]];
    }
    NSMutableDictionary *meta = [NSMutableDictionary dictionary];
    [meta setObject:title ?: @"未知" forKey:@"title"];
    [meta setObject:index forKey:@"chapters"];
    [meta writeToFile:[self metaPathForBook:bid] atomically:YES];
}

// ===== 自动缓存 / 目录 / 单章写入 =====

static NSString *FYCachedFileForIid(NSString *iid)
{
    NSMutableString *safe = [NSMutableString string];
    for (NSUInteger i = 0; i < iid.length; i++) {
        unichar c = [iid characterAtIndex:i];
        if ((c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' || c == '-') [safe appendFormat:@"%C", c];
        else [safe appendString:@"_"];
    }
    if (!safe.length) [safe appendString:@"chapter"];
    return [safe stringByAppendingPathExtension:@"txt"];
}

static NSMutableDictionary *FYReadMeta(NSString *bid)
{
    NSString *path = [[FYOfflineStore docsDir] stringByAppendingPathComponent:[bid stringByAppendingPathComponent:@"meta.plist"]];
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:path];
    if (![d isKindOfClass:[NSDictionary class]]) return nil;
    NSMutableDictionary *m = [NSMutableDictionary dictionaryWithDictionary:d];
    id chs = [m objectForKey:@"chapters"];
    NSMutableArray *arr = [NSMutableArray array];
    if ([chs isKindOfClass:[NSArray class]]) {
        for (id e in (NSArray *)chs) if ([e isKindOfClass:[NSDictionary class]]) [arr addObject:[NSMutableDictionary dictionaryWithDictionary:(NSDictionary *)e]];
    }
    [m setObject:arr forKey:@"chapters"];
    return m;
}

static BOOL FYEntryHasFile(NSString *bid, NSDictionary *e)
{
    NSString *fn = [e objectForKey:@"file"];
    if (![fn isKindOfClass:[NSString class]] || !fn.length) fn = FYCachedFileForIid([NSString stringWithFormat:@"%@", [e objectForKey:@"iid"] ?: @""]);
    NSString *path = [[[FYOfflineStore docsDir] stringByAppendingPathComponent:bid] stringByAppendingPathComponent:fn];
    NSDictionary *attr = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil];
    return attr && [[attr objectForKey:NSFileSize] longLongValue] > 0;
}

+ (void)saveCatalogue:(NSString *)bid title:(NSString *)title chapters:(NSArray *)chapters
{
    if (!bid.length || !chapters.count) return;
    NSMutableDictionary *meta = FYReadMeta(bid);
    if (!meta) {
        meta = [NSMutableDictionary dictionary];
        [meta setObject:[NSNumber numberWithBool:YES] forKey:@"partial"];
    }
    if (title.length && ![title isEqualToString:@"未知"]) [meta setObject:title forKey:@"title"];
    else if (![meta objectForKey:@"title"]) [meta setObject:@"未知" forKey:@"title"];
    NSMutableDictionary *old = [NSMutableDictionary dictionary];
    for (NSDictionary *e in (NSArray *)[meta objectForKey:@"chapters"]) {
        NSString *iid = [NSString stringWithFormat:@"%@", [e objectForKey:@"iid"] ?: @""];
        if (iid.length) [old setObject:e forKey:iid];
    }
    NSMutableArray *out = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    for (NSDictionary *it in chapters) {
        NSString *iid = [NSString stringWithFormat:@"%@", [it objectForKey:@"iid"] ?: @""];
        if (!iid.length || [seen containsObject:iid]) continue;
        [seen addObject:iid];
        NSString *tt = [it objectForKey:@"title"];
        if (![tt isKindOfClass:[NSString class]] || !tt.length) tt = @"正文";
        NSDictionary *prev = [old objectForKey:iid];
        NSMutableDictionary *e = [NSMutableDictionary dictionary];
        [e setObject:iid forKey:@"iid"];
        [e setObject:tt forKey:@"title"];
        if (prev && FYEntryHasFile(bid, prev)) {
            NSString *pf = [prev objectForKey:@"file"];
            if (pf.length) [e setObject:pf forKey:@"file"];
            else [e setObject:FYCachedFileForIid(iid) forKey:@"file"];
            if ([prev objectForKey:@"pinned"]) [e setObject:[prev objectForKey:@"pinned"] forKey:@"pinned"];
            if ([prev objectForKey:@"at"]) [e setObject:[prev objectForKey:@"at"] forKey:@"at"];
        }
        [out addObject:e];
    }
    // 目录里没有但已经缓存过的章节也保留，避免目录接口少返回时丢失本地正文
    for (NSString *iid in old) {
        if ([seen containsObject:iid]) continue;
        NSDictionary *prev = [old objectForKey:iid];
        if (FYEntryHasFile(bid, prev)) [out addObject:[NSMutableDictionary dictionaryWithDictionary:prev]];
    }
    [meta setObject:out forKey:@"chapters"];
    [meta writeToFile:[self metaPathForBook:bid] atomically:YES];
}

+ (void)cacheChapter:(NSString *)bid bookTitle:(NSString *)bt iid:(NSString *)iid
               title:(NSString *)ct content:(NSString *)content pinned:(BOOL)pinned
{
    if (!bid.length || !iid.length || !content.length) return;
    NSMutableDictionary *meta = FYReadMeta(bid);
    if (!meta) {
        meta = [NSMutableDictionary dictionary];
        [meta setObject:[NSNumber numberWithBool:YES] forKey:@"partial"];
        [meta setObject:(bt.length ? bt : @"未知") forKey:@"title"];
        [meta setObject:[NSMutableArray array] forKey:@"chapters"];
    }
    id curTitle = [meta objectForKey:@"title"];
    if (bt.length && (![curTitle isKindOfClass:[NSString class]] || ![(NSString *)curTitle length] || [(NSString *)curTitle isEqualToString:@"未知"]))
        [meta setObject:bt forKey:@"title"];
    NSString *dir = [self dirForBook:bid];
    NSString *fn = FYCachedFileForIid(iid);
    NSString *path = [dir stringByAppendingPathComponent:fn];
    if (![content writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]) return;
    NSMutableArray *chs = [NSMutableArray arrayWithArray:(NSArray *)[meta objectForKey:@"chapters"]];
    BOOL found = NO;
    for (id obj in chs) {
        if (![obj isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *e = (NSDictionary *)obj;
        if ([[NSString stringWithFormat:@"%@", [e objectForKey:@"iid"] ?: @""] isEqualToString:iid]) {
            NSMutableDictionary *m = [NSMutableDictionary dictionaryWithDictionary:e];
            [m setObject:fn forKey:@"file"];
            if (ct.length) [m setObject:ct forKey:@"title"];
            if (pinned) [m setObject:[NSNumber numberWithBool:YES] forKey:@"pinned"];
            [m setObject:[NSNumber numberWithLongLong:(long long)[[NSDate date] timeIntervalSince1970]] forKey:@"at"];
            NSUInteger idx = [chs indexOfObjectIdenticalTo:obj];
            if (idx != NSNotFound) [chs replaceObjectAtIndex:idx withObject:m];
            found = YES;
            break;
        }
    }
    if (!found) {
        NSMutableDictionary *e = [NSMutableDictionary dictionary];
        [e setObject:iid forKey:@"iid"];
        [e setObject:(ct.length ? ct : @"正文") forKey:@"title"];
        [e setObject:fn forKey:@"file"];
        [e setObject:[NSNumber numberWithLongLong:(long long)[[NSDate date] timeIntervalSince1970]] forKey:@"at"];
        if (pinned) [e setObject:[NSNumber numberWithBool:YES] forKey:@"pinned"];
        [chs addObject:e];
    }
    [meta setObject:chs forKey:@"chapters"];
    [meta writeToFile:[self metaPathForBook:bid] atomically:YES];
    if (!pinned) [self evictAutoCacheKeepingBook:bid iid:iid];
}

// 自动缓存预算（对齐 fqapp ChapterCache：自动缓存有上限，用户主动下载的 pinned 章节不计入且不会被淘汰）
+ (void)evictAutoCacheKeepingBook:(NSString *)keepBid iid:(NSString *)keepIid
{
    NSInteger perBookMax = 30;
    NSInteger globalMax = 80;
    long long globalBytesMax = 20LL * 1024 * 1024;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray *all = [NSMutableArray array];  // @{bid, iid, at, bytes}
    long long totalBytes = 0;
    for (NSString *bid in [self offlineBookIds]) {
        NSMutableDictionary *meta = FYReadMeta(bid);
        if (!meta) continue;
        NSArray *chs = (NSArray *)[meta objectForKey:@"chapters"];
        NSMutableArray *autoList = [NSMutableArray array];
        for (NSUInteger i = 0; i < chs.count; i++) {
            NSDictionary *e = [chs objectAtIndex:i];
            if (![e isKindOfClass:[NSDictionary class]]) continue;
            if ([[e objectForKey:@"pinned"] boolValue]) continue;
            if (!FYEntryHasFile(bid, e)) continue;
            NSString *ii = [NSString stringWithFormat:@"%@", [e objectForKey:@"iid"] ?: @""];
            [autoList addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                                 ii, @"iid",
                                 [e objectForKey:@"at"] ?: [NSNumber numberWithInt:0], @"at", nil]];
        }
        if ((NSInteger)autoList.count > perBookMax) {
            NSArray *sorted = [autoList sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
                return [[a objectForKey:@"at"] compare:[b objectForKey:@"at"]];
            }];
            NSInteger need = (NSInteger)sorted.count - perBookMax;
            NSMutableSet *drop = [NSMutableSet set];
            for (NSInteger k = 0; k < need && k < (NSInteger)sorted.count; k++) {
                NSDictionary *it = [sorted objectAtIndex:k];
                if ([bid isEqualToString:keepBid] && [[it objectForKey:@"iid"] isEqualToString:keepIid]) continue;
                [drop addObject:[it objectForKey:@"iid"]];
            }
            if (drop.count) {
                NSMutableArray *kept = [NSMutableArray array];
                for (NSDictionary *e in chs) {
                    NSString *ii = [NSString stringWithFormat:@"%@", [e objectForKey:@"iid"] ?: @""];
                    if ([drop containsObject:ii] && ![[e objectForKey:@"pinned"] boolValue]) {
                        NSString *fn = [e objectForKey:@"file"] ?: FYCachedFileForIid(ii);
                        [fm removeItemAtPath:[[self dirForBook:bid] stringByAppendingPathComponent:fn] error:nil];
                        continue;
                    }
                    [kept addObject:e];
                }
                [meta setObject:kept forKey:@"chapters"];
                [meta writeToFile:[self metaPathForBook:bid] atomically:YES];
                chs = (NSArray *)[meta objectForKey:@"chapters"];
            }
        }
        // 重新统计
        for (NSDictionary *e in chs) {
            if (![e isKindOfClass:[NSDictionary class]]) continue;
            if ([[e objectForKey:@"pinned"] boolValue]) continue;
            if (!FYEntryHasFile(bid, e)) continue;
            NSString *ii = [NSString stringWithFormat:@"%@", [e objectForKey:@"iid"] ?: @""];
            NSString *fn = [e objectForKey:@"file"] ?: FYCachedFileForIid(ii);
            NSDictionary *attr = [fm attributesOfItemAtPath:[[self dirForBook:bid] stringByAppendingPathComponent:fn] error:nil];
            long long bytes = [[attr objectForKey:NSFileSize] longLongValue];
            totalBytes += bytes;
            [all addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                            bid, @"bid", ii, @"iid",
                            [e objectForKey:@"at"] ?: [NSNumber numberWithInt:0], @"at",
                            [NSNumber numberWithLongLong:bytes], @"bytes", nil]];
        }
    }
    if ((NSInteger)all.count <= globalMax && totalBytes <= globalBytesMax) return;
    NSArray *sorted = [all sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
        return [[a objectForKey:@"at"] compare:[b objectForKey:@"at"]];
    }];
    NSInteger excessCount = MAX(0, (NSInteger)sorted.count - globalMax);
    long long excessBytes = MAX(0, totalBytes - globalBytesMax);
    NSMutableDictionary *removedByBook = [NSMutableDictionary dictionary];
    for (NSDictionary *it in sorted) {
        if (excessCount <= 0 && excessBytes <= 0) break;
        NSString *bid = [it objectForKey:@"bid"];
        NSString *ii = [it objectForKey:@"iid"];
        if ([bid isEqualToString:keepBid] && [ii isEqualToString:keepIid]) continue;
        NSMutableSet *rm = [removedByBook objectForKey:bid];
        if (!rm) { rm = [NSMutableSet set]; [removedByBook setObject:rm forKey:bid]; }
        if ([rm containsObject:ii]) continue;
        [rm addObject:ii];
        excessCount--;
        excessBytes -= [[it objectForKey:@"bytes"] longLongValue];
    }
    for (NSString *bid in removedByBook) {
        NSMutableDictionary *meta = FYReadMeta(bid);
        if (!meta) continue;
        NSArray *chs = (NSArray *)[meta objectForKey:@"chapters"];
        NSMutableArray *kept = [NSMutableArray array];
        for (NSDictionary *e in chs) {
            NSString *ii = [NSString stringWithFormat:@"%@", [e objectForKey:@"iid"] ?: @""];
            if ([[removedByBook objectForKey:bid] containsObject:ii] && ![[e objectForKey:@"pinned"] boolValue]) {
                NSString *fn = [e objectForKey:@"file"] ?: FYCachedFileForIid(ii);
                [fm removeItemAtPath:[[self dirForBook:bid] stringByAppendingPathComponent:fn] error:nil];
                continue;
            }
            [kept addObject:e];
        }
        [meta setObject:kept forKey:@"chapters"];
        [meta writeToFile:[self metaPathForBook:bid] atomically:YES];
    }
}

+ (BOOL)hasCachedChapter:(NSString *)bid iid:(NSString *)iid
{
    if (!bid.length || !iid.length) return NO;
    NSDictionary *meta = [NSDictionary dictionaryWithContentsOfFile:[self metaPathForBook:bid]];
    for (NSDictionary *e in [meta objectForKey:@"chapters"]) {
        if (![e isKindOfClass:[NSDictionary class]]) continue;
        if ([[NSString stringWithFormat:@"%@", [e objectForKey:@"iid"] ?: @""] isEqualToString:iid])
            return FYEntryHasFile(bid, e);
    }
    return NO;
}

+ (NSInteger)cachedChapterCountForBook:(NSString *)bid
{
    NSDictionary *meta = [NSDictionary dictionaryWithContentsOfFile:[self metaPathForBook:bid]];
    NSInteger n = 0;
    for (NSDictionary *e in [meta objectForKey:@"chapters"]) {
        if (![e isKindOfClass:[NSDictionary class]]) continue;
        if (FYEntryHasFile(bid, e)) n++;
    }
    return n;
}

+ (long long)totalCachedBytes
{
    long long total = 0;
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *bid in [self offlineBookIds]) {
        NSDictionary *meta = [NSDictionary dictionaryWithContentsOfFile:[self metaPathForBook:bid]];
        for (NSDictionary *e in [meta objectForKey:@"chapters"]) {
            if (![e isKindOfClass:[NSDictionary class]]) continue;
            NSString *fn = [e objectForKey:@"file"] ?: FYCachedFileForIid([NSString stringWithFormat:@"%@", [e objectForKey:@"iid"] ?: @""]);
            NSDictionary *attr = [fm attributesOfItemAtPath:[[self dirForBook:bid] stringByAppendingPathComponent:fn] error:nil];
            total += [[attr objectForKey:NSFileSize] longLongValue];
        }
    }
    return total;
}

+ (void)clearAutoCache
{
    for (NSString *bid in [self offlineBookIds]) {
        NSMutableDictionary *meta = FYReadMeta(bid);
        if (!meta) continue;
        BOOL partial = [[meta objectForKey:@"partial"] boolValue];
        NSArray *chs = (NSArray *)[meta objectForKey:@"chapters"];
        NSMutableArray *kept = [NSMutableArray array];
        for (NSDictionary *e in chs) {
            if (![e isKindOfClass:[NSDictionary class]]) continue;
            if ([[e objectForKey:@"pinned"] boolValue]) { [kept addObject:e]; continue; }
            NSString *fn = [e objectForKey:@"file"] ?: FYCachedFileForIid([NSString stringWithFormat:@"%@", [e objectForKey:@"iid"] ?: @""]);
            [[NSFileManager defaultManager] removeItemAtPath:[[self dirForBook:bid] stringByAppendingPathComponent:fn] error:nil];
            if (!partial) { /* 整本书里未 pinned 的不常见，也清掉正文 */ }
        }
        if (partial) {
            if (!kept.count) { [self removeBook:bid]; continue; }
            [meta setObject:kept forKey:@"chapters"];
            [meta writeToFile:[self metaPathForBook:bid] atomically:YES];
        } else if (kept.count) {
            [meta setObject:kept forKey:@"chapters"];
            [meta writeToFile:[self metaPathForBook:bid] atomically:YES];
        } else {
            [self removeBook:bid];
        }
    }
}

// 章节索引：只含 iid/title/file，不含正文（离线阅读器不再把整本书读入内存）
+ (NSArray *)chapterIndexOfBook:(NSString *)bid
{
    NSDictionary *meta = [NSDictionary dictionaryWithContentsOfFile:[self metaPathForBook:bid]];
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *e in ([meta objectForKey:@"chapters"] ?: @[])) {
        if (![e isKindOfClass:[NSDictionary class]]) continue;
        [out addObject:@{@"iid": [e objectForKey:@"iid"] ?: @"",
                         @"title": [e objectForKey:@"title"] ?: @"正文",
                         @"file": [e objectForKey:@"file"] ?: @""}];
    }
    return out;
}

// 按需读取单章正文：翻到某章时才从磁盘读该章，避免整本书常驻内存
+ (NSDictionary *)chapterOfBook:(NSString *)bid iid:(NSString *)iid
{
    NSDictionary *meta = [NSDictionary dictionaryWithContentsOfFile:[self metaPathForBook:bid]];
    for (NSDictionary *e in ([meta objectForKey:@"chapters"] ?: @[])) {
        if (![e isKindOfClass:[NSDictionary class]]) continue;
        NSString *eiid = [NSString stringWithFormat:@"%@", [e objectForKey:@"iid"] ?: @""];
        if ([eiid isEqualToString:iid]) {
            NSString *fn = [e objectForKey:@"file"] ?: @"";
            NSString *path = [[self dirForBook:bid] stringByAppendingPathComponent:fn];
            NSString *content = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] ?: @"";
            return @{@"iid": iid, @"title": [e objectForKey:@"title"] ?: @"正文", @"content": content};
        }
    }
    return @{@"iid": iid ?: @"", @"title": @"正文", @"content": @""};
}

+ (NSArray *)chaptersOfBook:(NSString *)bid
{
    NSDictionary *meta = [NSDictionary dictionaryWithContentsOfFile:[self metaPathForBook:bid]];
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *e in ([meta objectForKey:@"chapters"] ?: @[])) {
        if (![e isKindOfClass:[NSDictionary class]]) continue;
        NSString *path = [[self dirForBook:bid] stringByAppendingPathComponent:([e objectForKey:@"file"] ?: @"")];
        NSString *content = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] ?: @"";
        [out addObject:@{@"iid": [e objectForKey:@"iid"] ?: @"", @"title": [e objectForKey:@"title"] ?: @"正文", @"content": content}];
    }
    return out;
}

+ (NSString *)titleOfBook:(NSString *)bid
{
    NSDictionary *meta = [NSDictionary dictionaryWithContentsOfFile:[self metaPathForBook:bid]];
    NSString *t = [meta objectForKey:@"title"];
    if ([t isKindOfClass:[NSString class]] && t.length && ![t isEqualToString:@"未知"]) return t;
    NSDictionary *names = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"fy_book_names_v1"];
    NSString *n = [names objectForKey:bid];
    if ([n isKindOfClass:[NSString class]] && n.length) return n;
    NSDictionary *fav = [self favoriteInfo:bid];
    NSString *fn = [fav objectForKey:@"name"];
    if ([fn isKindOfClass:[NSString class]] && fn.length && ![fn isEqualToString:@"未知"]) return fn;
    return t ?: @"未知";
}

+ (NSArray *)offlineBookIds
{
    NSMutableArray *out = [NSMutableArray array];
    NSArray *all = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:[self docsDir] error:nil];
    for (NSString *d in all) {
        NSDictionary *meta = [NSDictionary dictionaryWithContentsOfFile:[self metaPathForBook:d]];
        if (![meta isKindOfClass:[NSDictionary class]]) continue;
        BOOL any = NO;
        for (NSDictionary *e in [meta objectForKey:@"chapters"]) {
            if ([e isKindOfClass:[NSDictionary class]] && FYEntryHasFile(d, e)) { any = YES; break; }
        }
        if (any) [out addObject:d];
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

+ (NSArray *)allProgressForSync
{
    NSDictionary *p = [[NSUserDefaults standardUserDefaults] dictionaryForKey:[self progressKey]] ?: @{};
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *bid in p) {
        NSDictionary *e = [p objectForKey:bid];
        if (![e isKindOfClass:[NSDictionary class]]) continue;
        NSString *iid = FYStoreStr([e objectForKey:@"iid"], @"");
        if (!iid.length) continue;
        [out addObject:@{@"bid": bid, @"iid": iid, @"para": @0,
                         @"title": FYStoreStr([e objectForKey:@"title"], @""),
                         @"ts": @((long long)([[e objectForKey:@"at"] doubleValue] ?: [[NSDate date] timeIntervalSince1970]))}];
    }
    return out;
}

+ (void)mergeCloudProgress:(NSDictionary *)prog
{
    if (![prog isKindOfClass:[NSDictionary class]] || !prog.count) return;
    NSMutableDictionary *p = [NSMutableDictionary dictionaryWithDictionary:
                              [[NSUserDefaults standardUserDefaults] dictionaryForKey:[self progressKey]] ?: @{}];
    BOOL changed = NO;
    for (NSString *bid in prog) {
        NSDictionary *c = [prog objectForKey:bid];
        if (![c isKindOfClass:[NSDictionary class]]) continue;
        NSString *iid = FYStoreStr([c objectForKey:@"iid"], @"");
        if (!iid.length) continue;
        long long cts = [[c objectForKey:@"ts"] longLongValue];
        NSDictionary *local = [p objectForKey:bid];
        long long lts = [[local objectForKey:@"at"] longLongValue];
        if (!local || cts > lts) {
            [p setObject:@{@"iid": iid, @"title": FYStoreStr([c objectForKey:@"title"], @""),
                           @"at": [NSNumber numberWithLongLong:cts ?: (long long)[[NSDate date] timeIntervalSince1970]]} forKey:bid];
            changed = YES;
        }
    }
    if (changed) {
        [[NSUserDefaults standardUserDefaults] setObject:p forKey:[self progressKey]];
        [[NSUserDefaults standardUserDefaults] synchronize];
    }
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
// 书架按账号隔离（对齐 fqapp 多账号书架），并从旧全局键平滑迁移
+ (NSString *)favKey
{
    NSString *u = [self userName];
    NSString *key = u.length ? [@"fy_favs_v2_" stringByAppendingString:u] : @"fy_favs_v2_guest";
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    if (![d objectForKey:key]) {
        NSArray *legacy = [d arrayForKey:@"fy_favs_v1"];
        if (legacy) { [d setObject:legacy forKey:key]; [d synchronize]; }
    }
    return key;
}

+ (NSArray *)favorites
{
    return [[NSUserDefaults standardUserDefaults] arrayForKey:[self favKey]] ?: @[];
}

+ (void)addFavorite:(NSString *)bid name:(NSString *)name
{
    [self addFavorite:bid name:name cover:nil finish:nil];
}
+ (void)addFavorite:(NSString *)bid name:(NSString *)name cover:(NSString *)cover finish:(id)finish
{
    if (!bid.length) return;
    NSMutableArray *f = [NSMutableArray arrayWithArray:[self favorites]];
    for (NSInteger i = 0; i < (NSInteger)f.count; i++) {
        NSDictionary *d = [f objectAtIndex:i];
        if ([FYStoreStr([d objectForKey:@"bid"], @"") isEqualToString:bid]) {
            // 已有收藏：补齐缺失的封面与完结状态，避免书架封面空白
            NSMutableDictionary *m = [NSMutableDictionary dictionaryWithDictionary:d];
            if (!FYStoreStr([m objectForKey:@"name"], @"").length) [m setObject:(name ?: @"未知") forKey:@"name"];
            if (cover.length && !FYStoreStr([m objectForKey:@"cover"], @"").length) [m setObject:cover forKey:@"cover"];
            if (finish && ![m objectForKey:@"finish"]) [m setObject:finish forKey:@"finish"];
            [f replaceObjectAtIndex:i withObject:m];
            [[NSUserDefaults standardUserDefaults] setObject:f forKey:[self favKey]];
            [[NSUserDefaults standardUserDefaults] synchronize];
            return;
        }
    }
    NSMutableDictionary *e = [NSMutableDictionary dictionaryWithObjectsAndKeys:
                              bid, @"bid", (name ?: @"未知"), @"name", nil];
    if (cover.length) [e setObject:cover forKey:@"cover"];
    if (finish) [e setObject:finish forKey:@"finish"];
    [f addObject:e];
    [[NSUserDefaults standardUserDefaults] setObject:f forKey:[self favKey]];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

+ (void)repairFavoriteNames
{
    NSArray *favs = [self favorites];
    for (NSDictionary *f in favs) {
        NSString *bid = FYStoreStr([f objectForKey:@"bid"], @"");
        NSString *name = FYStoreStr([f objectForKey:@"name"], @"");
        if (!bid.length || (name.length && ![name isEqualToString:@"未知"])) continue;
        [FYNetwork getData:[NSString stringWithFormat:@"/api/v1/books/%@", bid] params:nil
                   success:^(id data) {
            NSString *real = FYStoreStr([data objectForKey:@"book_name"], @"");
            if (!real.length) real = FYStoreStr([data objectForKey:@"title"], @"");
            if (!real.length || [real isEqualToString:@"未知"]) return;
            NSMutableArray *f = [NSMutableArray arrayWithArray:[self favorites]];
            for (int i = 0; i < (int)f.count; i++) {
                NSDictionary *d = [f objectAtIndex:i];
                if ([FYStoreStr([d objectForKey:@"bid"], @"") isEqualToString:bid]) {
                    NSMutableDictionary *m = [NSMutableDictionary dictionaryWithDictionary:d];
                    [m setObject:real forKey:@"name"];
                    [f replaceObjectAtIndex:i withObject:m];
                    break;
                }
            }
            [[NSUserDefaults standardUserDefaults] setObject:f forKey:[self favKey]];
            [[NSUserDefaults standardUserDefaults] synchronize];
        } failure:nil];
    }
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

// 把 JSON 值规整为 NSUserDefaults 可接受的属性列表类型（NSNull/字典/数组一律剔除）
static id FYPlistSafe(id v)
{
    if (!v || v == [NSNull null]) return nil;
    if ([v isKindOfClass:[NSString class]]) return v;
    if ([v isKindOfClass:[NSNumber class]]) return v;
    if ([v isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *o = [NSMutableDictionary dictionary];
        for (id k in (NSDictionary *)v) {
            if (![k isKindOfClass:[NSString class]]) continue;
            id s = FYPlistSafe([v objectForKey:k]);
            if (s) [o setObject:s forKey:k];
        }
        return o;
    }
    if ([v isKindOfClass:[NSArray class]]) {
        NSMutableArray *o = [NSMutableArray array];
        for (id item in (NSArray *)v) {
            id s = FYPlistSafe(item);
            if (s) [o addObject:s];
        }
        return o;
    }
    return nil;  // NSDate/NSData 等其它类型不入库
}

+ (void)addFavorite:(NSString *)bid info:(NSDictionary *)info
{
    NSMutableArray *f = [NSMutableArray arrayWithArray:[self favorites]];
    NSMutableArray *clean = [NSMutableArray array];
    for (NSDictionary *d in f) {
        if (![[d objectForKey:@"bid"] isEqualToString:bid]) [clean addObject:d];
    }
    // 只保留可安全写入 NSUserDefaults 的字段，避免 NSNull 导致 setObject 失败（加入书架无反应）
    NSMutableDictionary *e = [NSMutableDictionary dictionary];
    NSArray *keys = info ? [info allKeys] : @[];
    for (id k in keys) {
        if (![k isKindOfClass:[NSString class]]) continue;
        id s = FYPlistSafe([info objectForKey:k]);
        if (s) [e setObject:s forKey:k];
    }
    [e setObject:bid ?: @"" forKey:@"bid"];
    NSString *nm = [e objectForKey:@"name"];
    if (![nm isKindOfClass:[NSString class]] || !nm.length) [e setObject:@"未知" forKey:@"name"];
    [clean addObject:e];
    [[NSUserDefaults standardUserDefaults] setObject:clean forKey:[self favKey]];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

+ (NSDictionary *)favoriteInfo:(NSString *)bid
{
    for (NSDictionary *d in [self favorites]) {
        if ([[d objectForKey:@"bid"] isEqualToString:bid]) return d;
    }
    return nil;
}

// 合并云端书架：云端项 {id,name,cover,finish} -> 本地 {bid,name,cover,finish}
// 只补本地缺失的书（按 bid 去重），不覆盖本地已有项。返回是否有新增。
// 云端书架为权威：同步名称/封面/完结状态，并移除云端已删除的条目；
// 仅当云端返回非空列表时才执行，避免接口降级返回空数组把本地书架清空。
+ (BOOL)mergeCloudShelf:(NSArray *)cloudItems
{
    if (![cloudItems isKindOfClass:[NSArray class]] || !cloudItems.count) return NO;
    NSMutableArray *ordered = [NSMutableArray array];
    NSMutableDictionary *byId = [NSMutableDictionary dictionary];
    for (id raw in cloudItems) {
        if (![raw isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *it = (NSDictionary *)raw;
        id iid = [it objectForKey:@"id"] ?: [it objectForKey:@"bid"];
        if (!iid) continue;
        NSString *bid = [NSString stringWithFormat:@"%@", iid];
        NSMutableDictionary *e = [NSMutableDictionary dictionary];
        [e setObject:bid forKey:@"bid"];
        NSString *nm = FYStoreStr([it objectForKey:@"name"], @"");
        [e setObject:(nm.length ? nm : @"未知") forKey:@"name"];
        id cov = [it objectForKey:@"cover"];
        if (cov) [e setObject:cov forKey:@"cover"];
        id fin = [it objectForKey:@"finish"];
        if (fin) [e setObject:fin forKey:@"finish"];
        [byId setObject:e forKey:bid];
        [ordered addObject:bid];
    }
    if (!ordered.count) return NO;
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:ordered.count];
    for (NSString *bid in ordered) [out addObject:[byId objectForKey:bid]];
    NSArray *old = [self favorites];
    BOOL changed = ![out isEqualToArray:old];
    if (changed) {
        [[NSUserDefaults standardUserDefaults] setObject:out forKey:[self favKey]];
        [[NSUserDefaults standardUserDefaults] synchronize];
    }
    return changed;
}

// 导出本地书架为云端格式 {id,name,cover,finish}
+ (NSArray *)favoritesForCloud
{
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *d in [self favorites]) {
        NSMutableDictionary *e = [NSMutableDictionary dictionary];
        id bid = [d objectForKey:@"bid"];
        [e setObject:(bid ?: @"") forKey:@"id"];
        [e setObject:([d objectForKey:@"name"] ?: @"未知") forKey:@"name"];
        id cov = [d objectForKey:@"cover"];
        if (cov) [e setObject:cov forKey:@"cover"];
        id fin = [d objectForKey:@"finish"];
        if (fin) [e setObject:fin forKey:@"finish"];
        [out addObject:e];
    }
    return out;
}

#pragma mark - 阅读历史
+ (NSString *)historyKey { return @"fy_history_v1"; }
+ (NSArray *)history
{
    return [[NSUserDefaults standardUserDefaults] arrayForKey:[self historyKey]] ?: @[];
}
+ (void)addHistory:(NSString *)bid name:(NSString *)name chapter:(NSString *)chapterTitle
{
    if (!bid.length) return;
    NSMutableArray *h = [NSMutableArray arrayWithArray:[self history]];
    NSMutableArray *clean = [NSMutableArray array];
    for (NSDictionary *d in h) {
        if (![[d objectForKey:@"bid"] isEqualToString:bid]) [clean addObject:d];
    }
    [clean insertObject:@{@"bid": bid, @"name": name ?: @"未知",
                          @"chapter": chapterTitle ?: @"",
                          @"at": [NSNumber numberWithDouble:[[NSDate date] timeIntervalSince1970]]} atIndex:0];
    while (clean.count > 50) [clean removeLastObject];
    [[NSUserDefaults standardUserDefaults] setObject:clean forKey:[self historyKey]];
    [[NSUserDefaults standardUserDefaults] synchronize];
}
// 记住书名：写入统一书名表 + 回填收藏/历史里的「未知」占位，
// 首页「继续阅读」/阅读页页脚/书架不再出现「未知」「未命名」
+ (void)rememberBookName:(NSString *)name forBook:(NSString *)bid
{
    if (![bid isKindOfClass:[NSString class]] || !bid.length) return;
    if (![name isKindOfClass:[NSString class]] || !name.length) return;
    if ([name isEqualToString:@"未知"] || [name isEqualToString:@"未命名"]) return;
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *names = [NSMutableDictionary dictionaryWithDictionary:[d dictionaryForKey:@"fy_book_names_v1"] ?: @{}];
    [names setObject:name forKey:bid];
    [d setObject:names forKey:@"fy_book_names_v1"];
    // 回填书架收藏
    NSArray *favArr = [self favorites];
    BOOL favChanged = NO;
    NSMutableArray *fav = [NSMutableArray arrayWithCapacity:favArr.count];
    for (NSDictionary *f in favArr) {
        NSString *fn = [f objectForKey:@"name"];
        BOOL bad = (![fn isKindOfClass:[NSString class]] || !fn.length || [fn isEqualToString:@"未知"] || [fn isEqualToString:@"未命名"]);
        if ([[f objectForKey:@"bid"] isEqualToString:bid] && bad) {
            NSMutableDictionary *m = [NSMutableDictionary dictionaryWithDictionary:f];
            [m setObject:name forKey:@"name"];
            [fav addObject:m]; favChanged = YES;
        } else [fav addObject:f];
    }
    if (favChanged) [d setObject:fav forKey:[self favKey]];
    // 回填阅读历史
    NSArray *hisArr = [self history];
    BOOL hisChanged = NO;
    NSMutableArray *his = [NSMutableArray arrayWithCapacity:hisArr.count];
    for (NSDictionary *h in hisArr) {
        NSString *hn = [h objectForKey:@"name"];
        BOOL bad = (![hn isKindOfClass:[NSString class]] || !hn.length || [hn isEqualToString:@"未知"] || [hn isEqualToString:@"未知书"] || [hn isEqualToString:@"未命名"]);
        if ([[h objectForKey:@"bid"] isEqualToString:bid] && bad) {
            NSMutableDictionary *m = [NSMutableDictionary dictionaryWithDictionary:h];
            [m setObject:name forKey:@"name"];
            [his addObject:m]; hisChanged = YES;
        } else [his addObject:h];
    }
    if (hisChanged) [d setObject:his forKey:[self historyKey]];
    [d synchronize];
}


+ (NSString *)coverOfBook:(NSString *)bid
{
    if (![bid isKindOfClass:[NSString class]] || !bid.length) return nil;
    NSDictionary *m = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"fy_book_covers_v1"];
    id c = [m isKindOfClass:[NSDictionary class]] ? [m objectForKey:bid] : nil;
    if ([c isKindOfClass:[NSString class]] && [(NSString *)c length]) return (NSString *)c;
    NSDictionary *fav = [self favoriteInfo:bid];
    id fc = [fav isKindOfClass:[NSDictionary class]] ? [fav objectForKey:@"cover"] : nil;
    if ([fc isKindOfClass:[NSString class]] && [(NSString *)fc length]) return (NSString *)fc;
    return nil;
}

+ (void)rememberCover:(NSString *)cover forBook:(NSString *)bid
{
    if (![bid isKindOfClass:[NSString class]] || !bid.length) return;
    if (![cover isKindOfClass:[NSString class]] || !cover.length) return;
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *names = [NSMutableDictionary dictionaryWithDictionary:[d dictionaryForKey:@"fy_book_covers_v1"] ?: @{}];
    [names setObject:cover forKey:bid];
    [d setObject:names forKey:@"fy_book_covers_v1"];
    NSArray *favArr = [self favorites];
    BOOL favChanged = NO;
    NSMutableArray *fav = [NSMutableArray arrayWithCapacity:favArr.count];
    for (NSDictionary *f in favArr) {
        NSString *fc = [f objectForKey:@"cover"];
        BOOL bad = (![fc isKindOfClass:[NSString class]] || !fc.length);
        if ([[f objectForKey:@"bid"] isEqualToString:bid] && bad) {
            NSMutableDictionary *m = [NSMutableDictionary dictionaryWithDictionary:f];
            [m setObject:cover forKey:@"cover"];
            [fav addObject:m]; favChanged = YES;
        } else [fav addObject:f];
    }
    if (favChanged) [d setObject:fav forKey:[self favKey]];
    NSArray *hisArr = [self history];
    BOOL hisChanged = NO;
    NSMutableArray *his = [NSMutableArray arrayWithCapacity:hisArr.count];
    for (NSDictionary *h in hisArr) {
        NSString *hc = [h objectForKey:@"cover"];
        BOOL bad = (![hc isKindOfClass:[NSString class]] || !hc.length);
        if ([[h objectForKey:@"bid"] isEqualToString:bid] && bad) {
            NSMutableDictionary *m = [NSMutableDictionary dictionaryWithDictionary:h];
            [m setObject:cover forKey:@"cover"];
            [his addObject:m]; hisChanged = YES;
        } else [his addObject:h];
    }
    if (hisChanged) [d setObject:his forKey:[self historyKey]];
    [d synchronize];
}

+ (void)clearHistory
{
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:[self historyKey]];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

#pragma mark - 搜索历史
+ (NSString *)searchHistoryKey { return @"fy_search_history_v1"; }
+ (NSArray *)searchHistory
{
    return [[NSUserDefaults standardUserDefaults] arrayForKey:[self searchHistoryKey]] ?: @[];
}
+ (void)addSearchHistory:(NSString *)keyword
{
    if (!keyword.length) return;
    NSMutableArray *h = [NSMutableArray arrayWithArray:[self searchHistory]];
    [h removeObject:keyword];
    [h insertObject:keyword atIndex:0];
    while (h.count > 20) [h removeLastObject];
    [[NSUserDefaults standardUserDefaults] setObject:h forKey:[self searchHistoryKey]];
    [[NSUserDefaults standardUserDefaults] synchronize];
}
+ (void)clearSearchHistory
{
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:[self searchHistoryKey]];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

// 段评（纯本地，无云端）：按 bid+iid+para 存储评论列表
static NSString *FYParaKey(NSString *bid, NSString *iid, NSInteger para)
{
    return [NSString stringWithFormat:@"fy_para_%@_%@_%ld", bid ?: @"", iid ?: @"", (long)para];
}
+ (NSArray *)paraCommentsFor:(NSString *)bid iid:(NSString *)iid para:(NSInteger)para
{
    return [[NSUserDefaults standardUserDefaults] arrayForKey:FYParaKey(bid, iid, para)] ?: @[];
}
+ (void)addParaComment:(NSString *)text forBook:(NSString *)bid iid:(NSString *)iid para:(NSInteger)para
{
    if (!text.length) return;
    NSMutableArray *c = [NSMutableArray arrayWithArray:[self paraCommentsFor:bid iid:iid para:para]];
    NSDictionary *item = @{@"t": text, @"ts": @((long long)[[NSDate date] timeIntervalSince1970])};
    [c addObject:item];
    while (c.count > 50) [c removeObjectAtIndex:0];
    [[NSUserDefaults standardUserDefaults] setObject:c forKey:FYParaKey(bid, iid, para)];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

#pragma mark - 音色
+ (NSString *)toneId
{
    NSString *t = [[NSUserDefaults standardUserDefaults] stringForKey:@"fy_tone_id"];
    return t.length ? t : @"4";
}
+ (void)setToneId:(NSString *)tid
{
    [[NSUserDefaults standardUserDefaults] setObject:tid ?: @"4" forKey:@"fy_tone_id"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

+ (NSInteger)apiMode
{
    return 1;   // API 写死官方直连；体验优化开关只影响请求转发，不改变此处
}
// 特供版：书架与阅读记录仅存本机，无账户体系；体验优化开关控制请求通道，默认开启
+ (BOOL)optimizationEnabled { return [[NSUserDefaults standardUserDefaults] boolForKey:@"fy_opt_enabled"]; }
+ (void)setOptimizationEnabled:(BOOL)on {
    [[NSUserDefaults standardUserDefaults] setBool:on forKey:@"fy_opt_enabled"];
    [[NSUserDefaults standardUserDefaults] setBool:YES forKey:@"fy_opt_set"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}
+ (BOOL)accountEnabled { return NO; }
+ (void)setAccountEnabled:(BOOL)on {}
+ (void)setApiMode:(NSInteger)mode { [self setOptimizationEnabled:(mode == 0)]; }

#pragma mark - 无账户（数据直接本机存储）
+ (NSString *)userName { return @""; }
+ (NSString *)authToken { return @""; }
+ (void)saveUser:(NSString *)uname token:(NSString *)token {}
+ (void)logout {}

+ (NSInteger)totalCachedChapters
{
    NSInteger n = 0;
    for (NSString *bid in [self offlineBookIds]) {
        n += [self cachedChapterCountForBook:bid];
    }
    return n;
}
+ (NSString *)exportBackupJSON
{
    NSMutableArray *shelf = [NSMutableArray array];
    for (NSDictionary *f in [self favorites]) {
        NSString *bid = [f objectForKey:@"bid"] ?: @"";
        NSString *grp = [[NSUserDefaults standardUserDefaults] stringForKey:[@"fy_grp_" stringByAppendingString:bid]];
        NSMutableDictionary *it = [NSMutableDictionary dictionaryWithDictionary:f];
        if (grp.length) [it setObject:grp forKey:@"group"];
        [shelf addObject:it];
    }
    NSDictionary *d = [NSDictionary dictionaryWithObjectsAndKeys:
                       @1, @"version", @"洋柿子小说", @"app",
                       shelf, @"shelf", [self allProgressForSync], @"progress",
                       [self history], @"history", nil];
    NSData *j = [NSJSONSerialization dataWithJSONObject:d options:0 error:nil];
    return j ? [[[NSString alloc] initWithData:j encoding:NSUTF8StringEncoding] autorelease] : @"";
}
+ (BOOL)importBackupJSON:(NSString *)json
{
    if (!json.length) return NO;
    NSData *data = [json dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *d = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![d isKindOfClass:[NSDictionary class]]) return NO;
    NSArray *shelf = [d objectForKey:@"shelf"];
    if ([shelf isKindOfClass:[NSArray class]]) {
        for (NSDictionary *f in shelf) {
            if (![f isKindOfClass:[NSDictionary class]]) continue;
            NSString *bid = [NSString stringWithFormat:@"%@", [f objectForKey:@"bid"] ?: @""];
            if (!bid.length) continue;
            [self addFavorite:bid info:f];
            NSString *grp = [f objectForKey:@"group"];
            if ([grp isKindOfClass:[NSString class]] && grp.length)
                [[NSUserDefaults standardUserDefaults] setObject:grp forKey:[@"fy_grp_" stringByAppendingString:bid]];
        }
    }
    NSArray *prog = [d objectForKey:@"progress"];
    if ([prog isKindOfClass:[NSArray class]]) {
        for (NSDictionary *p in prog) {
            if (![p isKindOfClass:[NSDictionary class]]) continue;
            NSString *bid = [NSString stringWithFormat:@"%@", [p objectForKey:@"bid"] ?: @""];
            NSString *iid = [NSString stringWithFormat:@"%@", [p objectForKey:@"iid"] ?: @""];
            if (bid.length && iid.length)
                [self setProgress:iid forBook:bid chapterTitle:[p objectForKey:@"title"] ?: @"正文"];
        }
    }
    NSArray *hist = [d objectForKey:@"history"];
    if ([hist isKindOfClass:[NSArray class]]) {
        for (NSDictionary *h in hist) {
            if (![h isKindOfClass:[NSDictionary class]]) continue;
            NSString *bid = [NSString stringWithFormat:@"%@", [h objectForKey:@"bid"] ?: @""];
            if (bid.length) [self addHistory:bid name:[h objectForKey:@"name"] ?: @"未知" chapter:[h objectForKey:@"chapter"] ?: @""];
        }
    }
    [[NSUserDefaults standardUserDefaults] synchronize];
    return YES;
}
+ (NSInteger)totalReadSeconds
{
    return [[NSUserDefaults standardUserDefaults] integerForKey:@"fy_read_seconds"];
}
+ (void)addReadSeconds:(NSInteger)sec
{
    if (sec <= 0) return;
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    [d setInteger:[self totalReadSeconds] + sec forKey:@"fy_read_seconds"];
    NSDateFormatter *f = [[[NSDateFormatter alloc] init] autorelease];
    [f setDateFormat:@"yyyy-MM-dd"];
    NSString *day = [f stringFromDate:[NSDate date]];
    NSString *k = [@"fy_read_day_" stringByAppendingString:day];
    [d setInteger:[self readSecondsForDay:day] + sec forKey:k];
    [d synchronize];
}
+ (NSInteger)readSecondsForDay:(NSString *)dayKey
{
    return [[NSUserDefaults standardUserDefaults] integerForKey:[@"fy_read_day_" stringByAppendingString:dayKey]];
}

// 清除所有本地数据（书架、进度、历史、离线缓存、统计等）
+ (void)clearAll
{
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *docs = [self docsDir];
    if ([fm fileExistsAtPath:docs]) {
        [fm removeItemAtPath:docs error:nil];
    }
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    [d removeObjectForKey:@"fy_font_v1"];
    [d removeObjectForKey:@"fy_line_v1"];
    [d removeObjectForKey:@"fy_align_v1"];
    [d removeObjectForKey:@"fy_power_save_v1"];
    [d removeObjectForKey:@"fy_read_theme_v1"];
    [d removeObjectForKey:@"fy_read_seconds"];
    [d removeObjectForKey:@"fy_drama_last_vid"];
    [d removeObjectForKey:@"fy_drama_last_sid"];
    [d removeObjectForKey:@"fy_page_mode_v1"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}
@end
