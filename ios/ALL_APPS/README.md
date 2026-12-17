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
  - 枫阅：UIKit / Foundation / CoreGraphics
  - QQ：UIKit / Foundation / CoreGraphics / **CFNetwork / Security**
- 加 `-Wl,-undefined,dynamic_lookup`（越狱机运行时动态查找 UIKit 私有符号）
- ldid 不可用时可跳过签名，生成未签名 IPA（越狱机 + AppSync 安装）

## QQ 客户端连接信息

- OneBot（neronet）：正向 WebSocket `ws://localhost:3001`，HTTP `http://localhost:3000`
- Token：`Hi03VDYw4rXSmfmnQ6mOTEtXewSqR1_sfYZICYzGeSw`
- 应用内登录页默认值：QQ `3870092769`，密码 `123321456654`
- 登录页 also 可填 host/port/token（默认 localhost:3001）

## 枫阅客户端

- 服务器地址默认在"我的 → 服务器地址"配置（指向枫阅后端，如 `http://4s.148368.xyz:8091`）
- 四个 Tab：书城 / 排行 / 书架 / 我的

## GitHub Actions（可选）

仓库已有两个独立工作流：
- `.github/workflows/build-ipa.yml` → 枫阅
- `.github/workflows/build-qq.yml` → QQ

如需统一工作流，可基于 `build_all.sh` 新建一个 job，一次产出两个 artifact。

---

生成日期：2026-12-17
