#import "FYDramaVC.h"
#import <QuartzCore/QuartzCore.h>
#import <AVFoundation/AVFoundation.h>
#import "FYDialog.h"
#import "FYNetwork.h"
#import "FYTheme.h"
#import "FYExtraPages.h"
#import "FYIconView.h"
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
    NSString *_quality;
    float _rate;
    BOOL _danmakuOn;
    NSInteger _pendingEpIdx;
}
- (void)saveDramaProgress;
- (void)loadFeed:(NSInteger)offset;
- (void)showItem:(NSInteger)i;
- (void)playVid:(NSString *)vid;
@end

@implementation FYDramaVC

- (id)init
{
    self = [super init];
    if (self) {
        self.title = @"短剧";
        self.tabBarItem = [[[UITabBarItem alloc] initWithTitle:@"短剧" image:nil tag:1] autorelease];
        _items = [[NSMutableArray alloc] init];
        _quality = [@"720" copy];
        _rate = 1.0;
        _danmakuOn = YES;
        _idx = 0;
        _pendingEpIdx = -1;
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor blackColor];
    self.navigationController.navigationBarHidden = YES;
    CGFloat vw = self.view.bounds.size.width;
    CGFloat vh = self.view.bounds.size.height;

    // 自绘播放器：AVPlayer + AVPlayerLayer，完全无原生控件，aspectFill 铺满竖屏
    _videoHost = [[UIView alloc] initWithFrame:CGRectMake(0, 0, vw, vh)];
    _videoHost.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _videoHost.backgroundColor = [UIColor blackColor];
    _playerLayer = [[AVPlayerLayer playerLayerWithPlayer:nil] retain];
    _playerLayer.frame = _videoHost.bounds;
    _playerLayer.videoGravity = AVLayerVideoGravityResizeAspectFill;
    [_videoHost.layer addSublayer:_playerLayer];
    [self.view addSubview:_videoHost];

    // 转码/加载状态放在右上角小徽标，不遮挡视频画面
    _loadL = [[UILabel alloc] initWithFrame:CGRectMake(vw - 122, 8, 114, 22)];
    _loadL.text = @"加载中…";
    _loadL.font = [UIFont systemFontOfSize:11];
    _loadL.textColor = [UIColor whiteColor];
    _loadL.textAlignment = NSTextAlignmentCenter;
    _loadL.backgroundColor = [UIColor colorWithWhite:0 alpha:.45];
    _loadL.layer.cornerRadius = 8;
    _loadL.layer.masksToBounds = YES;
    _loadL.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    _loadL.hidden = YES;
    [self.view addSubview:_loadL];
    _pauseL = [[UILabel alloc] initWithFrame:CGRectMake(vw/2 - 40, vh/2 - 40, 80, 80)];
    [_pauseL addSubview:[FYIconView icon:FYIconPlay tint:[UIColor colorWithWhite:1 alpha:.9] frame:CGRectMake(26, 26, 28, 28)]];
    _pauseL.textAlignment = NSTextAlignmentCenter;
    _pauseL.backgroundColor = [UIColor colorWithWhite:0 alpha:.35];
    _pauseL.layer.cornerRadius = 40;
    _pauseL.hidden = YES;
    [self.view addSubview:_pauseL];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(playDidEnd:)
                                                 name:AVPlayerItemDidPlayToEndTimeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onSeriesEpisode:)
                                                 name:@"FYDramaSelectEpisode" object:nil];

    // 渐变遮罩（上下黑，中间透明）
    _coverLayer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, vw, vh)];
    _coverLayer.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _coverLayer.userInteractionEnabled = NO;
    CAGradientLayer *g = [CAGradientLayer layer];
    g.frame = _coverLayer.bounds;
    g.colors = [NSArray arrayWithObjects:
                (id)[[UIColor colorWithWhite:0 alpha:.45] CGColor],
                (id)[[UIColor clearColor] CGColor],
                (id)[[UIColor clearColor] CGColor],
                (id)[[UIColor colorWithWhite:0 alpha:.8] CGColor], nil];
    g.locations = [NSArray arrayWithObjects:[NSNumber numberWithFloat:0],
                   [NSNumber numberWithFloat:.35], [NSNumber numberWithFloat:.6],
                   [NSNumber numberWithFloat:1], nil];
    [_coverLayer.layer addSublayer:g];
    [self.view addSubview:_coverLayer];

    // 顶部透明栏（仅保留一个返回，避免两个退出按钮重复）
    UIButton *back = [UIButton buttonWithType:UIButtonTypeCustom];
    back.frame = CGRectMake(4, 18, 88, 40);
    back.backgroundColor = [UIColor clearColor];
    [back setTitle:@"返回" forState:UIControlStateNormal];
    back.titleLabel.font = [UIFont systemFontOfSize:15];
    back.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    back.titleEdgeInsets = UIEdgeInsetsMake(0, 28, 0, 0);
    [back addSubview:[FYIconView icon:FYIconBack tint:[UIColor whiteColor] frame:CGRectMake(6, 10, 20, 20)]];
    [back addTarget:self action:@selector(goBack) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:back];
    [self.view bringSubviewToFront:back];
    UILabel *top = [[[UILabel alloc] initWithFrame:CGRectMake(vw/2 - 50, 24, 100, 30)] autorelease];
    top.text = @"推荐";
    top.textColor = [UIColor whiteColor];
    top.font = [UIFont boldSystemFontOfSize:17];
    top.textAlignment = NSTextAlignmentCenter;
    top.backgroundColor = [UIColor clearColor];
    [self.view addSubview:top];

    // 左下信息
    _titleL = [[UILabel alloc] initWithFrame:CGRectMake(14, vh - 106, vw - 72, 20)];
    _titleL.font = [UIFont boldSystemFontOfSize:17];
    _titleL.textColor = [UIColor whiteColor];
    _titleL.backgroundColor = [UIColor clearColor];
    [self.view addSubview:_titleL];
    _descL = [[UILabel alloc] initWithFrame:CGRectMake(14, vh - 84, vw - 72, 30)];
    _descL.font = [UIFont systemFontOfSize:12];
    _descL.textColor = [UIColor colorWithWhite:1 alpha:.85];
    _descL.numberOfLines = 2;
    _descL.backgroundColor = [UIColor clearColor];
    [self.view addSubview:_descL];
    _metaL = [[UILabel alloc] initWithFrame:CGRectMake(14, vh - 52, vw - 72, 16)];
    _metaL.font = [UIFont systemFontOfSize:12];
    _metaL.textColor = [UIColor colorWithWhite:1 alpha:.8];
    _metaL.backgroundColor = [UIColor clearColor];
    [self.view addSubview:_metaL];

    // 右侧操作栏：图标替代文字，fqapp 风格
    NSArray *iconTitles = [NSArray arrayWithObjects:@"赞", @"收藏", @"分享", @"选集", @"书架", @"更多", nil];
    FYIconKind dKinds[] = {FYIconHeart, FYIconBookmark, FYIconShare, FYIconList, FYIconBookshelf, FYIconSettings};
    // 4s（480高）空间紧张：按钮压到右上下方，避开左下文案区
    CGFloat btnTop = vh - 252;
    for (int i = 0; i < 6; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(vw - 48, btnTop + i * 38, 44, 36);
        b.titleLabel.font = [UIFont systemFontOfSize:10];
        [b setTitle:[iconTitles objectAtIndex:i] forState:UIControlStateNormal];
        [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        [b setTitleEdgeInsets:UIEdgeInsetsMake(22, 0, 0, 0)];
        FYIconView *iv = [FYIconView icon:dKinds[i] tint:[UIColor whiteColor] frame:CGRectMake(12, 2, 20, 20)];
        iv.tag = 960 + i;
        [b addSubview:iv];
        b.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35];
        b.layer.cornerRadius = 6;
        b.layer.masksToBounds = YES;
        b.tag = 200 + i;
        [b addTarget:self action:@selector(action:) forControlEvents:UIControlEventTouchUpInside];
        [self.view addSubview:b];
    }
    _diggB = (UIButton *)[self.view viewWithTag:200];
    _favB = (UIButton *)[self.view viewWithTag:201];

    // 上下滑切换、点屏暂停
    UISwipeGestureRecognizer *up = [[[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swipe:)] autorelease];
    up.direction = UISwipeGestureRecognizerDirectionUp; [self.view addGestureRecognizer:up];
    UISwipeGestureRecognizer *down = [[[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swipe:)] autorelease];
    down.direction = UISwipeGestureRecognizerDirectionDown; [self.view addGestureRecognizer:down];
    UITapGestureRecognizer *tap = [[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapScreen:)] autorelease];
    [self.view addGestureRecognizer:tap];

    [self loadFeed:0];
    if (!_progTimer) _progTimer = [NSTimer scheduledTimerWithTimeInterval:2 target:self
                                                  selector:@selector(saveDramaProgress) userInfo:nil repeats:YES];
}

- (void)saveDramaProgress
{
    if (!_player || !_lastVid.length || [_player rate] < 0.01) return;
    Float64 t = CMTimeGetSeconds([_player currentTime]);
    if (t > 0 && t < 7200) {
        [[NSUserDefaults standardUserDefaults] setDouble:t forKey:[@"fy_drama_time_" stringByAppendingString:_lastVid]];
        [[NSUserDefaults standardUserDefaults] setObject:_lastVid forKey:@"fy_drama_last_vid"];
        [[NSUserDefaults standardUserDefaults] setObject:_sid ?: @"" forKey:@"fy_drama_last_sid"];
    }
}

- (void)goBack
{
    if (self.navigationController && self.navigationController.viewControllers.count > 1) {
        [self.navigationController popViewControllerAnimated:NO];
        return;
    }
    if (self.presentingViewController) {
        [self dismissViewControllerAnimated:NO completion:nil];
        return;
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:@"FYGoHomeTab" object:nil];
}

- (void)loadFeed:(NSInteger)offset
{
    if (_loading) return;
    _loading = YES;
    if (!_items.count) [FYLoadingView showInView:self.view text:@"正在加载短剧…"];
    [FYNetwork get:@"/api/drama/feed" params:@{@"offset": [NSNumber numberWithInteger:offset]}
           success:^(id j) {
        _loading = NO;
        [FYLoadingView hideInView:self.view];
        NSDictionary *d = [j isKindOfClass:[NSDictionary class]] ? j : @{};
        NSArray *arr = [d objectForKey:@"items"] ?: @[];
        if (!_items.count) {
            [_items addObjectsFromArray:arr];
            NSString *lastSid = [[NSUserDefaults standardUserDefaults] stringForKey:@"fy_drama_last_sid"];
            NSInteger start = 0;
            if (lastSid.length) {
                for (int i = 0; i < (int)_items.count; i++) {
                    if ([[[_items objectAtIndex:i] objectForKey:@"id"] isEqual:lastSid]) { start = i; break; }
                }
            }
            [self showItem:start];
        } else {
            // 去重追加
            for (NSDictionary *b in arr) {
                BOOL has = NO;
                for (NSDictionary *x in _items) {
                    if ([[x objectForKey:@"id"] isEqual:[b objectForKey:@"id"]]) { has = YES; break; }
                }
                if (!has) [_items addObject:b];
            }
        }
    } failure:^(NSError *e) {
        _loading = NO;
        [FYLoadingView hideInView:self.view];
        _loadL.hidden = NO;
        _loadL.text = @"短剧加载失败，下拉重试";
    }];
}

- (void)showItem:(NSInteger)i
{
    if (i < 0 || i >= (NSInteger)_items.count) return;
    _idx = i;
    _epIdx = -1;
    [_eps release]; _eps = nil;
    NSDictionary *d = [_items objectAtIndex:i];
    _sid = [d objectForKey:@"id"] ?: @"";
    [[NSUserDefaults standardUserDefaults] setObject:_sid forKey:@"fy_drama_last_sid"];
    _titleL.text = [d objectForKey:@"title"] ?: @"";
    _descL.text = [d objectForKey:@"desc"] ?: @"";
    NSMutableArray *meta = [NSMutableArray array];
    NSString *score = [d objectForKey:@"score"] ?: @"";
    if (score.length) [meta addObject:[NSString stringWithFormat:@"%@分", score]];
    id eps = [d objectForKey:@"episodes"];
    if (eps) [meta addObject:[NSString stringWithFormat:@"%@集", eps]];
    _metaL.text = [meta componentsJoinedByString:@" · "];
    NSString *key = [NSString stringWithFormat:@"dy_%@_", _sid];
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    UIColor *dc = [ud boolForKey:[key stringByAppendingString:@"d"]] ? [UIColor colorWithRed:1 green:.35 blue:.3 alpha:1] : [UIColor whiteColor];
    UIColor *fc = [ud boolForKey:[key stringByAppendingString:@"f"]] ? [UIColor colorWithRed:1 green:.8 blue:.3 alpha:1] : [UIColor whiteColor];
    [_diggB setTitleColor:dc forState:UIControlStateNormal];
    [_favB setTitleColor:fc forState:UIControlStateNormal];
    FYIconView *di = (FYIconView *)[_diggB viewWithTag:960];
    if ([di isKindOfClass:[FYIconView class]]) {
        [di setKind:[ud boolForKey:[key stringByAppendingString:@"d"]] ? FYIconHeartFill : FYIconHeart];
        [di setTint:dc];
    }
    FYIconView *fi = (FYIconView *)[_favB viewWithTag:961];
    if ([fi isKindOfClass:[FYIconView class]]) [fi setTint:fc];
    // 预加载下一批
    if (_idx >= (NSInteger)_items.count - 3) [self loadFeed:_items.count];
    [self playVid:[d objectForKey:@"vid"] ?: @""];
}

- (void)playVid:(NSString *)vid
{
    if (!vid.length) return;
    [_pendingVid release]; _pendingVid = [vid copy];
    [_lastVid release]; _lastVid = [vid copy];
    [[NSUserDefaults standardUserDefaults] setObject:vid forKey:@"fy_drama_last_vid"];
    _loadL.hidden = NO;
    _loadL.text = @"加载中…";
    [FYNetwork get:@"/api/drama/ready" params:@{@"vid": vid, @"q": (_quality ?: @"720")} success:^(id j) {
        if (![vid isEqualToString:_pendingVid]) return;
        NSDictionary *d = [j isKindOfClass:[NSDictionary class]] ? j : @{};
        NSString *h264 = [d objectForKey:@"h264"] ?: @"";
        NSString *st = [d objectForKey:@"state"] ?: @"";
        if (h264.length) {
            [_readyTimer invalidate]; _readyTimer = nil;
            _loadL.hidden = YES;
            NSString *u = [h264 hasPrefix:@"http"] ? h264
                          : [NSString stringWithFormat:@"%@%@", [FYNetwork siteURL], h264];
            [self playURL:u];
        } else if ([st isEqualToString:@"error"]) {
            [_readyTimer invalidate]; _readyTimer = nil;
            _loadL.hidden = NO;
            _loadL.text = @"片源不可用";
        } else {
            _loadL.hidden = NO;
            _loadL.text = @"转码中…";
            if (!_readyTimer) _readyTimer = [NSTimer scheduledTimerWithTimeInterval:2.5 target:self
                                                    selector:@selector(retryReady) userInfo:nil repeats:NO];
        }
    } failure:^(NSError *e) {
        if (![vid isEqualToString:_pendingVid]) return;
        _loadL.hidden = NO;
        _loadL.text = @"重试中…";
        if (!_readyTimer) _readyTimer = [NSTimer scheduledTimerWithTimeInterval:2.5 target:self
                                                selector:@selector(retryReady) userInfo:nil repeats:NO];
    }];
    // 播放当前集时后台预热下一集，避免上滑/选集再等转码
    [self performSelector:@selector(prefetchNext) withObject:nil afterDelay:1.0];
}
- (void)prefetchNext
{
    NSString *next = @"";
    if (_epIdx >= 0 && _epIdx + 1 < (NSInteger)_eps.count) {
        next = [[_eps objectAtIndex:_epIdx + 1] objectForKey:@"vid"] ?: @"";
    } else if (_idx >= 0 && _idx + 1 < (NSInteger)_items.count) {
        next = [[_items objectAtIndex:_idx + 1] objectForKey:@"vid"] ?: @"";
    }
    if (!next.length || [next isEqualToString:_pendingVid]) return;
    [FYNetwork get:@"/api/drama/ready" params:@{@"vid": next, @"q": (_quality ?: @"720")}
           success:^(id j) {} failure:^(NSError *e) {}];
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
    NSInteger k = b.tag - 200;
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
        NSString *u = [NSString stringWithFormat:@"%@/drama/%@", [FYNetwork siteURL], _sid];
        FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"分享短剧" message:u
                                        delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
        [a show]; [a release];
    } else if (k == 3) {
        [self openEpisodes];
    } else if (k == 4) {
        // 加入书架：把当前短剧条目保存到离线书架
        NSDictionary *d = _idx >= 0 && _idx < (NSInteger)_items.count ? [_items objectAtIndex:_idx] : nil;
        if (d) {
            [FYOfflineStore addFavorite:[d objectForKey:@"id"] ?: @""
                               info:@{@"name": [d objectForKey:@"title"] ?: @"短剧",
                                      @"cover": [d objectForKey:@"cover"] ?: @"",
                                      @"author": @"",
                                      @"finish": @"1",
                                      @"type": @"drama"}];
            FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"已加入书架"
                message:@"可在「书架」中查看" delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
            [a show]; [a release];
        }
    } else if (k == 5) {
        [self openPlayerMore];
    }
}

- (void)openPlayerMore
{
    NSArray *ts = [NSArray arrayWithObjects:
                   [NSString stringWithFormat:@"清晰度（当前 %@P）", _quality ?: @"720"],
                   [NSString stringWithFormat:@"播放倍速（当前 %.2fx）", _rate],
                   [NSString stringWithFormat:@"弹幕（%@）", _danmakuOn ? @"开" : @"关"],
                   @"剧集选集", nil];
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"播放设置" delegate:self
        cancelButtonTitle:@"取消" destructiveButtonTitle:nil otherButtonTitles:nil];
    for (NSString *t in ts) [s addButtonWithTitle:t];
    s.tag = 10; [s showInView:self.view]; [s release];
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
                                          otherButtonTitles:@"剧集详情 ›", nil];
        for (NSString *t in titles) [s addButtonWithTitle:t];
        s.tag = 1;
        [s showInView:self.view];
        [s release];
    } failure:^(NSError *e) { }];
}
- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)b
{
    // FYActionSheet: otherButton 从 0 开始，cancel 在最后
    if (s.tag == 10) {
        if (b == 0) {
            FYActionSheet *q = [[FYActionSheet alloc] initWithTitle:@"选择清晰度" delegate:self
                cancelButtonTitle:@"取消" destructiveButtonTitle:nil
                otherButtonTitles:@"480P 省流", @"720P 高清", @"1080P 超清", nil];
            q.tag = 11; [q showInView:self.view]; [q release];
        } else if (b == 1) {
            FYActionSheet *r = [[FYActionSheet alloc] initWithTitle:@"播放倍速" delegate:self
                cancelButtonTitle:@"取消" destructiveButtonTitle:nil
                otherButtonTitles:@"0.75x", @"1.0x", @"1.25x", @"1.5x", @"2.0x", nil];
            r.tag = 12; [r showInView:self.view]; [r release];
        } else if (b == 2) {
            _danmakuOn = !_danmakuOn;
            [[NSUserDefaults standardUserDefaults] setBool:_danmakuOn forKey:@"fy_drama_danmaku"];
            [FYToast showInView:self.view text:(_danmakuOn ? @"弹幕已开启" : @"弹幕已关闭")];
        } else if (b == 3) {
            [self openEpisodes];
        }
        return;
    }
    if (s.tag == 11 && b < 3) {
        NSArray *qs = [NSArray arrayWithObjects:@"480", @"720", @"1080", nil];
        [_quality release]; _quality = [[qs objectAtIndex:b] copy];
        [FYToast showInView:self.view text:[NSString stringWithFormat:@"已切换 %@P", _quality]];
        if (_lastVid.length) [self playVid:_lastVid];
        return;
    }
    if (s.tag == 12 && b < 5) {
        NSArray *rs = [NSArray arrayWithObjects:[NSNumber numberWithFloat:.75], [NSNumber numberWithFloat:1.0],
                       [NSNumber numberWithFloat:1.25], [NSNumber numberWithFloat:1.5], [NSNumber numberWithFloat:2.0], nil];
        _rate = [[rs objectAtIndex:b] floatValue];
        _player.rate = _rate;
        [FYToast showInView:self.view text:[NSString stringWithFormat:@"倍速 %.2fx", _rate]];
        return;
    }
    if (s.tag == 1 && b == 0) {
        NSDictionary *d = (_idx >= 0 && _idx < (NSInteger)_items.count) ? [_items objectAtIndex:_idx] : nil;
        FYSeriesDetailVC *vc = [[FYSeriesDetailVC alloc] initWithSeriesId:_sid
                                                                   title:[d objectForKey:@"title"] ?: @""
                                                                   cover:[d objectForKey:@"cover"] ?: @""
                                                                episodes:_eps ?: [NSArray array]
                                                                 current:MAX(0, _epIdx)];
        [self.navigationController pushViewController:vc animated:NO];
        [vc release];
        return;
    }
    if (s.tag == 1 && b > 0 && b - 1 < (NSInteger)_eps.count) {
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
    [_sid release]; [_quality release];
    [super dealloc];
}
- (void)onSeriesEpisode:(NSNotification *)n
{
    NSInteger i = [[[n userInfo] objectForKey:@"index"] integerValue];
    if (i >= 0 && i < (NSInteger)_eps.count) _pendingEpIdx = i;
}
- (void)viewWillAppear:(BOOL)a
{
    [super viewWillAppear:a];
    if (_pendingEpIdx >= 0 && _pendingEpIdx < (NSInteger)_eps.count) {
        _epIdx = _pendingEpIdx; _pendingEpIdx = -1;
        [self playVid:[[_eps objectAtIndex:_epIdx] objectForKey:@"vid"] ?: @""];
    }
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
