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
        self.layer.cornerRadius = [FYTheme radius];
        self.layer.borderWidth = 1;
        self.layer.borderColor = [[FYTheme cardBorder] CGColor];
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
        UILongPressGestureRecognizer *lp = [[[UILongPressGestureRecognizer alloc] initWithTarget:self
                                          action:@selector(longPressed:)] autorelease];
        lp.minimumPressDuration = 0.6;
        [self addGestureRecognizer:lp];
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
    _scoreL.text = score.length ? [NSString stringWithFormat:@"评分 %@分", score] : @"";
    UIImage *ph = [FYTheme coverImageForName:nm index:s size:_cover.frame.size];
    _cover.image = ph;
    NSString *url = [FYNetwork coverURLFromBook:b];
    [_coverURL release];
    _coverURL = [url copy];
    if (!url.length) return;
    // MRC 下 block 不会自动 retain 捕获的 OC 对象：显式 retain self 直到回调完成，
    // 避免 cell 复用/页面关闭后 slot 已释放、异步回调访问 self 造成 EXC_BAD_ACCESS。
    // url 也 copy 一份供 block 独占持有（原 url 是 autorelease，异步回调时可能已释放）。
    NSString *reqURL = [url copy];
    [self retain];
    [FYNetwork loadCover:url targetSize:_cover.frame.size completion:^(UIImage *img) {
        BOOL stillValid = [_coverURL isEqual:reqURL];  // 复用防错图
        [reqURL release];
        if (!stillValid) { [self release]; return; }
        if (img) _cover.image = img;
        [self release];
    }];
}
- (void)layoutSubviews
{
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    if (w < 10) return;
    CGFloat cw = w - 16;
    CGFloat ch = cw * 4.0 / 3.0;
    _cover.frame = CGRectMake(8, 8, cw, ch);
    _nameL.frame = CGRectMake(8, ch + 12, cw, 18);
    _scoreL.frame = CGRectMake(8, ch + 30, cw, 15);
}
- (void)tapped
{
    FYGridCell *cell = (FYGridCell *)self.owner;
    if (cell.delegate) [cell.delegate gridCell:cell didTapSlot:_slot];
}
- (void)longPressed:(UILongPressGestureRecognizer *)g
{
    if (g.state != UIGestureRecognizerStateBegan) return;
    FYGridCell *cell = (FYGridCell *)self.owner;
    if (cell.delegate && [cell.delegate respondsToSelector:@selector(gridCell:didLongPressSlot:)])
        [cell.delegate gridCell:cell didLongPressSlot:_slot];
}
- (void)dealloc
{
    [_cover release]; [_nameL release]; [_scoreL release]; [_coverURL release];
    [super dealloc];
}
@end

@implementation FYGridCell
{
    NSMutableArray *_slots;
}
- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid
{
    self = [super initWithStyle:style reuseIdentifier:rid];
    if (self) {
        self.backgroundColor = [FYTheme canvas];
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        _slots = [[NSMutableArray alloc] init];
    }
    return self;
}
- (void)layoutSubviews
{
    [super layoutSubviews];
    CGFloat vw = self.contentView.bounds.size.width;
    if (vw < 10) return;
    NSInteger n = MAX(2, (NSInteger)_slots.count);
    CGFloat gap = 8, margin = 8;
    CGFloat w = (vw - margin * 2 + gap) / n - gap;
    CGFloat ch = (w - 16) * 4.0 / 3.0;
    CGFloat cellH = 8 + ch + 12 + 18 + 4 + 15 + 8;
    for (int i = 0; i < (int)_slots.count; i++) {
        FYGridSlot *sl = [_slots objectAtIndex:i];
        sl.frame = CGRectMake(margin + i * (w + gap), 6, w, cellH);
    }
}
- (void)setBooks:(NSArray *)books
{
    NSInteger n = MAX(2, (NSInteger)books.count);
    while ((NSInteger)_slots.count < n) {
        FYGridSlot *sl = [[FYGridSlot alloc] initWithFrame:CGRectZero];
        sl.owner = self;
        [self.contentView addSubview:sl];
        [_slots addObject:sl];
        [sl release];
    }
    for (int i = 0; i < (int)_slots.count; i++) {
        FYGridSlot *sl = [_slots objectAtIndex:i];
        NSDictionary *bk = i < (NSInteger)books.count ? [books objectAtIndex:i] : nil;
        [sl setBook:bk slot:i];
    }
    [self setNeedsLayout];
}
- (void)setLeft:(NSDictionary *)left right:(NSDictionary *)right
{
    [self setBooks:[NSArray arrayWithObjects:left ?: [NSDictionary dictionary], right ?: [NSDictionary dictionary], nil]];
}
- (void)dealloc
{
    [_slots release];
    [super dealloc];
}
@end
