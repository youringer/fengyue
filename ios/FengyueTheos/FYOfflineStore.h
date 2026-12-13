#import <Foundation/Foundation.h>

@interface FYOfflineStore : NSObject

+ (NSString *)docsDir;

// 是否已离线缓存某本书
+ (BOOL)hasOfflineBook:(NSString *)bid;
// 缓存整本书（chapters: @{iid,title,content}）
+ (void)saveBook:(NSString *)bid title:(NSString *)title chapters:(NSArray *)chapters;
// 读取某本书的章节
+ (NSArray *)chaptersOfBook:(NSString *)bid;
+ (NSString *)titleOfBook:(NSString *)bid;
+ (NSArray *)offlineBookIds;
+ (void)removeBook:(NSString *)bid;

// 阅读进度
+ (void)setProgress:(NSString *)iid forBook:(NSString *)bid chapterTitle:(NSString *)t;
+ (NSString *)lastChapterOfBook:(NSString *)bid;
+ (NSString *)lastChapterTitleOfBook:(NSString *)bid;

// 书架收藏
+ (NSArray *)favorites;
+ (void)addFavorite:(NSString *)bid name:(NSString *)name;
+ (void)removeFavorite:(NSString *)bid;
+ (BOOL)isFavorite:(NSString *)bid;

@end
