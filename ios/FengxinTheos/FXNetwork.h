#import <Foundation/Foundation.h>

@interface FXNetwork : NSObject
+ (NSString *)baseURL;
+ (void)request:(NSString *)path
         method:(NSString *)method
         params:(NSDictionary *)params
     completion:(void (^)(NSDictionary *json, NSError *err))completion;
+ (void)registerQQ:(NSString *)qq nick:(NSString *)nick botQQ:(NSString *)botQQ groupQQ:(NSString *)groupQQ
        completion:(void (^)(NSDictionary *json, NSError *err))completion;
+ (void)status:(NSString *)qq completion:(void (^)(NSDictionary *json, NSError *err))completion;
+ (void)contacts:(NSString *)qq completion:(void (^)(NSArray *items, NSError *err))completion;
+ (void)friendReq:(NSString *)qq peerQQ:(NSString *)peerQQ peerNick:(NSString *)peerNick
       completion:(void (^)(NSDictionary *json, NSError *err))completion;
+ (void)sendFrom:(NSString *)fromQQ to:(NSString *)toQQ text:(NSString *)text
      completion:(void (^)(NSDictionary *json, NSError *err))completion;
+ (void)pull:(NSString *)qq since:(NSInteger)since completion:(void (^)(NSArray *items, NSError *err))completion;
+ (void)configWithCompletion:(void (^)(NSDictionary *json, NSError *err))completion;
+ (void)accountRegisterUser:(NSString *)user password:(NSString *)pw qq:(NSString *)qq
                 completion:(void (^)(NSDictionary *json, NSError *err))completion;
+ (void)accountLoginUser:(NSString *)user password:(NSString *)pw
              completion:(void (^)(NSDictionary *json, NSError *err))completion;
+ (void)groupSendUser:(NSString *)user password:(NSString *)pw text:(NSString *)text
           completion:(void (^)(NSDictionary *json, NSError *err))completion;
+ (void)groupSendUser:(NSString *)user password:(NSString *)pw text:(NSString *)text
                image:(NSString *)imageB64
           completion:(void (^)(NSDictionary *json, NSError *err))completion;
+ (void)groupMessagesSince:(NSInteger)since completion:(void (^)(NSArray *items, NSError *err))completion;
+ (void)groupMessagesSince:(NSInteger)since groupId:(NSString *)gid
                completion:(void (^)(NSArray *items, NSError *err))completion;
+ (void)groupSendUser:(NSString *)user password:(NSString *)pw groupId:(NSString *)gid
                 text:(NSString *)text image:(NSString *)imageB64
           completion:(void (^)(NSDictionary *json, NSError *err))completion;
+ (void)botGroupsWithCompletion:(void (^)(NSArray *items, NSError *err))completion;
+ (void)groupHistory:(NSString *)gid since:(NSInteger)since
          completion:(void (^)(NSArray *items, NSError *err))completion;
+ (void)appGroups:(NSString *)user completion:(void (^)(NSArray *items, NSError *err))completion;
+ (void)appGroupCreate:(NSString *)name user:(NSString *)user password:(NSString *)pw
            completion:(void (^)(NSDictionary *json, NSError *err))completion;
+ (void)appGroupJoin:(NSString *)code user:(NSString *)user password:(NSString *)pw
          completion:(void (^)(NSDictionary *json, NSError *err))completion;
+ (void)appGroupMembers:(NSString *)code completion:(void (^)(NSArray *items, NSError *err))completion;
+ (void)appGroupMessages:(NSString *)code since:(NSInteger)since
              completion:(void (^)(NSArray *items, NSError *err))completion;
+ (void)appGroupSend:(NSString *)code user:(NSString *)user password:(NSString *)pw
                text:(NSString *)text image:(NSString *)imageB64
          completion:(void (^)(NSDictionary *json, NSError *err))completion;
+ (void)qqFriends:(NSString *)user completion:(void (^)(NSArray *items, NSError *err))completion;
+ (void)qqDmMessages:(NSString *)user peerQQ:(NSString *)peerQQ since:(NSInteger)since
          completion:(void (^)(NSArray *items, NSError *err))completion;
+ (void)qqDmSend:(NSString *)user password:(NSString *)pw peerQQ:(NSString *)peerQQ
            text:(NSString *)text image:(NSString *)imageB64
      completion:(void (^)(NSDictionary *json, NSError *err))completion;

// 走静态现代 TLS 栈的通用异步请求（主线程回调）
+ (void)asyncRequest:(NSURLRequest *)req completion:(void (^)(NSData *data, NSError *err))completion;
@end
