#import <UIKit/UIKit.h>
#import <MediaPlayer/MediaPlayer.h>

// fqapp 风格抖音式全屏短剧：上下滑切换、右侧点赞/收藏/分享/选集、底部剧名信息。
// 片源走服务端 H.264 转码缓存（/src/{vid}.mp4），兼容 iPhone 4s / iOS6。
@interface FYDramaVC : UIViewController <UISwipeGestureRecognizerDelegate, UIActionSheetDelegate>
@end
