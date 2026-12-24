#import <Foundation/Foundation.h>

@interface CBNetwork : NSObject
+ (void)streamChat:(NSArray *)apiMessages
             model:(NSString *)model
      deepThinking:(BOOL)deep
       smartSearch:(BOOL)search
             delta:(void (^)(NSString *chunk))delta
          reasoning:(void (^)(NSString *chunk))reason
          complete:(void (^)(NSString *full, NSString *sources, NSError *err))complete;
+ (NSString *)base64:(NSData *)data;

// 检查更新：GET /api/update?app=ai&current= -> {new_version, ipa_url, msg}
+ (void)checkUpdate:(void (^)(NSString *newVersion, NSString *ipaURL, NSString *msg))success
          failure:(void (^)(NSError *error))failure;
@end
