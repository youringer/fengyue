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

// 对齐 fqapp audio_page / audio_listening_layout / audio_control_rows / audio_subtitle_lines：
// 顶栏模式切换（真人讲书 / 智能朗读）+ 书籍行 + 固定高度字幕槽 + 快捷图标行 +
// 可拖动进度条 + 播放控制 + 音色行 + 更多菜单；播放由常驻 FYAudioManager 承接，离开页面继续后台听书。
static NSString *FYAudioStr(id v, NSString *def) { return [v isKindOfClass:[NSString class]] ? v : (def ?: @""); }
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
    NSInteger _mode;             // 0=真人讲书 1=智能朗读
    UIScrollView *_scroll;
    UILabel *_bookL, *_chapterL, *_subtitleL, *_statusL, *_timeL, *_voiceL, *_hintL;
    UIButton *_playB;
    UISlider *_seek;
    UIImageView *_cover;
    FYIconView *_playIcon;
    BOOL _seeking;
    BOOL _subtitleOn;
    NSString *_intro;
}
- (void)refreshFromManager;
- (void)playCurrent;
- (void)updateLabels;
@end

@implementation FYAudioPlayerVC

- (id)initWithBookId:(NSString *)bid chapter:(NSString *)iid tone:(NSString *)toneId
{
    self = [super init];
    if (self) {
        _bid = [bid copy];
        _iid = [iid copy];
        _tone = [toneId copy];
        _subtitleOn = YES;
        self.title = @"听书";
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [FYTheme canvas];
    CGFloat vw = self.view.bounds.size.width;
    CGFloat y = 8;  // 内容在通用顶栏 0..44 下方，放进 UIScrollView 适配 4s

    _scroll = [[UIScrollView alloc] initWithFrame:self.view.bounds];
    _scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _scroll.backgroundColor = [FYTheme canvas];
    _scroll.showsVerticalScrollIndicator = YES;
    [self.view addSubview:_scroll];

    // 模式切换（fqapp AudioModeSwitch：真人讲书 / 智能朗读）
    UIView *seg = [[[UIView alloc] initWithFrame:CGRectMake(12, y, vw - 24, 36)] autorelease];
    seg.backgroundColor = [FYTheme surface];
    seg.layer.cornerRadius = [FYTheme radius];
    seg.layer.borderWidth = 1;
    seg.layer.borderColor = [[FYTheme cardBorder] CGColor];
    [_scroll addSubview:seg];
    NSArray *modes = [NSArray arrayWithObjects:@"真人讲书", @"智能朗读", nil];
    for (int i = 0; i < 2; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(i * (vw - 24) / 2, 0, (vw - 24) / 2, 36);
        b.tag = 100 + i;
        [b setTitle:[modes objectAtIndex:i] forState:UIControlStateNormal];
        b.titleLabel.font = [FYTheme fontBody];
        [b addTarget:self action:@selector(switchMode:) forControlEvents:UIControlEventTouchUpInside];
        [seg addSubview:b];
    }
    [self refreshModeButtons];

    // 书籍行（fqapp AudioRealBookRow：封面 + 章节 + 书名，点书名看简介）
    y += 46;
    UIView *bookRow = [[[UIView alloc] initWithFrame:CGRectMake(12, y, vw - 24, 76)] autorelease];
    bookRow.backgroundColor = [FYTheme surface];
    bookRow.layer.cornerRadius = [FYTheme radius];
    bookRow.layer.borderWidth = 1;
    bookRow.layer.borderColor = [[FYTheme cardBorder] CGColor];
    [_scroll addSubview:bookRow];

    NSDictionary *info = [FYOfflineStore favoriteInfo:_bid];
    NSString *bname = [info objectForKey:@"name"] ?: [FYOfflineStore titleOfBook:_bid] ?: @"听书";
    _cover = [[UIImageView alloc] initWithFrame:CGRectMake(10, 9, 42, 58)];
    _cover.image = [FYTheme coverImageForName:bname index:0 size:CGSizeMake(42, 58)];
    _cover.layer.cornerRadius = 5;
    _cover.clipsToBounds = YES;
    [bookRow addSubview:_cover];

    _chapterL = [[UILabel alloc] initWithFrame:CGRectMake(62, 10, vw - 84, 22)];
    _chapterL.font = [FYTheme fontBody];
    _chapterL.textColor = [FYTheme ink];
    _chapterL.backgroundColor = [UIColor clearColor];
    _chapterL.lineBreakMode = NSLineBreakByTruncatingTail;
    [bookRow addSubview:_chapterL];

    _bookL = [[UILabel alloc] initWithFrame:CGRectMake(62, 34, vw - 84, 20)];
    _bookL.font = [FYTheme fontSub];
    _bookL.textColor = [FYTheme inkSub];
    _bookL.backgroundColor = [UIColor clearColor];
    _bookL.lineBreakMode = NSLineBreakByTruncatingTail;
    _bookL.text = bname;
    [bookRow addSubview:_bookL];

    UIButton *introB = [UIButton buttonWithType:UIButtonTypeCustom];
    introB.frame = CGRectMake(10, 9, vw - 44, 58);
    introB.backgroundColor = [UIColor clearColor];
    [introB addTarget:self action:@selector(showIntro) forControlEvents:UIControlEventTouchUpInside];
    [bookRow addSubview:introB];

    // 固定高度字幕槽（fqapp 关键细节：加载/错误/字幕共用同一槽，不推动下方控件）
    y += 86;
    UIView *subBox = [[[UIView alloc] initWithFrame:CGRectMake(12, y, vw - 24, 74)] autorelease];
    subBox.backgroundColor = [FYTheme surface];
    subBox.layer.cornerRadius = [FYTheme radius];
    subBox.layer.borderWidth = 1;
    subBox.layer.borderColor = [[FYTheme cardBorder] CGColor];
    [_scroll addSubview:subBox];
    _subtitleL = [[UILabel alloc] initWithFrame:CGRectMake(14, 8, vw - 52, 50)];
    _subtitleL.font = [FYTheme fontBody];
    _subtitleL.textColor = [FYTheme ink];
    _subtitleL.backgroundColor = [UIColor clearColor];
    _subtitleL.numberOfLines = 3;
    _subtitleL.lineBreakMode = NSLineBreakByTruncatingTail;
    _subtitleL.text = @"正在打开听书…";
    [subBox addSubview:_subtitleL];
    _statusL = [[UILabel alloc] initWithFrame:CGRectMake(14, 56, vw - 52, 14)];
    _statusL.font = [FYTheme fontCaption];
    _statusL.textColor = [FYTheme inkSub];
    _statusL.backgroundColor = [UIColor clearColor];
    _statusL.text = @"流式播放 · 后台续听 · 可拖动进度";
    [subBox addSubview:_statusL];
    UIButton *subToggle = [UIButton buttonWithType:UIButtonTypeCustom];
    subToggle.frame = CGRectMake(vw - 46, y + 26, 30, 30);
    [subToggle setTitle:@"字" forState:UIControlStateNormal];
    [subToggle setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
    subToggle.titleLabel.font = [FYTheme fontSub];
    subToggle.tag = 150;
    [subToggle addTarget:self action:@selector(toggleSubtitle) forControlEvents:UIControlEventTouchUpInside];
    [_scroll addSubview:subToggle];

    // 快捷图标行（fqapp AudioIconRow：定时 / 倍速 / 音色 / 章节 / 字幕 / 简介）
    y += 84;
    NSArray *qLabels = [NSArray arrayWithObjects:@"定时", @"倍速", @"音色", @"目录", @"字幕", @"简介", nil];
    SEL qSels[] = {@selector(action:), @selector(action:), @selector(action:),
                   @selector(openChapters), @selector(openSubtitlePage), @selector(showIntro)};
    CGFloat qw = (vw - 24 - 25) / 6;
    for (int i = 0; i < 6; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(12 + i * (qw + 5), y, qw, 48);
        b.backgroundColor = [FYTheme surface];
        b.layer.cornerRadius = [FYTheme radius];
        b.layer.borderWidth = 1;
        b.layer.borderColor = [[FYTheme cardBorder] CGColor];
        [b setTitle:[qLabels objectAtIndex:i] forState:UIControlStateNormal];
        [b setTitleColor:[FYTheme ink] forState:UIControlStateNormal];
        b.titleLabel.font = [FYTheme fontCaption];
        b.tag = 200 + i;
        [b addTarget:self action:qSels[i] forControlEvents:UIControlEventTouchUpInside];
        [_scroll addSubview:b];
    }

    // 进度行（fqapp AudioProgressRow：可拖动 seek）
    y += 60;
    _seek = [[UISlider alloc] initWithFrame:CGRectMake(20, y, vw - 40, 28)];
    _seek.minimumValue = 0;
    _seek.maximumValue = 1;
    _seek.value = 0;
    _seek.continuous = NO;
    [_seek addTarget:self action:@selector(seekDown) forControlEvents:UIControlEventTouchDown];
    [_seek addTarget:self action:@selector(seekChanged:) forControlEvents:UIControlEventValueChanged];
    [_seek addTarget:self action:@selector(seekUp) forControlEvents:UIControlEventTouchUpInside];
    [_scroll addSubview:_seek];
    _timeL = [[UILabel alloc] initWithFrame:CGRectMake(20, y + 28, vw - 40, 16)];
    _timeL.font = [FYTheme fontCaption];
    _timeL.textColor = [FYTheme inkSub];
    _timeL.backgroundColor = [UIColor clearColor];
    _timeL.textAlignment = NSTextAlignmentCenter;
    _timeL.text = @"00:00 / 00:00";
    [_scroll addSubview:_timeL];

    // 播放控制行（上一章 / 后退15秒 / 播放 / 前进15秒 / 下一章）
    y += 56;
    NSArray *cLabels = [NSArray arrayWithObjects:@"上一章", @"-15秒", @"播放", @"+15秒", @"下一章", nil];
    SEL cSels[] = {@selector(prevChapter), @selector(back15), @selector(togglePlay), @selector(forward15), @selector(nextChapter)};
    CGFloat cw = (vw - 24 - 24) / 5;
    for (int i = 0; i < 5; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(12 + i * (cw + 6), y, cw, 46);
        b.backgroundColor = (i == 2) ? [FYTheme accent] : [FYTheme surface];
        b.layer.cornerRadius = [FYTheme radius];
        if (i != 2) {
            b.layer.borderWidth = 1;
            b.layer.borderColor = [[FYTheme cardBorder] CGColor];
        }
        [b setTitle:[cLabels objectAtIndex:i] forState:UIControlStateNormal];
        [b setTitleColor:(i == 2 ? [UIColor whiteColor] : [FYTheme ink]) forState:UIControlStateNormal];
        b.titleLabel.font = [FYTheme fontSub];
        if (i == 2) {
            _playB = b;
            _playIcon = [[FYIconView icon:FYIconPlay tint:[UIColor whiteColor] frame:CGRectMake(6, 13, 18, 18)] retain];
            [b addSubview:_playIcon];
        }
        [b addTarget:self action:cSels[i] forControlEvents:UIControlEventTouchUpInside];
        [_scroll addSubview:b];
    }

    // 音色行（fqapp AudioVoiceRow）
    y += 60;
    UIView *voiceRow = [[[UIView alloc] initWithFrame:CGRectMake(12, y, vw - 24, 46)] autorelease];
    voiceRow.backgroundColor = [FYTheme surface];
    voiceRow.layer.cornerRadius = [FYTheme radius];
    voiceRow.layer.borderWidth = 1;
    voiceRow.layer.borderColor = [[FYTheme cardBorder] CGColor];
    [_scroll addSubview:voiceRow];
    _voiceL = [[UILabel alloc] initWithFrame:CGRectMake(14, 11, vw - 70, 24)];
    _voiceL.font = [FYTheme fontBody];
    _voiceL.textColor = [FYTheme ink];
    _voiceL.backgroundColor = [UIColor clearColor];
    _voiceL.userInteractionEnabled = NO;
    _voiceL.text = @"音色 · 成熟大叔音";
    [voiceRow addSubview:_voiceL];
    UIButton *voiceB = [UIButton buttonWithType:UIButtonTypeCustom];
    voiceB.frame = CGRectMake(12, y, vw - 24, 46);
    voiceB.backgroundColor = [UIColor clearColor];
    [voiceB addTarget:self action:@selector(showVoices) forControlEvents:UIControlEventTouchUpInside];
    [_scroll addSubview:voiceB];

    _hintL = [[UILabel alloc] initWithFrame:CGRectMake(12, y + 54, vw - 24, 30)];
    _hintL.font = [FYTheme fontCaption];
    _hintL.textColor = [FYTheme inkSub];
    _hintL.backgroundColor = [UIColor clearColor];
    _hintL.textAlignment = NSTextAlignmentCenter;
    _hintL.numberOfLines = 2;
    _hintL.text = @"字幕为本地估算，可能与声音有偏差";
    [_scroll addSubview:_hintL];
    _scroll.contentSize = CGSizeMake(vw, y + 96);

    // 书籍简介与相关推荐（fqapp AudioExtras）
    [FYNetwork bookDetail:_bid success:^(NSDictionary *info2) {
        [_intro release]; _intro = [FYAudioStr([info2 objectForKey:@"abstract"], @"暂无简介") copy];
    } failure:^(NSError *e) {}];

    [self updateLabels];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshFromManager)
                                                 name:FYAudioStateChanged object:nil];
    [self playCurrent];
    [self refreshFromManager];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self refreshFromManager];
}
- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    // 离开听书页不暂停，由 FYAudioManager 后台续听并显示悬浮胶囊
    // 通知胶囊刷新，避免从播放器返回后胶囊一直保持隐藏
    [[NSNotificationCenter defaultCenter] postNotificationName:FYAudioStateChanged object:[FYAudioManager shared]];
}

- (void)playCurrent
{
    FYAudioManager *m = [FYAudioManager shared];
    if (![_bid isEqualToString:m.bid] || ![_iid isEqualToString:m.iid]) {
        [m startBook:_bid chapter:_iid tone:_tone ?: @"4"];
    } else if (!m.active && !m.loading) {
        [m play];
    }
    [m setBookName:_bookL.text];
    [self refreshFromManager];
}

- (void)refreshFromManager
{
    FYAudioManager *m = [FYAudioManager shared];
    if (![m.bid isEqualToString:_bid]) return;
    _statusL.text = m.status.length ? m.status : @"流式播放 · 后台续听";
    _chapterL.text = m.chapterTitle.length ? m.chapterTitle : @"正在加载目录…";
    _bookL.text = m.bookName.length ? m.bookName : (_bookL.text ?: @"听书");
    if (!_iid.length && m.iid.length) {
        [_iid release]; _iid = [m.iid copy];
    }
    [self setPlayTitle:(m.active ? @"暂停" : (m.loading ? @"打开中" : @"播放"))];
    Float64 d = [m duration], c = [m currentTime];
    if (d > 0 && !_seeking) _seek.value = (float)(c / d);
    _timeL.text = [NSString stringWithFormat:@"%@ / %@", FYTimeStr(c), FYTimeStr(d)];
    if (_subtitleOn && m.loading) {
        _subtitleL.text = m.subtitle.length ? m.subtitle : @"正在打开听书…";
    } else if (_subtitleOn && _intro.length) {
        NSArray *lines = [_intro componentsSeparatedByString:@"\n"];
        if (lines.count) {
            NSUInteger li = MIN(lines.count - 1, (d > 0 ? (NSUInteger)(c / d * lines.count) : 0));
            _subtitleL.text = [lines objectAtIndex:li];
        }
    } else if (_subtitleOn) {
        _subtitleL.text = [NSString stringWithFormat:@"%@\n%@", m.chapterTitle ?: @"", m.bookName ?: @""];
    }
    UIButton *rb = (UIButton *)[self.view viewWithTag:201];
    [rb setTitle:[NSString stringWithFormat:@"%.2fx", m.rate] forState:UIControlStateNormal];
    UIButton *sb = (UIButton *)[self.view viewWithTag:200];
    [sb setTitle:(m.sleepSec > 0 ? [NSString stringWithFormat:@"%ld分", (long)(m.sleepSec / 60)] : @"定时")
        forState:UIControlStateNormal];
    [self updateVoiceLabel];
}

- (void)refreshModeButtons
{
    for (int i = 0; i < 2; i++) {
        UIButton *b = (UIButton *)[self.view viewWithTag:100 + i];
        if (!b) continue;
        BOOL on = (i == _mode);
        b.backgroundColor = on ? [FYTheme accent] : [UIColor clearColor];
        [b setTitleColor:(on ? [UIColor whiteColor] : [FYTheme ink]) forState:UIControlStateNormal];
    }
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
}
- (void)updateVoiceLabel
{
    NSString *saved = [[NSUserDefaults standardUserDefaults] stringForKey:@"fy_tone_name"];
    _voiceL.text = [NSString stringWithFormat:@"%@ · %@ ›", (_mode == 0 ? @"真人讲书" : @"智能朗读"),
                    saved.length ? saved : (_mode == 0 ? @"成熟大叔音" : @"甜美少女音")];
}
- (void)updateLabels
{
    NSDictionary *info = [FYOfflineStore favoriteInfo:_bid];
    _bookL.text = [info objectForKey:@"name"] ?: [FYOfflineStore titleOfBook:_bid] ?: @"听书";
    FYAudioManager *m = [FYAudioManager shared];
    _chapterL.text = m.chapterTitle.length ? m.chapterTitle : @"正在加载目录…";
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
    if (d > 0) _timeL.text = [NSString stringWithFormat:@"%@ / %@", FYTimeStr(d * s.value), FYTimeStr(d)];
}
- (void)seekUp
{
    [[FYAudioManager shared] setProgress:_seek.value];
    _seeking = NO;
}
- (void)switchChapter:(NSInteger)delta { [[FYAudioManager shared] switchChapter:delta]; }
- (void)prevChapter { [self switchChapter:-1]; }
- (void)nextChapter { [self switchChapter:1]; }

- (void)openChapters
{
    NSArray *chs = [FYAudioManager shared].chapters;
    if (!chs.count) { [FYToast showInView:self.view text:@"目录尚未加载"]; return; }
    NSInteger idx = [FYAudioManager shared].index;
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"选择章节（当前章前后各 8 章）"
        delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil otherButtonTitles:nil];
    NSInteger lo = MAX(0, idx - 8), hi = MIN((NSInteger)chs.count - 1, idx + 8);
    for (NSInteger i = lo; i <= hi; i++) {
        [s addButtonWithTitle:[NSString stringWithFormat:@"%ld. %@", (long)(i + 1),
                               [[chs objectAtIndex:i] objectForKey:@"title"] ?: @"正文"]];
    }
    s.tag = 4; [s showInView:self.view]; [s release];
}
- (void)showVoices
{
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:(_mode == 0 ? @"真人讲书音色" : @"智能朗读音色")
        delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
        otherButtonTitles:@"甜美少女音", @"成熟大叔音", @"开朗青年音", @"温柔知性音", @"活力少年音", nil];
    s.tag = 3; [s showInView:self.view]; [s release];
}
- (void)showIntro
{
    FYAlertView *a = [[FYAlertView alloc] initWithTitle:[FYOfflineStore titleOfBook:_bid] ?: @"书籍简介"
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
- (void)action:(UIButton *)b
{
    NSInteger k = b.tag - 200;
    if (k == 0) {
        FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"定时关闭" delegate:self
            cancelButtonTitle:@"取消" destructiveButtonTitle:nil
            otherButtonTitles:@"15 分钟", @"30 分钟", @"60 分钟", @"关闭定时", nil];
        s.tag = 2; [s showInView:self.view]; [s release];
    } else if (k == 1) {
        FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"播放倍速" delegate:self
            cancelButtonTitle:@"取消" destructiveButtonTitle:nil
            otherButtonTitles:@"0.75x", @"1.0x", @"1.25x", @"1.5x", @"2.0x", nil];
        s.tag = 1; [s showInView:self.view]; [s release];
    } else {
        [self showVoices];
    }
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
    [_playB setTitle:t forState:UIControlStateNormal];
    [_playIcon setKind:[t isEqualToString:@"暂停"] ? FYIconPause : ([t isEqualToString:@"打开中"] ? FYIconAlert : FYIconPlay)];
}
- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_bid release]; [_iid release]; [_tone release];
    [_scroll release]; [_bookL release]; [_chapterL release]; [_subtitleL release]; [_statusL release];
    [_timeL release]; [_voiceL release]; [_hintL release]; [_intro release];
    [_seek release]; [_cover release]; [_playIcon release];
    [super dealloc];
}
@end
