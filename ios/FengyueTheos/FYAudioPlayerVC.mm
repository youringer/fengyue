#import "FYAudioPlayerVC.h"
#import "FYDialog.h"
#import "FYNetwork.h"
#import "FYTheme.h"
#import "FYOfflineStore.h"
#import "FYIconView.h"
#import "FYAudioManager.h"
#import "FYExtraPages.h"
#import "FYStreamProxy.h"
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>

// 听书页：按 fqapp audio_page / audio_listening_layout 重排
// 顶栏（收起 + 真人讲书/智能朗读 分段切换 + 更多）→ 书籍行（真实封面）→ 固定高度字幕卡 →
// 快捷图标行（倍速/定时/音色/目录/字幕）→ 进度条 → 播放控制行 → 音色行。
// 播放由常驻 FYAudioManager 承接，离开页面继续后台听书。
static NSString *FYAStr(id v, NSString *def) { return [v isKindOfClass:[NSString class]] ? v : (def ?: @""); }
static NSString *FYTimeStr(Float64 sec)
{
    if (!isfinite(sec) || sec < 0) sec = 0;
    long t = (long)sec;
    return [NSString stringWithFormat:@"%02ld:%02ld", t / 60, t % 60];
}

@interface FYAudioPlayerVC ()
{
    NSString *_bid;
    NSString *_iid;
    NSString *_tone;
    NSString *_intro;
    NSString *_coverURL;
    NSInteger _mode;             // 0=真人讲书 1=智能朗读
    UIScrollView *_scroll;
    UIView *_nav, *_seg, *_subCard, *_voiceRow;
    UIImageView *_cover;
    UILabel *_bookL, *_chapterL, *_metaL, *_subtitleL, *_statusL, *_timeL, *_voiceL, *_hintL;
    UIButton *_playB, *_prevB, *_nextB, *_back15B, *_fwd15B, *_mode0, *_mode1, *_moreB, *_voiceTap;
    UISlider *_seek;
    FYIconView *_playIcon;
    BOOL _seeking;
    BOOL _subtitleOn;
    BOOL _viewAlive;
}
- (void)refreshFromManager;
- (void)playCurrent;
- (void)updateLabels;
- (void)updateVoiceLabel;
- (void)refreshModeButtons;
- (void)layoutAll;
@end

@implementation FYAudioPlayerVC

- (id)initWithBookId:(NSString *)bid chapter:(NSString *)iid tone:(NSString *)toneId
{
    self = [super init];
    if (self) {
        _bid = [bid copy];
        _iid = [iid copy];
        _tone = [toneId copy];
        _mode = [_tone isEqualToString:@"1"] ? 1 : 0;
        _subtitleOn = YES;
        self.title = @"听书";
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    _viewAlive = YES;
    self.view.backgroundColor = [FYTheme canvas];
    CGFloat vw = self.view.bounds.size.width;
    CGFloat vh = self.view.bounds.size.height;

    // ===== 自绘顶栏（沉浸页，没有通用顶栏，避免叠层/双层顶栏）=====
    _nav = [[UIView alloc] initWithFrame:CGRectMake(0, 0, vw, 52)];
    _nav.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _nav.backgroundColor = [FYTheme surface];
    [_nav setOpaque:YES];
    UIView *nline = [[[UIView alloc] initWithFrame:CGRectMake(0, 51, vw, 1)] autorelease];
    nline.backgroundColor = [FYTheme line];
    nline.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [_nav addSubview:nline];
    UIButton *back = [UIButton buttonWithType:UIButtonTypeCustom];
    back.frame = CGRectMake(0, 0, 52, 52);
    back.backgroundColor = [UIColor clearColor];
    [back setTitle:@"返回" forState:UIControlStateNormal];
    [back setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
    back.titleLabel.font = [FYTheme fontCaption];
    back.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    [back setTitleEdgeInsets:UIEdgeInsetsMake(0, 26, 0, 0)];
    [back addSubview:[FYIconView icon:FYIconBack tint:[FYTheme accent] frame:CGRectMake(6, 15, 20, 20)]];
    [back addTarget:self action:@selector(goBack) forControlEvents:UIControlEventTouchUpInside];
    [_nav addSubview:back];

    _seg = [[UIView alloc] initWithFrame:CGRectMake(vw / 2 - 82, 11, 164, 30)];
    _seg.backgroundColor = [FYTheme canvas];
    _seg.layer.cornerRadius = 15;
    _seg.layer.borderWidth = 1;
    _seg.layer.borderColor = [[FYTheme line] CGColor];
    _seg.layer.masksToBounds = YES;
    [_nav addSubview:_seg];
    NSArray *modes = [NSArray arrayWithObjects:@"真人讲书", @"智能朗读", nil];
    for (int i = 0; i < 2; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(i * 82, 0, 82, 30);
        b.tag = 100 + i;
        [b setTitle:[modes objectAtIndex:i] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:12];
        [b addTarget:self action:@selector(switchMode:) forControlEvents:UIControlEventTouchUpInside];
        [_seg addSubview:b];
    }
    _mode0 = (UIButton *)[_seg viewWithTag:100];
    _mode1 = (UIButton *)[_seg viewWithTag:101];

    _moreB = [UIButton buttonWithType:UIButtonTypeCustom];
    _moreB.frame = CGRectMake(vw - 52, 0, 52, 52);
    _moreB.backgroundColor = [UIColor clearColor];
    [_moreB setTitle:@"更多" forState:UIControlStateNormal];
    [_moreB setTitleColor:[FYTheme inkSub] forState:UIControlStateNormal];
    _moreB.titleLabel.font = [FYTheme fontCaption];
    [_moreB setTitleEdgeInsets:UIEdgeInsetsMake(0, 0, 0, 14)];
    [_moreB addTarget:self action:@selector(moreMenu) forControlEvents:UIControlEventTouchUpInside];
    [_nav addSubview:_moreB];
    [self.view addSubview:_nav];

    // ===== 滚动内容 =====
    _scroll = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 52, vw, vh - 52)];
    _scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _scroll.backgroundColor = [FYTheme canvas];
    _scroll.showsVerticalScrollIndicator = YES;
    _scroll.alwaysBounceVertical = YES;
    [self.view addSubview:_scroll];

    CGFloat cw = MIN(vw - 24, 480);
    CGFloat cx = (vw - cw) / 2;
    CGFloat y = 10;

    // 书籍行：真实封面 + 章节 + 书名（点击看简介）
    UIView *bookRow = [[[UIView alloc] initWithFrame:CGRectMake(cx, y, cw, 88)] autorelease];
    bookRow.backgroundColor = [FYTheme surface];
    bookRow.layer.cornerRadius = [FYTheme radius];
    bookRow.layer.borderWidth = 1;
    bookRow.layer.borderColor = [[FYTheme cardBorder] CGColor];
    bookRow.layer.masksToBounds = YES;
    [_scroll addSubview:bookRow];
    _cover = [[UIImageView alloc] initWithFrame:CGRectMake(12, 10, 50, 68)];
    _cover.layer.cornerRadius = 5;
    _cover.clipsToBounds = YES;
    [bookRow addSubview:_cover];
    _chapterL = [[UILabel alloc] initWithFrame:CGRectMake(72, 12, cw - 92, 22)];
    _chapterL.font = [UIFont boldSystemFontOfSize:14];
    _chapterL.textColor = [FYTheme ink];
    _chapterL.backgroundColor = [UIColor clearColor];
    _chapterL.lineBreakMode = NSLineBreakByTruncatingTail;
    [bookRow addSubview:_chapterL];
    _bookL = [[UILabel alloc] initWithFrame:CGRectMake(72, 35, cw - 92, 18)];
    _bookL.font = [UIFont systemFontOfSize:12];
    _bookL.textColor = [FYTheme inkSub];
    _bookL.backgroundColor = [UIColor clearColor];
    _bookL.lineBreakMode = NSLineBreakByTruncatingTail;
    [bookRow addSubview:_bookL];
    _metaL = [[UILabel alloc] initWithFrame:CGRectMake(72, 56, cw - 92, 16)];
    _metaL.font = [FYTheme fontCaption];
    _metaL.textColor = [FYTheme accent];
    _metaL.backgroundColor = [UIColor clearColor];
    _metaL.text = @"真人讲书 · 流式边下边播";
    [bookRow addSubview:_metaL];
    UIButton *introB = [UIButton buttonWithType:UIButtonTypeCustom];
    introB.frame = bookRow.bounds;
    introB.backgroundColor = [UIColor clearColor];
    [introB addTarget:self action:@selector(showIntro) forControlEvents:UIControlEventTouchUpInside];
    [bookRow addSubview:introB];
    y += 98;

    // 字幕/状态卡：固定高度，加载/错误/字幕共用，不推动下方控件（fqapp AudioRealSubtitle）
    _subCard = [[UIView alloc] initWithFrame:CGRectMake(cx, y, cw, 112)];
    _subCard.backgroundColor = [FYTheme surface];
    _subCard.layer.cornerRadius = [FYTheme radius];
    _subCard.layer.borderWidth = 1;
    _subCard.layer.borderColor = [[FYTheme cardBorder] CGColor];
    [_scroll addSubview:_subCard];
    _subtitleL = [[UILabel alloc] initWithFrame:CGRectMake(14, 12, cw - 28, 68)];
    _subtitleL.font = [UIFont systemFontOfSize:15];
    _subtitleL.textColor = [FYTheme ink];
    _subtitleL.backgroundColor = [UIColor clearColor];
    _subtitleL.numberOfLines = 3;
    _subtitleL.lineBreakMode = NSLineBreakByTruncatingTail;
    _subtitleL.text = @"正在打开听书…";
    [_subCard addSubview:_subtitleL];
    _statusL = [[UILabel alloc] initWithFrame:CGRectMake(14, 86, cw - 28, 14)];
    _statusL.font = [FYTheme fontCaption];
    _statusL.textColor = [FYTheme inkSub];
    _statusL.backgroundColor = [UIColor clearColor];
    _statusL.lineBreakMode = NSLineBreakByTruncatingTail;
    _statusL.text = @"流式播放 · 后台续听 · 可拖动进度";
    [_subCard addSubview:_statusL];
    UIButton *subToggle = [UIButton buttonWithType:UIButtonTypeCustom];
    subToggle.frame = CGRectMake(cw - 44, 2, 40, 30);
    [subToggle setTitle:@"字幕" forState:UIControlStateNormal];
    [subToggle setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
    subToggle.titleLabel.font = [FYTheme fontCaption];
    [subToggle addTarget:self action:@selector(toggleSubtitle) forControlEvents:UIControlEventTouchUpInside];
    [_subCard addSubview:subToggle];
    y += 122;

    // 快捷图标行：5 个图标按钮（倍速/定时/音色/目录/字幕），不再用纯文字方块
    NSArray *qLabels = [NSArray arrayWithObjects:@"倍速", @"定时", @"音色", @"目录", @"字幕", nil];
    FYIconKind qKinds[] = {FYIconBolt, FYIconClock, FYIconHeadphones, FYIconList, FYIconComment};
    SEL qSels[] = {@selector(openSpeed), @selector(openSleep), @selector(showVoices), @selector(openChapters), @selector(openSubtitlePage)};
    CGFloat qiW = cw / 5.0;
    for (int i = 0; i < 5; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(cx + i * qiW, y, qiW, 50);
        b.backgroundColor = [UIColor clearColor];
        b.tag = 200 + i;
        [_scroll addSubview:b];
        FYIconView *iv = [FYIconView icon:qKinds[i] tint:[FYTheme ink] frame:CGRectMake(qiW / 2 - 11, 2, 22, 22)];
        [b addSubview:iv];
        UILabel *lb = [[[UILabel alloc] initWithFrame:CGRectMake(0, 28, qiW, 14)] autorelease];
        lb.text = [qLabels objectAtIndex:i];
        lb.font = [FYTheme fontCaption];
        lb.textColor = [FYTheme inkSub];
        lb.textAlignment = NSTextAlignmentCenter;
        lb.backgroundColor = [UIColor clearColor];
        lb.tag = 250;
        [b addSubview:lb];
        [b addTarget:self action:qSels[i] forControlEvents:UIControlEventTouchUpInside];
    }
    y += 56;

    // 进度行
    _seek = [[UISlider alloc] initWithFrame:CGRectMake(cx + 8, y, cw - 16, 28)];
    _seek.minimumValue = 0;
    _seek.maximumValue = 1;
    _seek.value = 0;
    _seek.continuous = NO;
    [_seek addTarget:self action:@selector(seekDown) forControlEvents:UIControlEventTouchDown];
    [_seek addTarget:self action:@selector(seekChanged:) forControlEvents:UIControlEventValueChanged];
    [_seek addTarget:self action:@selector(seekUp) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside];
    [_scroll addSubview:_seek];
    _timeL = [[UILabel alloc] initWithFrame:CGRectMake(cx + 12, y + 28, cw - 24, 14)];
    _timeL.font = [FYTheme fontCaption];
    _timeL.textColor = [FYTheme inkSub];
    _timeL.backgroundColor = [UIColor clearColor];
    _timeL.textAlignment = NSTextAlignmentCenter;
    _timeL.text = @"00:00 / 00:00";
    [_scroll addSubview:_timeL];
    y += 48;

    // 播放控制行：目录 / 上一章 / 播放大圆 / 下一章 / 后退15 / 前进15 塞进两行太挤，
    // 采用 fqapp 紧凑五键：上一章、-15s、播放、+15s、下一章；目录/定时在上方图标行。
    NSArray *cKinds = nil;
    (void)cKinds;
    CGFloat cw5 = cw / 5.0;
    _prevB = [self iconButtonKind:FYIconSkipBack tag:300 frame:CGRectMake(cx, y, cw5, 50) sel:@selector(prevChapter) label:@"上一章"];
    _back15B = [self iconButtonKind:FYIconBack tag:0 frame:CGRectMake(cx + cw5, y, cw5, 50) sel:@selector(back15) label:@"-15秒"];
    _fwd15B = [self iconButtonKind:FYIconChevronRight tag:0 frame:CGRectMake(cx + cw5 * 3, y, cw5, 50) sel:@selector(forward15) label:@"+15秒"];
    _nextB = [self iconButtonKind:FYIconSkipForward tag:301 frame:CGRectMake(cx + cw5 * 4, y, cw5, 50) sel:@selector(nextChapter) label:@"下一章"];
    [_scroll addSubview:_prevB];
    [_scroll addSubview:_back15B];
    [_scroll addSubview:_fwd15B];
    [_scroll addSubview:_nextB];

    _playB = [UIButton buttonWithType:UIButtonTypeCustom];
    _playB.frame = CGRectMake(cx + cw5 * 2 + cw5 / 2 - 27, y - 8, 54, 54);
    _playB.backgroundColor = [FYTheme accent];
    _playB.layer.cornerRadius = 27;
    _playB.layer.masksToBounds = YES;
    [_playB addTarget:self action:@selector(togglePlay) forControlEvents:UIControlEventTouchUpInside];
    _playIcon = [[FYIconView icon:FYIconPlay tint:[UIColor whiteColor] frame:CGRectMake(16, 16, 22, 22)] retain];
    [_playB addSubview:_playIcon];
    [_scroll addSubview:_playB];
    y += 60;

    // 音色行（fqapp AudioVoiceRow）
    _voiceRow = [[UIView alloc] initWithFrame:CGRectMake(cx, y, cw, 46)];
    _voiceRow.backgroundColor = [FYTheme surface];
    _voiceRow.layer.cornerRadius = [FYTheme radius];
    _voiceRow.layer.borderWidth = 1;
    _voiceRow.layer.borderColor = [[FYTheme cardBorder] CGColor];
    _voiceRow.layer.masksToBounds = YES;
    [_scroll addSubview:_voiceRow];
    _voiceL = [[UILabel alloc] initWithFrame:CGRectMake(14, 12, cw - 90, 22)];
    _voiceL.font = [FYTheme fontBody];
    _voiceL.textColor = [FYTheme ink];
    _voiceL.backgroundColor = [UIColor clearColor];
    _voiceL.userInteractionEnabled = NO;
    [_voiceRow addSubview:_voiceL];
    UILabel *arrow = [[[UILabel alloc] initWithFrame:CGRectMake(cw - 34, 12, 24, 22)] autorelease];
    arrow.text = @"›";
    arrow.font = [UIFont systemFontOfSize:18];
    arrow.textColor = [FYTheme inkSub];
    arrow.textAlignment = NSTextAlignmentCenter;
    arrow.backgroundColor = [UIColor clearColor];
    [_voiceRow addSubview:arrow];
    _voiceTap = [UIButton buttonWithType:UIButtonTypeCustom];
    _voiceTap.frame = _voiceRow.bounds;
    _voiceTap.backgroundColor = [UIColor clearColor];
    [_voiceTap addTarget:self action:@selector(showVoices) forControlEvents:UIControlEventTouchUpInside];
    [_voiceRow addSubview:_voiceTap];
    y += 54;

    _hintL = [[UILabel alloc] initWithFrame:CGRectMake(cx, y, cw, 16)];
    _hintL.font = [FYTheme fontCaption];
    _hintL.textColor = [FYTheme inkSub];
    _hintL.backgroundColor = [UIColor clearColor];
    _hintL.textAlignment = NSTextAlignmentCenter;
    _hintL.text = @"字幕为本地估算，可能与声音有偏差";
    [_scroll addSubview:_hintL];
    y += 26;
    _scroll.contentSize = CGSizeMake(vw, y);

    [self refreshModeButtons];
    [self updateLabels];

    // 真实封面：收藏/记住的 cover → 详情补拉
    [self loadCoverIfNeeded];
    FYAudioPlayerVC *me = self;
    NSString *bookId = [_bid copy];
    [FYNetwork bookDetail:_bid success:^(NSDictionary *info2) {
        if (!me->_viewAlive || ![bookId isEqualToString:me->_bid] ||
            ![info2 isKindOfClass:[NSDictionary class]]) { [bookId release]; return; }
        NSString *ab = FYAStr([info2 objectForKey:@"abstract"], @"");
        if (!ab.length) ab = FYAStr([info2 objectForKey:@"description"], @"");
        if (ab.length) { [me->_intro release]; me->_intro = [ab copy]; }
        NSString *cu = [FYNetwork coverURLFromBook:info2];
        if (cu.length) {
            [FYOfflineStore rememberCover:cu forBook:bookId];
            [me->_coverURL release]; me->_coverURL = [cu copy];
            UIImageView *cv = me->_cover;
            [cv retain];
            [FYNetwork loadCover:cu targetSize:CGSizeMake(100, 136) completion:^(UIImage *img) {
                if (img && me->_viewAlive) cv.image = img;
                [cv release];
            }];
        }
        [bookId release];
    } failure:^(NSError *e) { [bookId release]; }];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshFromManager)
                                                 name:FYAudioStateChanged object:nil];
    [self playCurrent];
    [self refreshFromManager];
}

- (UIButton *)iconButtonKind:(FYIconKind)kind tag:(NSInteger)tag frame:(CGRect)r sel:(SEL)sel label:(NSString *)label
{
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = r;
    b.backgroundColor = [UIColor clearColor];
    b.tag = tag;
    [b addSubview:[FYIconView icon:kind tint:[FYTheme ink] frame:CGRectMake(r.size.width / 2 - 11, 2, 22, 22)]];
    UILabel *l = [[[UILabel alloc] initWithFrame:CGRectMake(0, 27, r.size.width, 14)] autorelease];
    l.text = label;
    l.font = [FYTheme fontCaption];
    l.textColor = [FYTheme inkSub];
    l.textAlignment = NSTextAlignmentCenter;
    l.backgroundColor = [UIColor clearColor];
    [b addSubview:l];
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)loadCoverIfNeeded
{
    if (!_cover) return;
    NSDictionary *info = [FYOfflineStore favoriteInfo:_bid];
    NSString *bname = FYAStr([info objectForKey:@"name"], nil);
    if (!bname.length) bname = [FYOfflineStore titleOfBook:_bid];
    if (![bname isKindOfClass:[NSString class]] || !bname.length) bname = @"听书";
    _cover.image = [FYTheme coverImageForName:bname index:0 size:CGSizeMake(50, 68)];
    NSString *cu = [FYOfflineStore coverOfBook:_bid];
    if (!cu.length) cu = FYAStr([info objectForKey:@"cover"], @"");
    if (!cu.length) return;
    [_coverURL release]; _coverURL = [cu copy];
    UIImageView *cv = _cover;
    FYAudioPlayerVC *keep = self;
    [cv retain];
    [FYNetwork loadCover:cu targetSize:CGSizeMake(100, 136) completion:^(UIImage *img) {
        if (img && keep->_viewAlive) cv.image = img;
        [cv release];
    }];
}

- (void)goBack
{
    [self.navigationController popViewControllerAnimated:YES];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    _viewAlive = YES;
    [self refreshFromManager];
}
- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    // 离开听书页不暂停，由 FYAudioManager 后台续听并显示悬浮胶囊
    [[NSNotificationCenter defaultCenter] postNotificationName:FYAudioStateChanged object:[FYAudioManager shared]];
}
- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    [self layoutAll];
}
- (void)layoutAll
{
    CGFloat vw = self.view.bounds.size.width, vh = self.view.bounds.size.height;
    _nav.frame = CGRectMake(0, 0, vw, 52);
    _scroll.frame = CGRectMake(0, 52, vw, MAX(100, vh - 52));
    _seg.frame = CGRectMake(vw / 2 - 82, 11, 164, 30);
    _moreB.frame = CGRectMake(vw - 52, 0, 52, 52);
}

- (void)playCurrent
{
    FYAudioManager *m = [FYAudioManager shared];
    if (![_bid isEqualToString:(m.bid ?: @"")] || ![_iid isEqualToString:(m.iid ?: @"")]) {
        [m startBook:_bid chapter:_iid tone:_tone ?: @"4"];
    } else if (!m.active && !m.loading) {
        [m play];
    }
    [m setBookName:_bookL.text];
    [self refreshFromManager];
}

- (void)refreshFromManager
{
    if (!_viewAlive || !_statusL) return;
    FYAudioManager *m = [FYAudioManager shared];
    if (m.bid && ![m.bid isEqualToString:_bid]) return;
    _statusL.text = m.status.length ? m.status : @"流式播放 · 后台续听";
    NSString *ct = FYAStr(m.chapterTitle, @"");
    _chapterL.text = ct.length ? ct : @"正在加载目录…";
    NSString *bn = FYAStr(m.bookName, @"");
    _bookL.text = bn.length ? bn : (_bookL.text ?: @"听书");
    if (!_iid.length && m.iid.length) {
        [_iid release]; _iid = [m.iid copy];
    }
    [self setPlayTitle:(m.active ? @"暂停" : (m.loading ? @"打开中" : @"播放"))];
    Float64 d = [m duration], c = [m currentTime];
    if (!isfinite(d) || d < 0) d = 0;
    if (!isfinite(c) || c < 0) c = 0;
    if (d > 0 && !_seeking) _seek.value = (float)(c / d);
    _timeL.text = [NSString stringWithFormat:@"%@ / %@", FYTimeStr(c), FYTimeStr(d)];
    // 字幕：优先真实字幕，其次简介分行估算，最后章节名/书名
    if (_subtitleOn) {
        NSString *sub = FYAStr(m.subtitle, @"");
        if (m.loading) {
            _subtitleL.text = sub.length ? sub : @"正在打开听书…";
        } else if (_intro.length) {
            NSArray *lines = [_intro componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
            NSMutableArray *clean = [NSMutableArray array];
            for (NSString *ln in lines) {
                NSString *s = [ln stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                if (s.length) [clean addObject:s];
            }
            if (clean.count) {
                NSUInteger li = MIN(clean.count - 1, (d > 0 ? (NSUInteger)(c / d * clean.count) : 0));
                _subtitleL.text = [clean objectAtIndex:li];
            } else {
                _subtitleL.text = sub.length ? sub : (ct.length ? ct : @"正在打开听书…");
            }
        } else {
            _subtitleL.text = sub.length ? sub : (ct.length ? [NSString stringWithFormat:@"%@\n%@", ct, bn] : @"正在打开听书…");
        }
    }
    UIButton *sb = (UIButton *)[_scroll viewWithTag:200];
    UILabel *sl = (UILabel *)[sb viewWithTag:250];
    if (sl) sl.text = (m.sleepSec > 0 ? [NSString stringWithFormat:@"%ld分", (long)(m.sleepSec / 60)] : @"定时");
    UIButton *sp = (UIButton *)[_scroll viewWithTag:200 + 1];
    UILabel *pl = (UILabel *)[sp viewWithTag:250];
    if (pl) pl.text = [NSString stringWithFormat:@"%.2gx", m.rate > 0 ? m.rate : 1.0];
    _metaL.text = (_mode == 0 ? @"真人讲书" : @"智能朗读");
    [self updateVoiceLabel];
}

- (void)refreshModeButtons
{
    UIColor *onBg = [FYTheme accent];
    UIColor *onFg = [UIColor whiteColor];
    UIColor *offFg = [FYTheme ink];
    _mode0.backgroundColor = (_mode == 0) ? onBg : [UIColor clearColor];
    [_mode0 setTitleColor:(_mode == 0 ? onFg : offFg) forState:UIControlStateNormal];
    _mode1.backgroundColor = (_mode == 1) ? onBg : [UIColor clearColor];
    [_mode1 setTitleColor:(_mode == 1 ? onFg : offFg) forState:UIControlStateNormal];
}
- (void)switchMode:(UIButton *)b
{
    NSInteger mm = b.tag - 100;
    if (mm == _mode) return;
    _mode = mm;
    [self refreshModeButtons];
    NSString *tid = (mm == 0 ? @"4" : @"1");
    NSString *tname = (mm == 0 ? @"成熟大叔音" : @"甜美少女音");
    [_tone release]; _tone = [tid copy];
    [[FYAudioManager shared] setTone:tid name:tname];
    [self updateVoiceLabel];
    _metaL.text = (mm == 0 ? @"真人讲书" : @"智能朗读");
}
- (void)updateVoiceLabel
{
    if (!_voiceL) return;
    NSString *saved = [[NSUserDefaults standardUserDefaults] stringForKey:@"fy_tone_name"];
    NSString *sn = FYAStr(saved, @"");
    _voiceL.text = [NSString stringWithFormat:@"音色 · %@ ›", sn.length ? sn : (_mode == 0 ? @"成熟大叔音" : @"甜美少女音")];
}
- (void)updateLabels
{
    NSDictionary *info = [FYOfflineStore favoriteInfo:_bid];
    NSString *bn = FYAStr([info objectForKey:@"name"], nil);
    if (!bn.length) bn = [FYOfflineStore titleOfBook:_bid];
    if (![bn isKindOfClass:[NSString class]] || !bn.length) bn = @"听书";
    if (_bookL) _bookL.text = bn;
    FYAudioManager *m = [FYAudioManager shared];
    if (_chapterL) _chapterL.text = (m.chapterTitle.length ? m.chapterTitle : @"正在加载目录…");
    [self updateVoiceLabel];
}
- (void)setStatus:(NSString *)s { _statusL.text = s; }

- (void)togglePlay { [[FYAudioManager shared] togglePlay]; }
- (void)seekBy:(Float64)delta { [[FYAudioManager shared] seekBy:delta]; }
- (void)back15 { [self seekBy:-15]; }
- (void)forward15 { [self seekBy:15]; }
- (void)seekDown { _seeking = YES; }
- (void)seekChanged:(UISlider *)s
{
    Float64 d = [[FYAudioManager shared] duration];
    if (isfinite(d) && d > 0) _timeL.text = [NSString stringWithFormat:@"%@ / %@", FYTimeStr(d * s.value), FYTimeStr(d)];
}
- (void)seekUp
{
    [[FYAudioManager shared] setProgress:_seek.value];
    _seeking = NO;
}
- (void)switchChapter:(NSInteger)delta { [[FYAudioManager shared] switchChapter:delta]; }
- (void)prevChapter { [self switchChapter:-1]; }
- (void)nextChapter { [self switchChapter:1]; }

- (void)openSpeed
{
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"播放倍速" delegate:self
        cancelButtonTitle:@"取消" destructiveButtonTitle:nil
        otherButtonTitles:@"0.75x", @"1.0x", @"1.25x", @"1.5x", @"2.0x", nil];
    s.tag = 1; [s showInView:self.view]; [s release];
}
- (void)openSleep
{
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"定时关闭" delegate:self
        cancelButtonTitle:@"取消" destructiveButtonTitle:nil
        otherButtonTitles:@"15 分钟", @"30 分钟", @"60 分钟", @"关闭定时", nil];
    s.tag = 2; [s showInView:self.view]; [s release];
}
- (void)showVoices
{
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:(_mode == 0 ? @"真人讲书音色" : @"智能朗读音色")
        delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
        otherButtonTitles:@"甜美少女音", @"成熟大叔音", @"开朗青年音", @"温柔知性音", @"活力少年音", nil];
    s.tag = 3; [s showInView:self.view]; [s release];
}
- (void)openChapters
{
    NSArray *chs = [FYAudioManager shared].chapters;
    if (!chs.count) { [FYToast showInView:self.view text:@"目录尚未加载"]; return; }
    NSInteger idx = [FYAudioManager shared].index;
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"选择章节"
        delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil otherButtonTitles:nil];
    NSInteger lo = MAX(0, idx - 8), hi = MIN((NSInteger)chs.count - 1, idx + 8);
    for (NSInteger i = lo; i <= hi; i++) {
        NSString *t = FYAStr([[chs objectAtIndex:i] objectForKey:@"title"], @"正文");
        [s addButtonWithTitle:[NSString stringWithFormat:@"%ld. %@", (long)(i + 1), t]];
    }
    s.tag = 4; [s showInView:self.view]; [s release];
}
- (void)moreMenu
{
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"听书更多" delegate:self
        cancelButtonTitle:@"取消" destructiveButtonTitle:nil
        otherButtonTitles:@"章节列表", @"书籍简介", @"同步字幕", @"定时关闭", @"播放倍速", nil];
    s.tag = 5; [s showInView:self.view]; [s release];
}
- (void)showIntro
{
    NSString *bn = FYAStr([FYOfflineStore titleOfBook:_bid], @"书籍简介");
    if (!bn.length) bn = @"书籍简介";
    FYAlertView *a = [[FYAlertView alloc] initWithTitle:bn
        message:(_intro.length ? _intro : @"暂无简介") delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
    [a show]; [a release];
}
- (void)openSubtitlePage
{
    FYSubtitleVC *vc = [[FYSubtitleVC alloc] initWithBookId:_bid
                                                chapterTitle:[FYAudioManager shared].chapterTitle
                                                      intro:_intro];
    [self.navigationController pushViewController:vc animated:YES];
    [vc release];
}
- (void)toggleSubtitle
{
    _subtitleOn = !_subtitleOn;
    _subtitleL.hidden = !_subtitleOn;
    _hintL.hidden = !_subtitleOn;
    [FYToast showInView:self.view text:(_subtitleOn ? @"已开启同步字幕" : @"已关闭字幕")];
}

- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)b
{
    FYAudioManager *m = [FYAudioManager shared];
    if (s.tag == 4) {
        NSInteger lo = MAX(0, m.index - 8);
        NSInteger pick = lo + b;
        if (pick >= 0 && pick < (NSInteger)m.chapters.count) [m selectChapter:pick];
        return;
    }
    if (s.tag == 5) {
        if (b == 0) [self openChapters];
        else if (b == 1) [self showIntro];
        else if (b == 2) [self openSubtitlePage];
        else if (b == 3) [self openSleep];
        else if (b == 4) [self openSpeed];
        return;
    }
    if (s.tag == 1 && b < 5) {
        NSArray *rates = [NSArray arrayWithObjects:[NSNumber numberWithFloat:.75], [NSNumber numberWithFloat:1.0],
                          [NSNumber numberWithFloat:1.25], [NSNumber numberWithFloat:1.5], [NSNumber numberWithFloat:2.0], nil];
        [m setRate:[[rates objectAtIndex:b] floatValue]];
    } else if (s.tag == 3 && b < 5) {
        NSArray *tids = [NSArray arrayWithObjects:@"1", @"4", @"5", @"2", @"3", nil];
        NSArray *names = [NSArray arrayWithObjects:@"甜美少女音", @"成熟大叔音", @"开朗青年音", @"温柔知性音", @"活力少年音", nil];
        _mode = (b == 0 ? 1 : 0);
        [self refreshModeButtons];
        [m setTone:[tids objectAtIndex:b] name:[names objectAtIndex:b]];
        [self updateVoiceLabel];
    } else if (s.tag == 2) {
        [m setSleepMinutes:(b < 3 ? (b == 0 ? 15 : (b == 1 ? 30 : 60)) : 0)];
    }
}
- (void)setPlayTitle:(NSString *)t
{
    [_playB setTitle:(t ?: @"") forState:UIControlStateNormal];
    [_playIcon setKind:[t isEqualToString:@"暂停"] ? FYIconPause : ([t isEqualToString:@"打开中"] ? FYIconAlert : FYIconPlay)];
}
- (void)dealloc
{
    _viewAlive = NO;
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_bid release]; [_iid release]; [_tone release]; [_intro release]; [_coverURL release];
    [_scroll release]; [_nav release]; [_seg release]; [_subCard release]; [_voiceRow release];
    [_bookL release]; [_chapterL release]; [_metaL release]; [_subtitleL release]; [_statusL release];
    [_timeL release]; [_voiceL release]; [_hintL release];
    [_seek release]; [_cover release]; [_playIcon release];
    [super dealloc];
}
@end
