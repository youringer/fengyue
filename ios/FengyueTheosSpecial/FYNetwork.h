#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

@class UIImage;
@class UIImageView;
@class UIView;
@class LNKMediaResponse;
extern NSString * const FYImageLoadedNotification;
typedef void (^FYMediaResponseBlock)(LNKMediaResponse *resp);

@interface FYNetwork : NSObject

+ (NSString *)baseURL;
// 枫阅自有服务固定入口（307 动态跟随，不写死落地域名）
+ (NSString *)siteURL;
// 现代 TLS 媒体流（Range 透传，供 iOS6 本地流式代理边下边播）
+ (id)mediaStreamForURL:(NSString *)url range:(NSString *)range
             onResponse:(FYMediaResponseBlock)onResponse
                 onData:(void (^)(NSData *chunk))onData
             onComplete:(void (^)(NSError *error))onComplete;
+ (void)clearRedirectCache;
+ (NSDictionary *)redirectCacheSnapshot;
+ (void)setBaseURL:(NSString *)url;

// GET JSON。成功回调 dict/array，失败回调 NSError。
+ (void)get:(NSString *)path params:(NSDictionary *)params
    success:(void (^)(id json))success failure:(void (^)(NSError *error))failure;

// 取 data 字段（自动判 code=0）
+ (void)getData:(NSString *)path params:(NSDictionary *)params
        success:(void (^)(id data))success failure:(void (^)(NSError *error))failure;

// 搜索小说 -> NSArray of book dicts (book_id/book_name/author/word_number)
+ (void)search:(NSString *)keyword success:(void (^)(NSArray *books))success failure:(void (^)(NSError *error))failure;
+ (void)search:(NSString *)keyword offset:(NSInteger)offset success:(void (^)(NSArray *books))success failure:(void (^)(NSError *error))failure;
+ (void)search:(NSString *)keyword offset:(NSInteger)offset tabType:(NSString *)tabType success:(void (^)(NSArray *books))success failure:(void (^)(NSError *error))failure;
// 漫画章节图片（fqapp: /api/v1/manga/{iid}?book_id=）
+ (void)comicImages:(NSString *)iid bookId:(NSString *)bid success:(void (^)(NSArray *urls))success failure:(void (^)(NSError *error))failure;

// 搜索联想词 -> 字符串数组
+ (void)searchSuggest:(NSString *)keyword success:(void (^)(NSArray *words))success failure:(void (^)(NSError *error))failure;

// 番茄热搜榜 -> @{@"word":..., @"hot":...} 数组
+ (void)hotSearch:(void (^)(NSArray *items))success failure:(void (^)(NSError *error))failure;

// 书城推荐 -> @{@"rank":[书...], @"recommend":[书...]}
+ (void)homeRecommend:(void (^)(NSDictionary *sections))success failure:(void (^)(NSError *error))failure;

// 排行榜书籍
+ (void)rankBooks:(void (^)(NSArray *books))success failure:(void (^)(NSError *error))failure;

// 书籍详情原始 dict
+ (void)bookDetail:(NSString *)bid success:(void (^)(NSDictionary *info))success failure:(void (^)(NSError *error))failure;

// 书籍评论 -> 字符串数组（每条含用户+内容）
+ (void)bookComments:(NSString *)bid success:(void (^)(NSArray *comments))success failure:(void (^)(NSError *error))failure;

// 相关推荐书籍
+ (void)relatedBooks:(NSString *)bid success:(void (^)(NSArray *books))success failure:(void (^)(NSError *error))failure;

// 账号：注册/登录 -> @{@"token":..., @"username":...}
+ (void)registerUser:(NSString *)uname password:(NSString *)pw
             success:(void (^)(NSDictionary *user))success failure:(void (^)(NSError *error))failure;
+ (void)loginUser:(NSString *)uname password:(NSString *)pw
          success:(void (^)(NSDictionary *user))success failure:(void (^)(NSError *error))failure;

// 书架云端同步：登录后从云端拉取/上传收藏
+ (void)fetchShelf:(NSString *)user success:(void (^)(NSArray *items))success failure:(void (^)(NSError *error))failure;
+ (void)importFQShelf:(NSString *)cookie proxy:(NSString *)proxy
              success:(void (^)(NSArray *books))success failure:(void (^)(NSError *error))failure;
+ (void)syncShelf:(NSString *)user items:(NSArray *)items success:(void (^)(void))success failure:(void (^)(NSError *error))failure;

// 番茄真人音色列表 -> @{@"id":..., @"title":...} 数组
+ (void)tonesForBook:(NSString *)bid success:(void (^)(NSArray *tones))success failure:(void (^)(NSError *error))failure;

// 听书音频直链（番茄原生音色，失败回退 edge-tts）-> @{@"url":..., @"source":...}
+ (void)audioForBook:(NSString *)bid chapter:(NSString *)iid tone:(NSString *)toneId
             success:(void (^)(NSDictionary *audio))success failure:(void (^)(NSError *error))failure;

// 网络封面加载：异步下载缩略图，NSCache 缓存（内存警告自动清理），失败返回 nil。
// targetSize 为像素尺寸（如 54x72），会按需降采样，避免原图占满内存。
// 回调在主线程执行，直接设置 UIImageView.image 即可。
+ (void)loadCoverInto:(UIImageView *)iv url:(NSString *)url placeholderName:(NSString *)name index:(NSInteger)idx size:(CGSize)size;
+ (void)loadCover:(NSString *)url targetSize:(CGSize)size
         completion:(void (^)(UIImage *img))completion;
// 从 book dict 里取封面 URL（兼容多个字段）
+ (NSString *)coverURLFromBook:(NSDictionary *)b;

// 检查更新：GET /api/update -> (newVersion, ipaURL, msg)；newVersion 为 nil 表示已是最新
+ (void)checkUpdate:(void (^)(NSString *newVersion, NSString *ipaURL, NSString *msg))success
           failure:(void (^)(NSError *error))failure;

// 服务端热更新（小更新）：拉取 /api/hotfix 下发开关/参数/落地地址/公告，无需重装 IPA
+ (NSDictionary *)hotfixConfig;
+ (NSInteger)hotfixVersion;
+ (BOOL)hotfixFlag:(NSString *)key defaultValue:(BOOL)def;
+ (id)hotfixParam:(NSString *)key defaultValue:(id)def;
+ (NSString *)hotfixEndpoint:(NSString *)key;
+ (void)fetchHotfixWithCompletion:(void (^)(NSDictionary *cfg, NSError *err))completion;
+ (void)refreshHotfixIfNeeded;

// 段评（对齐网页版）：读取/发送某章某段的评论
+ (void)paraComments:(NSString *)bid iid:(NSString *)iid para:(NSInteger)para
            success:(void (^)(NSArray *comments))success failure:(void (^)(NSError *error))failure;
+ (void)sendParaComment:(NSString *)bid iid:(NSString *)iid para:(NSInteger)para text:(NSString *)text
                success:(void (^)(void))success failure:(void (^)(NSError *error))failure;

// 批量书籍最新章节元数据（书架"已更新"提醒用）：ids 逗号分隔 -> @{bid: @{last_iid,last_title}}
+ (void)bookMeta:(NSArray *)bids success:(void (^)(NSDictionary *meta))success failure:(void (^)(NSError *error))failure;

// 聊天式消息/反馈（对齐网页版 /api/messages 与 /api/message）
+ (void)fetchMessages:(NSString *)user success:(void (^)(NSArray *messages))success failure:(void (^)(NSError *error))failure;
+ (void)sendMessage:(NSString *)text user:(NSString *)user success:(void (^)(void))success failure:(void (^)(NSError *error))failure;
+ (void)sendMessage:(NSString *)text images:(NSArray *)images user:(NSString *)user success:(void (^)(void))success failure:(void (^)(NSError *error))failure;
+ (void)markMessagesRead:(NSString *)user upto:(NSInteger)upto;

// 三端统一同步（书架 + 阅读进度，与桌面端/网页版共用 /api/sync）
+ (void)fetchSync:(NSString *)user success:(void (^)(NSArray *shelf, NSDictionary *progress))success failure:(void (^)(NSError *error))failure;
+ (void)uploadSync:(NSString *)user shelf:(NSArray *)shelf progress:(NSArray *)progress success:(void (^)(void))success failure:(void (^)(NSError *error))failure;

// 把 search/recommend 里的条目统一抽成 book_data 字典
+ (NSDictionary *)bookDataFromItem:(id)item;
// 单章正文回落链：/chapters/{iid}/novel -> /toutiao，返回纯文本与标题
+ (NSString *)plainTextFromChapterHTML:(NSString *)html;
+ (void)chapterContent:(NSString *)iid
            completion:(void (^)(NSString *content, NSString *title))completion;

// 从目录接口返回中容错提取章节列表（兼容 item_data_list / items / chapters / list / data）
+ (NSArray *)extractDirectoryItems:(id)dirJson;
+ (void)directory:(NSString *)bid success:(void (^)(NSArray *items))success failure:(void (^)(NSError *error))failure;

// 缓存整本书（分批拉章节）
+ (void)fetchAllChapters:(NSString *)bid
                progress:(void (^)(NSInteger done, NSInteger total))progress
                 success:(void (^)(NSArray *chapters, NSString *title))success
                 failure:(void (^)(NSError *error))failure;

// 流式对话（用于内置 AI 页）：深度思考、智能搜索、流式增量（iOS6）
+ (void)streamChat:(NSArray *)apiMessages
             model:(NSString *)model
      deepThinking:(BOOL)deep
       smartSearch:(BOOL)search
             delta:(void (^)(NSString *chunk))delta
          reasoning:(void (^)(NSString *chunk))reason
          complete:(void (^)(NSString *full, NSString *sources, NSError *err))complete;


// 走静态现代 TLS 栈的通用异步请求（主线程回调）
+ (void)asyncRequest:(NSURLRequest *)req completion:(void (^)(NSData *data, NSError *err))completion;
@end

// 段评/短评/正文插图共用图片缓存与全屏看图（iOS6 兼容）
@interface FYImageStore : NSObject
+ (UIImage *)cachedImage:(NSString *)url;
+ (UIImage *)imageForURL:(NSString *)url;   // 命中缓存直接返回，否则异步预取并发通知
+ (void)prefetch:(NSString *)url;
+ (void)show:(UIImage *)image title:(NSString *)title inView:(UIView *)view;
+ (BOOL)isImageURL:(NSString *)s;
@end

@interface FYNetwork (FYComments)
+ (void)paragraphCommentCounts:(NSString *)iid success:(void (^)(NSDictionary *counts))success;
+ (void)shortReviews:(NSString *)bid success:(void (^)(NSArray *reviews))success
             failure:(void (^)(NSError *e))failure;
@end
