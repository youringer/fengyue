#import "FYDialog.h"
#import <QuartzCore/QuartzCore.h>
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
            UIButton *b = [_panel viewWithTag:100 + i];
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
            UIScrollView *msgScroll = [[[UIScrollView alloc] initWithFrame:CGRectMake(0, y, pw, 0)] autorelease];
            msgScroll.showsVerticalScrollIndicator = YES;
            msgScroll.showsHorizontalScrollIndicator = NO;
            msgScroll.bounces = YES;
            msgScroll.scrollEnabled = YES;
            msgScroll.tag = 998;
            [_panel addSubview:msgScroll];
            CGFloat mh = [message sizeWithFont:[FYTheme fontBody]
                             constrainedToSize:CGSizeMake(pw - 32, 10000)
                                 lineBreakMode:NSLineBreakByWordWrapping].height + 8;
            UILabel *ml = [[[UILabel alloc] initWithFrame:CGRectMake(16, y, pw - 32, mh)] autorelease];
            ml.text = message;
            ml.font = [FYTheme fontBody];
            ml.textColor = [FYTheme inkSub];
            ml.textAlignment = title.length ? NSTextAlignmentCenter : NSTextAlignmentLeft;
            ml.numberOfLines = 0;
            ml.backgroundColor = [UIColor clearColor];
            ml.tag = 999;
            [msgScroll addSubview:ml];
            msgScroll.contentSize = CGSizeMake(pw, mh + 16);
            y += MIN(mh + 26, 240); // 内容过长时限制弹窗高度，超出部分滚动
            if (mh + 16 > 240) {
                msgScroll.frame = CGRectMake(0, y - 240 + 14, pw, 226);
            }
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
            FYDialogButtonStyle(b, i == 0, NO);
            [b addTarget:self action:@selector(buttonTapped:) forControlEvents:UIControlEventTouchUpInside];
            [_panel addSubview:b];
            y += bh + 8;
        }
        y += 4;
    }
    _panel.frame = CGRectMake(px, (vh - y) / 2, pw, y);
}

- (void)dismiss
{
    [self removeFromSuperview];
}

- (void)dealloc
{
    [_message release];
    [_titles release];
    [_textFields release];
    [_panel release];
    [super dealloc];
}
@end
