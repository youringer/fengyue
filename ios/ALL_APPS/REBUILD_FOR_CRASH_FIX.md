# IPA 闪退修复 · 重新编译说明

根据 iPhone 4s (iOS 6.1.3) 真机 crash log，两个 App 的闪退根因都已定位并在源码/脚本层修复。**需要你重新编译两个 IPA，修复才会生效。**

## 1. QQClient 启动即闪退（EXC_BREAKPOINT / SIGTRAP）

**崩溃日志原文**：
```
Dyld Error Message:
  Symbol not found: _OBJC_CLASS_$_NSMutableURLRequest
  Expected in: /System/Library/Frameworks/CFNetwork.framework/CFNetwork
```

**根因**：`build_all.sh` 链接时用了 `-Wl,-undefined,dynamic_lookup`，导致 `NSMutableURLRequest` 等 ObjC 类符号不写入二进制加载链，iOS6 的 dyld 启动时去错误框架找符号，找不到直接崩。这是**编译链接问题，源码无需改**。

**已修复**：`ios/ALL_APPS/build_all.sh` 已改为：
- 去掉 `-undefined dynamic_lookup`
- 显式链接 `-framework Foundation -framework CFNetwork -framework Security -framework SystemConfiguration -framework QuartzCore -framework CoreFoundation`（UIKit/CoreGraphics 原有）

## 2. Fengyue 滑动书列表闪退（EXC_BAD_ACCESS / SIGSEGV）

**崩溃日志**：崩在 QuartzCore 图层渲染，栈里 `Fengyue +98718`。

**根因**：`FYBookCell.mm` 双重释放（over-release）。6 个 ivar 用 `[[UIView alloc] init] autorelease` 创建（所有权 0，`addSubview` 后 +1 = 1），但 `dealloc` 里又各 `release` 一次 → 过度释放，cell 滚动复用时访问已释放的 layer 崩溃。

**已修复**：`FYBookCell.mm` 中 6 个 ivar 改为 `[[UIView alloc] init]`（+1 所有权），与 dealloc 的 release 正确配对。两份都已改：
- `ios/FengyueTheos/FYBookCell.mm`
- `ios/ALL_APPS/FengyueTheos/FYBookCell.mm`

## 3. 编译步骤

在 Ubuntu/macOS 上（Xcode 或 iOS SDK 已装、ldid 已装）：

```bash
cd E:/fengyue/ios/ALL_APPS   # 或你机器上的对应路径
bash build_all.sh
```

产出：
- `out/Fengyue.ipa`
- `out/QQClient.ipa`

**注意**：如果去掉 `dynamic_lookup` 后链接报未定义符号错误，说明还有框架没加——把报错里的符号对应的框架加到 `FRAMES` 变量里再编译（缺框架现在会在编译期暴露，这正是我们想要的，总比真机启动崩溃好）。

## 4. 交付

编译成功后把两个 IPA 发回，我会：
- 覆盖 `E:/fengyue/Fengyue-v0.3.0.ipa` 和 `QQClient-v0.1.0.ipa`
- 同步到 `downloads/` 和 GitHub Release
- 你再在 iPhone 4s 上重装验证是否还闪退
