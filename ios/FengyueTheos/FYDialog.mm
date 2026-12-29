#import "FYDialog.h"
#import <QuartzCore/QuartzCore.h>
#include <math.h>
#import "FYTheme.h"

// fqapp 风格：白底圆角卡片、#EF5038 主色、细分割线、半透明遮罩

static void FYDialogButtonStyle(UIButton *b, BOOL primary, BOOL destructive)
{
    b.layer.cornerRadius = 10;
    b.layer.masksToBounds = YES;
    b.layer.borderWidth = 1;
    if (primary) {
        b.backgroundColor = [FYTheme accent];
        b.layer.borderColor = [[FYTheme accent] CGColor];
        [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    } else if (destructive) {
        b.backgroundColor = [FYTheme surface];
        b.layer.borderColor = [[FYTheme accent] CGColor];
        [b setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
    } else {
        b.backgroundColor = [FYTheme canvas];
        b.layer.borderColor = [[FYTheme line] CGColor];
        [b setTitleColor:[FYTheme ink] forState:UIControlStateNormal];
    }
    b.titleLabel.font = [FYTheme fontBody];
    b.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    b.titleLabel.adjustsFontSizeToFitWidth = YES;
    b.titleLabel.minimumFontSize = 10;
    b.titleEdgeInsets = UIEdgeInsetsMake(0, 6, 0, 6);
}

#pragma mark - FYActionSheet

@implementation FYActionSheet

- (id)initWithTitle:(NSString *)title
           delegate:(id)delegate
  cancelButtonTitle:(NSString *)cancelButtonTitle
 destructiveButtonTitle:(NSString *)destructiveButtonTitle
  otherButtonTitles:(NSString *)otherButtonTitles, ...
{
    self = [super initWithFrame:CGRectZero];
    if (self) {
        _delegate = delegate;
        _titles = [[NSMutableArray alloc] init];
        _cancelIndex = -1;
        _destructiveIndex = -1;
        if (destructiveButtonTitle.length) {
            [_titles addObject:destructiveButtonTitle];
            _destructiveIndex = 0;
        }
        va_list args;
        va_start(args, otherButtonTitles);
        NSString *t = otherButtonTitles;
        while (t) {
            [_titles addObject:t];
            t = va_arg(args, NSString *);
        }
        va_end(args);
        if (cancelButtonTitle.length) {
            _cancelIndex = (NSInteger)_titles.count;
            [_titles addObject:cancelButtonTitle];
        }
        _panel = [[UIView alloc] initWithFrame:CGRectZero];
        _panel.backgroundColor = [FYTheme surface];
        _panel.layer.cornerRadius = 16;
        _panel.layer.masksToBounds = YES;
        [self addSubview:_panel];
        if (title.length) {
            UILabel *tl = [[[UILabel alloc] initWithFrame:CGRectZero] autorelease];
            tl.text = title;
            tl.font = [FYTheme fontSub];
            tl.textColor = [FYTheme inkSub];
            tl.textAlignment = NSTextAlignmentCenter;
            tl.numberOfLines = 2;
            tl.backgroundColor = [UIColor clearColor];
            tl.tag = 900;
            [_panel addSubview:tl];
        }
    }
    return self;
}

- (NSInteger)addButtonWithTitle:(NSString *)title
{
    if (!title.length) return -1;
    // 若已有 cancel，插到 cancel 前面，保持 cancel 永远在最后
    NSInteger idx = _cancelIndex >= 0 ? _cancelIndex : (NSInteger)_titles.count;
    [_titles insertObject:title atIndex:(NSUInteger)idx];
    if (_cancelIndex >= 0) _cancelIndex++;
    if (_destructiveIndex >= 0 && idx <= _destructiveIndex) _destructiveIndex++;
    return idx;
}

- (NSInteger)numberOfButtons { return (NSInteger)_titles.count; }

- (void)layoutPanel
{
    CGFloat vw = self.bounds.size.width, vh = self.bounds.size.height;
    CGFloat pw = MIN(320, vw - 32);
    CGFloat px = (vw - pw) / 2;
    CGFloat y = 0;
    UILabel *tl = (UILabel *)[_panel viewWithTag:900];
    if (tl) {
        tl.frame = CGRectMake(12, 10, pw - 24, 36);
        y = 50;
    }
    // 按钮列表放进可滚动容器并限制面板高度，避免模型名过长/选项过多时溢出屏幕无法滚动
    UIScrollView *scroll = (UIScrollView *)[_panel viewWithTag:888];
    if (!scroll) {
        scroll = [[[UIScrollView alloc] initWithFrame:CGRectZero] autorelease];
        scroll.tag = 888;
        [_panel addSubview:scroll];
        for (int i = 0; i < (int)_titles.count; i++) {
            UIButton *b = (UIButton *)[_panel viewWithTag:100 + i];
            if (b) [scroll addSubview:b];
        }
    }
    CGFloat listH = (CGFloat)_titles.count * 50 + 4;
    CGFloat maxH = MAX(120, vh - 40);
    CGFloat sh = MIN(listH, maxH - y - 4);
    scroll.frame = CGRectMake(0, y, pw, sh);
    scroll.contentSize = CGSizeMake(pw, listH);
    scroll.showsVerticalScrollIndicator = YES;
    scroll.bounces = YES;
    for (int i = 0; i < (int)_titles.count; i++) {
        UIButton *b = (UIButton *)[scroll viewWithTag:100 + i];
        if (b) b.frame = CGRectMake(12, i * 50, pw - 24, 44);
    }
    CGFloat ph = y + sh + 4;
    _panel.frame = CGRectMake(px, MAX(12, vh - ph - 12), pw, ph);
}

- (void)buttonTapped:(UIButton *)b
{
    NSInteger idx = b.tag - 100;
    id del = _delegate;
    [self retain];
    [self dismiss];
    if (del && [del respondsToSelector:@selector(actionSheet:clickedButtonAtIndex:)]) {
        [del actionSheet:(UIActionSheet *)self clickedButtonAtIndex:idx];
    }
    [self release];
}

- (void)showInView:(UIView *)view
{
    if (!view) return;
    self.frame = view.bounds;
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.backgroundColor = [UIColor colorWithWhite:0 alpha:.45];
    [self addSubview:_panel];
    UIScrollView *scroll = [[[UIScrollView alloc] initWithFrame:CGRectZero] autorelease];
    scroll.tag = 888;
    [_panel addSubview:scroll];

    for (int i = 0; i < (int)_titles.count; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.tag = 100 + i;
        [b setTitle:[_titles objectAtIndex:i] forState:UIControlStateNormal];
        BOOL primary = (_cancelIndex == i);
        BOOL destructive = (_destructiveIndex == i);
        FYDialogButtonStyle(b, primary, destructive);
        [b addTarget:self action:@selector(buttonTapped:) forControlEvents:UIControlEventTouchUpInside];
        [scroll addSubview:b];
    }
    [self layoutPanel];
    [view addSubview:self];
}

- (void)dismiss
{
    [self removeFromSuperview];
}

- (void)dealloc
{
    [_titles release];
    [_panel release];
    [super dealloc];
}
@end

#pragma mark - FYAlertView

@implementation FYAlertView
@synthesize message = _message;
@synthesize alertViewStyle = _alertViewStyle;

- (id)initWithTitle:(NSString *)title
            message:(NSString *)message
           delegate:(id)delegate
  cancelButtonTitle:(NSString *)cancelButtonTitle
  otherButtonTitles:(NSString *)otherButtonTitles, ...
{
    self = [super initWithFrame:CGRectZero];
    if (self) {
        _delegate = delegate;
        _message = [message copy];
        _alertViewStyle = 0;
        _titles = [[NSMutableArray alloc] init];
        _textFields = [[NSMutableArray alloc] init];
        if (cancelButtonTitle.length) [_titles addObject:cancelButtonTitle];
        va_list args;
        va_start(args, otherButtonTitles);
        NSString *t = otherButtonTitles;
        while (t) {
            [_titles addObject:t];
            t = va_arg(args, NSString *);
        }
        va_end(args);
        _panel = [[UIView alloc] initWithFrame:CGRectZero];
        _panel.backgroundColor = [FYTheme surface];
        _panel.layer.cornerRadius = 16;
        _panel.layer.masksToBounds = YES;
        [self addSubview:_panel];
        CGFloat pw = MIN(280, [UIScreen mainScreen].bounds.size.width - 48);
        CGFloat y = 16;
        if (title.length) {
            UILabel *tl = [[[UILabel alloc] initWithFrame:CGRectMake(16, y, pw - 32, 24)] autorelease];
            tl.text = title;
            tl.font = [UIFont boldSystemFontOfSize:17];
            tl.textColor = [FYTheme ink];
            tl.textAlignment = NSTextAlignmentCenter;
            tl.backgroundColor = [UIColor clearColor];
            [_panel addSubview:tl];
            y += 30;
        }
        if (message.length) {
            CGFloat mh = [message sizeWithFont:[FYTheme fontBody]
                             constrainedToSize:CGSizeMake(pw - 32, 10000)
                                 lineBreakMode:NSLineBreakByWordWrapping].height + 8;
            CGFloat visH = MIN(mh + 16, 240);
            UIScrollView *msgScroll = [[[UIScrollView alloc] initWithFrame:CGRectMake(0, y, pw, visH)] autorelease];
            msgScroll.showsVerticalScrollIndicator = YES;
            msgScroll.showsHorizontalScrollIndicator = NO;
            msgScroll.bounces = YES;
            msgScroll.scrollEnabled = YES;
            msgScroll.tag = 998;
            [_panel addSubview:msgScroll];
            // 子视图坐标相对滚动容器，必须从 0/8 起排；原先误用了父视图 y，导致正文被挤到可视区外
            UILabel *ml = [[[UILabel alloc] initWithFrame:CGRectMake(16, 8, pw - 32, mh)] autorelease];
            ml.text = message;
            ml.font = [FYTheme fontBody];
            ml.textColor = [FYTheme inkSub];
            ml.textAlignment = title.length ? NSTextAlignmentCenter : NSTextAlignmentLeft;
            ml.numberOfLines = 0;
            ml.backgroundColor = [UIColor clearColor];
            ml.tag = 999;
            [msgScroll addSubview:ml];
            msgScroll.contentSize = CGSizeMake(pw, mh + 16);
            y += visH + 10;
        }
        _panel.tag = 500 + (NSInteger)y; // 记录内容高度，show 时布局按钮/输入框
    }
    return self;
}

- (void)setMessage:(NSString *)m
{
    [_message release];
    _message = [m copy];
    UILabel *ml = (UILabel *)[_panel viewWithTag:999];
    if (ml) {
        ml.text = _message;
        CGFloat mh = [_message sizeWithFont:[FYTheme fontBody]
                          constrainedToSize:CGSizeMake(_panel.bounds.size.width - 32, 220)
                              lineBreakMode:NSLineBreakByWordWrapping].height + 8;
        CGRect f = ml.frame;
        f.size.height = mh;
        ml.frame = f;
        UIScrollView *ms = (UIScrollView *)[_panel viewWithTag:998];
        if (ms) {
            ms.contentSize = CGSizeMake(ms.bounds.size.width, mh + 16);
            CGRect mf = ms.frame;
            mf.size.height = MIN(mh + 16, 240);
            ms.frame = mf;
        }
    }
}

- (void)dismissWithClickedButtonIndex:(NSInteger)buttonIndex animated:(BOOL)animated
{
    [self dismiss];
}

- (UITextField *)textFieldAtIndex:(NSInteger)index
{
    if (index < 0 || index >= (NSInteger)_textFields.count) return nil;
    return [_textFields objectAtIndex:(NSUInteger)index];
}

- (void)buttonTapped:(UIButton *)b
{
    NSInteger idx = b.tag - 100;
    id del = _delegate;
    [self retain];
    [self dismiss];
    if (del && [del respondsToSelector:@selector(alertView:clickedButtonAtIndex:)]) {
        [del alertView:(UIAlertView *)self clickedButtonAtIndex:idx];
    }
    [self release];
}

- (void)show
{
    UIWindow *win = [UIApplication sharedApplication].keyWindow ?: [[[UIApplication sharedApplication] windows] objectAtIndex:0];
    if (!win) return;
    self.frame = win.bounds;
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.backgroundColor = [UIColor colorWithWhite:0 alpha:.45];
    [win addSubview:self];

    CGFloat vw = win.bounds.size.width, vh = win.bounds.size.height;
    CGFloat pw = MIN(280, vw - 48);
    CGFloat px = (vw - pw) / 2;
    CGFloat y = 16;
    // 内容区已在 init 布局，读取按钮起始 y
    y = (CGFloat)(_panel.tag - 500);

    NSInteger tfCount = (_alertViewStyle == 2) ? 2 : (_alertViewStyle == 1 ? 1 : 0);
    for (int i = 0; i < tfCount; i++) {
        UITextField *tf = [[[UITextField alloc] initWithFrame:CGRectMake(16, y, pw - 32, 34)] autorelease];
        tf.borderStyle = UITextBorderStyleRoundedRect;
        tf.backgroundColor = [FYTheme canvas];
        tf.font = [FYTheme fontBody];
        tf.textColor = [FYTheme ink];
        tf.placeholder = (tfCount == 2) ? (i == 0 ? @"用户名" : @"密码") : @"请输入";
        tf.secureTextEntry = (tfCount == 2 && i == 1);
        tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
        tf.tag = 200 + i;
        [_panel addSubview:tf];
        [_textFields addObject:tf];
        y += 40;
    }

    NSInteger n = (NSInteger)_titles.count;
    CGFloat bh = 42;
    if (n == 2 && !tfCount) {
        // 两按钮横排：取消在左，主操作在右
        CGFloat bw = (pw - 36) / 2;
        for (int i = 0; i < 2; i++) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
            b.tag = 100 + i;
            b.frame = CGRectMake(12 + i * (bw + 12), y, bw, bh);
            [b setTitle:[_titles objectAtIndex:i] forState:UIControlStateNormal];
            FYDialogButtonStyle(b, i == 1, NO);
            [b addTarget:self action:@selector(buttonTapped:) forControlEvents:UIControlEventTouchUpInside];
            [_panel addSubview:b];
        }
        y += bh + 12;
    } else {
        for (int i = 0; i < n; i++) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
            b.tag = 100 + i;
            b.frame = CGRectMake(12, y, pw - 24, bh);
            [b setTitle:[_titles objectAtIndex:i] forState:UIControlStateNormal];
            FYDialogButtonStyle(b, i == n - 1, NO);
            [b addTarget:self action:@selector(buttonTapped:) forControlEvents:UIControlEventTouchUpInside];
            [_panel addSubview:b];
            y += bh + 8;
        }
        y += 4;
    }
    _panelY = (vh - y) / 2;
    _panel.frame = CGRectMake(px, _panelY, pw, y);
    if (_textFields.count) {
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardChanged:)
                                                     name:UIKeyboardWillShowNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardChanged:)
                                                     name:UIKeyboardWillHideNotification object:nil];
    }
}
- (void)keyboardChanged:(NSNotification *)n
{
    CGFloat kbH = 0;
    if ([n.name isEqualToString:UIKeyboardWillShowNotification]) {
        NSValue *v = [[n userInfo] objectForKey:UIKeyboardFrameEndUserInfoKey];
        if (v) kbH = [v CGRectValue].size.height;
    }
    CGRect f = _panel.frame;
    CGFloat maxY = self.bounds.size.height - kbH - f.size.height - 8;
    f.origin.y = MAX(8, MIN(_panelY, maxY));
    [UIView beginAnimations:nil context:nil];
    [UIView setAnimationDuration:0.2];
    _panel.frame = f;
    [UIView commitAnimations];
}

- (void)dismiss
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self removeFromSuperview];
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_message release];
    [_titles release];
    [_textFields release];
    [_panel release];
    [super dealloc];
}
@end

#pragma mark - FYLoadingView

@implementation FYLoadingView

- (id)initWithFrame:(CGRect)r
{
    self = [super initWithFrame:r];
    if (self) {
        self.backgroundColor = [UIColor colorWithWhite:0 alpha:.28];
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        CGFloat pw = MIN(220, r.size.width - 48);
        UIView *card = [[[UIView alloc] initWithFrame:CGRectMake((r.size.width - pw) / 2, (r.size.height - 86) / 2, pw, 86)] autorelease];
        card.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin |
                                UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
        card.backgroundColor = [FYTheme surface];
        card.layer.cornerRadius = 12;
        card.layer.masksToBounds = YES;
        [self addSubview:card];

        _label = [[UILabel alloc] initWithFrame:CGRectMake(12, 16, pw - 24, 22)];
        _label.text = @"加载中…";
        _label.font = [FYTheme fontBody];
        _label.textColor = [FYTheme ink];
        _label.textAlignment = NSTextAlignmentCenter;
        _label.backgroundColor = [UIColor clearColor];
        [card addSubview:_label];

        _track = [[UIView alloc] initWithFrame:CGRectMake(18, 54, pw - 36, 6)];
        _track.backgroundColor = [FYTheme line];
        _track.layer.cornerRadius = 3;
        _track.layer.masksToBounds = YES;
        [card addSubview:_track];

        _fill = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 40, 6)];
        _fill.backgroundColor = [FYTheme accent];
        _fill.layer.cornerRadius = 3;
        [_track addSubview:_fill];

        _progress = -1;
        _phase = 0;
        if ([FYTheme animationsEnabled]) {
            _timer = [[NSTimer scheduledTimerWithTimeInterval:0.05 target:self selector:@selector(tick)
                                                     userInfo:nil repeats:YES] retain];
        }
        [self tick];
    }
    return self;
}

- (void)tick
{
    CGFloat tw = _track.bounds.size.width;
    if (tw <= 0) return;
    if (_progress >= 0) {
        _fill.frame = CGRectMake(0, 0, tw * MAX(0.02, MIN(1.0, _progress)), 6);
    } else if (_timer) {
        _phase += 0.035;
        CGFloat fw = tw * 0.38;
        CGFloat x = (tw - fw) * (0.5 - 0.5 * cos(_phase * 3.0));
        _fill.frame = CGRectMake(x, 0, fw, 6);
    } else {
        _fill.frame = CGRectMake(0, 0, tw * 0.4, 6);
    }
}

- (void)setText:(NSString *)text { _label.text = text; }
- (void)setProgress:(CGFloat)p { _progress = p; [self tick]; }

+ (FYLoadingView *)showInView:(UIView *)view text:(NSString *)text
{
    if (!view) return nil;
    FYLoadingView *v = (FYLoadingView *)[view viewWithTag:8891];
    if (!v) {
        v = [[[FYLoadingView alloc] initWithFrame:view.bounds] autorelease];
        v.tag = 8891;
        [view addSubview:v];
    }
    [v setText:text];
    [view bringSubviewToFront:v];
    return v;
}

+ (void)hideInView:(UIView *)view
{
    UIView *v = [view viewWithTag:8891];
    if ([v isKindOfClass:[FYLoadingView class]]) [v removeFromSuperview];
}

- (void)dealloc
{
    [_timer invalidate]; [_timer release];
    [_label release]; [_track release]; [_fill release];
    [super dealloc];
}
@end

#pragma mark - FYToast

@implementation FYToast

+ (void)showInView:(UIView *)view text:(NSString *)text
{
    [self showInView:view text:text duration:1.8];
}

+ (void)showInView:(UIView *)view text:(NSString *)text duration:(NSTimeInterval)duration
{
    if (!view || !text.length) return;
    UIView *old = [view viewWithTag:8892];
    if (old) [old removeFromSuperview];
    CGFloat vw = view.bounds.size.width;
    CGFloat maxW = MIN(280, vw - 48);
    CGFloat th = [text sizeWithFont:[UIFont systemFontOfSize:13]
                  constrainedToSize:CGSizeMake(maxW - 28, 80)
                      lineBreakMode:NSLineBreakByWordWrapping].height + 16;
    FYToast *t = [[[FYToast alloc] initWithFrame:CGRectMake((vw - maxW) / 2,
                                                          view.bounds.size.height - 108 - th,
                                                          maxW, th)] autorelease];
    t.tag = 8892;
    t.autoresizingMask = UIViewAutoresizingFlexibleTopMargin |
                         UIViewAutoresizingFlexibleLeftMargin |
                         UIViewAutoresizingFlexibleRightMargin;
    t.backgroundColor = [UIColor colorWithWhite:0.12 alpha:0.88];
    t.layer.cornerRadius = 10;
    t.userInteractionEnabled = NO;
    UILabel *l = [[[UILabel alloc] initWithFrame:CGRectMake(14, 8, maxW - 28, th - 16)] autorelease];
    l.text = text;
    l.font = [UIFont systemFontOfSize:13];
    l.textColor = [UIColor whiteColor];
    l.numberOfLines = 0;
    l.textAlignment = NSTextAlignmentCenter;
    l.backgroundColor = [UIColor clearColor];
    [t addSubview:l];
    [view addSubview:t];
    [view bringSubviewToFront:t];
    t->_timer = [[NSTimer scheduledTimerWithTimeInterval:duration target:t
                                              selector:@selector(expire) userInfo:nil repeats:NO] retain];
}

- (void)expire
{
    [_timer invalidate]; [_timer release]; _timer = nil;
    [self removeFromSuperview];
}

- (void)dealloc
{
    [_timer invalidate]; [_timer release];
    [super dealloc];
}
@end

#pragma mark - FYInlineProgress

@implementation FYInlineProgress

- (id)initWithFrame:(CGRect)r
{
    self = [super initWithFrame:r];
    if (self) {
        self.backgroundColor = [FYTheme line];
        self.userInteractionEnabled = NO;
        _fill = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 0, r.size.height)];
        _fill.backgroundColor = [FYTheme accent];
        [self addSubview:_fill];
        _progress = -1;
        if ([FYTheme animationsEnabled]) {
            _timer = [[NSTimer scheduledTimerWithTimeInterval:0.08 target:self
                                               selector:@selector(tick) userInfo:nil repeats:YES] retain];
        }
    }
    return self;
}

- (void)setHidden:(BOOL)h
{
    [super setHidden:h];
    if (h) {
        [_timer invalidate]; [_timer release]; _timer = nil;
    } else if (!_timer && [FYTheme animationsEnabled]) {
        _timer = [[NSTimer scheduledTimerWithTimeInterval:0.08 target:self
                                           selector:@selector(tick) userInfo:nil repeats:YES] retain];
    }
}

- (void)tick
{
    CGFloat w = self.bounds.size.width;
    if (w <= 0) return;
    if (_progress >= 0) {
        _fill.frame = CGRectMake(0, 0, w * MAX(0.02, MIN(1.0, _progress)), self.bounds.size.height);
    } else {
        _phase += 0.08;
        CGFloat fw = w * 0.3;
        CGFloat x = (w - fw) * (0.5 - 0.5 * cos(_phase * 2.5));
        _fill.frame = CGRectMake(x, 0, fw, self.bounds.size.height);
    }
}

- (void)setProgress:(CGFloat)p { _progress = p; [self tick]; }

- (void)dealloc
{
    [_timer invalidate]; [_timer release]; [_fill release];
    [super dealloc];
}
@end
