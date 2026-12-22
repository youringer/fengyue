# 枫阅 (Fengyue) iOS IPA 构建文档（Ubuntu 版）

本文档用于在 Ubuntu 机器上编译枫阅 iOS 原生 App 并打包 IPA，适合无 macOS 环境下的交叉编译场景。

## 1. 项目概览

- 项目根目录：`E:\fengyue`（Windows）/ 可克隆到任意 Linux 路径
- GitHub 仓库：`youringer/fengyue`
- 应用版本：v0.3.0
- 目标架构：armv7（兼容 iPhone 4s，iOS 6.0+）
- 语言：Objective-C++（`.mm`）
- 主入口：`ios/FengyueTheos/main.mm`

## 2. 源码文件清单（全部在 `ios/FengyueTheos/`）

| 文件 | 说明 |
|------|------|
| `main.mm` | 应用入口 |
| `FYAppDelegate.mm/.h` | AppDelegate |
| `FYNetwork.mm/.h` | 网络层 |
| `FYOfflineStore.mm/.h` | 离线存储 |
| `FYViewControllers.mm/.h` | 视图控制器（含省电模式 sleep timer） |
| `FYReaderVC.mm/.h` | 阅读器 VC |
| `FYTheme.mm/.h` | 主题 |
| `FYBookCell.mm/.h` | 书卡单元 |
| `Resources/Info.plist` | 应用清单（Bundle ID: `com.fengyue.reader`） |

## 3. 环境准备（Ubuntu）

### 3.1 安装基础工具

```bash
sudo apt update
sudo apt install -y build-essential clang curl wget zip unzip git
```

### 3.2 获取 iOS SDK（关键）

交叉编译需要 iOS SDK。推荐从 macOS 拷贝，或从公开镜像下载 iOS 9.3/6.0 SDK。

**方案 A：从 macOS 拷贝（推荐）**
将 macOS 上的 SDK 拷贝到 Ubuntu：
```
/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk
```
拷贝到 Ubuntu 的 `~/ios-sdk/iPhoneOS.sdk`。

**方案 B：下载公开 SDK**
```bash
mkdir -p ~/ios-sdk
cd ~/ios-sdk
wget https://github.com/phoen3x/iOS-SDKs/releases/download/9.3/iPhoneOS9.3.sdk.tar.bz2
tar xjf iPhoneOS9.3.sdk.tar.bz2
```

设置环境变量：
```bash
export IOS_SDK=~/ios-sdk/iPhoneOS.sdk
export IPHONEOS_DEPLOYMENT_TARGET=6.0
```

### 3.3 安装 ldid（代码签名工具）

ldid 用于给 Mach-O 文件做伪签名，使其可在越狱 iOS 上运行。

```bash
# 方案 1：编译安装
git clone https://github.com/icyer/ldid.git
cd ldid
./make.sh
sudo cp ldid /usr/local/bin/

# 方案 2：直接下载预编译二进制（x86_64 Linux）
curl -L -o /usr/local/bin/ldid https://github.com/icyer/ldid/releases/download/v1.5.2/ldid-linux-x86_64
chmod +x /usr/local/bin/ldid

ldid -V  # 验证
```

如果无法安装 ldid，可跳过签名步骤（生成未签名 IPA，仅限越狱机 + AppSync 安装）。

## 4. 克隆源码

GitHub 直连可能不稳定，建议使用 gh-proxy：

```bash
git clone https://v4.gh-proxy.org/https://github.com/youringer/fengyue.git
cd fengyue
```

或使用 PAT 推送：
```bash
TOKEN=$(printf "protocol=https\nhost=github.com\n\n" | git credential fill | grep password | cut -d= -f2)
git remote set-url origin "https://youringer:${TOKEN}@v4.gh-proxy.org/https://github.com/youringer/fengyue.git"
```

## 5. 编译步骤

在 `ios/FengyueTheos/` 目录下执行：

### 5.1 编译所有 .mm 文件

```bash
cd ios/FengyueTheos

SDK="$IOS_SDK"

clang++ -target armv7-apple-ios6.0 -miphoneos-version-min=6.0 \
  -isysroot "$SDK" -I. -O2 \
  -c main.mm FYAppDelegate.mm FYNetwork.mm FYOfflineStore.mm \
  FYViewControllers.mm FYReaderVC.mm FYTheme.mm FYBookCell.mm
```

预期输出：生成 `main.o FYAppDelegate.o FYNetwork.o FYOfflineStore.o FYViewControllers.o FYReaderVC.o FYTheme.o FYBookCell.o`。

### 5.2 链接生成可执行文件

> **重要（iOS6 闪退根因）**：不要使用 `-Wl,-undefined,dynamic_lookup`。
> 该选项会让 dyld 在运行时把 `NSMutableURLRequest` 等 Objective-C 类符号错误绑定到
> CFNetwork，导致 iOS 6.1 真机一启动就 SIGTRAP 崩溃。必须用**显式框架绑定** +
> cctools-port 自建的 ld64 链接器。

```bash
# 先解压仓库自带的 iOS6 工具链（ld64 + ldid + 依赖 so）
TC="$PWD/ios/toolchain/ios6-toolchain-unpacked"
mkdir -p "$TC" && tar xzf ios/toolchain/ios6-toolchain.tar.gz -C "$TC"
export LD_LIBRARY_PATH="$TC/lib"
LD="$TC/bin/arm-apple-darwin11-ld"

clang++ -target armv7-apple-ios6.0 -miphoneos-version-min=6.0 -arch armv7 \
  -isysroot "$SDK" -F"$SDK/System/Library/Frameworks" -fuse-ld="$LD" \
  -framework UIKit -framework Foundation -framework CoreGraphics \
  -framework QuartzCore -framework CoreFoundation -framework ImageIO \
  -lobjc -lc++ *.o -o Fengyue
```

预期输出：生成 `Fengyue` 可执行文件（ARMv7 Mach-O）。可用
`$TC/bin/arm-apple-darwin11-otool -L Fengyue` 确认符号都绑定到 Foundation/UIKit 而非 CFNetwork。

验证：
```bash
file Fengyue
# 应显示类似：Mach-O executable armv7
```

### 5.3 代码签名（ldid）

```bash
if command -v ldid >/dev/null 2>&1; then
  ldid -S Fengyue
  echo "签名完成"
else
  echo "跳过签名（未安装 ldid）"
fi
```

### 5.4 打包 IPA

```bash
rm -rf ../Payload && mkdir -p ../Payload/Fengyue.app
cp Fengyue ../Payload/Fengyue.app/Fengyue
cp Resources/Info.plist ../Payload/Fengyue.app/Info.plist
chmod +x ../Payload/Fengyue.app/Fengyue

cd ..
zip -qr Fengyue.ipa ../Payload
```

生成 `fengyue/Fengyue.ipa`。

## 6. 上传到 GitHub Release

### 6.1 创建 Release 并上传 IPA

```bash
# 安装 gh CLI（可选，或直接用 curl 调用 GitHub API）
# 使用 gh release
gh release create v0.3.0 Fengyue.ipa \
  --title "枫阅 IPA 原生版 v0.3.0" \
  --notes "枫阅 iOS 原生版 v0.3.0（Objective-C UIKit，非套壳），兼容 iPhone 4s（iOS 6/9，ARMv7）。

- 四 Tab：书城/搜索/书架/我的，fqapp 风格 Masthead + 彩色封面书卡片
- 原生分页阅读：字号/行距/夜间、进度记忆自动跳已读
- 离线缓存整本书，断网可读
- 新增「省电模式」：黑白墨水屏主题 + 禁用动画/转场，OLED/墨水屏更省电
- 可越狱机安装。服务器地址在「我的」里配置。"
```

### 6.2 获取 IPA 下载直链

Release 上传后，IPA 直链形如：
```
https://github.com/youringer/fengyue/releases/download/v0.3.0/Fengyue.ipa
```

## 7. 在线安装配置（itms-services）

在网站（`site_v5.py`）中配置 `manifest.plist` 和 `itms-services` 安装链接，供 iOS 一键安装。

`manifest.plist` 示例：
```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>items</key>
	<array>
		<dict>
			<key>assets</key>
			<array>
				<dict>
					<key>kind</key><string>software-package</string>
					<key>url</key><string>https://你的域名/ipa/Fengyue-v0.3.0.ipa</string>
				</dict>
			</array>
			<key>metadata</key>
			<dict>
				<key>bundle-identifier</key><string>com.fengyue.reader</string>
				<key>bundle-version</key><string>0.3.0</string>
				<key>kind</key><string>software</string>
				<key>title</key><string>枫阅</string>
			</dict>
		</dict>
	</array>
</dict>
</plist>
```

安装链接：
```
itms-services://?action=download-manifest&url=https://你的域名/manifest.plist?url=/ipa/Fengyue-v0.3.0.ipa
```

## 8. 常见问题

### Q: `ld: file not found: /usr/lib/system/liblaunch.dylib for architecture armv7`
A: 使用 `-isysroot` 指向完整的 iOS SDK，不要使用系统 `/usr/lib` 路径。

### Q: `-arch armv7` 不被支持
A: 现代 clang 不支持 `-arch armv7`，改用 `-target armv7-apple-ios6.0`。

### Q: `use of undeclared identifier '_sleepSeconds'`
A: 确保 `FYViewControllers.mm` 中已声明 `_sleepSeconds`、`_sleepTimer` ivar 及 `stopSleepTimer` 方法（已在最新代码中修复）。

### Q: 链接时报找不到框架
A: 添加 `-F"$SDK/System/Library/Frameworks"` 和 `-framework UIKit -framework Foundation -framework CoreGraphics`，以及 `-lobjc -lc++`。

## 9. 文件结构参考

```
fengyue/
├── site_v5.py                  # 网页后端（端口 8091）
├── token.txt                   # 后端 API Token：fengyue2026
├── ios/
│   └── FengyueTheos/
│       ├── main.mm
│       ├── FYAppDelegate.mm/.h
│       ├── FYNetwork.mm/.h
│       ├── FYOfflineStore.mm/.h
│       ├── FYViewControllers.mm/.h
│       ├── FYReaderVC.mm/.h
│       ├── FYTheme.mm/.h
│       ├── FYBookCell.mm/.h
│       └── Resources/
│           └── Info.plist
├── .github/workflows/build-ipa.yml   # GitHub Actions 构建流程
└── IPA_BUILD_GUIDE_UBUNTU.md         # 本文档
```

## 10. 后续交付

编译完成后，请将以下内容交回：
1. `Fengyue.ipa` 文件（或上传到 GitHub Release 并给出直链）
2. 编译日志（如有错误）
3. `manifest.plist` 内容（如需在线安装）

## 11. GitHub Actions CI（与本地相同的 Ubuntu 配置）

`.github/workflows/build-ipa.yml` 与 `build-qq.yml` 已改为 **`ubuntu-24.04`**，
使用与本地验证完全一致的工具链，CI 直接产出可在 iOS 6.1.3 真机运行的包：

| 项 | 配置 |
|----|------|
| Runner | `ubuntu-24.04`（自带 clang-18） |
| SDK | `itsMaz1n/ios-sdk` 稀疏克隆 `iPhoneOS6.1.sdk` |
| 链接器 | 仓库自带 `ios/toolchain/ios6-toolchain.tar.gz`（自建 cctools-port ld64 + ldid） |
| 编译 | `clang++-18 -target armv7-apple-ios6.0 -miphoneos-version-min=6.0 -arch armv7 -fobjc-abi-version=2` |
| 链接 | 显式框架 + `-fuse-ld=<ld64>`，**无 `-undefined dynamic_lookup`** |
| 签名 | `ldid -S` 伪签名 |
| 版本 | 从 `Info.plist` 的 `CFBundleVersion` 动态读取，作为 Release tag |

这样 CI 产物与本地交付版二进制级一致（枫阅 SHA `88603aaa...`、QQ `e3b46904...`），
不再需要构建后手动覆盖 Release 资产。

---
文档版本：1.1（2026-12-22，CI 改用 Ubuntu 同款 iOS6 工具链）