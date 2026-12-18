# 枫阅 + QQ 客户端 IPA 统一编译包

两个 iOS App 源码已合并到本目录，供一次性编译。目标：iPhone 4s / iOS 6 / armv7。

## 目录结构

```
ALL_APPS/
├── build_all.sh          # 统一构建脚本（编译两个 IPA）
├── FengyueTheos/         # 枫阅小说阅读器（Bundle: com.fengyue.reader, v0.3.0）
│   ├── *.mm / *.h        # 8 个源文件
│   └── Resources/Info.plist
└── QQClient/             # QQ 第三方客户端（Bundle: com.fengyue.qqclient, v0.1.0）
    ├── *.mm / *.h        # 7 个源文件
    └── Resources/Info.plist
```

## 编译方法（macOS + Xcode）

```bash
cd ios/ALL_APPS
bash build_all.sh
```

输出：
- `out/Fengyue.ipa` — 枫阅小说阅读器
- `out/QQClient.ipa` — QQ 第三方客户端

脚本自动完成：clang++ armv7 编译 → 链接 → ldid 签名（可用则签）→ 打包 IPA。

## 编译要点

- 目标：`-target armv7-apple-ios6.0 -miphoneos-version-min=6.0 -isysroot <iPhoneOS.sdk>`
- 链接框架：
  - 枫阅：UIKit / Foundation / CoreGraphics / QuartzCore / CoreFoundation
  - QQ：UIKit / Foundation / CoreGraphics / QuartzCore / CoreFoundation / **CFNetwork / Security / SystemConfiguration**
- **绝对不要加 `-Wl,-undefined,dynamic_lookup`**（2026-12-18 崩溃日志确认：它会导致 `_OBJC_CLASS_$_NSMutableURLRequest` 等 ObjC 类符号不写入加载链，iOS6 dyld 启动去错误框架找符号 → QQClient 启动即 SIGTRAP 崩溃）。必须显式链接所有用到的框架，让链接器解析全部符号。
- **务必用 ldid 签名**（`ldid -S <可执行文件>`），否则 iOS 上直接闪退。未签名 IPA 仅在越狱 + AppSync 下可运行。
  - ldid 安装：`brew install ldid`，或下载 `https://github.com/icyer/ldid/releases/download/v1.5.2/ldid-macos-x86_64`
  - 已有 IPA（Fengyue-v0.3.0）已带 LC_CODE_SIGNATURE ldid 伪签名，架构 armv7（cputype=12/sub=9），静态分析无明显缺陷。

## ⚠️ 重要：已修复的源码，勿回退

- `FengyueTheos/FYOfflineStore.mm` 的 `addFavorite:info:` 已用 `FYPlistSafe()` 过滤 NSNull。
  **原因**：后端书籍 JSON 含 NSNull，直接存入 NSUserDefaults 会失败，导致"加入书架点了没反应"。编译前确认此修复在（搜 `FYPlistSafe`）。
- 网页端书架另有一套 localStorage 逻辑（在 site_v5.py），与本目录无关。

## QQ 客户端连接信息

- OneBot（neronet）：正向 WebSocket `ws://localhost:3001`，HTTP `http://localhost:3000`
- Token：`Hi03VDYw4rXSmfmnQ6mOTEtXewSqR1_sfYZICYzGeSw`
- 应用内登录页默认值：QQ `3870092769`，密码 `123321456654`
- 登录页 also 可填 host/port/token（默认 localhost:3001）

## 枫阅客户端

- 服务器地址默认在"我的 → 服务器地址"配置（指向枫阅后端，如 `http://4s.148368.xyz:8091`）
- 四个 Tab：书城 / 排行 / 书架 / 我的

## 闪退排查现状（枫阅 IPA）

用户反馈枫阅 IPA "打开后闪退"，静态排查结论：
- 架构正确：armv7（Mach-O 32-bit, cputype=12/sub=9）
- 签名存在：含 `LC_CODE_SIGNATURE`（ldid 伪签名）
- Info.plist 完整（CFBundleExecutable=Fengyue, MinimumOSVersion=6.0）
- 内存使用克制：纯色封面小图（54x72）、启动仅 4 个空 VC，无启动期内存炸弹

**静态分析未发现确定缺陷**。闪退需真机 crash log（设置→隐私→分析与改进→分析数据，找 Fengyue 的 .ips/.crash）才能精确定位。请编译新版本时保留符号，便于符号化崩溃栈。

## GitHub Actions（可选）

仓库已有两个独立工作流：
- `.github/workflows/build-ipa.yml` → 枫阅
- `.github/workflows/build-qq.yml` → QQ

如需统一工作流，可基于 `build_all.sh` 新建一个 job，一次产出两个 artifact。注意 GitHub 免费账户的 macOS runner 可能长时间排队。

---

生成日期：2026-12-17（更新于 20:50，含书架修复与闪退排查结论）
