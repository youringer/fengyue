#import <UIKit/UIKit.h>
#import <MediaPlayer/MediaPlayer.h>

// fqapp 风格内嵌听书播放器：倍速 / 上一章下一章 / 定时关闭 / 音色 / 进度。
// iOS6 用 MPMoviePlayerController 播音频（可内嵌、可倍速、定时能真正 stop）。
@interface FYAudioPlayerVC : UIViewController <UIActionSheetDelegate>
- (id)initWithBookId:(NSString *)bid chapter:(NSString *)iid tone:(NSString *)toneId;
@end
