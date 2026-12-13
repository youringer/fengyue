#import <UIKit/UIKit.h>

@interface FYBookStoreVC : UITableViewController
@end

@interface FYSearchVC : UITableViewController <UISearchBarDelegate>
@end

@interface FYShelfVC : UITableViewController
@end

@interface FYProfileVC : UITableViewController
@end

@interface FYBookDetailVC : UITableViewController
- (id)initWithBookId:(NSString *)bid name:(NSString *)name;
@end
