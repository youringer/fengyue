#import "FYAudioPlayerVC.h"
#import "FYDialog.h"
#import "FYNetwork.h"
#import "FYTheme.h"
#import "FYOfflineStore.h"
#import "FYIconView.h"
#import "FYStreamProxy.h"
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>

// 对齐 fqapp audio_page / audio_listening_layout / audio_control_rows / audio_subtitle_lines：
// 顶栏模式切换（真人讲书 / 智能朗读）+ 书籍行 + 固定高度字幕槽 + 快捷图标行 +
// 可拖动进度条 + 播放控制 + 音色行 + 更多菜单；音频以 LNKMediaStream 本地代理真流式播放。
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
    AVPlayer *_player;
    NSArray *_chapters;
    NSInteger _idx;
    UIScrollView *_scroll;
    UILabel *_bookL, *_chapterL, *_subtitleL, *_statusL, *_timeL, *_voiceL, *_hintL;
    UIButton *_playB;
    UISlider *_seek;
    UIImageView *_cover;
    FYIconView *_playIcon;
    NSTimer *_timer, *_sleepTimer;
    NSInteger _sleepSec;
    float _rate;
    BOOL _seeking;
    BOOL _loading;
    BOOL _subtitleOn;
    NSString *_intro;
    NSArray *_related;
}
- (void)setPlayTitle:(NSString *)t;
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
        _rate = 1.0;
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

    AVAudioSession *as = [AVAudioSession sharedInstance];
    [as setCategory:AVAudioSessionCategoryPlayback error:nil];
    [as setActive:YES error:nil];
    [[UIApplication sharedApplication] beginReceivingRemoteControlEvents];

    _player = [[AVPlayer alloc] init];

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
    _statusL.text = @"流式播放 · 边下边播";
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
                   @selector(openChapters), @selector(toggleSubtitle), @selector(showIntro)};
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

    // 目录
    [FYNetwork getData:[NSString stringWithFormat:@"/api/v1/books/%@/directory", _bid]
                params:nil success:^(id d) {
        NSArray *items = [FYNetwork extractDirectoryItems:d];
        NSMutableArray *chs = [NSMutableArray arrayWithCapacity:items.count];
        for (NSDictionary *it in items) {
            [chs addObject:@{@"item_id": FYAudioStr([it objectForKey:@"item_id"], @""),
                             @"title": FYAudioStr([it objectForKey:@"title"], @"正文")}];
        }
        [_chapters release]; _chapters = [chs copy];
        _idx = 0;
        for (int i = 0; i < (int)_chapters.count; i++) {
            if ([[[_chapters objectAtIndex:i] objectForKey:@"item_id"] isEqual:_iid]) { _idx = i; break; }
        }
        [self updateLabels];
    } failure:^(NSError *e) { _statusL.text = @"目录加载失败，仍可播放当前章"; }];

    // 书籍简介与相关推荐（fqapp AudioExtras）
    [FYNetwork bookDetail:_bid success:^(NSDictionary *info2) {
        [_intro release]; _intro = [FYAudioStr([info2 objectForKey:@"abstract"], @"暂无简介") copy];
        id rel = [info2 objectForKey:@"related"] ?: [info2 objectForKey:@"recommend"];
        if ([rel isKindOfClass:[NSArray class]]) { [_related release]; _related = [rel copy]; }
    } failure:^(NSError *e) {}];

    [self updateLabels];
    [self playCurrent];
    _timer = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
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
    NSInteger m = b.tag - 100;
    if (m == _mode) return;
    _mode = m;
    [self refreshModeButtons];
    [_tone release];
    _tone = [m == 0 ? @"4" : @"1" copy];
    [[NSUserDefaults standardUserDefaults] setObject:_tone forKey:@"fy_tone_id"];
    [self updateVoiceLabel];
    [_player pause];
    [self playCurrent];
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
    NSDictionary *ch = _idx < (NSInteger)_chapters.count ? [_chapters objectAtIndex:_idx] : nil;
    _chapterL.text = [ch objectForKey:@"title"] ?: @"正在加载目录…";
    [self updateVoiceLabel];
    if (!_iid.length && ch) {
        [_iid release]; _iid = [[ch objectForKey:@"item_id"] copy];
        [self playCurrent];
    }
}
- (void)setStatus:(NSString *)s { _statusL.text = s; }

// 真流式播放：通过本地 127.0.0.1 代理把现代 TLS 音频逐块喂给 AVPlayer
- (void)playCurrent
{
    if (!_iid.length) return;
    _loading = YES;
    _subtitleL.text = @"正在打开听书…";
    [FYNetwork audioForBook:_bid chapter:_iid tone:_tone ?: @"4" success:^(NSDictionary *audio) {
        NSString *url = [audio objectForKey:@"url"];
        if (!url.length) {
            _loading = NO;
            _subtitleL.text = @"音频地址为空，请重试";
            [self setPlayTitle:@"重试"];
            return;
        }
        NSString *local = [[FYStreamProxy sharedProxy] proxyURLForRemote:url];
        AVPlayerItem *it = [AVPlayerItem playerItemWithURL:[NSURL URLWithString:local]];
        [_player replaceCurrentItemWithPlayerItem:it];
        [_player play];
        _player.rate = _rate;
        _loading = NO;
        [self setPlayTitle:@"暂停"];
        [self setStatus:@"流式播放 · 边下边播 · 可拖动进度"];
        _subtitleL.text = [NSString stringWithFormat:@"%@\n%@", _chapterL.text ?: @"", _bookL.text ?: @""];
    } failure:^(NSError *e) {
        _loading = NO;
        _subtitleL.text = e.localizedDescription.length ? e.localizedDescription : @"音频获取失败，请重试";
        [self setPlayTitle:@"重试"];
    }];
}
- (void)togglePlay
{
    if (_loading) return;
    if (_player.rate > 0) {
        [_player pause];
        [self setPlayTitle:@"播放"];
    } else {
        if (!_player.currentItem) { [self playCurrent]; return; }
        [_player play];
        _player.rate = _rate;
        [self setPlayTitle:@"暂停"];
    }
}
- (void)seekBy:(Float64)delta
{
    CMTime t = CMTimeAdd(_player.currentTime, CMTimeMakeWithSeconds(delta, 1));
    if (CMTIME_IS_VALID(t)) [_player seekToTime:t];
}
- (void)back15 { [self seekBy:-15]; }
- (void)forward15 { [self seekBy:15]; }
- (void)seekDown { _seeking = YES; }
- (void)seekChanged:(UISlider *)s
{
    Float64 d = CMTimeGetSeconds(_player.currentItem.duration);
    if (d > 0) _timeL.text = [NSString stringWithFormat:@"%@ / %@", FYTimeStr(d * s.value), FYTimeStr(d)];
}
- (void)seekUp
{
    Float64 d = CMTimeGetSeconds(_player.currentItem.duration);
    if (d > 0) [_player seekToTime:CMTimeMakeWithSeconds(d * _seek.value, 1)];
    _seeking = NO;
}
- (void)switchChapter:(NSInteger)delta
{
    NSInteger t = _idx + delta;
    if (t < 0 || t >= (NSInteger)_chapters.count) {
        [FYToast showInView:self.view text:(delta > 0 ? @"已经是最后一章" : @"已经是第一章")];
        return;
    }
    [_player pause];
    _idx = t;
    [_iid release]; _iid = [[[_chapters objectAtIndex:_idx] objectForKey:@"item_id"] copy];
    [self updateLabels];
    [self playCurrent];
}
- (void)prevChapter { [self switchChapter:-1]; }
- (void)nextChapter { [self switchChapter:1]; }

- (void)openChapters
{
    if (!_chapters.count) { [FYToast showInView:self.view text:@"目录尚未加载"]; return; }
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"选择章节（当前章前后各 8 章）"
        delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil otherButtonTitles:nil];
    NSInteger lo = MAX(0, _idx - 8), hi = MIN((NSInteger)_chapters.count - 1, _idx + 8);
    for (NSInteger i = lo; i <= hi; i++) {
        [s addButtonWithTitle:[NSString stringWithFormat:@"%ld. %@", (long)(i + 1),
                               [[_chapters objectAtIndex:i] objectForKey:@"title"] ?: @"正文"]];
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
    if (s.tag == 4) {
        NSInteger lo = MAX(0, _idx - 8);
        NSInteger pick = lo + b;
        if (pick >= 0 && pick < (NSInteger)_chapters.count) {
            [_player pause]; _idx = pick;
            [_iid release]; _iid = [[[_chapters objectAtIndex:_idx] objectForKey:@"item_id"] copy];
            [self updateLabels]; [self playCurrent];
        }
        return;
    }
    if (s.tag == 1 && b < 5) {
        NSArray *rates = [NSArray arrayWithObjects:[NSNumber numberWithFloat:.75], [NSNumber numberWithFloat:1.0],
                          [NSNumber numberWithFloat:1.25], [NSNumber numberWithFloat:1.5], [NSNumber numberWithFloat:2.0], nil];
        _rate = [[rates objectAtIndex:b] floatValue];
        UIButton *rb = (UIButton *)[self.view viewWithTag:201];
        [rb setTitle:[NSString stringWithFormat:@"%.2fx", _rate] forState:UIControlStateNormal];
        _player.rate = _rate;
    } else if (s.tag == 3 && b < 5) {
        NSArray *tids = [NSArray arrayWithObjects:@"1", @"4", @"5", @"2", @"3", nil];
        NSArray *names = [NSArray arrayWithObjects:@"甜美少女音", @"成熟大叔音", @"开朗青年音", @"温柔知性音", @"活力少年音", nil];
        [_tone release]; _tone = [[tids objectAtIndex:b] copy];
        [[NSUserDefaults standardUserDefaults] setObject:_tone forKey:@"fy_tone_id"];
        [[NSUserDefaults standardUserDefaults] setObject:[names objectAtIndex:b] forKey:@"fy_tone_name"];
        [[NSUserDefaults standardUserDefaults] synchronize];
        [self updateVoiceLabel];
        [_player pause]; [self playCurrent];
    } else if (s.tag == 2) {
        [_sleepTimer invalidate]; _sleepTimer = nil; _sleepSec = 0;
        if (b < 3) {
            _sleepSec = (b == 0 ? 15 : (b == 1 ? 30 : 60)) * 60;
            _sleepTimer = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(sleepTick:) userInfo:nil repeats:YES];
        }
        UIButton *sb = (UIButton *)[self.view viewWithTag:200];
        [sb setTitle:(_sleepSec > 0 ? [NSString stringWithFormat:@"%ld分", (long)(_sleepSec / 60)] : @"定时") forState:UIControlStateNormal];
    }
}
- (void)sleepTick:(NSTimer *)t
{
    _sleepSec--;
    if (_sleepSec <= 0) {
        [_sleepTimer invalidate]; _sleepTimer = nil;
        [_player pause];
        [self setPlayTitle:@"播放"];
        [FYToast showInView:self.view text:@"定时已到 · 听书已停止"];
    }
}
- (void)setPlayTitle:(NSString *)t
{
    [_playB setTitle:t forState:UIControlStateNormal];
    [_playIcon setKind:[t isEqualToString:@"暂停"] ? FYIconPause : ([t isEqualToString:@"重试"] ? FYIconAlert : FYIconPlay)];
}
- (void)tick:(NSTimer *)t
{
    AVPlayerItem *it = _player.currentItem;
    if (!it || _player.rate <= 0) return;
    Float64 d = CMTimeGetSeconds(it.duration);
    Float64 c = CMTimeGetSeconds(it.currentTime);
    if (d > 0 && c >= 0) {
        if (!_seeking) _seek.value = (float)(c / d);
        _timeL.text = [NSString stringWithFormat:@"%@ / %@", FYTimeStr(c), FYTimeStr(d)];
        if (_subtitleOn && _intro.length) {
            NSArray *lines = [_intro componentsSeparatedByString:@"\n"];
            if (lines.count) {
                NSUInteger li = MIN(lines.count - 1, (NSUInteger)(c / d * lines.count));
                _subtitleL.text = [lines objectAtIndex:li];
            }
        }
        if (c >= d - 0.5 && _idx + 1 < (NSInteger)_chapters.count) [self nextChapter];
    }
}
- (void)dealloc
{
    [_timer invalidate]; [_sleepTimer invalidate];
    [[UIApplication sharedApplication] endReceivingRemoteControlEvents];
    [_player pause]; [_player release];
    [_bid release]; [_iid release]; [_tone release]; [_chapters release];
    [_scroll release]; [_bookL release]; [_chapterL release]; [_subtitleL release]; [_statusL release];
    [_timeL release]; [_voiceL release]; [_hintL release]; [_intro release]; [_related release];
    [_seek release]; [_cover release]; [_playIcon release];
    [super dealloc];
}
- (void)viewWillDisappear:(BOOL)a { [super viewWillDisappear:a]; [_player pause]; }
@end
