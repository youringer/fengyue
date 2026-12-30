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
