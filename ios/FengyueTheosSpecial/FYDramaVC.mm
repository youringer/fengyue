#import "FYDramaVC.h"
#import "FYDialog.h"
#import <QuartzCore/QuartzCore.h>
#import <AVFoundation/AVFoundation.h>
#import "FYNetwork.h"
#import "FYTheme.h"
#import "FYOfflineStore.h"

@interface FYDramaVC ()
{
    AVPlayer *_player;
    AVPlayerLayer *_playerLayer;
    UIView *_videoHost;
    UILabel *_loadL;
    UILabel *_pauseL;
    NSMutableArray *_items;      // feed 列表
    NSInteger _idx;
    UIView *_coverLayer;         // 渐变遮罩
    UILabel *_titleL, *_descL, *_metaL;
    UIButton *_diggB, *_favB;
    NSArray *_eps;               // 当前剧的选集
    NSInteger _epIdx;            // 当前集索引
    NSString *_sid;
    BOOL _loading;
    NSTimer *_readyTimer;
    NSTimer *_progTimer;
    NSString *_pendingVid;
    NSString *_lastVid;
}
- (void)saveDramaProgress;
- (void)loadFeed:(NSInteger)offset;
- (void)showItem:(NSInteger)i;
- (void)playVid:(NSString *)vid
{
    if (!vid.length) return;
    [_pendingVid release]; _pendingVid = [vid copy];
    [_lastVid release]; _lastVid = [vid copy];
    [[NSUserDefaults standardUserDefaults] setObject:vid forKey:@"fy_drama_last_vid"];
    _loadL.hidden = NO;
    _loadL.text = @"正在加载视频…";
    [FYNetwork get:@"/api/drama/ready" params:@{@"vid": vid, @"q": @"720"} success:^(id j) {
        if (![vid isEqualToString:_pendingVid]) return;
        NSDictionary *d = [j isKindOfClass:[NSDictionary class]] ? j : @{};
        NSString *h264 = [d objectForKey:@"h264"] ?: @"";
        NSString *st = [d objectForKey:@"state"] ?: @"";
        if (h264.length) {
            [_readyTimer invalidate]; _readyTimer = nil;
            _loadL.hidden = YES;
            NSString *u = [h264 hasPrefix:@"http"] ? h264
                          : [NSString stringWithFormat:@"%@%@", [FYNetwork baseURL], h264];
            [self playURL:u];
        } else if ([st isEqualToString:@"error"]) {
            [_readyTimer invalidate]; _readyTimer = nil;
            _loadL.hidden = NO;
            _loadL.text = @"片源加载失败，上滑切换下一段";
        } else {
            // H.264 缓存尚未就绪：显示进度并继续轮询，直到 ready 后自动播放
            _loadL.hidden = NO;
            _loadL.text = [NSString stringWithFormat:@"转码中 %@，请稍候…", [d objectForKey:@"msg"] ?: @"…"];
            if (!_readyTimer) _readyTimer = [NSTimer scheduledTimerWithTimeInterval:1.5 target:self
                                                    selector:@selector(retryReady) userInfo:nil repeats:NO];
        }
    } failure:^(NSError *e) {
        if (![vid isEqualToString:_pendingVid]) return;
        _loadL.hidden = NO;
        _loadL.text = @"网络异常，重试中…";
        if (!_readyTimer) _readyTimer = [NSTimer scheduledTimerWithTimeInterval:2.0 target:self
                                                selector:@selector(retryReady) userInfo:nil repeats:NO];
    }];
}
- (void)playURL:(NSString *)u
{
    NSURL *url = [NSURL URLWithString:u];
    if (!url) return;
    AVPlayerItem *it = [AVPlayerItem playerItemWithURL:url];
    if (!_player) {
        _player = [[AVPlayer alloc] initWithPlayerItem:it];
        [_playerLayer setPlayer:_player];
    } else {
        [_player replaceCurrentItemWithPlayerItem:it];
    }
    _videoHost.alpha = .25;
    [UIView beginAnimations:nil context:nil];
    [UIView setAnimationDuration:.28];
    [UIView setAnimationCurve:UIViewAnimationCurveEaseOut];
    _videoHost.alpha = 1;
    [UIView commitAnimations];
    [_player play];
    double saved = [[NSUserDefaults standardUserDefaults] doubleForKey:[@"fy_drama_time_" stringByAppendingString:_lastVid ?: @""]];
    if (saved > 1 && saved < 7200) {
        [_player seekToTime:CMTimeMakeWithSeconds(saved, 600)];
    }
    _pauseL.hidden = YES;
}
- (void)playDidEnd:(NSNotification *)n
{
    if (_eps.count && _epIdx + 1 < (NSInteger)_eps.count) {
        _epIdx++;
        [self playVid:[[_eps objectAtIndex:_epIdx] objectForKey:@"vid"] ?: @""];
    } else {
        [self swipeUp];
    }
}
- (void)retryReady
{
    _readyTimer = nil;
    if (_pendingVid.length) [self playVid:_pendingVid];
}

- (void)swipe:(UISwipeGestureRecognizer *)g
{
    if (g.direction == UISwipeGestureRecognizerDirectionUp) [self swipeUp];
    else [self swipeDown];
}
- (void)swipeUp
{
    if (_idx + 1 < (NSInteger)_items.count) [self showItem:_idx + 1];
    else [self loadFeed:_items.count];
}
- (void)swipeDown { if (_idx > 0) [self showItem:_idx - 1]; }
- (void)tapScreen:(UITapGestureRecognizer *)g
{
    if (!_player) return;
    if ([_player rate] > 0.01) {
        [_player pause];
        _pauseL.hidden = NO;
    } else {
        [_player play];
        _pauseL.hidden = YES;
    }
}

- (void)action:(UIButton *)b
{
    NSInteger k = b.tag - 100;
    NSString *key = [NSString stringWithFormat:@"dy_%@_", _sid];
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    if (k == 0) {
        BOOL on = [ud boolForKey:[key stringByAppendingString:@"d"]];
        [ud setBool:!on forKey:[key stringByAppendingString:@"d"]];
        [b setTitleColor:!on ? [UIColor colorWithRed:1 green:.35 blue:.3 alpha:1] : [UIColor whiteColor] forState:UIControlStateNormal];
    } else if (k == 1) {
        BOOL on = [ud boolForKey:[key stringByAppendingString:@"f"]];
        [ud setBool:!on forKey:[key stringByAppendingString:@"f"]];
        [b setTitleColor:!on ? [UIColor colorWithRed:1 green:.8 blue:.3 alpha:1] : [UIColor whiteColor] forState:UIControlStateNormal];
    } else if (k == 2) {
        NSString *u = [NSString stringWithFormat:@"%@/drama/%@", [FYNetwork baseURL], _sid];
        FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"分享短剧" message:u
                                        delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
        [a show]; [a release];
    } else {
        [self openEpisodes];
    }
}

- (void)openEpisodes
{
    if (!_sid.length) return;
    [FYNetwork get:@"/api/drama/eps" params:@{@"sid": _sid} success:^(id j) {
        NSDictionary *d = [j isKindOfClass:[NSDictionary class]] ? j : @{};
        NSArray *es = [d objectForKey:@"eps"] ?: @[];
        [_eps release]; _eps = [es copy];
        _epIdx = -1;
        if (!_eps.count) return;
        NSMutableArray *titles = [NSMutableArray array];
        NSInteger n = MIN((NSInteger)_eps.count, 24);
        for (NSInteger i = 0; i < n; i++) {
            [titles addObject:[NSString stringWithFormat:@"第%@集",
                               [[_eps objectAtIndex:i] objectForKey:@"index"] ?: [NSNumber numberWithInteger:i + 1]]];
        }
        FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:[d objectForKey:@"title"] ?: @"选集"
                                          delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
                                          otherButtonTitles:nil];
        for (NSString *t in titles) [s addButtonWithTitle:t];
        s.tag = 1;
        [s showInView:self.view];
        [s release];
    } failure:^(NSError *e) { }];
}
- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)b
{
    if (s.tag == 1 && b > 0 && b <= (NSInteger)_eps.count) {
        _epIdx = b - 1;
        NSString *vid = [[_eps objectAtIndex:_epIdx] objectForKey:@"vid"] ?: @"";
        [self playVid:vid];
    }
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_readyTimer invalidate];
    [_progTimer invalidate];
    [_pendingVid release];
    [_lastVid release];
    [_player pause]; [_player release];
    [_playerLayer release]; [_videoHost release]; [_loadL release]; [_pauseL release];
    [_items release]; [_eps release];
    [_coverLayer release];
    [_titleL release]; [_descL release]; [_metaL release];
    [_sid release];
    [super dealloc];
}
- (void)viewWillDisappear:(BOOL)a
{
    [super viewWillDisappear:a];
    [_readyTimer invalidate]; _readyTimer = nil;
    [self saveDramaProgress];
    [_player pause];
    self.navigationController.navigationBarHidden = NO;
}
@end
