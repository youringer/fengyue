#import "FYAudioPlayerVC.h"
#import "FYDialog.h"
#import "FYNetwork.h"
#import "FYTheme.h"
#import "FYOfflineStore.h"
#import "FYIconView.h"
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>

static NSString *FYAudioStr(id v, NSString *def) { return [v isKindOfClass:[NSString class]] ? v : (def ?: @""); }

// 对齐 fqapp audio_page / audio_listening_layout：
// iOS6 系统 AVPlayer 只支持 TLS1.0，直连 v11-fq-tts.fqnovelvod.com 必然握手失败。
// 此处统一用静态 OpenSSL/libcurl 现代 TLS 通道下载音频到 Caches，再以本地文件播放，
// 同时支持倍速、定时关闭、音色切换、章节切换与后台播放。
@interface FYAudioPlayerVC ()
{
    NSString *_bid;
    NSString *_iid;
    NSString *_tone;
    AVPlayer *_player;
    NSArray *_chapters;
    NSInteger _idx;
    UILabel *_titleL, *_chapterL, *_timeL, *_statusL, *_sleepL;
    UIButton *_playB;
    UIView *_progTrack, *_progFill;
    UIImageView *_cover;
    FYInlineProgress *_downloadBar;
    FYIconView *_playIcon;
    NSTimer *_timer, *_sleepTimer;
    NSInteger _sleepSec;
    float _rate;
    BOOL _loading;
    NSString *_loadingUrl;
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
        self.title = @"听书";
    }
    return self;
}

- (NSString *)cachePathForUrl:(NSString *)url
{
    NSString *dir = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES) objectAtIndex:0];
    NSString *fn = [NSString stringWithFormat:@"fy_tts_%@_%@_%@.m4a", _bid ?: @"0", _iid ?: @"0", _tone ?: @"4"];
    return [dir stringByAppendingPathComponent:fn];
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [FYTheme canvas];
    CGFloat vw = self.view.bounds.size.width;

    // 允许后台播放与锁屏控制
    AVAudioSession *as = [AVAudioSession sharedInstance];
    [as setCategory:AVAudioSessionCategoryPlayback error:nil];
    [as setActive:YES error:nil];
    [[UIApplication sharedApplication] beginReceivingRemoteControlEvents];

    _player = [[AVPlayer alloc] init];

    // 封面卡（对齐 fqapp audio_cover_card）
    UIView *card = [[[UIView alloc] initWithFrame:CGRectMake((vw - 150) / 2, 60, 150, 190)] autorelease];
    card.backgroundColor = [FYTheme surface];
    card.layer.cornerRadius = [FYTheme radius];
    card.layer.borderWidth = 1;
    card.layer.borderColor = [[FYTheme cardBorder] CGColor];
    [self.view addSubview:card];

    NSDictionary *info = [FYOfflineStore favoriteInfo:_bid];
    NSString *bname = [info objectForKey:@"name"] ?: [FYOfflineStore titleOfBook:_bid] ?: @"听书";
    _cover = [[UIImageView alloc] initWithFrame:CGRectMake(15, 14, 120, 162)];
    _cover.image = [FYTheme coverImageForName:bname index:0 size:CGSizeMake(120, 162)];
    _cover.layer.cornerRadius = 8;
    _cover.clipsToBounds = YES;
    [card addSubview:_cover];

    _downloadBar = [[FYInlineProgress alloc] initWithFrame:CGRectMake(24, 256, vw - 48, 3)];
    _downloadBar.hidden = YES;
    [self.view addSubview:_downloadBar];

    _titleL = [[UILabel alloc] initWithFrame:CGRectMake(14, 266, vw - 28, 24)];
    _titleL.font = [UIFont boldSystemFontOfSize:16];
    _titleL.textColor = [FYTheme ink];
    _titleL.backgroundColor = [UIColor clearColor];
    _titleL.textAlignment = NSTextAlignmentCenter;
    [self.view addSubview:_titleL];

    _chapterL = [[UILabel alloc] initWithFrame:CGRectMake(14, 292, vw - 28, 20)];
    _chapterL.font = [UIFont systemFontOfSize:13];
    _chapterL.textColor = [FYTheme inkSub];
    _chapterL.backgroundColor = [UIColor clearColor];
    _chapterL.textAlignment = NSTextAlignmentCenter;
    _chapterL.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.view addSubview:_chapterL];

    // 进度条 + 时间
    _progTrack = [[UIView alloc] initWithFrame:CGRectMake(20, 326, vw - 40, 6)];
    _progTrack.backgroundColor = [FYTheme line];
    _progTrack.layer.cornerRadius = 3;
    _progTrack.layer.masksToBounds = YES;
    _progFill = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 2, 6)];
    _progFill.backgroundColor = [FYTheme accent];
    _progFill.layer.cornerRadius = 3;
    [_progTrack addSubview:_progFill];
    [self.view addSubview:_progTrack];

    _timeL = [[UILabel alloc] initWithFrame:CGRectMake(20, 336, vw - 40, 16)];
    _timeL.font = [UIFont systemFontOfSize:11];
    _timeL.textColor = [FYTheme inkSub];
    _timeL.backgroundColor = [UIColor clearColor];
    _timeL.textAlignment = NSTextAlignmentCenter;
    _timeL.text = @"00:00 / 00:00";
    [self.view addSubview:_timeL];

    // 上一章 / 播放 / 下一章
    UIButton *prev = [UIButton buttonWithType:UIButtonTypeCustom];
    prev.frame = CGRectMake(12, 366, 80, 46);
    prev.backgroundColor = [FYTheme surface];
    prev.layer.cornerRadius = [FYTheme radius];
    prev.layer.borderWidth = 1;
    prev.layer.borderColor = [[FYTheme cardBorder] CGColor];
    [prev setTitle:@"上一章" forState:UIControlStateNormal];
    [prev setTitleColor:[FYTheme ink] forState:UIControlStateNormal];
    prev.titleLabel.font = [UIFont systemFontOfSize:12];
    [prev addTarget:self action:@selector(prevChapter) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:prev];

    _playB = [UIButton buttonWithType:UIButtonTypeCustom];
    _playB.frame = CGRectMake(vw / 2 - 60, 366, 120, 46);
    _playB.backgroundColor = [FYTheme accent];
    _playB.layer.cornerRadius = [FYTheme radius];
    [_playB setTitle:@"播放" forState:UIControlStateNormal];
    [_playB setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    _playB.titleLabel.font = [FYTheme fontBody];
    _playB.titleEdgeInsets = UIEdgeInsetsMake(0, 20, 0, 0);
    _playIcon = [[FYIconView icon:FYIconPlay tint:[UIColor whiteColor] frame:CGRectMake(28, 13, 20, 20)] retain];
    [_playB addSubview:_playIcon];
    [_playB addTarget:self action:@selector(togglePlay) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_playB];

    UIButton *next = [UIButton buttonWithType:UIButtonTypeCustom];
    next.frame = CGRectMake(vw - 92, 366, 80, 46);
    next.backgroundColor = [FYTheme surface];
    next.layer.cornerRadius = [FYTheme radius];
    next.layer.borderWidth = 1;
    next.layer.borderColor = [[FYTheme cardBorder] CGColor];
    [next setTitle:@"下一章" forState:UIControlStateNormal];
    [next setTitleColor:[FYTheme ink] forState:UIControlStateNormal];
    next.titleLabel.font = [UIFont systemFontOfSize:12];
    [next addTarget:self action:@selector(nextChapter) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:next];

    // 倍速 / 定时 / 音色 / 章节（对齐 fqapp audio_control_rows）
    NSArray *labels = [NSArray arrayWithObjects:@"倍速 1.0x", @"定时关闭", @"音色", @"章节列表", nil];
    SEL sels[] = {@selector(action:), @selector(action:), @selector(action:), @selector(openChapters)};
    CGFloat bw = (vw - 50) / 2;
    for (int i = 0; i < 4; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(20 + (i % 2) * (bw + 10), 424 + (i / 2) * 52, bw, 42);
        b.backgroundColor = [FYTheme surface];
        b.layer.cornerRadius = [FYTheme radius];
        b.layer.borderWidth = 1;
        b.layer.borderColor = [[FYTheme cardBorder] CGColor];
        [b setTitle:[labels objectAtIndex:i] forState:UIControlStateNormal];
        [b setTitleColor:[FYTheme ink] forState:UIControlStateNormal];
        b.titleLabel.font = [FYTheme fontBody];
        b.tag = 200 + i;
        [b addTarget:self action:sels[i] forControlEvents:UIControlEventTouchUpInside];
        [self.view addSubview:b];
    }
    _sleepL = [[UILabel alloc] initWithFrame:CGRectMake(20, 526, vw - 40, 18)];
    _sleepL.font = [UIFont systemFontOfSize:12];
    _sleepL.textColor = [FYTheme inkSub];
    _sleepL.textAlignment = NSTextAlignmentCenter;
    _sleepL.backgroundColor = [UIColor clearColor];
    [self.view addSubview:_sleepL];

    _statusL = [[UILabel alloc] initWithFrame:CGRectMake(20, 550, vw - 40, 18)];
    _statusL.font = [UIFont systemFontOfSize:11];
    _statusL.textColor = [FYTheme inkSub];
    _statusL.textAlignment = NSTextAlignmentCenter;
    _statusL.backgroundColor = [UIColor clearColor];
    [self.view addSubview:_statusL];

    // 拉目录（用于上下章与章节列表）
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
    } failure:^(NSError *e) { [self setStatus:@"目录加载失败，仍可播放当前章"]; }];
    [self updateLabels];
    [self playCurrent];
    _timer = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
}

- (void)setStatus:(NSString *)s
{
    _statusL.text = s;
}

- (void)updateLabels
{
    NSDictionary *info = [FYOfflineStore favoriteInfo:_bid];
    _titleL.text = [info objectForKey:@"name"] ?: [FYOfflineStore titleOfBook:_bid] ?: @"听书";
    NSDictionary *ch = _idx < (NSInteger)_chapters.count ? [_chapters objectAtIndex:_idx] : nil;
    _chapterL.text = [ch objectForKey:@"title"] ?: @"正在加载目录…";
    if (!_iid.length && ch) {
        [_iid release]; _iid = [[ch objectForKey:@"item_id"] copy];
        [self playCurrent];
    }
}

- (void)playCurrent
{
    if (!_iid.length) return;
    NSString *url = nil;
    NSDictionary *cached = [[NSUserDefaults standardUserDefaults] objectForKey:@"fy_tts_last"];
    if ([cached isKindOfClass:[NSDictionary class]] &&
        [[cached objectForKey:@"iid"] isEqual:_iid] && [[cached objectForKey:@"tone"] isEqual:_tone ?: @"4"]) {
        url = [cached objectForKey:@"url"];
    }
    if (!url.length) {
        [self fetchAudioAndPlay];
        return;
    }
    [self playWithUrl:url];
}

// 走现代 TLS 栈请求 TTS 地址（下载完成后用本地文件播放）
- (void)fetchAudioAndPlay
{
    _loading = YES;
    [self setStatus:@"正在获取音频地址…"];
    [FYNetwork audioForBook:_bid chapter:_iid tone:_tone ?: @"4" success:^(NSDictionary *audio) {
        NSString *url = [audio objectForKey:@"url"];
        if (!url.length) {
            _loading = NO;
            [self setStatus:@"音频地址为空"];
            [self setPlayTitle:@"重试"];
            return;
        }
        [[NSUserDefaults standardUserDefaults] setObject:@{@"iid": _iid ?: @"", @"tone": _tone ?: @"4", @"url": url}
                                                  forKey:@"fy_tts_last"];
        [self playWithUrl:url];
    } failure:^(NSError *e) {
        _loading = NO;
        [self setStatus:e.localizedDescription.length ? e.localizedDescription : @"音频获取失败，请重试"];
        [self setPlayTitle:@"重试"];
    }];
}

- (void)playWithUrl:(NSString *)url
{
    if (!url.length) return;
    NSString *path = [self cachePathForUrl:url];
    NSFileManager *fm = [NSFileManager defaultManager];
    if ([fm fileExistsAtPath:path]) {
        [self playLocalFile:path];
        return;
    }
    _loadingUrl = [url copy];
    _loading = YES;
    _downloadBar.hidden = NO;
    [self setStatus:@"音频加载中…（首次需下载，之后可离线听）"];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]
                                                     cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                 timeoutInterval:60];
    FYAudioPlayerVC *me = self;
    [FYNetwork asyncRequest:req completion:^(NSData *data, NSError *err) {
        if (err || !data.length) {
            me->_loading = NO;
            me->_downloadBar.hidden = YES;
            [me setStatus:@"音频下载失败，请检查网络后重试"];
            [me setPlayTitle:@"重试"];
            return;
        }
        [data writeToFile:path atomically:YES];
        me->_loading = NO;
        me->_downloadBar.hidden = YES;
        [me playLocalFile:path];
    }];
}

- (void)playLocalFile:(NSString *)path
{
    AVPlayerItem *it = [AVPlayerItem playerItemWithURL:[NSURL fileURLWithPath:path]];
    [_player replaceCurrentItemWithPlayerItem:it];
    [_player play];
    _player.rate = _rate;
    [self setPlayTitle:@"暂停"];
    [self setStatus:@"正在播放"];
}

- (void)togglePlay
{
    if (_loading) {
        [self setStatus:@"音频仍在加载，请稍候"];
        return;
    }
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
        NSString *t = [[_chapters objectAtIndex:i] objectForKey:@"title"] ?: @"正文";
        [s addButtonWithTitle:[NSString stringWithFormat:@"%ld. %@", (long)(i + 1), t]];
    }
    s.tag = 4;
    [s showInView:self.view];
    [s release];
}

- (void)action:(UIButton *)b
{
    NSInteger k = b.tag - 200;
    if (k == 0) {
        FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"播放倍速" delegate:self
            cancelButtonTitle:@"取消" destructiveButtonTitle:nil
            otherButtonTitles:@"0.75x", @"1.0x", @"1.25x", @"1.5x", @"2.0x", nil];
        s.tag = 1; [s showInView:self.view]; [s release];
    } else if (k == 1) {
        FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"定时关闭" delegate:self
            cancelButtonTitle:@"取消" destructiveButtonTitle:nil
            otherButtonTitles:@"15 分钟", @"30 分钟", @"60 分钟", @"关闭定时", nil];
        s.tag = 2; [s showInView:self.view]; [s release];
    } else {
        FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"切换听书音色" delegate:self
            cancelButtonTitle:@"取消" destructiveButtonTitle:nil
            otherButtonTitles:@"甜美少女音", @"成熟大叔音", @"开朗青年音", @"温柔知性音", @"活力少年音", nil];
        s.tag = 3; [s showInView:self.view]; [s release];
    }
}

- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)b
{
    if (s.tag == 4) {
        NSInteger lo = MAX(0, _idx - 8);
        NSInteger pick = lo + b;
        if (pick >= 0 && pick < (NSInteger)_chapters.count) {
            [_player pause];
            _idx = pick;
            [_iid release]; _iid = [[[_chapters objectAtIndex:_idx] objectForKey:@"item_id"] copy];
            [self updateLabels];
            [self playCurrent];
        }
        return;
    }
    if (s.tag == 1 && b < 5) {
        NSArray *rates = [NSArray arrayWithObjects:[NSNumber numberWithFloat:.75], [NSNumber numberWithFloat:1.0],
                          [NSNumber numberWithFloat:1.25], [NSNumber numberWithFloat:1.5], [NSNumber numberWithFloat:2.0], nil];
        _rate = [[rates objectAtIndex:b] floatValue];
        UIButton *rb = (UIButton *)[self.view viewWithTag:200];
        [rb setTitle:[NSString stringWithFormat:@"倍速 %.2fx", _rate] forState:UIControlStateNormal];
        _player.rate = _rate;
    } else if (s.tag == 3 && b < 5) {
        NSArray *tids = [NSArray arrayWithObjects:@"1", @"4", @"5", @"2", @"3", nil];
        NSArray *names = [NSArray arrayWithObjects:@"甜美少女音", @"成熟大叔音", @"开朗青年音", @"温柔知性音", @"活力少年音", nil];
        [_tone release]; _tone = [[tids objectAtIndex:b] copy];
        [[NSUserDefaults standardUserDefaults] setObject:_tone forKey:@"fy_tone_id"];
        [[NSUserDefaults standardUserDefaults] setObject:[names objectAtIndex:b] forKey:@"fy_tone_name"];
        [[NSUserDefaults standardUserDefaults] synchronize];
        [_player pause];
        [self playCurrent];
    } else if (s.tag == 2) {
        [_sleepTimer invalidate]; _sleepTimer = nil; _sleepSec = 0;
        if (b < 3) {
            _sleepSec = (b == 0 ? 15 : (b == 1 ? 30 : 60)) * 60;
            _sleepTimer = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(sleepTick:) userInfo:nil repeats:YES];
        }
        _sleepL.text = _sleepSec > 0 ? [NSString stringWithFormat:@"定时：%ld 分钟后关闭", (long)(_sleepSec / 60)] : @"";
    }
}

- (void)sleepTick:(NSTimer *)t
{
    _sleepSec--;
    if (_sleepSec <= 0) {
        [_sleepTimer invalidate]; _sleepTimer = nil;
        [_player pause];
        [self setPlayTitle:@"播放"];
        _sleepL.text = @"定时已到 · 听书已停止";
        [FYToast showInView:self.view text:@"定时已到 · 听书已停止"];
    } else {
        _sleepL.text = [NSString stringWithFormat:@"定时：%ld 分钟后关闭", (long)(_sleepSec / 60 + 1)];
    }
}

- (void)setPlayTitle:(NSString *)t
{
    [_playB setTitle:t forState:UIControlStateNormal];
    [_playIcon setKind:[t isEqualToString:@"暂停"] ? FYIconPause : ([t isEqualToString:@"重试"] ? FYIconAlert : FYIconPlay)];
}

static NSString *FYTimeStr(Float64 sec)
{
    if (!isfinite(sec) || sec < 0) sec = 0;
    long t = (long)sec;
    return [NSString stringWithFormat:@"%02ld:%02ld", t / 60, t % 60];
}

- (void)tick:(NSTimer *)t
{
    AVPlayerItem *it = _player.currentItem;
    if (it && _player.rate > 0) {
        Float64 d = CMTimeGetSeconds(it.duration);
        Float64 c = CMTimeGetSeconds(it.currentTime);
        if (d > 0 && c >= 0) {
            CGFloat p = MAX(0.0, MIN(1.0, (CGFloat)(c / d)));
            _progFill.frame = CGRectMake(0, 0, MAX(2, _progTrack.bounds.size.width * p), 6);
            _timeL.text = [NSString stringWithFormat:@"%@ / %@", FYTimeStr(c), FYTimeStr(d)];
        }
        // 播完自动下一章
        if (d > 0 && c >= d - 0.5 && _idx + 1 < (NSInteger)_chapters.count) {
            [self nextChapter];
        }
    }
}

- (void)dealloc
{
    [_timer invalidate]; [_sleepTimer invalidate];
    [[UIApplication sharedApplication] endReceivingRemoteControlEvents];
    [_player pause]; [_player release];
    [_bid release]; [_iid release]; [_tone release]; [_chapters release]; [_loadingUrl release];
    [_titleL release]; [_chapterL release]; [_timeL release]; [_statusL release];
    [_progTrack release]; [_progFill release]; [_playIcon release]; [_cover release]; [_downloadBar release];
    [super dealloc];
}

- (void)viewWillDisappear:(BOOL)a
{
    [super viewWillDisappear:a];
    [_player pause];
}
@end
