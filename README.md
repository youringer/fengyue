# 枫阅 Fengyue

自建小说阅读器，网页版 + 原生 iOS App + 桌面端三端。网页主打 iPhone 4s/iOS 6 可流畅使用，原生 App 功能更完整、支持离线缓存，桌面端提供 Win7 Aero / Win10 Fluent 双主题。

- 网页：`http://novel.148368.xyz`（307 跳转到本地转发）
- 源码：`https://github.com/youringer/fengyue`
- 版本：v0.3.0

## 功能

### 网页版（site_v5.py，8091 端口）

- 首页分类标签 + 彩色封面卡片（fqapp 风格 #EF5038 橘红主题）
- 搜索、书籍目录、章节阅读（字号/行距/夜间模式/省电模式）
- 听书（edge-tts 与番茄真人音色）、EPUB/TXT 导出
- 手机底栏 fixed 置底；4s（320×480）专门适配
- 点书自动跳到已读章节、下载热更新（免手动刷新）
- EPUB 按章节分章（每章独立 xhtml + 完整目录 + 章内导航）
- 离线缓存本章（localStorage，断网可读）
- **离线缓存内存保护**：localStorage 总量上限 3MB，每本书最多 120 章，超限自动按访问时间 LRU 淘汰，避免缓存过多书本撑爆存储
- 账户注册登录（盐哈希 + Cookie，支持跨设备同步收藏）
- 追更更新检测（`/api/update`，返回当前版本与是否有新版）
- 设置页分组+紧凑布局（阅读偏好 / 账号与设备 / 关于）
- 一键安装 IPA（itms-services）、远程安装任意 IPA 直链
- iOS 6 浏览器入口（PP 浏览器、Mercury 浏览器 IPA 在线安装）
- **UI 彻底重构为 fqapp 统一设计系统**：CSS 变量（--fy-accent/--fy-paper/--fy-card）、渐变 header、topbar Tab、信息流卡片、夜间/省电模式、底部 TabBar；PC 端同步更新，夜间/省电模式全覆盖

### 原生 iOS App（ios/FengyueTheos，Objective-C）

- **原生 UIKit，非套壳**，兼容 iPhone 4s（iOS 6/9，ARMv7）
- 4 个 Tab：书城 / 搜索 / 书架 / 我的
- 原生分页阅读器：点击/滑动翻页、字号、行距、夜间模式、对齐方式切换（左对齐/首行缩进）
- 阅读偏好持久化：字号、行距、对齐方式、夜间模式均保存到 NSUserDefaults
- **离线缓存**：整本书章节存本地文件，断网可读
- **内存优化**：阅读器不再常驻整本书所有章节内容，翻页时按需从磁盘读取单章，显著降低内存占用
- 进度记忆：点书自动跳到上次读到章节
- 书架收藏、书架左滑删除单本书
- 听书定时关闭（15/30/60 分钟 + 关闭）
- 服务器地址可配置
- 可越狱机安装（Theos 假签名 IPA）
- 追更更新检测（经 8091 网关 `/api/update`）

### 桌面端（FInk 工作空间 crates/fink-reader，Rust + GPUI）

- 原生 Win32 窗口，**无 .NET**，轻量化
- 双主题：Win7 Aero（毛玻璃、标题栏蓝渐变、圆角按钮） / Win10 Fluent（亚克力、克制圆角、品牌蓝）
- 省电模式：黑白主题、零动画
- 五 Tab：书城 / 搜索 / 书架 / 我的 / 排行榜
- 原生分页阅读器：字号、行距、夜间、省电
- UIA 超级置顶（可覆盖任务管理器/锁屏）、回退普通置顶
- 任务栏小说文字小窗（摸鱼模式），显示当前阅读文字
- 追更更新检查（轮询本地 `http://127.0.0.1:8091/api/update`）
- 设置持久化到 `E:/FInk/saves/reader_settings.json`
- Inno Setup 6.7.3 打包，无 .NET 依赖，带应用图标

## 目录结构

```
site_v5.py              网页服务（8091，API 网关 + 前端）
watchdog_v5.py          三服务守护
ios/FengyueTheos/       原生 iOS 项目（Theos，Objective-C MRC）
.github/workflows/      GitHub Actions 自动构建 IPA（macos-latest + Theos + iOS 9.3 SDK + ldid）
lite-api/               小说 API 后端（18921）
```

## 构建 IPA

推送到 main 分支后，GitHub Actions 自动在 macos-latest 上用 Theos + iOS 9.3 SDK 交叉编译，产出 IPA 并作为 Release 附件。也可手动触发 workflow_dispatch。

本地编译需 macOS + Theos，或 Windows 装 make/perl/clang/ldid。

## IPA 安装（iPhone/iPad）

1. 在 Safari 打开 `http://novel.148368.xyz/install`，点「一键安装 IPA」
2. 弹出时点「安装」
3. 如提示「不受信任的开发者」，进入「设置 → 通用 → 设备管理」信任该证书
4. iPhone 4s（iOS 6/9）越狱后，也可用 AppSync + iFunBox/iTools 手动拖入安装

## 远程安装任意 IPA

访问 `http://novel.148368.xyz/installremote`，粘贴任意 IPA 直链，生成 itms-services 一键安装地址，在 iOS Safari 点击即可安装。

## iOS 6 浏览器（内置）

访问 `http://novel.148368.xyz/browsers`，内置 PP 浏览器与 Mercury 浏览器的 iOS 6 版 IPA 直链，支持 itms-services 在线安装，适用于 iPhone 4s。

## 桌面端下载

桌面端安装包与浏览器入口已放到网页下载页，Inno Setup 生成的 Setup.exe 可直接安装，无需 .NET 运行库。

## gh-proxy 加速

GitHub 下载统一走 `https://v4.gh-proxy.org/` 前缀。git remote 已配置该前缀，推送用 token extraHeader（不写入明文 URL）。

## 智教联盟宣传（合规说明）

枫阅后端使用开源项目（fanqie-lite-api）提供小说数据，网页与原生 App 均为自行开发，仅供个人学习阅读使用。可在智教联盟宣传时说明：后端基于开源项目搭建，前端与客户端为原生开发，不涉及商业短剧内容。

---

仅供个人学习阅读使用。
