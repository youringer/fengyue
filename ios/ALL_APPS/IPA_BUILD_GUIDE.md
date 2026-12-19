# 枫阅 IPA 构建说明

## 概述

本项目包含两个 iOS 越狱客户端 IPA，基于 Theos 编译，架构 armv7，兼容 iPhone 4s (iOS 6.0+)：

1. **Fengyue**（枫阅阅读器）`ios/FengyueTheos/` — 版本 v0.3.2
2. **QQClient**（QQ 第三方客户端）`ios/QQClient/` — 版本 v0.1.2

## 编译环境要求

- macOS（Xcode 已安装）
- Theos（已安装，包含 iOS 9.3 SDK）
- ldid（用于 IPA 签名，可选，未安装则跳过签名步骤）

## 构建步骤

在项目根目录下执行：

```bash
cd E:/fengyue/ios/ALL_APPS
bash build_all.sh
```

输出文件：
- `out/Fengyue.ipa`
- `out/QQClient.ipa`

## 构建脚本关键点

1. **SDK**：优先使用 Theos 的 iOS 9.3 SDK（支持 armv7 / iPhone 4s）；Xcode 14+ 自带 SDK 已移除 armv7，若找不到 iOS 9.3 SDK 会自动回退到 Xcode SDK（注意 armv7 可能不受支持）。
2. **链接标志**：已移除 `-Wl,-undefined,dynamic_lookup`，改为显式链接 Foundation、CFNetwork、Security、SystemConfiguration、QuartzCore、CoreFoundation。这是避免 iPhone 4s (iOS 6) 启动时 dyld 找不到 `NSMutableURLRequest` 导致 SIGTRAP 崩溃的关键。
3. **签名**：如系统安装了 `ldid`，会自动对可执行文件签名；未安装则跳过签名（可选）。

## 将 IPA 安装到 iPhone 4s

1. 将 `out/Fengyue.ipa` 或 `out/QQClient.ipa` 拷贝到电脑。
2. 使用 iFunBox、iTools 或越狱后的 AppSync 将 IPA 拖入 iPhone 4s 安装。
3. 如已安装旧版，覆盖安装即可（不需要先卸载）。

## 本次修复内容（对应 IPA 原生客户端）

| 问题 | 修改文件 | 修改内容 |
|------|---------|---------|
| 反应慢，每次打开书/章节都走 307 重定向 | `FYNetwork.mm` | 新增 `gRedirectCache` 缓存重定向后最终 URL，下次直连；连不上时自动回退原始地址重试 |
| 点开书后目录为空 / 迷路为空 | `FYNetwork.mm`、`FYNetwork.h`、`FYViewControllers.mm` | 新增 `extractDirectoryItems:` 容错提取章节列表（兼容 item_data_list / items / chapters / list / data）；修复 `_items` ivar 内存管理（加 retain） |
| 排行榜加载不出来 | `FYNetwork.mm` | `homeRecommend`/`rankBooks` 复用容错解析，配合 `extractDirectoryItems` 更稳定 |
| UI 丑、原生态 | `FYTheme.mm` | `canvas` 改为米白 `#FAF8F3`（护眼纸质感）；`surface` 改为暖色卡片底 `#FFFFFE` |
| 底栏不像网页版 | `FYReaderVC.mm` | 阅读页底部工具条改为：目录 / 缓存 / 模式 / 设置，布局更对齐 |
| 翻页模式选择（iread/fqapp 风格） | `FYReaderVC.mm` | 新增三种模式切换：滚动 / 分页 / 仿真书，底部加“模式”按钮，设置自动保存偏好 |
| 整本书离线缓存 | `FYReaderVC.mm`、`FYOfflineStore.mm` | 底部工具条“缓存”按钮，分批拉取全书章节并保存本地，断网也能读 |
| 按钮点不了 / 滚动书列表闪退 | `FYBookCell.mm`（上轮已修复） | ivar 由 autorelease 改为 alloc/init，与 dealloc 中 release 配对，修复双重释放 |
| QQ 登录无法使用 | `QQLoginVC.mm`、`QQLoginVC.h` | 登录改为轮询等待 WebSocket 连通（最多 8 秒，每 0.8 秒检查），移除对 `get_login_info` 的硬依赖，WebSocket 连通即视为登录成功并跳转主界面 |
| 书架“已更新”角标 | `FYViewControllers.mm` | 书架单元格显示“● 已缓存 / ○ 在线阅读”状态 |
| 版本号 | `FYViewControllers.mm` | 我的页显示从 v0.3.0 更新为 v0.3.2（与 IPA 版本一致） |

## 注意事项

- 构建必须在 macOS 上进行（Windows 环境无 Theos/Xcode，无法编译 armv7 IPA）。
- `AGENT_GITHUB_TOKEN.txt` 已加入 `.gitignore`，不会被提交到仓库。
- iPhone 4s 必须越狱并安装 AppSync 才能安装越狱 IPA。
