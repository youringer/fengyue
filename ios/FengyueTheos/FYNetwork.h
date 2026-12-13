#import <Foundation/Foundation.h>

@interface FYNetwork : NSObject

+ (NSString *)baseURL;
+ (void)setBaseURL:(NSString *)url;

// GET JSON。成功回调 dict/array，失败回调 NSError。
+ (void)get:(NSString *)path params:(NSDictionary *)params
    success:(void (^)(id json))success failure:(void (^)(NSError *error))failure;

// 下载整本书所有章节 -> NSArray of @{@"title":..., @"content":...}
+ (void)fetchAllChapters:(NSString *)bid
                progress:(void (^)(NSInteger done, NSInteger total))progress
                 success:(void (^)(NSArray *chapters, NSString *title))success
                 failure:(void (^)(NSError *error))failure;

@end
