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
}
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
