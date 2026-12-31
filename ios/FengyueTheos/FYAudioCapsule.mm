#import "FYAudioCapsule.h"
#import "FYAudioManager.h"
#import "FYNetwork.h"
#import "FYOfflineStore.h"
#import "FYAudioPlayerVC.h"
#import "FYTheme.h"
#import "FYIconView.h"
#import <QuartzCore/QuartzCore.h>

static UIViewController *FYTopVC(UIViewController *vc)
{
    if (!vc) return nil;
    if (vc.presentedViewController) return FYTopVC(vc.presentedViewController);
    if ([vc isKindOfClass:[UINavigationController class]]) {
        UINavigationController *nc = (UINavigationController *)vc;
        if (nc.topViewController) return FYTopVC(nc.topViewController);
    }
    if ([NSStringFromClass([vc class]) isEqualToString:@"FYShellVC"]) {
        NSArray *vcs = [vc valueForKey:@"_vcs"];
        NSInteger sel = [[vc valueForKey:@"_sel"] integerValue];
        if (sel >= 0 && sel < (NSInteger)vcs.count) return FYTopVC([vcs objectAtIndex:sel]);
    }
    NSArray *children = vc.childViewControllers;
    if (children.count) return FYTopVC([children objectAtIndex:0]);
    return vc;
}

@interface FYAudioCapsule ()
{
    UIImageView *_cover;
    UILabel *_title, *_sub;
    UIButton *_playB;
    BOOL _readerChrome;
    NSString *_coverURL;
}
- (void)refresh;
@end

@implementation FYAudioCapsule

+ (void)installInWindow:(UIWindow *)window
{
    static FYAudioCapsule *cap = nil;
    if (!cap) {
        cap = [[FYAudioCapsule alloc] initWithFrame:CGRectMake(12, window.bounds.size.height - 108,
                                                              window.bounds.size.width - 24, 48)];
        cap.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
        [window addSubview:cap];
    }
}

- (id)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [FYTheme surface];
        self.layer.cornerRadius = 10;
        self.layer.borderWidth = 1;
        self.layer.borderColor = [[FYTheme cardBorder] CGColor];
        self.layer.shadowColor = [[UIColor blackColor] CGColor];
        self.layer.shadowOpacity = 0.12;
        self.layer.shadowRadius = 4;
        self.layer.shadowOffset = CGSizeMake(0, 1);
        self.hidden = YES;

        _cover = [[UIImageView alloc] initWithFrame:CGRectMake(6, 4, 34, 40)];
        _cover.layer.cornerRadius = 4;
        _cover.clipsToBounds = YES;
        [self addSubview:_cover];

        _title = [[UILabel alloc] initWithFrame:CGRectMake(48, 5, 160, 18)];
        _title.font = [FYTheme fontSub];
        _title.textColor = [FYTheme ink];
        _title.backgroundColor = [UIColor clearColor];
        _title.lineBreakMode = NSLineBreakByTruncatingTail;
        [self addSubview:_title];

        _sub = [[UILabel alloc] initWithFrame:CGRectMake(48, 24, 160, 16)];
        _sub.font = [FYTheme fontCaption];
        _sub.textColor = [FYTheme inkSub];
        _sub.backgroundColor = [UIColor clearColor];
        _sub.lineBreakMode = NSLineBreakByTruncatingTail;
        [self addSubview:_sub];

        _playB = [UIButton buttonWithType:UIButtonTypeCustom];
        _playB.frame = CGRectZero;
        _playB.backgroundColor = [FYTheme accent];
        _playB.layer.cornerRadius = 15;
        [_playB addTarget:self action:@selector(togglePlay) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_playB];

        UIButton *closeB = [UIButton buttonWithType:UIButtonTypeCustom];
        closeB.frame = CGRectZero;
        [closeB setTitle:@"×" forState:UIControlStateNormal];
        [closeB setTitleColor:[FYTheme inkSub] forState:UIControlStateNormal];
        closeB.titleLabel.font = [UIFont systemFontOfSize:20];
        [closeB addTarget:self action:@selector(closeCapsule) forControlEvents:UIControlEventTouchUpInside];
        closeB.tag = 2;
        [self addSubview:closeB];

        UIButton *openB = [UIButton buttonWithType:UIButtonTypeCustom];
        openB.backgroundColor = [UIColor clearColor];
        [openB addTarget:self action:@selector(openPlayer) forControlEvents:UIControlEventTouchUpInside];
        openB.tag = 3;
        [self addSubview:openB];

        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh)
                                                     name:FYAudioStateChanged object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onReaderChrome:)
                                                     name:@"FYReaderChromeChanged" object:nil];
    }
    return self;
}
- (void)layoutSubviews
{
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    _title.frame = CGRectMake(48, 5, w - 114, 18);
    _sub.frame = CGRectMake(48, 24, w - 114, 16);
    _playB.frame = CGRectMake(w - 62, 9, 30, 30);
    UIButton *closeB = (UIButton *)[self viewWithTag:2];
    closeB.frame = CGRectMake(w - 30, 6, 28, 36);
    UIButton *openB = (UIButton *)[self viewWithTag:3];
    openB.frame = CGRectMake(0, 0, w - 62, 48);
}
- (void)onReaderChrome:(NSNotification *)n
{
    _readerChrome = [[n object] boolValue];
    [self refresh];
}
- (void)refresh
{
    FYAudioManager *m = [FYAudioManager shared];
    UIViewController *top = FYTopVC([UIApplication sharedApplication].keyWindow.rootViewController);
    NSString *cn = NSStringFromClass([top class]);
    BOOL onAudio = [cn isEqualToString:@"FYAudioPlayerVC"];
    BOOL onReader = [cn isEqualToString:@"FYReaderVC"] || [cn isEqualToString:@"FYComicReaderVC"];
    BOOL show = (m.bid.length > 0) && !onAudio && (!onReader || _readerChrome);
    self.hidden = !show;
    if (!show) return;
    _title.text = m.bookName.length ? m.bookName : @"听书";
    _sub.text = m.chapterTitle.length ? m.chapterTitle : m.status;
    // 真实封面：记住的封面/收藏封面，缺失时保持占位图并等详情回填
    NSString *cu = [FYOfflineStore coverOfBook:m.bid];
    if (![cu isKindOfClass:[NSString class]]) cu = nil;
    if (![cu isEqualToString:_coverURL]) {
        [_coverURL release];
        _coverURL = [cu copy];
        [FYNetwork loadCoverInto:_cover url:cu placeholderName:_title.text index:0 size:CGSizeMake(68, 80)];
    }
    NSString *pt = m.active ? @"暂停" : @"播放";
    [_playB setTitle:pt forState:UIControlStateNormal];
    [_playB.titleLabel setFont:[UIFont systemFontOfSize:12]];
    // 阅读页菜单显示时胶囊上移，不压底栏；其余页面在 dock 上方
    BOOL pad = UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad;
    CGFloat bottom = onReader ? 102 : 108;
    CGRect f = self.frame;
    f.origin.x = pad ? 100 : 12;
    f.size.width = self.superview.bounds.size.width - (pad ? 112 : 24);
    f.origin.y = self.superview.bounds.size.height - bottom - f.size.height;
    self.frame = f;
}
- (void)togglePlay { [[FYAudioManager shared] togglePlay]; }
- (void)closeCapsule
{
    [[FYAudioManager shared] stop];
    self.hidden = YES;
}
- (void)openPlayer
{
    UIViewController *top = FYTopVC([UIApplication sharedApplication].keyWindow.rootViewController);
    UINavigationController *nc = nil;
    if ([top isKindOfClass:[UINavigationController class]]) nc = (UINavigationController *)top;
    else nc = top.navigationController;
    if (!nc) return;
    FYAudioManager *m = [FYAudioManager shared];
    FYAudioPlayerVC *vc = [[FYAudioPlayerVC alloc] initWithBookId:m.bid chapter:m.iid tone:m.tone];
    self.hidden = YES;
    [nc pushViewController:vc animated:YES];
    [vc release];
}
- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_cover release]; [_title release]; [_sub release]; [_coverURL release];
    [super dealloc];
}
@end
