#import <UIKit/UIKit.h>

// 对齐 fqapp 全部二三四五级页面与菜单（除底栏与日志），全部自绘、统一顶栏与返回：
// settings_page / settings_category_page / reader_page_preferences /
// reader/settings/* / text_replacement_page / api_service_page / about_page /
// reader_bookmarks_panel / reader_ideas_sheet / reader_find_panel / reader_directory_sheet
@interface FYSettingsVC : UITableViewController
@end

@interface FYReaderPrefsVC : UITableViewController
@end

@interface FYTextReplaceVC : UITableViewController
@end

@interface FYServiceVC : UITableViewController
@end

@interface FYAboutVC : UITableViewController
@end

@interface FYShelfGroupsVC : UITableViewController
@end

@interface FYBookmarksVC : UITableViewController
- (id)initWithBookId:(NSString *)bid chapterTitle:(NSString *)title;
@end

@interface FYFindVC : UITableViewController
- (id)initWithBookId:(NSString *)bid chapterTitle:(NSString *)title content:(NSString *)content;
@end
