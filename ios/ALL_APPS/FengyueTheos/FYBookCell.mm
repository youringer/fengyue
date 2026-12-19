#import "FYBookCell.h"
#import <QuartzCore/QuartzCore.h>
#import "FYTheme.h"

@implementation FYBookCell
{
    UIImageView *_cover;
    UILabel *_nameL;
    UILabel *_authorL;
    UILabel *_progressL;
    UIView *_coverBox;
    UIView *_card;
}
- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid
{
    self = [super initWithStyle:style reuseIdentifier:rid];
    if (self) {
        self.backgroundColor = [FYTheme canvas];
        // 卡片容器：圆角 + 轻阴影
        // 注意：这些 ivar 在 dealloc 里逐一 release，必须用 alloc/init（+1 所有权），
        // 不能用 autorelease（否则与 dealloc 的 release 重复释放，滚动复用时 QuartzCore 崩溃）。
        _card = [[UIView alloc] initWithFrame:CGRectMake(8, 6, 304, 90)];
        _card.backgroundColor = [FYTheme surface];
        _card.layer.cornerRadius = 10;
        _card.layer.borderWidth = 1;
        _card.layer.borderColor = [[FYTheme line] CGColor];
        [self.contentView addSubview:_card];

        // 封面 54x72，圆角
        _coverBox = [[UIView alloc] initWithFrame:CGRectMake(10, 10, 54, 72)];
        _coverBox.layer.cornerRadius = 5;
        _coverBox.clipsToBounds = YES;
        _cover = [[UIImageView alloc] initWithFrame:_coverBox.bounds];
        [_coverBox addSubview:_cover];
        [_card addSubview:_coverBox];

        CGFloat tx = 74;
        _nameL = [[UILabel alloc] initWithFrame:CGRectMake(tx, 12, 222, 22)];
        _nameL.font = [UIFont boldSystemFontOfSize:15];
        _nameL.backgroundColor = [UIColor clearColor];
        [_card addSubview:_nameL];

        _authorL = [[UILabel alloc] initWithFrame:CGRectMake(tx, 36, 222, 18)];
        _authorL.font = [UIFont systemFontOfSize:12];
        _authorL.backgroundColor = [UIColor clearColor];
        [_card addSubview:_authorL];

        _progressL = [[UILabel alloc] initWithFrame:CGRectMake(tx, 58, 222, 18)];
        _progressL.font = [UIFont systemFontOfSize:11];
        _progressL.backgroundColor = [UIColor clearColor];
        _progressL.layer.cornerRadius = 8;
        [_card addSubview:_progressL];
    }
    return self;
}
- (void)setName:(NSString *)name author:(NSString *)author index:(NSInteger)index progress:(NSString *)progress
{
    NSString *safeName = [name isKindOfClass:[NSString class]] ? name : @"未知";
    NSString *safeAuthor = [author isKindOfClass:[NSString class]] ? author : @"";
    _nameL.text = safeName;
    _nameL.textColor = [FYTheme ink];
    _authorL.text = safeAuthor;
    _authorL.textColor = [FYTheme inkSub];
    _progressL.text = [NSString stringWithFormat:@"  %@", progress ?: @""];
    _progressL.textColor = [FYTheme accent];

    UIImage *img = [FYTheme coverImageForName:name index:index size:CGSizeMake(54, 72)];
    _cover.image = img;
    _card.backgroundColor = [FYTheme surface];
    _card.layer.borderColor = [[FYTheme line] CGColor];
    self.backgroundColor = [FYTheme canvas];
}
- (void)setSelected:(BOOL)selected animated:(BOOL)animated
{
    [super setSelected:selected animated:NO];
    _card.backgroundColor = selected ? [FYTheme tagBackground] : [FYTheme surface];
}
- (void)dealloc
{
    [_cover release]; [_coverBox release]; [_nameL release]; [_authorL release]; [_progressL release]; [_card release];
    [super dealloc];
}
@end
