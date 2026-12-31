#import "FXMsgCell.h"
#import <QuartzCore/QuartzCore.h>
#import "FYTheme.h"
#import "FXImageUtil.h"
#import "FXNetwork.h"
#import "FYRichText.h"

static NSMutableDictionary *FXImgCache = nil;

@implementation FXMsgCell
{
    UILabel *_nameL;
    UILabel *_bubble;
    UIImageView *_imgV;
    NSString *_imgKey;
}

+ (void)initialize
{
    if (!FXImgCache) FXImgCache = [[NSMutableDictionary alloc] init];
}

+ (CGFloat)imageHeightFor:(NSString *)img width:(CGFloat)width
{
    if (!img.length) return 0;
    UIImage *ui = [FXImageUtil imageFromB64:img];
    if (ui) {
        CGFloat maxW = MIN(180, width - 96);
        CGFloat h = maxW * ui.size.height / MAX(1, ui.size.width);
        return MAX(60, MIN(200, h));
    }
    return 60; // 图片加载中或占位
}

+ (CGFloat)heightForText:(NSString *)text image:(NSString *)img width:(CGFloat)width
{
    CGFloat h = 10;
    if (text.length) {
        CGSize s = [[FYRichText plainText:text] sizeWithFont:[FYTheme fontBody]
                    constrainedToSize:CGSizeMake(width - 96, 1200)
                        lineBreakMode:NSLineBreakByWordWrapping];
        h += s.height + 16;
    }
    h += [self imageHeightFor:img width:width];
    return MAX(56, h + 26);
}

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid
{
    self = [super initWithStyle:style reuseIdentifier:rid];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = [FYTheme canvas];
        _nameL = [[UILabel alloc] initWithFrame:CGRectZero];
        _nameL.font = [FYTheme fontCaption];
        _nameL.textColor = [FYTheme inkSub];
        _nameL.backgroundColor = [UIColor clearColor];
        [self.contentView addSubview:_nameL];
        _bubble = [[UILabel alloc] initWithFrame:CGRectZero];
        _bubble.numberOfLines = 0;
        _bubble.font = [FYTheme fontBody];
        _bubble.layer.cornerRadius = 12;
        _bubble.layer.masksToBounds = YES;
        [self.contentView addSubview:_bubble];
        _imgV = [[UIImageView alloc] initWithFrame:CGRectZero];
        _imgV.contentMode = UIViewContentModeScaleAspectFit;
        _imgV.layer.cornerRadius = 8;
        _imgV.layer.masksToBounds = YES;
        _imgV.backgroundColor = [UIColor clearColor];
        [self.contentView addSubview:_imgV];
    }
    return self;
}

- (void)setSender:(NSString *)sender text:(NSString *)text image:(NSString *)img
             mine:(BOOL)mine tag:(NSString *)tag width:(CGFloat)width
{
    CGFloat maxW = width - 96;
    CGFloat ih = [[self class] imageHeightFor:img width:width];
    NSString *plain = [FYRichText plainText:text];
    CGSize ts = plain.length ? [plain sizeWithFont:[FYTheme fontBody]
                               constrainedToSize:CGSizeMake(maxW, 1200)
                                   lineBreakMode:NSLineBreakByWordWrapping] : CGSizeZero;
    CGFloat textH = plain.length ? ts.height + 16 : 0;
    CGFloat bw = MAX(44, (plain.length ? ts.width + 22 : 0));
    if (ih > 0) bw = MAX(bw, MIN(180, maxW) + 12);
    CGFloat bh = textH + ih;
    CGFloat x = mine ? (width - 12 - bw) : 12;
    CGFloat y = 24;

    _nameL.text = [NSString stringWithFormat:@"%@%@", sender ?: @"",
                   tag.length ? [NSString stringWithFormat:@" · %@", tag] : @""];
    _nameL.frame = CGRectMake(mine ? width - 190 : 12, 6, 178, 15);
    _nameL.textAlignment = mine ? NSTextAlignmentRight : NSTextAlignmentLeft;

    UIColor *bg = mine ? [FYTheme accent] : [FYTheme surface];
    _bubble.hidden = !text.length;
    _bubble.attributedText = [FYRichText attributedText:text font:[FYTheme fontBody]
                                                   color:(mine ? [UIColor whiteColor] : [FYTheme ink])
                                              linkColor:(mine ? [UIColor whiteColor] : [FYTheme accent])];
    _bubble.backgroundColor = bg;
    _bubble.layer.borderWidth = mine ? 0 : 1;
    _bubble.layer.borderColor = [[FYTheme line] CGColor];
    _bubble.frame = CGRectMake(x, y, bw, textH);

    _imgV.hidden = ih <= 0;
    _imgV.frame = CGRectMake(x + (bw - MIN(180, maxW)) / 2, y + textH, MIN(180, maxW), ih);
    _imgKey = img;
    if (ih <= 0) {
        _imgV.image = nil;
        return;
    }
    UIImage *cached = [FXImgCache objectForKey:img];
    if (cached) {
        _imgV.image = cached;
        return;
    }
    UIImage *direct = [FXImageUtil imageFromB64:img];
    if (direct) {
        [FXImgCache setObject:direct forKey:img];
        _imgV.image = direct;
        return;
    }
    _imgV.image = nil;
    if ([img hasPrefix:@"http://"] || [img hasPrefix:@"https://"]) {
        NSURL *url = [NSURL URLWithString:img];
        if (!url) return;
        NSURLRequest *req = [NSURLRequest requestWithURL:url
                                            cachePolicy:NSURLRequestReturnCacheDataElseLoad
                                        timeoutInterval:15];
        [FXNetwork asyncRequest:req completion:^(NSData *data, NSError *err) {
            if (err || !data) return;
            UIImage *ui = [UIImage imageWithData:data];
            if (!ui) return;
            [FXImgCache setObject:ui forKey:img];
            if ([_imgKey isEqualToString:img]) _imgV.image = ui;
        }];
    }
}

- (void)dealloc
{
    [_nameL release]; [_bubble release]; [_imgV release]; [_imgKey release];
    [super dealloc];
}
@end
