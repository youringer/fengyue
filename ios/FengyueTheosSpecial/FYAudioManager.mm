#import "FYAudioManager.h"
#import "FYNetwork.h"
#import "FYStreamProxy.h"
#import "FYOfflineStore.h"
#import <MediaPlayer/MediaPlayer.h>
#import <math.h>

NSString * const FYAudioStateChanged = @"FYAudioStateChanged";

static NSString *FYMgrStr(id v, NSString *def) { return [v isKindOfClass:[NSString class]] ? v : (def ?: @""); }

@interface FYAudioManager ()
{
    AVPlayer *_player;
    NSString *_bid, *_iid, *_tone, *_bookName, *_chapterTitle, *_status, *_subtitle;
    NSArray *_chapters;
    NSInteger _index;
    float _rate;
    NSInteger _sleepSec;
    BOOL _loading, _active;
    NSTimer *_tickTimer, *_sleepTimer;
    UIBackgroundTaskIdentifier _bgTask;
    NSInteger _nowPlayingTick;
    NSInteger _reqGen;
    NSString *_curRemoteURL;
    BOOL _fallbackTried;
    BOOL _audioRetry;
}
- (void)playCurrent;
- (void)playLocalFallback;
- (void)itemPlayFailed:(NSNotification *)n;
- (void)refreshNowPlaying;
- (void)notify;
@end

@implementation FYAudioManager
@synthesize player = _player, loading = _loading,
            bid = _bid, bookName = _bookName, chapterTitle = _chapterTitle,
            iid = _iid, tone = _tone, status = _status, subtitle = _subtitle,
            chapters = _chapters, index = _index, rate = _rate, sleepSec = _sleepSec, active = _active;

- (BOOL)playing { return _active; }

+ (FYAudioManager *)shared
{
    static FYAudioManager *m = nil;
    if (!m) m = [[FYAudioManager alloc] init];
    return m;
}

- (id)init
{
    self = [super init];
    if (self) {
        _player = [[AVPlayer alloc] init];
        _rate = 1.0;
        _bgTask = UIBackgroundTaskInvalid;
        _tone = [[NSUserDefaults standardUserDefaults] stringForKey:@"fy_tone_id"] ?: @"4";
        [_tone retain];
        _status = @"流式播放 · 边下边播";
        [_status retain];
        _subtitle = @"正在打开听书…";
        [_subtitle retain];
        _tickTimer = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    }
    return self;
}

- (void)notify
{
    [[NSNotificationCenter defaultCenter] postNotificationName:FYAudioStateChanged object:self];
}

- (void)ensureBackgroundSession
{
    AVAudioSession *as = [AVAudioSession sharedInstance];
    [as setCategory:AVAudioSessionCategoryPlayback error:nil];
    [as setActive:YES error:nil];
    [[UIApplication sharedApplication] beginReceivingRemoteControlEvents];
    if (_bgTask == UIBackgroundTaskInvalid) {
        __block FYAudioManager *me = self;
        _bgTask = [[UIApplication sharedApplication] beginBackgroundTaskWithExpirationHandler:^{
            if (me->_bgTask != UIBackgroundTaskInvalid) {
                [[UIApplication sharedApplication] endBackgroundTask:me->_bgTask];
                me->_bgTask = UIBackgroundTaskInvalid;
            }
            if (me->_active) [me ensureBackgroundSession];
        }];
    }
}
- (void)endBackgroundSession
{
    if (_bgTask != UIBackgroundTaskInvalid) {
        [[UIApplication sharedApplication] endBackgroundTask:_bgTask];
        _bgTask = UIBackgroundTaskInvalid;
    }
}

- (void)setBookName:(NSString *)name
{
    [_bookName release]; _bookName = [name copy];
    [self refreshNowPlaying];
    [self notify];
}

- (void)setChapters:(NSArray *)chapters index:(NSInteger)idx
{
    [_chapters release]; _chapters = [chapters copy];
    _index = MAX(0, MIN((NSInteger)_chapters.count - 1, idx));
    if (_index >= 0 && _index < (NSInteger)_chapters.count) {
        NSDictionary *ch = [_chapters objectAtIndex:_index];
        if (![ch isKindOfClass:[NSDictionary class]]) ch = @{};
        [_chapterTitle release]; _chapterTitle = [FYMgrStr([ch objectForKey:@"title"], @"正文") copy];
        if (!_iid.length) {
            [_iid release]; _iid = [FYMgrStr([ch objectForKey:@"item_id"], @"") copy];
        }
    }
    [self refreshNowPlaying];
    [self notify];
}

- (void)startBook:(NSString *)bid chapter:(NSString *)iid tone:(NSString *)tone
{
    [[NSUserDefaults standardUserDefaults] setBool:NO forKey:@"fy_audio_capsule_off_v1"];
    [[NSUserDefaults standardUserDefaults] synchronize];
    _reqGen++;   // 切书/切章代次，丢弃过期目录与音频回调
    _audioRetry = NO;
    NSInteger myGen = _reqGen;
    BOOL changed = ![bid isEqualToString:_bid];
    [_bid release]; _bid = [bid copy];
    if (iid.length) { [_iid release]; _iid = [iid copy]; }
    if (tone.length) { [_tone release]; _tone = [tone copy]; }
    if (changed) {
        [_chapters release]; _chapters = nil;
        _index = 0;
        NSDictionary *info = [FYOfflineStore favoriteInfo:_bid];
        [self setBookName:([info objectForKey:@"name"] ?: [FYOfflineStore titleOfBook:_bid] ?: @"听书")];
        NSString *reqBid = [[bid copy] autorelease];
        __block FYAudioManager *me = self;
        [FYNetwork getData:[NSString stringWithFormat:@"/api/v1/books/%@/directory", _bid ?: @""]
                    params:nil success:^(id d) {
            if (myGen != me->_reqGen || ![reqBid isEqualToString:me->_bid]) return;
            NSArray *items = [FYNetwork extractDirectoryItems:d];
            NSMutableArray *chs = [NSMutableArray arrayWithCapacity:items.count];
            for (NSDictionary *it in items) {
                [chs addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                                FYMgrStr([it objectForKey:@"item_id"], @""), @"item_id",
                                FYMgrStr([it objectForKey:@"title"], @"正文"), @"title", nil]];
            }
            if (!chs.count) return;
            NSInteger idx = 0;
            for (int i = 0; i < (int)chs.count; i++) {
                if ([[[chs objectAtIndex:i] objectForKey:@"item_id"] isEqual:_iid]) { idx = i; break; }
            }
            [self setChapters:chs index:idx];
        } failure:^(NSError *e) {
            if (myGen == me->_reqGen) [me setStatus:@"目录加载失败，仍可播放当前章"];
        }];
    }
    [self ensureBackgroundSession];
    [self playCurrent];
}

- (void)setStatus:(NSString *)s { [_status release]; _status = [s copy]; [self notify]; }

// 真流式播放：LNKMediaStream 本地代理把现代 TLS 音频逐块喂给 AVPlayer
- (void)playCurrent
{
    if (!_iid.length || !_bid.length) return;
    _loading = YES;
    [_status release]; _status = @"正在打开听书…";
    [_subtitle release]; _subtitle = @"正在打开听书…";
    [self notify];
    _reqGen++;
    _fallbackTried = NO;
    NSInteger myGen = _reqGen;
    __block FYAudioManager *me = self;
    [FYNetwork audioForBook:_bid chapter:_iid tone:_tone ?: @"4" success:^(NSDictionary *audio) {
        if (myGen != me->_reqGen || !me->_player) return;   // 已切书/切章/退出，丢弃过期回调，避免野指针/错播崩溃
        id uv = [audio isKindOfClass:[NSDictionary class]] ? [audio objectForKey:@"url"] : nil;
        NSString *url = [uv isKindOfClass:[NSString class]] ? uv : nil;
        if (!url.length) {
            me->_loading = NO;
            me->_active = NO;
            [me setStatus:@"音频地址为空，请重试"];
            return;
        }
        NSString *local = [[FYStreamProxy sharedProxy] proxyURLForRemote:url];
        NSURL *lu = [local isKindOfClass:[NSString class]] && local.length ? [NSURL URLWithString:local] : nil;
        AVPlayerItem *it = lu ? [AVPlayerItem playerItemWithURL:lu] : nil;
        if (!it) {
            me->_loading = NO;
            me->_active = NO;
            [me setStatus:@"音频地址无效，请重试"];
            return;
        }
        [_curRemoteURL release]; _curRemoteURL = [url copy];
        [[NSNotificationCenter defaultCenter] removeObserver:me name:AVPlayerItemFailedToPlayToEndTimeNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:me selector:@selector(itemPlayFailed:)
                                                     name:AVPlayerItemFailedToPlayToEndTimeNotification object:it];
        [me->_player replaceCurrentItemWithPlayerItem:it];
        [me->_player play];
        me->_player.rate = me->_rate;
        me->_loading = NO;
        me->_active = YES;
        [me ensureBackgroundSession];
        [me setStatus:@"流式播放 · 边下边播 · 可拖动进度"];
        [me refreshNowPlaying];
        [me notify];
    } failure:^(NSError *e) {
        if (myGen != me->_reqGen) return;
        NSString *msg = [e isKindOfClass:[NSError class]] ? e.localizedDescription : nil;
        // 旧网络库偶发连接被重置（"Failure when receiving data from the peer"）先自动重试一次，
        // 仍失败则给中文提示，不再把底层英文报错直接甩给用户
        BOOL networkErr = (e.code == -1005 || e.code == -1001 || e.code == -1009 ||
                           [msg rangeOfString:@"peer" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                           [msg rangeOfString:@"timed out" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                           [msg rangeOfString:@"connection" options:NSCaseInsensitiveSearch].location != NSNotFound);
        if (networkErr && !me->_audioRetry) {
            me->_audioRetry = YES;
            [me setStatus:@"网络波动，正在重试听书…"];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (myGen == me->_reqGen) [me playCurrent];
            });
            return;
        }
        me->_loading = NO;
        me->_active = NO;
        [me setStatus:(networkErr ? @"听书网络中断，请稍后点播放重试"
                                 : (msg.length ? msg : @"音频获取失败，请重试"))];
    }];
}

// 流式代理播放失败（CDN/代理不兼容等）时自动回退：现代 TLS 下载整段音频到临时文件再本地播放
- (void)itemPlayFailed:(NSNotification *)n
{
    if (_fallbackTried) return;
    _fallbackTried = YES;
    [self playLocalFallback];
}
- (void)playLocalFallback
{
    if (!_curRemoteURL.length) return;
    NSString *urlStr = [_curRemoteURL copy];
    NSURL *u = [NSURL URLWithString:urlStr];
    if (!u) { [urlStr release]; _active = NO; [self setStatus:@"音频地址无效，请重试"]; return; }
    NSInteger myGen = _reqGen;
    _loading = YES;
    [self setStatus:@"流式播放异常，正在切换本地播放…"];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:u
                                                     cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                 timeoutInterval:40];
    __block FYAudioManager *me = self;
    [FYNetwork asyncRequest:req completion:^(NSData *data, NSError *err) {
        [urlStr release];
        if (myGen != me->_reqGen || !me->_player) return;  // 已切章/切书，丢弃过期回退回调
        me->_loading = NO;
        if (err || !data.length) {
            me->_active = NO;
            [me setStatus:@"音频获取失败，请检查网络后重试"];
            return;
        }
        NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"fy_tts_fallback.m4a"];
        if (![data writeToFile:path atomically:YES]) {
            me->_active = NO;
            [me setStatus:@"音频写入失败，请重试"];
            return;
        }
        AVPlayerItem *it = [AVPlayerItem playerItemWithURL:[NSURL fileURLWithPath:path]];
        [me->_player replaceCurrentItemWithPlayerItem:it];
        [me->_player play];
        me->_player.rate = me->_rate;
        me->_active = YES;
        [me ensureBackgroundSession];
        [me setStatus:@"本地播放中（流式回退）"];
        [me refreshNowPlaying];
        [me notify];
    }];
}

- (void)play
{
    // 用户主动恢复播放时允许悬浮迷你胶囊再次出现
    [[NSUserDefaults standardUserDefaults] setBool:NO forKey:@"fy_audio_capsule_off_v1"];
    [[NSUserDefaults standardUserDefaults] synchronize];
    if (_loading) return;
    if (!_player.currentItem) { [self playCurrent]; return; }
    [self ensureBackgroundSession];
    [_player play];
    _player.rate = _rate;
    _active = YES;
    [self refreshNowPlaying];
    [self notify];
}
- (void)pause
{
    [_player pause];
    _active = NO;
    [self refreshNowPlaying];
    [self notify];
}
- (void)togglePlay
{
    if (_active && _player.rate > 0) [self pause];
    else [self play];
}
- (void)seekBy:(Float64)delta
{
    CMTime t = CMTimeAdd(_player.currentTime, CMTimeMakeWithSeconds(delta, 1));
    if (CMTIME_IS_VALID(t)) [_player seekToTime:t];
    [self refreshNowPlaying];
}
- (void)setProgress:(float)fraction
{
    Float64 d = [self duration];
    if (d > 0) [_player seekToTime:CMTimeMakeWithSeconds(d * MAX(0, MIN(1, fraction)), 1)];
    [self refreshNowPlaying];
}
- (Float64)duration
{
    AVPlayerItem *it = _player.currentItem;
    return it ? CMTimeGetSeconds(it.duration) : 0;
}
- (Float64)currentTime
{
    return CMTimeGetSeconds(_player.currentTime);
}
- (void)setRate:(float)rate
{
    _rate = rate;
    _player.rate = rate;
    [self refreshNowPlaying];
    [self notify];
}
- (void)setTone:(NSString *)toneId name:(NSString *)name
{
    [_tone release]; _tone = [toneId copy];
    [[NSUserDefaults standardUserDefaults] setObject:_tone forKey:@"fy_tone_id"];
    if (name.length) [[NSUserDefaults standardUserDefaults] setObject:name forKey:@"fy_tone_name"];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [_player pause];
    [self playCurrent];
}
- (void)switchChapter:(NSInteger)delta
{
    [self selectChapter:_index + delta];
}
- (void)selectChapter:(NSInteger)idx
{
    if (idx < 0 || idx >= (NSInteger)_chapters.count) {
        [self setStatus:(idx >= (NSInteger)_chapters.count ? @"已经是最后一章" : @"已经是第一章")];
        return;
    }
    [_player pause];
    _index = idx;
    NSDictionary *ch = [_chapters objectAtIndex:_index];
    if (![ch isKindOfClass:[NSDictionary class]]) ch = @{};
    [_chapterTitle release]; _chapterTitle = [FYMgrStr([ch objectForKey:@"title"], @"正文") copy];
    [_iid release]; _iid = [FYMgrStr([ch objectForKey:@"item_id"], @"") copy];
    [self playCurrent];
}

- (void)setSleepMinutes:(NSInteger)mins
{
    [_sleepTimer invalidate]; _sleepTimer = nil;
    _sleepSec = mins * 60;
    if (_sleepSec > 0) {
        __block FYAudioManager *me = self;
        _sleepTimer = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(sleepTick:) userInfo:nil repeats:YES];
        (void)me;
    }
    [self notify];
}
- (void)sleepTick:(NSTimer *)t
{
    _sleepSec--;
    if (_sleepSec <= 0) {
        [_sleepTimer invalidate]; _sleepTimer = nil; _sleepSec = 0;
        [self pause];
        [self setStatus:@"定时已到 · 听书已停止"];
    } else {
        [self notify];
    }
}

- (void)refreshNowPlaying
{
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    [info setObject:(_chapterTitle.length ? _chapterTitle : @"听书") forKey:MPMediaItemPropertyTitle];
    [info setObject:(_bookName.length ? _bookName : @"枫阅听书") forKey:MPMediaItemPropertyAlbumTitle];
    [info setObject:@"枫阅" forKey:MPMediaItemPropertyArtist];
    Float64 d = [self duration];
    if (d > 0 && isfinite(d)) [info setObject:[NSNumber numberWithDouble:d] forKey:MPMediaItemPropertyPlaybackDuration];
    Float64 c = [self currentTime];
    if (c >= 0 && isfinite(c)) [info setObject:[NSNumber numberWithDouble:c] forKey:MPNowPlayingInfoPropertyElapsedPlaybackTime];
    [info setObject:[NSNumber numberWithFloat:(_active ? _rate : 0)] forKey:MPNowPlayingInfoPropertyPlaybackRate];
    [[MPNowPlayingInfoCenter defaultCenter] setNowPlayingInfo:info];
}

- (void)handleRemoteEvent:(UIEvent *)event
{
    if (event.type != UIEventTypeRemoteControl) return;
    switch (event.subtype) {
        case UIEventSubtypeRemoteControlPlay:
        case UIEventSubtypeRemoteControlPause:
        case UIEventSubtypeRemoteControlTogglePlayPause:
            [self togglePlay]; break;
        case UIEventSubtypeRemoteControlNextTrack:
            [self switchChapter:1]; break;
        case UIEventSubtypeRemoteControlPreviousTrack:
            [self switchChapter:-1]; break;
        case UIEventSubtypeRemoteControlBeginSeekingForward:
            [self seekBy:15]; break;
        case UIEventSubtypeRemoteControlBeginSeekingBackward:
            [self seekBy:-15]; break;
        default: break;
    }
}

- (void)tick:(NSTimer *)t
{
    if (!_active || _loading) return;
    AVPlayerItem *it = _player.currentItem;
    if (it && it.status == AVPlayerItemStatusFailed && !_fallbackTried && _curRemoteURL.length) {
        _fallbackTried = YES;
        [self playLocalFallback];
        return;
    }
    Float64 d = [self duration];
    Float64 c = [self currentTime];
    if (it && d > 0 && c >= 0) {
        if (c >= d - 0.5 && _index + 1 < (NSInteger)_chapters.count) {
            [self selectChapter:_index + 1];
            return;
        }
        if (++_nowPlayingTick >= 5) {
            _nowPlayingTick = 0;
            [self refreshNowPlaying];
        }
    }
    [self notify];
}

- (void)stop
{
    [_player pause];
    [_player replaceCurrentItemWithPlayerItem:nil];
    _active = NO; _loading = NO;
    [_sleepTimer invalidate]; _sleepTimer = nil; _sleepSec = 0;
    [self endBackgroundSession];
    [[MPNowPlayingInfoCenter defaultCenter] setNowPlayingInfo:nil];
    [self notify];
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_tickTimer invalidate]; [_sleepTimer invalidate];
    [self endBackgroundSession];
    [_curRemoteURL release];
    [_player release]; [_bid release]; [_iid release]; [_tone release];
    [_bookName release]; [_chapterTitle release]; [_status release]; [_subtitle release];
    [_chapters release];
    [super dealloc];
}
@end
