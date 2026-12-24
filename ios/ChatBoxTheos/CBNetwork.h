#import <Foundation/Foundation.h>

@interface CBNetwork : NSObject
+ (void)streamChat:(NSArray *)apiMessages
             model:(NSString *)model
             delta:(void (^)(NSString *chunk))delta
          complete:(void (^)(NSString *full, NSError *err))complete;
+ (NSString *)base64:(NSData *)data;
@end
