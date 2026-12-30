#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>

extern NSString * const FYAudioStateChanged;

// 常驻听书引擎：离开听书页继续后台播放，支持锁屏/耳机线控与悬浮胶囊
@interface FYAudioManager : NSObject
+ (FYAudioManager *)shared;

@property (nonatomic, readonly) AVPlayer *player;
@property (nonatomic, readonly) BOOL playing;
@property (nonatomic, readonly) BOOL loading;
@property (nonatomic, readonly) NSString *bid;
@property (nonatomic, readonly) NSString *bookName;
@property (nonatomic, readonly) NSString *chapterTitle;
@property (nonatomic, readonly) NSString *iid;
@property (nonatomic, readonly) NSString *tone;
@property (nonatomic, readonly) NSString *status;
@property (nonatomic, readonly) NSString *subtitle;
@property (nonatomic, readonly) NSArray *chapters;
@property (nonatomic, readonly) NSInteger index;
@property (nonatomic, readonly) float rate;
@property (nonatomic, readonly) NSInteger sleepSec;
@property (nonatomic, readonly) BOOL active;

- (void)startBook:(NSString *)bid chapter:(NSString *)iid tone:(NSString *)tone;
- (void)setChapters:(NSArray *)chapters index:(NSInteger)idx;
- (void)setBookName:(NSString *)name;
- (void)togglePlay;
- (void)pause;
- (void)play;
- (void)seekBy:(Float64)delta;
- (void)setProgress:(float)fraction;
- (Float64)duration;
- (Float64)currentTime;
- (void)setRate:(float)rate;
- (void)setTone:(NSString *)toneId name:(NSString *)name;
- (void)switchChapter:(NSInteger)delta;
- (void)selectChapter:(NSInteger)idx;
- (void)setSleepMinutes:(NSInteger)mins;
- (void)stop;
- (void)handleRemoteEvent:(UIEvent *)event;
@end
