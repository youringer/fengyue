#import <UIKit/UIKit.h>

// 对齐 fqapp reader_tap_zone_sheet / reader_directory_sheet / reader_ideas_sheet
@interface FYReaderTapZoneVC : UITableViewController
@end

@interface FYParaCommentsVC : UITableViewController
- (id)initWithBookId:(NSString *)bid chapterId:(NSString *)iid
         paragraphNo:(NSInteger)paraNo text:(NSString *)text;
@end

@interface FYAIPromptVC : UITableViewController <UIAlertViewDelegate>
@end

@interface FYDataManageVC : UITableViewController <UIAlertViewDelegate>
@end

@protocol FYChapterPanelDelegate <NSObject>
- (void)chapterPanelDidPick:(NSInteger)index;
@end

@interface FYChapterPanelVC : UITableViewController
- (id)initWithChapters:(NSArray *)chapters current:(NSInteger)cur delegate:(id<FYChapterPanelDelegate>)del;
@end

@interface FYNotesVC : UITableViewController
- (id)initWithBookId:(NSString *)bid chapterTitle:(NSString *)title;
@end

// 对齐 fqapp series_detail_page.dart：短剧系列详情（头部/播放/收藏/选集/简介/原著）
@interface FYSeriesDetailVC : UITableViewController
- (id)initWithSeriesId:(NSString *)sid title:(NSString *)title cover:(NSString *)cover
              episodes:(NSArray *)eps current:(NSInteger)idx;
@end

// 对齐 fqapp audio_subtitle_lines.dart：听书同步字幕独立页（逐句跳转/字号/自动跟随）
@interface FYSubtitleVC : UITableViewController
- (id)initWithBookId:(NSString *)bid chapterTitle:(NSString *)ct intro:(NSString *)intro;
@end
