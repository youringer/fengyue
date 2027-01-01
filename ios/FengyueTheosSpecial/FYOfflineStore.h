#import <Foundation/Foundation.h>

@interface FYOfflineStore : NSObject

+ (NSString *)docsDir;

// 是否已离线缓存某本书
+ (BOOL)hasOfflineBook:(NSString *)bid;
// 缓存整本书（chapters: @{iid,title,content}）
+ (void)saveBook:(NSString *)bid title:(NSString *)title chapters:(NSArray *)chapters;
// 读取某本书的章节（含正文，少量场景用）
+ (NSArray *)chaptersOfBook:(NSString *)bid;
// 章节索引（仅 iid/title/file，不含正文，省内存）
+ (NSArray *)chapterIndexOfBook:(NSString *)bid;
// 按需读取单章正文（翻章时才读，避免整本书常驻内存）
+ (NSDictionary *)chapterOfBook:(NSString *)bid iid:(NSString *)iid;
+ (NSString *)titleOfBook:(NSString *)bid;
+ (NSArray *)offlineBookIds;
+ (void)removeBook:(NSString *)bid;

// ===== 阅读中自动缓存 / 整本缓存（fqapp ChapterCache 思路）=====
+ (void)saveCatalogue:(NSString *)bid title:(NSString *)title chapters:(NSArray *)chapters;
+ (void)cacheChapter:(NSString *)bid bookTitle:(NSString *)bt iid:(NSString *)iid
               title:(NSString *)ct content:(NSString *)content pinned:(BOOL)pinned;
+ (BOOL)hasCachedChapter:(NSString *)bid iid:(NSString *)iid;
+ (NSInteger)cachedChapterCountForBook:(NSString *)bid;
+ (long long)totalCachedBytes;
+ (void)clearAutoCache;

// 阅读进度
+ (void)setProgress:(NSString *)iid forBook:(NSString *)bid chapterTitle:(NSString *)t;
+ (NSArray *)allProgressForSync;
+ (void)mergeCloudProgress:(NSDictionary *)prog;
+ (NSString *)lastChapterOfBook:(NSString *)bid;
+ (NSString *)lastChapterTitleOfBook:(NSString *)bid;

// 书架收藏（带封面/作者等元信息）
+ (NSArray *)favorites;
+ (void)repairFavoriteNames;
+ (void)addFavorite:(NSString *)bid name:(NSString *)name;
+ (void)addFavorite:(NSString *)bid name:(NSString *)name cover:(NSString *)cover finish:(id)finish;
+ (void)addFavorite:(NSString *)bid info:(NSDictionary *)info;
+ (void)removeFavorite:(NSString *)bid;
+ (BOOL)isFavorite:(NSString *)bid;
+ (NSDictionary *)favoriteInfo:(NSString *)bid;
// 合并云端书架（云端项 {id,name,cover,finish} -> 本地 {bid,name,cover,finish}），返回是否有新增
+ (BOOL)mergeCloudShelf:(NSArray *)cloudItems;
// 导出本地书架为云端格式（供上传）
+ (NSArray *)favoritesForCloud;

// 阅读历史（最近 50 本，按时间倒序）
+ (NSArray *)history;
+ (void)addHistory:(NSString *)bid name:(NSString *)name chapter:(NSString *)chapterTitle;
+ (void)rememberBookName:(NSString *)name forBook:(NSString *)bid;
+ (void)rememberCover:(NSString *)cover forBook:(NSString *)bid;
+ (NSString *)coverOfBook:(NSString *)bid;
+ (void)clearHistory;

// 搜索历史
+ (NSArray *)searchHistory;
+ (void)addSearchHistory:(NSString *)keyword;
+ (void)clearSearchHistory;

// 听书音色（记住用户上次选的番茄音色 id）
+ (NSString *)toneId;
+ (void)setToneId:(NSString *)tid;

// API 写死官方直连；体验优化开关在官方限频时启用转发；账号与云同步默认禁用，开关开启需同意用户协议
+ (NSInteger)apiMode;
+ (BOOL)optimizationEnabled;
+ (void)setOptimizationEnabled:(BOOL)on;
+ (BOOL)accountEnabled;
+ (void)setAccountEnabled:(BOOL)on;
+ (void)setApiMode:(NSInteger)mode;

// 账号（token + 用户名）
+ (NSString *)userName;
+ (NSString *)authToken;
+ (void)saveUser:(NSString *)uname token:(NSString *)token;
+ (void)logout;

// 备份与导入（书架/进度/历史/分组，JSON 文本，适合 4s 剪贴板传递）
+ (NSString *)exportBackupJSON;
+ (BOOL)importBackupJSON:(NSString *)json;

// 统计：总缓存章节数、累计阅读秒数、今日阅读秒数
+ (NSInteger)totalCachedChapters;
+ (NSInteger)totalReadSeconds;
+ (void)addReadSeconds:(NSInteger)sec;
+ (NSInteger)readSecondsForDay:(NSString *)dayKey;

// 清除所有本地数据（书架、进度、历史、离线缓存、统计等）
+ (void)clearAll;

// 段评本地存储
+ (NSArray *)paraCommentsFor:(NSString *)bid iid:(NSString *)iid para:(NSInteger)para;
+ (void)addParaComment:(NSString *)text forBook:(NSString *)bid iid:(NSString *)iid para:(NSInteger)para;

@end
