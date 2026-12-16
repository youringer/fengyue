#import <Foundation/Foundation.h>
#import <CFNetwork/CFStream.h>

typedef void(^QQNetBlock)(id result);
typedef void(^QQNetErrorBlock)(NSError *error);
typedef void(^QQMsgBlock)(NSDictionary *event);

@interface QQNetwork : NSObject

// 配置
@property (nonatomic, copy) NSString *host;
@property (nonatomic, assign) NSInteger port;
@property (nonatomic, copy) NSString *token;
@property (nonatomic, copy) NSString *path;

// 连接状态
@property (nonatomic, assign, getter=isConnected) BOOL connected;

// 启动 WebSocket 连接（正向，iOS6 兼容 CFStream 实现）
- (void)connect;

// 断开连接
- (void)disconnect;

// 发送文本 WebSocket 帧（OneBot 动作请求）
- (void)sendTextFrame:(NSString *)text;

// HTTP POST 调用 OneBot API（neronet 支持 HTTP，用于发消息等）
- (void)httpPost:(NSString *)action params:(NSDictionary *)params success:(QQNetBlock)success failure:(QQNetErrorBlock)failure;

// 注册消息事件回调
- (void)onMessage:(QQMsgBlock)block;

// 单例
+ (instancetype)shared;

@end
