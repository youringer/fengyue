# QQ 第三方 IPA 客户端 — 构建与安装说明

## 概述

基于 OneBot / neronet 的第三方 QQ iOS 客户端，兼容 iPhone 4s（iOS 6/9，ARMv7）。

- 登录方式：应用内账号密码登录（默认 QQ 3870092769，密码 123321456654）
- OneBot 连接：ws://localhost:3001，HTTP http://localhost:3000，Token `Hi03VDYw4rXSmfmnQ6mOTEtXewSqR1_sfYZICYzGeSw`
- 功能：私聊收发、群聊收发、好友/群列表、QQ 登录状态显示

## 源码位置

`E:/fengyue/ios/QQClient/` — 8 个 `.mm`/`.h` 文件 + `Resources/Info.plist`

| 文件 | 说明 |
|------|------|
| `main.mm` | UIApplicationMain 入口 |
| `AppDelegate.mm/.h` | TabBarController（联系人 + 消息），默认显示 QQLoginVC |
| `QQLoginVC.mm/.h` | 应用内登录页，默认值 host=localhost port=3001 token=... qq=3870092769 pw=123321456654 |
| `QQNetwork.mm/.h` | CFStream WebSocket 实现（iOS6 兼容），httpPost 调用 OneBot API，心跳/重连 |
| `QQContactVC.mm/.h` | 好友/群列表，调用 get_friend_list/get_group_list |
| `QQChatVC.mm/.h` | 聊天页，send_private_msg/send_group_msg，WebSocket 消息监听，CQ 码原样保留 |
| `QQMessage.mm/.h` | 消息模型，CQ 码原样保留 |
| `Resources/Info.plist` | Bundle ID `com.fengyue.qqclient`，版本 0.1.0，UIRequiredDeviceCapabilities armv7 |

## 构建方式（GitHub Actions）

- 工作流：`.github/workflows/build-qq.yml`
- 环境：macos-13 + Xcode 14，clang++ 直接编译 armv7，ldid 签名
- 触发：push 到 main 或 workflow_dispatch
- 输出 artifact：`QQClient-IPA`

### 当前状态

GitHub Actions 的 macOS runner 长期处于 **queued** 状态，未分配，IPA 尚未成功构建。本地无 macOS/Xcode 环境，无法交叉编译真正的 armv7 二进制。

`E:/fengyue/downloads/QQClient-v0.1.0.ipa` 当前是 **IPA 文件结构占位符**（包含正确的 Info.plist 和 bundle ID，但可执行文件不是真正的 armv7 二进制），仅用于让 itms-services 安装入口不再返回 null。

真正的 QQ IPA 需要 GitHub Actions 构建成功后，下载 artifact 覆盖此文件。

## itms-services 一键安装（网站端）

- 安装页：`http://127.0.0.1:8091/installqq`
- Manifest 路由：`/manifestqq.plist?url=/ipa/QQClient-v0.1.0.ipa`
- IPA 下载：`/ipa/QQClient-v0.1.0.ipa`
- itms-services 链接：`itms-services://?action=download-manifest&url=http://你的域名/manifestqq.plist?url=/ipa/QQClient-v0.1.0.ipa`

### manifest plist 元数据（QQ 专用）

bundle-identifier: `com.fengyue.qqclient`
bundle-version: `0.1.0`
title: `Fengyue QQ`

（已修复 `manifest_plist()` 原硬编码枫阅参数的 bug，QQ 路由现传入正确的 QQ 元数据）

### 关键 bug 修复：itms-services 返回 null（2026-12-17）

**根因**：iOS 的 itms-services 要求 plist 地址与 IPA 地址必须是**绝对 URL（http/https）**。原代码生成的是相对路径（`/manifest.plist?...`、`/ipa/...`），iOS 无法解析，点击安装直接返回 null。番茄（枫阅）安装同样中招。

**修复**（均在 `site_v5.py`）：
- `Handler._base_url()`：根据请求 Host 生成绝对 URL 前缀；Host 含 `148368` 用 https，否则 http（4s.148368.xyz 外网域名走 https）
- `install_page` / `install_qq_page` / `install_remote_page` / `browsers_page` / `itms_link` 增加 `base` 参数，itms 链接与 plist URL 均用绝对地址
- `/manifest.plist` / `/manifestqq.plist` 路由：`url` 参数若为相对路径则拼上 base 转成绝对
- 所有 URL 编码用 `quote(..., safe='')` 完整编码，兼容 iOS

**验证**（模拟 Host: 4s.148368.xyz）：
- itms 链接：`itms-services://?action=download-manifest&url=https%3A%2F%2F4s.148368.xyz%2Fmanifestqq.plist%3Furl%3Dhttps%253A%252F%252F4s.148368.xyz%252Fipa%252FQQClient-v0.1.0.ipa`
- manifest IPA 地址：`https://4s.148368.xyz/ipa/QQClient-v0.1.0.ipa`
- 均已是绝对 URL，8091 服务已重启生效

## 后续步骤

1. 等 GitHub Actions QQ CI 构建成功（Run #50040414476），下载 artifact `QQClient-IPA`
2. 将 IPA 保存为 `E:/fengyue/downloads/QQClient-v0.1.0.ipa`，覆盖当前占位符
3. 无需重启服务，itms-services 安装即可使用真实 IPA

## 下载直链示例

- IPA：`http://你的域名/ipa/QQClient-v0.1.0.ipa`
- Manifest：`http://你的域名/manifestqq.plist?url=/ipa/QQClient-v0.1.0.ipa`
- 安装：`itms-services://?action=download-manifest&url=http://你的域名/manifestqq.plist?url=/ipa/QQClient-v0.1.0.ipa`

---

文档版本：1.0（2026-12-17）
