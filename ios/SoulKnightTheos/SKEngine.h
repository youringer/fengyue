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
- (CGFloat)zoom;

@end
