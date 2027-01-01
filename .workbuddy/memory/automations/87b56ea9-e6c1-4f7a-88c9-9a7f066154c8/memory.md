
## 2027-01-01 01:45 消息中心轮询 - 处理 #71/#72/#73
- 发现 3 条 youring 未读反馈（听书闪退/真实封面/双层顶栏；字体设置/底栏缓动/洋柿子去消息页+接口服务+元气地牢/AI模型选择/书城图标/听书页；漫画不显示+继续阅读卡加载）。
- 修复并推送：commit 2313545（功能+升版 枫阅0.8.70 / 洋柿子1.0.58）、4de0752（修 FYNetwork.h 前向声明 UIImageView + 引入 FYTheme.h 编译错）；GitHub Actions Fengyue IPA 与 Fengyue Special IPA 均 success。
- 服务端：新增 comic_fetch.py（AES-256-GCM 解密漫画 picInfos，调用系统 Python313 子进程），site_v5.py 新增 /cimg/、/api/v1/manga 网关兜底并改 comic_reader_page；本地+公网实测 200，IPA 已同步 downloads/（Fengyue-v0.8.70.ipa、FengyueSpecial-v1.0.58.ipa）。
- 已写 sqlite assistant 回复 id=74，71/72/73 置 is_read=1。mc_watch.log 已含 73。
- 注意：cargo 本地不可用（STATUS_DLL_NOT_FOUND），lite-api 未重编，靠 8091 网关兜底；工作树 clean。

## 2027-01-01 02:06 消息中心轮询 - 无新反馈
- 核对 fengyue.db：role=user 最大 id=73（与 mc_watch.log 已读一致），无 id>73 的新用户消息；messages 最新 id=74 为上轮 assistant 回复。
- feedback.json 仍为 3 条（FB #3 已读），无新增。本轮无任何操作。

## 2027-01-01 03:05 消息中心轮询 - 无新反馈
- mc_watch.log 已读至 MSG id=73（youring），fengyue.db 中 role=user 最大 id=73，无 id>73 的新用户消息；messages 最新 id=74 为上轮 assistant 回复。
- feedback.json 仍为 3 条（mtime 00:40，无新增）。本轮未做任何修改。

## 2027-01-01 04:05 消息中心轮询 - 无新反馈
- mc_watch.log 已读至 MSG id=73（youring）；fengyue.db 中 role='user' 最大 id=73，无 id>73 的新用户消息；messages 最新 id=74 为上轮 assistant 回复。
- feedback.json 仍为 3 条（mtime 00:40，无新增）。messages 中 is_read=0 的 3 条为历史 guest 消息（id 34/35/39），非新反馈。本轮未做任何修改。

## 2027-01-01 05:05 消息中心轮询 - 无新反馈
- mc_watch.log 已读至 MSG id=73（youring）；fengyue.db 中 role='user' 最大 id=73，无 id>73 的新用户消息，用户消息 is_read 均为 1；messages 最新 id=74 为上轮 assistant 回复。
- feedback.json 仍为 3 条（mtime 00:40，无新增）。本轮未做任何修改。

## 2027-01-01 06:05 消息中心轮询 - 无新反馈
- mc_watch.log 已读至 MSG id=73（youring）；fengyue.db 中 role='user' 最大 id=73，无 id>73 的新用户消息；messages 最新 id=74 为上轮 assistant 回复，youring 用户消息 is_read 均为 1。
- 未读列表中 is_read=0 的 34/35/39 为历史 guest 消息（非新反馈）。feedback.json 仍为 3 条（mtime 01-01 00:40，最后一条 2026-12-18）。本轮未做任何修改。

## 2027-01-01 07:05 消息中心轮询 - 无新反馈
- mc_watch.log 已读至 MSG id=73（youring）；fengyue.db 中 role='user' 最大 id=73，无 id>73 的新用户消息，youring 用户消息 is_read 均为 1；messages 最新 id=74 为上轮 assistant 回复。
- feedback.json 仍为 3 条（mtime 2027-01-01 00:40），无新增。未读的 34/35/39 为历史 guest 消息，非新反馈。本轮未做任何修改。

## 2027-01-01 08:21 消息中心轮询 - 无新反馈
- mc_watch.log 已读至 MSG id=73（youring）；fengyue.db 中 role='user' 最大 id=73，无 id>73 的新用户消息，youring 用户消息 is_read 均为 1；messages 最新 id=74 为上轮 assistant 回复。
- 未读列表仅剩历史 assistant 消息与 guest 消息 34/35/39（非新反馈）。feedback.json 仍 3 条（mtime 01-01 00:40），无新增。本轮未做任何修改。

## 2027-01-01 09:20 消息中心轮询 - 无新反馈
- mc_watch.log 已读至 MSG id=73（youring）；fengyue.db 中 role='user' 最大 id=73，无 id>73 的新用户消息，youring 用户消息 is_read 均为 1；messages 最新 id=74 为上轮 assistant 回复。
- feedback.json 仍 3 条（mtime 2027-01-01 00:40），无新增。本轮未做任何修改。

## 2027-01-01 10:22 消息中心轮询 - 无新反馈
- mc_watch.log 已读至 MSG id=73（youring，01:06:38）；fengyue.db 中 role='user' 最大 id=73，无 id>73 的新用户消息，youring 用户消息 is_read 均为 1；messages 最新 id=74 为上轮 assistant 回复。
- feedback.json 仍 3 条（mtime 2027-01-01 00:40），无新增；未读的 34/35/39 为历史 guest 消息。本轮未做任何修改。

## 2027-01-01 11:05 消息中心轮询 - 无新反馈
- mc_watch.log 已读至 MSG id=73（youring）；fengyue.db 中 role='user' 最大 id=73，无 id>73 的新用户消息；messages 最新 id=74 为上轮 assistant 回复，youring 用户消息 is_read 均为 1。
- feedback.json 仍 3 条（mtime 2027-01-01 00:40），无新增；未读的 34/35/39 为历史 guest 消息。本轮未做任何修改。

## 2027-01-01 12:40 消息中心轮询 - 处理 #75/#76/#77/#78/#79
- 发现 5 条 youring 未读反馈：自动缓存后几章/章末自动换章/整本缓存、阅读文字没填满、AI 页图片发送与多图、双层顶栏、听书页过一会闪退。
- iOS：阅读页改 CoreText 精确分页+页流跨章+滚动无缝接章+自动预取(+1..3/上一章，LRU 预算 每本30/全局80/20MB)+缓存本章/全书/离线缓存管理，阅读偏好新增自动缓存开关；FYOfflineStore 增加 saveCatalogue/cacheChapter/pinned/LRU/clearAutoCache；FYAIVC 支持最多6张图（文件存 Documents/fyai_images，消息只存文件名，多 image_url）；FYTopBarView 只挂壳层并清除残留；FYGetConn 回调统一派发主线程+失败分支回收连接（修听书页/随机闪退根因），FYStreamProxy fd/stream 生命周期保护。Special 版同步（无云同步差异）。
- 网页 site_v5.py：阅读页自动预取后 3 章静默入离线缓存、滚动到底/翻页末页自动进下一章、修 cacheBook 正文提取、离线页提示；已重启 8091 并验证。
- 升版 枫阅 0.8.71 / 洋柿子 1.0.59（control、Info.plist、site_v5.py 版本与 manifest/update）；同步两版。
- 构建：cb16151 失败(completion 需 BOOL 签名)→eaad052 失败(FYOfflineBooksVC 缺 QuartzCore)→a0ec211 双工作流 success；IPA 已下载 downloads/Fengyue-v0.8.71.ipa、downloads/FengyueSpecial-v1.0.59.ipa
- 已写 sqlite assistant 回复 id=80，75~79 置 is_read=1；mc_watch.log 已含 75~79。

## 2027-01-01 13:05 消息中心轮询 - 无新反馈
- mc_watch.log 已读至 MSG id=79（youring，12:17）；fengyue.db 中 role='user' 最大 id=79，无 id>79 的新用户消息，youring 用户消息 is_read 均为 1；messages 最新 id=80 为上轮 assistant 回复（12:38）。
- 未读的 30 条为历史 assistant 消息及 guest 消息 34/35/39（非新反馈）；feedback.json 仍 3 条（mtime 01-01 00:40），无新增。本轮未做任何修改。
