#import "FYAudioPlayerVC.h"
#import "FYDialog.h"
#import <QuartzCore/QuartzCore.h>
#import <AVFoundation/AVFoundation.h>
#import "FYNetwork.h"
#import "FYTheme.h"
#import "FYOfflineStore.h"
#import "FYIconView.h"

@implementation FYAudioPlayerVC
{
    NSString *_bid;
    NSString *_iid;
    NSString *_tone;
    AVPlayer *_player;
    NSArray *_chapters;          // 目录（iid/title）
    NSInteger _idx;
    UILabel *_titleL, *_chapterL, *_rateL, *_sleepL;
    UIButton *_playB;
    UIView *_progTrack, *_progFill;
    FYIconView *_playIcon;
    NSTimer *_timer, *_sleepTimer;
    NSInteger _sleepSec;
    float _rate;
}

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

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [FYTheme canvas];
    CGFloat vw = self.view.bounds.size.width;

    // 纯音频播放器（AVPlayer，支持 iOS6 倍速 rate）
    _player = [[AVPlayer alloc] init];

    // 章节标题
    _titleL = [[UILabel alloc] initWithFrame:CGRectMake(14, 64, vw - 28, 22)];
    _titleL.font = [UIFont boldSystemFontOfSize:16];
    _titleL.textColor = [FYTheme ink];
    _titleL.backgroundColor = [UIColor clearColor];
    _titleL.textAlignment = NSTextAlignmentCenter;
    [self.view addSubview:_titleL];
    _chapterL = [[UILabel alloc] initWithFrame:CGRectMake(14, 88, vw - 28, 20)];
    _chapterL.font = [UIFont systemFontOfSize:13];
    _chapterL.textColor = [FYTheme inkSub];
    _chapterL.backgroundColor = [UIColor clearColor];
    _chapterL.textAlignment = NSTextAlignmentCenter;
    [self.view addSubview:_chapterL];

    // 大播放/暂停按钮（fqapp 橙色矩形热区）
    _playB = [UIButton buttonWithType:UIButtonTypeCustom];
    _playB.frame = CGRectMake(vw/2 - 60, 124, 120, 46);
    _playB.backgroundColor = [FYTheme accent];
    _playB.layer.cornerRadius = [FYTheme radius];
    [_playB setTitle:@"播放" forState:UIControlStateNormal];
    [_playB setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [_playB.titleLabel setFont:[FYTheme fontBody]];
    _playB.titleEdgeInsets = UIEdgeInsetsMake(0, 22, 0, 0);
    _playIcon = [[FYIconView icon:FYIconPlay tint:[UIColor whiteColor] frame:CGRectMake(30, 13, 20, 20)] retain];
    [_playB addSubview:_playIcon];
    [_playB addTarget:self action:@selector(togglePlay) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_playB];

    // 上一章 / 下一章（白底细边框整块矩形）
    UIButton *prev = [UIButton buttonWithType:UIButtonTypeCustom];
    prev.frame = CGRectMake(12, 124, 80, 46);
    prev.backgroundColor = [FYTheme surface];
    prev.layer.cornerRadius = [FYTheme radius];
    prev.layer.borderWidth = 1;
    prev.layer.borderColor = [[FYTheme cardBorder] CGColor];
    [prev setTitle:@"上一章" forState:UIControlStateNormal];
    [prev setTitleColor:[FYTheme ink] forState:UIControlStateNormal];
    [prev.titleLabel setFont:[UIFont systemFontOfSize:12]];
    [prev setTitleEdgeInsets:UIEdgeInsetsMake(0, 16, 0, 0)];
    [prev addSubview:[FYIconView icon:FYIconSkipBack tint:[FYTheme ink] frame:CGRectMake(7, 14, 18, 18)]];
    [prev.titleLabel setFont:[FYTheme fontBody]];
    [prev addTarget:self action:@selector(prevChapter) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:prev];
    UIButton *next = [UIButton buttonWithType:UIButtonTypeCustom];
    next.frame = CGRectMake(vw - 92, 124, 80, 46);
    next.backgroundColor = [FYTheme surface];
    next.layer.cornerRadius = [FYTheme radius];
    next.layer.borderWidth = 1;
    next.layer.borderColor = [[FYTheme cardBorder] CGColor];
    [next setTitle:@"下一章" forState:UIControlStateNormal];
    [next setTitleColor:[FYTheme ink] forState:UIControlStateNormal];
    [next.titleLabel setFont:[UIFont systemFontOfSize:12]];
    [next setTitleEdgeInsets:UIEdgeInsetsMake(0, 16, 0, 0)];
    [next addSubview:[FYIconView icon:FYIconSkipForward tint:[FYTheme ink] frame:CGRectMake(7, 14, 18, 18)]];
    [next.titleLabel setFont:[FYTheme fontBody]];
    [next addTarget:self action:@selector(nextChapter) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:next];

    // 进度条
    _progTrack = [[UIView alloc] initWithFrame:CGRectMake(20, 185, vw - 40, 6)];
    _progTrack.backgroundColor = [FYTheme line];
    _progTrack.layer.cornerRadius = 3;
    _progTrack.layer.masksToBounds = YES;
    _progFill = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 2, 6)];
    _progFill.backgroundColor = [FYTheme accent];
    _progFill.layer.cornerRadius = 3;
    [_progTrack addSubview:_progFill];
    [self.view addSubview:_progTrack];

    // 倍速 / 定时 / 音色（整块矩形卡片）
    NSArray *labels = [NSArray arrayWithObjects:@"倍速", @"定时关闭", @"音色", nil];
    for (int i = 0; i < 3; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        CGFloat bw = (vw - 60) / 3;
        b.frame = CGRectMake(20 + i * (bw + 10), 206, bw, 44);
        b.backgroundColor = [FYTheme surface];
        b.layer.cornerRadius = [FYTheme radius];
        b.layer.borderWidth = 1;
        b.layer.borderColor = [[FYTheme cardBorder] CGColor];
        [b setTitle:[labels objectAtIndex:i] forState:UIControlStateNormal];
        [b setTitleColor:[FYTheme ink] forState:UIControlStateNormal];
        [b.titleLabel setFont:[FYTheme fontBody]];
        b.tag = 200 + i;
        [b addTarget:self action:@selector(action:) forControlEvents:UIControlEventTouchUpInside];
        [self.view addSubview:b];
    }
    _rateL = [[UILabel alloc] initWithFrame:CGRectMake(20, 256, (vw - 60)/3, 18)];
    _rateL.font = [FYTheme fontSub];
    _rateL.textColor = [FYTheme inkSub];
    _rateL.textAlignment = NSTextAlignmentCenter;
    _rateL.backgroundColor = [UIColor clearColor];
    _rateL.text = @"1.0x";
    [self.view addSubview:_rateL];
    _sleepL = [[UILabel alloc] initWithFrame:CGRectMake(20 + (vw - 60)/3 + 10, 256, (vw - 60)/3, 18)];
    _sleepL.font = [UIFont systemFontOfSize:12];
    _sleepL.textColor = [FYTheme inkSub];
    _sleepL.textAlignment = NSTextAlignmentCenter;
    _sleepL.backgroundColor = [UIColor clearColor];
    [self.view addSubview:_sleepL];

    // 拉目录（用于上下章）
    [FYNetwork getData:[NSString stringWithFormat:@"/api/v1/books/%@/directory", _bid]
                params:nil success:^(id d) {
        NSArray *items = [FYNetwork extractDirectoryItems:d];
        [_chapters release]; _chapters = [items copy];
        _idx = 0;
        for (int i = 0; i < (int)_chapters.count; i++) {
            if ([[[_chapters objectAtIndex:i] objectForKey:@"item_id"] isEqual:_iid]) { _idx = i; break; }
        }
        [self updateLabels];
    } failure:^(NSError *e) { }];
    [self updateLabels];
    [self playCurrent];
    _timer = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
}

- (void)updateLabels
{
    NSDictionary *info = [FYOfflineStore favoriteInfo:_bid];
    _titleL.text = [info objectForKey:@"name"] ?: [FYOfflineStore titleOfBook:_bid] ?: @"听书";
    NSDictionary *ch = _idx < (NSInteger)_chapters.count ? [_chapters objectAtIndex:_idx] : nil;
    _chapterL.text = [ch objectForKey:@"title"] ?: @"正在加载目录…";
    if (!_iid.length && ch) {
        [_iid release]; _iid = [[ch objectForKey:@"item_id"] copy];
    }
}

- (void)playCurrent
{
    if (!_iid.length) return;
    [FYNetwork audioForBook:_bid chapter:_iid tone:_tone ?: @"4" success:^(NSDictionary *audio) {
        NSString *url = [audio objectForKey:@"url"];
        if (!url.length) return;
        NSURL *u = [NSURL URLWithString:url];
        if (!u) return;
        AVPlayerItem *it = [AVPlayerItem playerItemWithURL:u];
        [_player replaceCurrentItemWithPlayerItem:it];
        _player.rate = _rate;
        [self setPlayTitle:@"暂停"];
    } failure:^(NSError *e) {
        [self setPlayTitle:@"重试"];
    }];
}

- (void)togglePlay
{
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
- (void)prevChapter
{
    if (_idx > 0) { _idx--; [self updateLabels]; [_iid release]; _iid = [[[_chapters objectAtIndex:_idx] objectForKey:@"item_id"] copy]; [self playCurrent]; }
}
- (void)nextChapter
{
    if (_idx + 1 < (NSInteger)_chapters.count) { _idx++; [self updateLabels]; [_iid release]; _iid = [[[_chapters objectAtIndex:_idx] objectForKey:@"item_id"] copy]; [self playCurrent]; }
}
- (void)action:(UIButton *)b
{
    NSInteger k = b.tag - 200;
    if (k == 0) {
        FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"播放倍速" delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
                                       otherButtonTitles:@"0.75x", @"1.0x", @"1.25x", @"1.5x", @"2.0x", nil];
        s.tag = 1; [s showInView:self.view]; [s release];
    } else if (k == 1) {
        FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"定时关闭" delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
                                       otherButtonTitles:@"15 分钟", @"30 分钟", @"60 分钟", @"关闭定时", nil];
        s.tag = 2; [s showInView:self.view]; [s release];
    } else {
        FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"切换听书音色" delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
                                       otherButtonTitles:@"甜美少女音", @"成熟大叔音", @"开朗青年音", @"温柔知性音", @"活力少年音", nil];
        s.tag = 3; [s showInView:self.view]; [s release];
    }
}
- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)b
{
    if (s.tag == 1 && b < 5) {
        NSArray *rates = [NSArray arrayWithObjects:[NSNumber numberWithFloat:.75], [NSNumber numberWithFloat:1.0],
                          [NSNumber numberWithFloat:1.25], [NSNumber numberWithFloat:1.5], [NSNumber numberWithFloat:2.0], nil];
        _rate = [[rates objectAtIndex:b] floatValue];
        _rateL.text = [NSString stringWithFormat:@"%.2fx", _rate];
        _player.rate = _rate;
    } else if (s.tag == 3 && b < 5) {
        NSArray *tids = [NSArray arrayWithObjects:@"1", @"4", @"5", @"2", @"3", nil];
        NSArray *names = [NSArray arrayWithObjects:@"甜美少女音", @"成熟大叔音", @"开朗青年音", @"温柔知性音", @"活力少年音", nil];
        [_tone release]; _tone = [[tids objectAtIndex:b] copy];
        [[NSUserDefaults standardUserDefaults] setObject:_tone forKey:@"fy_tone_id"];
        [[NSUserDefaults standardUserDefaults] setObject:[names objectAtIndex:b] forKey:@"fy_tone_name"];
        [[NSUserDefaults standardUserDefaults] synchronize];
        [self playCurrent];
    } else if (s.tag == 2) {
        [_sleepTimer invalidate]; _sleepTimer = nil; _sleepSec = 0;
        if (b < 3) {
            _sleepSec = (b == 0 ? 15 : (b == 1 ? 30 : 60)) * 60;
            _sleepTimer = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(sleepTick:) userInfo:nil repeats:YES];
        }
        _sleepL.text = _sleepSec > 0 ? [NSString stringWithFormat:@"%ld分", (long)(_sleepSec/60)] : @"关闭";
    }
}
- (void)sleepTick:(NSTimer *)t
{
    _sleepSec--;
    if (_sleepSec <= 0) {
        [_sleepTimer invalidate]; _sleepTimer = nil;
        [_player pause];
        [_playB setTitle:@"播放" forState:UIControlStateNormal];
        _sleepL.text = @"已停止";
        FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"定时已到" message:@"听书已停止" delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
        [a show]; [a release];
    } else {
        _sleepL.text = [NSString stringWithFormat:@"%ld分", (long)(_sleepSec/60 + 1)];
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
    if (it && _player.rate > 0) {
        Float64 d = CMTimeGetSeconds(it.duration);
        Float64 c = CMTimeGetSeconds(it.currentTime);
        if (d > 0 && c >= 0) {
            CGFloat p = MAX(0.0, MIN(1.0, (CGFloat)(c / d)));
            _progFill.frame = CGRectMake(0, 0, MAX(2, _progTrack.bounds.size.width * p), 6);
        }
    }
}
- (void)dealloc
{
    [_timer invalidate]; [_sleepTimer invalidate];
    [_player pause]; [_player release];
    [_bid release]; [_iid release]; [_tone release]; [_chapters release];
    [_titleL release]; [_chapterL release]; [_rateL release]; [_sleepL release];
    [_progTrack release]; [_progFill release]; [_playIcon release];
    [super dealloc];
}
- (void)viewWillDisappear:(BOOL)a { [super viewWillDisappear:a]; [_player pause]; }
@end
