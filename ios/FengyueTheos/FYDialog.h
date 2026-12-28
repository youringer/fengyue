#import <UIKit/UIKit.h>

// fqapp 风格自绘操作表（兼容 UIActionSheetDelegate 回调与按钮索引规则）
@interface FYActionSheet : UIView
{
    id _delegate;               // assign, MRC
    NSMutableArray *_titles;
    NSInteger _cancelIndex;
    NSInteger _destructiveIndex;
    UIView *_panel;
}
- (id)initWithTitle:(NSString *)title
           delegate:(id)delegate
  cancelButtonTitle:(NSString *)cancelButtonTitle
 destructiveButtonTitle:(NSString *)destructiveButtonTitle
  otherButtonTitles:(NSString *)otherButtonTitles, ... NS_REQUIRES_NIL_TERMINATION;
- (NSInteger)addButtonWithTitle:(NSString *)title;
- (NSInteger)numberOfButtons;
- (void)showInView:(UIView *)view;
- (void)dismiss;
@end

// fqapp 风格自绘提示框（兼容 UIAlertViewDelegate 回调与 alertViewStyle）
@interface FYAlertView : UIView
{
    id _delegate;               // assign, MRC
    NSMutableArray *_titles;
    NSMutableArray *_textFields;
    UIView *_panel;
    CGFloat _panelY;
}
- (void)keyboardChanged:(NSNotification *)n;
@property (nonatomic, copy) NSString *message;
@property (nonatomic, assign) NSInteger alertViewStyle;
- (id)initWithTitle:(NSString *)title
            message:(NSString *)message
           delegate:(id)delegate
  cancelButtonTitle:(NSString *)cancelButtonTitle
  otherButtonTitles:(NSString *)otherButtonTitles, ... NS_REQUIRES_NIL_TERMINATION;
- (UITextField *)textFieldAtIndex:(NSInteger)index;
- (void)dismissWithClickedButtonIndex:(NSInteger)buttonIndex animated:(BOOL)animated;
- (void)show;
- (void)dismiss;
@end

// fqapp 风格全自绘加载进度条（书籍/短剧/搜索/各加载页统一使用）
@interface FYLoadingView : UIView
{
    UILabel *_label;
    UIView *_track;
    UIView *_fill;
    NSTimer *_timer;
    CGFloat _progress;   // <0 不确定进度，0..1 确定进度
    CGFloat _phase;
}
- (void)setText:(NSString *)text;
- (void)setProgress:(CGFloat)p;
+ (FYLoadingView *)showInView:(UIView *)view text:(NSString *)text;
+ (void)hideInView:(UIView *)view;
@end
