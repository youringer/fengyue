#import <UIKit/UIKit.h>

// 全自绘登录 / 注册页（替代原弹窗双输入，带返回、切换、协议与错误提示）
@interface FYAuthVC : UIViewController <UITextFieldDelegate>
- (id)initWithRegisterMode:(BOOL)reg;
@end
