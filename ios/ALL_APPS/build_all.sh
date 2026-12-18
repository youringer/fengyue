#!/bin/bash
# 枫阅 + QQ 第三方客户端 IPA 统一构建脚本
# 用法：在 macOS（Xcode 已装）上运行  bash build_all.sh
# 输出：out/Fengyue.ipa 和 out/QQClient.ipa

set -e

# 优先用 theos 的 iOS 9.3 SDK（支持 armv7 / iPhone 4s）；Xcode 14+ 自带 SDK 已移除 armv7
THEOS_SDK="$HOME/theos/sdks/iPhoneOS9.3.sdk"
if [ -d "$THEOS_SDK" ]; then
  SDK="$THEOS_SDK"
  echo "使用 iOS 9.3 SDK (armv7): $SDK"
else
  echo "未找到 $THEOS_SDK，尝试下载..."
  mkdir -p "$HOME/theos/sdks"
  git clone --depth 1 https://github.com/theos/sdks.git /tmp/theos_sdks 2>/dev/null || true
  [ -d /tmp/theos_sdks/iPhoneOS9.3.sdk ] && cp -r /tmp/theos_sdks/iPhoneOS9.3.sdk "$HOME/theos/sdks/"
  SDK="$THEOS_SDK"
fi
if [ ! -d "$SDK" ]; then
  echo "iOS 9.3 SDK 不可用，回退到 Xcode SDK（注意：Xcode 14+ 不支持 armv7）"
  SDK=$(xcrun -sdk iphoneos -show-sdk-path)
fi
echo "iOS SDK: $SDK"
test -d "$SDK" || { echo "找不到 iOS SDK"; exit 1; }
# 老 SDK 缺失 liblaunch.tbd，补齐
cp "$SDK/usr/lib/system/libcache.tbd" "$SDK/usr/lib/liblaunch.tbd" 2>/dev/null || true
sed -i '' 's|/usr/lib/system/libcache.dylib|/usr/lib/system/liblaunch.dylib|g' "$SDK/usr/lib/liblaunch.tbd" 2>/dev/null || true

# ldid 签名（可选，失败则跳过）
if ! command -v ldid >/dev/null 2>&1; then
  brew install ldid 2>/dev/null || true
fi
SIGN=0
command -v ldid >/dev/null 2>&1 && SIGN=1

OUT="$(cd "$(dirname "$0")" && pwd)/out"
mkdir -p "$OUT"

# ===== 通用编译函数：build_app <源码目录> <可执行名> <源文件列表> <bundle-id> =====
build_app() {
  local SRCDIR="$1" EXE="$2" VER="$3"
  shift 3
  local SRCS=("$@")
  echo ""
  echo "========== 编译 $EXE =========="
  cd "$SRCDIR"
  rm -f *.o "$EXE"

  # 编译
  clang++ -target armv7-apple-ios6.0 -miphoneos-version-min=6.0 -arch armv7 \
    -isysroot "$SDK" -I. -O2 -fobjc-abi-version=2 -c "${SRCS[@]}" || { echo "$EXE 编译失败"; return 1; }

  # 链接（QQ 客户端需要 CFNetwork/Security/Foundation 框架）
  # 关键：不能用 -undefined dynamic_lookup！它会让 _OBJC_CLASS_$_NSMutableURLRequest
  # 等 ObjC 类符号不写入加载链，iOS6 启动时 dyld 去错误的框架里找符号 → SIGTRAP 崩溃。
  # 必须显式链接所有用到的框架，让链接器解析所有符号（缺框架会在编译期暴露）。
  local FRAMES="-framework UIKit -framework Foundation -framework CoreGraphics -framework QuartzCore -framework CoreFoundation"
  if [ "$EXE" = "QQClient" ]; then
    FRAMES="$FRAMES -framework CFNetwork -framework Security -framework SystemConfiguration"
  fi
  # 合并双方优点：远端的 -arch armv7 / -L SDK/usr/lib + 我的 -F / -lobjc / 显式框架；
  # 关键：绝不加 -undefined dynamic_lookup（会导致 QQClient iOS6 启动 SIGTRAP 崩溃）。
  clang++ -target armv7-apple-ios6.0 -miphoneos-version-min=6.0 -arch armv7 \
    -isysroot "$SDK" -F"$SDK/System/Library/Frameworks" -L"$SDK/usr/lib" \
    $FRAMES -lobjc -lc++ \
    *.o -o "$EXE" || { echo "$EXE 链接失败"; return 1; }

  file "$EXE" 2>/dev/null || true
  if [ "$SIGN" = "1" ]; then
    ldid -S "$EXE" && echo "$EXE 已签名" || echo "$EXE 签名失败（跳过）"
  fi

  # 打包 IPA
  local APP="$EXE.app"
  rm -rf "../Payload" && mkdir -p "../Payload/$APP"
  cp "$EXE" "../Payload/$APP/$EXE"
  cp Resources/Info.plist "../Payload/$APP/Info.plist"
  chmod +x "../Payload/$APP/$EXE"
  (cd .. && zip -qr "$EXE.ipa" Payload)
  cp "../$EXE.ipa" "$OUT/$EXE.ipa"
  echo "$EXE IPA 已生成: $OUT/$EXE.ipa ($(du -h "$OUT/$EXE.ipa" | cut -f1))"
}

# ===== 编译枫阅 =====
build_app "FengyueTheos" "Fengyue" "main.mm" \
  main.mm FYAppDelegate.mm FYNetwork.mm FYOfflineStore.mm \
  FYViewControllers.mm FYReaderVC.mm FYTheme.mm FYBookCell.mm

# ===== 编译 QQ 客户端 =====
build_app "QQClient" "QQClient" "main.mm" \
  main.mm AppDelegate.mm QQLoginVC.mm QQNetwork.mm QQContactVC.mm QQChatVC.mm QQMessage.mm

echo ""
echo "========== 全部完成 =========="
ls -lh "$OUT"/*.ipa
