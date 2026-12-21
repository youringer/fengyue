#import "FYGridCell.h"
#import <QuartzCore/QuartzCore.h>
#import "FYTheme.h"
#import "FYNetwork.h"

static NSString *FYGridStr(id v, NSString *def) { return [v isKindOfClass:[NSString class]] ? v : (def ?: @""); }

// 单个书位（封面 + 书名 + 评分），点按整块通知 delegate
@interface FYGridSlot : UIView
{
    UIImageView *_cover;
    UILabel *_nameL;
    UILabel *_scoreL;
    NSString *_coverURL;
    NSInteger _slot;
}
- (void)setBook:(NSDictionary *)b slot:(NSInteger)s;
@property (nonatomic, assign) id owner;   // FYGridCell
@end

@implementation FYGridSlot
- (id)initWithFrame:(CGRect)r
{
    self = [super initWithFrame:r];
    if (self) {
        self.backgroundColor = [FYTheme surface];
        self.layer.cornerRadius = 8;
        self.layer.borderWidth = 1;
        self.layer.borderColor = [[FYTheme line] CGColor];
        self.clipsToBounds = YES;
        CGFloat cw = r.size.width - 16;
        CGFloat ch = cw * 4.0 / 3.0;
        _cover = [[UIImageView alloc] initWithFrame:CGRectMake(8, 8, cw, ch)];
        _cover.contentMode = UIViewContentModeScaleAspectFill;
        _cover.clipsToBounds = YES;
        _cover.layer.cornerRadius = 5;
        [self addSubview:_cover];

        _nameL = [[UILabel alloc] initWithFrame:CGRectMake(8, ch + 12, r.size.width - 16, 18)];
        _nameL.font = [UIFont boldSystemFontOfSize:13];
        _nameL.textColor = [FYTheme ink];
        _nameL.backgroundColor = [UIColor clearColor];
        [self addSubview:_nameL];

        _scoreL = [[UILabel alloc] initWithFrame:CGRectMake(8, ch + 30, r.size.width - 16, 15)];
        _scoreL.font = [UIFont systemFontOfSize:11];
        _scoreL.textColor = [FYTheme accent];
        _scoreL.backgroundColor = [UIColor clearColor];
        [self addSubview:_scoreL];

        UITapGestureRecognizer *tap = [[[UITapGestureRecognizer alloc] initWithTarget:self
                                          action:@selector(tapped)] autorelease];
        [self addGestureRecognizer:tap];
        self.userInteractionEnabled = YES;
    }
    return self;
}
- (void)setBook:(NSDictionary *)b slot:(NSInteger)s
{
    _slot = s;
    NSString *nm = FYGridStr([b objectForKey:@"book_name"], @"未知");
    NSString *score = FYGridStr([b objectForKey:@"score"], @"");
    _nameL.text = nm;
    _scoreL.text = score.length ? [NSString stringWithFormat:@"★ %@分", score] : @"";
    UIImage *ph = [FYTheme coverImageForName:nm index:s size:_cover.frame.size];
    _cover.image = ph;
    NSString *url = [FYNetwork coverURLFromBook:b];
    [_coverURL release];
    _coverURL = [url copy];
    if (!url.length) return;
    FYGridSlot *strongSelf = self;  // block retain 到回调完成，非循环引用
    [FYNetwork loadCover:url targetSize:_cover.frame.size completion:^(UIImage *img) {
        if (![_coverURL isEqual:url]) return;  // 复用防错图
        if (img) strongSelf->_cover.image = img;
    }];
}
- (void)tapped
{
    FYGridCell *cell = (FYGridCell *)self.owner;
    if (cell.delegate) [cell.delegate gridCell:cell didTapSlot:_slot];
}
- (void)dealloc
{
    [_cover release]; [_nameL release]; [_scoreL release]; [_coverURL release];
    [super dealloc];
}
@end

@implementation FYGridCell
{
    FYGridSlot *_left;
    FYGridSlot *_right;
}
- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid
{
    self = [super initWithStyle:style reuseIdentifier:rid];
    if (self) {
        self.backgroundColor = [FYTheme canvas];
        CGFloat gap = 8, margin = 8;
        CGFloat w = (320 - margin * 2 - gap) / 2.0;
        CGFloat ch = (w - 16) * 4.0 / 3.0;
        CGFloat cellH = 8 + ch + 12 + 18 + 4 + 15 + 8;
        _left = [[FYGridSlot alloc] initWithFrame:CGRectMake(margin, 6, w, cellH)];
        _right = [[FYGridSlot alloc] initWithFrame:CGRectMake(margin + w + gap, 6, w, cellH)];
        _left.owner = self;
        _right.owner = self;
        [self.contentView addSubview:_left];
        [self.contentView addSubview:_right];
    }
    return self;
}
- (void)setLeft:(NSDictionary *)left right:(NSDictionary *)right
{
    [_left setBook:left slot:0];
    [_right setBook:right slot:1];
}
- (void)dealloc
{
    [_left release]; [_right release];
    [super dealloc];
}
@end
