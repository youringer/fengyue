#import "FYBookCell.h"
#import "FYTheme.h"

@implementation FYBookCell
{
    UIImageView *_cover;
    UILabel *_nameL;
    UILabel *_authorL;
    UILabel *_progressL;
    UIView *_coverBox;
}

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid
{
    self = [super initWithStyle:style reuseIdentifier:rid];
    if (self) {
        self.backgroundColor = [FYTheme surface];
        // 封面容器 56x76，圆角
        _coverBox = [[[UIView alloc] initWithFrame:CGRectMake(12, 8, 56, 76)] autorelease];
        _coverBox.layer.cornerRadius = 5;
        _coverBox.clipsToBounds = YES;
        _cover = [[[UIImageView alloc] initWithFrame:_coverBox.bounds] autorelease];
        [_coverBox addSubview:_cover];
        [self.contentView addSubview:_coverBox];

        CGFloat tx = 80;
        _nameL = [[[UILabel alloc] initWithFrame:CGRectMake(tx, 12, 220, 22)] autorelease];
        _nameL.font = [UIFont boldSystemFontOfSize:15];
        _nameL.backgroundColor = [UIColor clearColor];
        [self.contentView addSubview:_nameL];

        _authorL = [[[UILabel alloc] initWithFrame:CGRectMake(tx, 38, 220, 18)] autorelease];
        _authorL.font = [UIFont systemFontOfSize:12];
        _authorL.backgroundColor = [UIColor clearColor];
        [self.contentView addSubview:_authorL];

        _progressL = [[[UILabel alloc] initWithFrame:CGRectMake(tx, 60, 220, 16)] autorelease];
        _progressL.font = [UIFont systemFontOfSize:11];
        _progressL.backgroundColor = [UIColor clearColor];
        [self.contentView addSubview:_progressL];

        UIView *sep = [[[UIView alloc] initWithFrame:CGRectMake(tx, 90, 300, 1)] autorelease];
        sep.backgroundColor = [FYTheme line];
        sep.tag = 99;
        [self.contentView addSubview:sep];
    }
    return self;
}

- (void)setName:(NSString *)name author:(NSString *)author index:(NSInteger)index progress:(NSString *)progress
{
    _nameL.text = name ?: @"未知";
    _nameL.textColor = [FYTheme ink];
    _authorL.text = author ?: @"";
    _authorL.textColor = [FYTheme inkSub];
    _progressL.text = progress ?: @"";
    _progressL.textColor = [FYTheme accent];

    BOOL ps = [FYTheme powerSaveEnabled];
    UIColor *c = [FYTheme coverColorForIndex:index];
    UIGraphicsBeginImageContext(CGSizeMake(56, 76));
    [c setFill];
    UIRectFill(CGRectMake(0, 0, 56, 76));
    if (ps) {
        // 省电：白底黑框 + 黑字
        [[UIColor blackColor] setStroke];
        CGContextRef ctx = UIGraphicsGetCurrentContext();
        CGContextSetLineWidth(ctx, 1.5);
        CGContextStrokeRect(ctx, CGRectMake(1, 1, 54, 74));
        [[UIColor blackColor] setFill];
    } else {
        [[UIColor whiteColor] setFill];
    }
    NSString *first = name.length ? [name substringToIndex:1] : @"书";
    [first drawInRect:CGRectMake(0, 20, 56, 36) withFont:[UIFont boldSystemFontOfSize:28] lineBreakMode:NSLineBreakByClipping alignment:NSTextAlignmentCenter];
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    _cover.image = img;

    UIView *sep = [self.contentView viewWithTag:99];
    sep.backgroundColor = [FYTheme line];
    self.backgroundColor = [FYTheme surface];
}

- (void)setSelected:(BOOL)selected animated:(BOOL)animated
{
    [super setSelected:selected animated:NO];  // 省电：禁用选中动画
    self.contentView.backgroundColor = selected ? [FYTheme line] : [FYTheme surface];
}

- (void)dealloc
{
    [_cover release]; [_coverBox release]; [_nameL release]; [_authorL release]; [_progressL release];
    [super dealloc];
}
@end
