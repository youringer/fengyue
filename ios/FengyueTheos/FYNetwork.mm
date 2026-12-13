#import "FYNetwork.h"

static NSString *gBaseURL = @"http://novel.148368.xyz";

@implementation FYNetwork

+ (NSString *)baseURL { return gBaseURL; }
+ (void)setBaseURL:(NSString *)url { gBaseURL = [url copy]; }

+ (void)get:(NSString *)path params:(NSDictionary *)params
    success:(void (^)(id json))success failure:(void (^)(NSError *error))failure
{
    NSMutableString *qs = [NSMutableString string];
    if (params) {
        NSUInteger i = 0;
        for (NSString *k in params) {
            [qs appendFormat:@"%@%@=%@", i++ ? @"&" : @"?", k,
             [[params objectForKey:k] stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding]];
        }
    }
    NSString *full = [NSString stringWithFormat:@"%@%@%@", gBaseURL, path, qs];
    NSURLRequest *req = [NSURLRequest requestWithURL:[NSURL URLWithString:full]
                                        cachePolicy:NSURLRequestUseProtocolCachePolicy
                                    timeoutInterval:20];
    [NSURLConnection sendAsynchronousRequest:req queue:[NSOperationQueue mainQueue]
                           completionHandler:^(NSURLResponse *resp, NSData *data, NSError *err) {
        if (err || !data) { if (failure) failure(err); return; }
        id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if (json) { if (success) success(json); }
        else if (failure) failure([NSError errorWithDomain:@"FYNetwork" code:-1 userInfo:nil]);
    }];
}

+ (void)search:(NSString *)keyword success:(void (^)(NSArray *))success failure:(void (^)(NSError *))failure
{
    [self get:@"/api/v1/search"
       params:@{@"query": keyword, @"offset": @"0", @"tab_type": @"3", @"count": @"10"}
      success:^(id json) {
        NSArray *tabs = [json objectForKey:@"search_tabs"] ?: [[json objectForKey:@"data"] objectForKey:@"search_tabs"] ?: @[];
        NSArray *books = @[];
        for (NSDictionary *t in tabs) {
            if ([[t objectForKey:@"title"] isEqualToString:@"书籍"] ||
                [[NSString stringWithFormat:@"%@", [t objectForKey:@"tab_type"]] isEqualToString:@"3"]) {
                books = [t objectForKey:@"data"] ?: @[];
                break;
            }
        }
        if (!books.count && tabs.count) books = [[tabs objectAtIndex:0] objectForKey:@"data"] ?: @[];
        NSMutableArray *out = [NSMutableArray array];
        for (NSDictionary *item in books) {
            NSArray *bds = [item objectForKey:@"book_data"];
            NSDictionary *b = bds.count ? [bds objectAtIndex:0] : item;
            if (b) [out addObject:b];
        }
        if (success) success(out);
      }
      failure:failure];
}

+ (void)fetchAllChapters:(NSString *)bid
                progress:(void (^)(NSInteger, NSInteger))progress
                 success:(void (^)(NSArray *, NSString *))success
                 failure:(void (^)(NSError *))failure
{
    // 书信息
    [self get:[NSString stringWithFormat:@"/api/v1/books/%@", bid] params:nil
      success:^(id infoJson) {
        NSString *title = [infoJson objectForKey:@"title"] ?: [infoJson objectForKey:@"book_name"] ?: @"未知";
        // 目录
        [self get:[NSString stringWithFormat:@"/api/v1/books/%@/directory", bid] params:nil
          success:^(id dirJson) {
            NSArray *items = [dirJson objectForKey:@"item_data_list"] ?: @[];
            NSMutableArray *ids = [NSMutableArray array];
            for (NSDictionary *it in items) {
                id iid = [it objectForKey:@"item_id"];
                if (iid) [ids addObject:[NSString stringWithFormat:@"%@", iid]];
            }
            if (progress) progress(0, (NSInteger)ids.count);
            NSMutableArray *all = [NSMutableArray array];
            __block NSUInteger idx = 0;
            __block void (^nextBatch)(void);
            nextBatch = [^{
                if (idx >= ids.count) { if (success) success(all, title); return; }
                NSUInteger end = MIN(idx + 80, ids.count);
                NSArray *batch = [ids subarrayWithRange:NSMakeRange(idx, end - idx)];
                NSString *joined = [batch componentsJoinedByString:@","];
                [self get:@"/api/v1/chapters/full" params:@{@"book_id": bid, @"item_ids": joined}
                  success:^(id j) {
                    NSDictionary *infos = [j objectForKey:@"item_infos"] ?: @{};
                    for (NSString *cid in batch) {
                        NSDictionary *c = [infos objectForKey:cid] ?: @{};
                        [all addObject:@{@"iid": cid,
                                         @"title": [c objectForKey:@"title"] ?: @"未命名",
                                         @"content": [c objectForKey:@"content"] ?: @""}];
                    }
                    idx = end;
                    if (progress) progress((NSInteger)idx, (NSInteger)ids.count);
                    nextBatch();
                  }
                  failure:^(NSError *e) { if (failure) failure(e); }];
            } copy];
            nextBatch();
          }
          failure:failure];
      }
      failure:failure];
}

@end
