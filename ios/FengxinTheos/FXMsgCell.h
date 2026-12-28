#import <UIKit/UIKit.h>

@interface FXMsgCell : UITableViewCell
+ (CGFloat)heightForText:(NSString *)text image:(NSString *)img width:(CGFloat)width;
- (void)setSender:(NSString *)sender text:(NSString *)text image:(NSString *)img
             mine:(BOOL)mine tag:(NSString *)tag width:(CGFloat)width;
@end
