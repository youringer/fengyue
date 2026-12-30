#import "FXImageUtil.h"

static NSString *const FX_B64 = @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

@implementation FXImageUtil

+ (NSString *)base64Encode:(NSData *)data
{
    const unsigned char *bytes = (const unsigned char *)[data bytes];
    NSUInteger len = [data length];
    if (!bytes || !len) return @"";
    NSMutableString *out = [NSMutableString stringWithCapacity:((len + 2) / 3) * 4];
    for (NSUInteger i = 0; i < len; i += 3) {
        unsigned int v = (unsigned int)bytes[i] << 16;
        if (i + 1 < len) v |= (unsigned int)bytes[i + 1] << 8;
        if (i + 2 < len) v |= (unsigned int)bytes[i + 2];
        [out appendFormat:@"%C%C%C%C",
         [FX_B64 characterAtIndex:(v >> 18) & 0x3F],
         [FX_B64 characterAtIndex:(v >> 12) & 0x3F],
         (i + 1 < len) ? [FX_B64 characterAtIndex:(v >> 6) & 0x3F] : (unichar)'=',
         (i + 2 < len) ? [FX_B64 characterAtIndex:v & 0x3F] : (unichar)'='];
    }
    return out;
}

+ (NSData *)base64Decode:(NSString *)s
{
    if (![s isKindOfClass:[NSString class]]) return nil;
    NSString *t = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([t hasPrefix:@"data:"] && [t rangeOfString:@";base64,"].location != NSNotFound)
        t = [t substringFromIndex:[t rangeOfString:@";base64,"].location + 8];
    if ([t hasPrefix:@"base64://"]) t = [t substringFromIndex:9];
    NSMutableData *out = [NSMutableData data];
    int accum = 0, bits = 0;
    for (NSUInteger i = 0; i < [t length]; i++) {
        unichar c = [t characterAtIndex:i];
        if (c == '=') break;
        NSRange r = [FX_B64 rangeOfString:[NSString stringWithCharacters:&c length:1]];
        if (r.location == NSNotFound) continue;
        accum = (accum << 6) | (int)r.location;
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            unsigned char b = (unsigned char)((accum >> bits) & 0xFF);
            [out appendBytes:&b length:1];
        }
    }
    return out.length ? out : nil;
}

+ (NSString *)base64ForImage:(UIImage *)img maxBytes:(NSInteger)maxBytes
{
    if (!img) return @"";
    CGFloat maxSide = 720;
    CGSize sz = img.size;
    if (sz.width > maxSide || sz.height > maxSide) {
        CGFloat scale = MIN(maxSide / sz.width, maxSide / sz.height);
        sz = CGSizeMake(MAX(1, floorf(sz.width * scale)), MAX(1, floorf(sz.height * scale)));
        UIGraphicsBeginImageContext(sz);
        [img drawInRect:CGRectMake(0, 0, sz.width, sz.height)];
        UIImage *scaled = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        img = scaled ?: img;
    }
    for (CGFloat q = 0.75; q >= 0.25; q -= 0.15) {
        NSData *d = UIImageJPEGRepresentation(img, q);
        if (d.length <= maxBytes) return [self base64Encode:d];
    }
    NSData *d = UIImageJPEGRepresentation(img, 0.2);
    if (d.length > maxBytes) {
        UIGraphicsBeginImageContext(CGSizeMake(320, 320 * img.size.height / MAX(1, img.size.width)));
        [img drawInRect:CGRectMake(0, 0, 320, 320 * img.size.height / MAX(1, img.size.width))];
        UIImage *small = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        d = UIImageJPEGRepresentation(small ?: img, 0.3);
    }
    return [self base64Encode:d];
}

+ (UIImage *)imageFromB64:(NSString *)s
{
    if (![s isKindOfClass:[NSString class]] || !s.length) return nil;
    if ([s hasPrefix:@"http://"] || [s hasPrefix:@"https://"]) return nil;
    NSData *d = [self base64Decode:s];
    return d ? [UIImage imageWithData:d] : nil;
}

@end
