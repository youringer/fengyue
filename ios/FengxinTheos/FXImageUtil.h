#import <UIKit/UIKit.h>

@interface FXImageUtil : NSObject
+ (NSString *)base64Encode:(NSData *)data;
+ (NSData *)base64Decode:(NSString *)s;
+ (NSString *)base64ForImage:(UIImage *)img maxBytes:(NSInteger)maxBytes;
+ (UIImage *)imageFromB64:(NSString *)s;
@end
