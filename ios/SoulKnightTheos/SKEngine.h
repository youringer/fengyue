#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

@interface SKEngine : NSObject

- (void)update:(NSTimeInterval)dt;
- (void)render:(CGContextRef)c size:(CGSize)sz;
- (void)tap:(CGPoint)p;
- (void)press:(NSString *)key;
- (void)setJoyX:(float)x y:(float)y;
- (void)layoutForSize:(CGSize)sz;
- (void)releaseControls;
- (void)releaseKey:(NSString *)key;
- (NSString *)hitKeyAt:(CGPoint)p;      // 触点落在哪个按钮热区（joy/A/S/W/use/...），无则返回 nil
- (void)setAimX:(CGFloat)x y:(CGFloat)y hold:(BOOL)hold;   // 右手指针瞄准（按住持续射击）
- (BOOL)inPlay;
- (CGFloat)zoom;

@end
