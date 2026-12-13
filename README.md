# 枫阅 Fengyue

自建小说阅读器，网页版 + 原生 iOS App 双端。网页主打 iPhone 4s/iOS 6 可流畅使用，原生 App 功能更完整、支持离线缓存。

- 网页：`http://novel.148368.xyz`（307 跳转到本地转发）
- 源码：`https://github.com/youringer/fengyue`
- 版本：v0.2.0

## 功能

### 网页版（site_v5.py，8091 端口）
- 首页分类标签 + 彩色封面卡片（fqapp 风格 #EF5038 橘红主题）
- 搜索、书籍目录、章节阅读（字号/行距/夜间模式）
- 听书（edge-tts）、EPUB/TXT 导出
- 手机底栏 fixed 置底；4s（320×480）专门适配
- 点书自动跳到已读章节、下载热更新（免手动刷新）
- EPUB **按章节分章**（每章独立 xhtml + 完整目录 + 章内导航）
- 离线缓存本章（localStorage，断网可读）

### 原生 iOS App（ios/FengyueTheos，Objective-C）
- **原生 UIKit，非套壳**，兼容 iPhone 4s（iOS 6/9，ARMv7）
- 4 个 Tab：书城 / 搜索 / 书架 / 我的
- 原生分页阅读器：点击/滑动翻页、字号、行距、夜间模式
- **离线缓存**：整本书章节存本地文件，断网可读
- 进度记忆：点书自动跳到上次读到章节
- 书架收藏、服务器地址可配置
- 可越狱机安装（Theos 假签名 IPA）

## 目录结构

```
site_v5.py              网页服务（8091）
watchdog_v5.py          三服务守护
ios/FengyueTheos/       原生 iOS 项目（Theos）
.github/workflows/      GitHub Actions 自动构建 IPA
lite-api/               小说 API 后端（18921）
```

## 构建 IPA

推送到 main 分支后，GitHub Actions 自动在 Linux 上用 Theos + iOS 9.3 SDK 交叉编译，
产出 IPA 并作为 Release 附件。也可手动触发 workflow_dispatch。

本地编译需 macOS + Theos，或 Windows 装 make/perl/clang/ldid。

## gh-proxy 加速

GitHub 下载统一走 `https://v4.gh-proxy.org/` 前缀。git remote 已配置该前缀，
推送用 token extraHeader（不写入明文 URL）。
