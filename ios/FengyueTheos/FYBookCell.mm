#import "FYBookCell.h"
#import <QuartzCore/QuartzCore.h>
#import "FYTheme.h"
#import "FYNetwork.h"

@implementation FYBookCell
{
    UIImageView *_cover;
    UILabel *_nameL;
    UILabel *_authorL;
    UILabel *_progressL;
    UIView *_coverBox;
    UIView *_card;
    NSString *_coverURL;   // 当前请求的封面 URL，用于 cell 复用时防错图
}
- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid
{
    self = [super initWithStyle:style reuseIdentifier:rid];
    if (self) {
        self.backgroundColor = [FYTheme canvas];
        // 卡片容器：圆角 + 轻阴影
        // 注意：这些 ivar 在 dealloc 里逐一 release，必须用 alloc/init（+1 所有权），
        // 不能用 autorelease（否则与 dealloc 的 release 重复释放，滚动复用时 QuartzCore 崩溃）。
        _card = [[UIView alloc] initWithFrame:CGRectMake(8, 6, [[UIScreen mainScreen] bounds].size.width - 16, 90)];
        _card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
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
        CGFloat tw = _card.frame.size.width - tx - 10;
        _nameL = [[UILabel alloc] initWithFrame:CGRectMake(tx, 12, tw, 22)];
        _nameL.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        _nameL.font = [UIFont boldSystemFontOfSize:15];
        _nameL.backgroundColor = [UIColor clearColor];
        [_card addSubview:_nameL];

        _authorL = [[UILabel alloc] initWithFrame:CGRectMake(tx, 36, tw, 18)];
        _authorL.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        _authorL.font = [UIFont systemFontOfSize:12];
        _authorL.backgroundColor = [UIColor clearColor];
        [_card addSubview:_authorL];

        _progressL = [[UILabel alloc] initWithFrame:CGRectMake(tx, 58, tw, 18)];
        _progressL.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        _progressL.font = [UIFont systemFontOfSize:11];
        _progressL.backgroundColor = [UIColor clearColor];
        _progressL.layer.cornerRadius = 8;
        [_card addSubview:_progressL];
    }
    return self;
}
- (void)setName:(NSString *)name author:(NSString *)author index:(NSInteger)index progress:(NSString *)progress
{
    [self setName:name author:author index:index progress:progress coverURL:nil];
}

- (void)setName:(NSString *)name author:(NSString *)author index:(NSInteger)index progress:(NSString *)progress coverURL:(NSString *)coverURL
{
    NSString *safeName = [name isKindOfClass:[NSString class]] ? name : @"未知";
    NSString *safeAuthor = [author isKindOfClass:[NSString class]] ? author : @"";
    _nameL.text = safeName;
    _nameL.textColor = [FYTheme ink];
    _authorL.text = safeAuthor;
    _authorL.textColor = [FYTheme inkSub];
    _progressL.text = [NSString stringWithFormat:@"  %@", progress ?: @""];
    _progressL.textColor = [FYTheme accent];

    // 先放本地占位图（保证列表滚动时不空白）
    UIImage *placeholder = [FYTheme coverImageForName:name index:index size:CGSizeMake(54, 72)];
    _cover.image = placeholder;
    _card.backgroundColor = [FYTheme surface];
    _card.layer.borderColor = [[FYTheme line] CGColor];
    self.backgroundColor = [FYTheme canvas];

    // 记录当前 URL；cell 复用时比对，避免旧请求回调覆盖新书封面。
    // 注意：MRC 下 __block 不 retain 对象，用 weakSelf 会变野指针 → 滚动复用时封面错乱/重叠/崩溃。
    // 正确做法：block 捕获 self（短暂 retain 到回调完成即释放，非循环引用），靠 _coverURL 比对防错图。
    [_coverURL release];
    _coverURL = [coverURL copy];
    if (!coverURL || !coverURL.length) return;
    FYBookCell *strongSelf = self;  // block 会 retain 它，回调执行完自动释放
    [FYNetwork loadCover:coverURL targetSize:CGSizeMake(54, 72) completion:^(UIImage *img) {
        // 复用检查：当前 cell 已经显示另一本书了，忽略旧回调
        if (![_coverURL isEqual:coverURL]) return;
        if (img) strongSelf->_cover.image = img;
    }];
}
- (void)setSelected:(BOOL)selected animated:(BOOL)animated
{
    [super setSelected:selected animated:NO];
    _card.backgroundColor = selected ? [FYTheme tagBackground] : [FYTheme surface];
}
- (void)dealloc
{
    [_cover release]; [_coverBox release]; [_nameL release]; [_authorL release]; [_progressL release]; [_card release];
    [_coverURL release];
    [super dealloc];
}
@end
