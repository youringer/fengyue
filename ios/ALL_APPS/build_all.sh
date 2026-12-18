#!/bin/bash
# 枫阅 + QQ 第三方客户端 IPA 统一构建脚本
# 用法：在 macOS（Xcode 已装）上运行  bash build_all.sh
# 输出：out/Fengyue.ipa 和 out/QQClient.ipa

set -e

SDK=$(xcrun -sdk iphoneos -show-sdk-path)
echo "iOS SDK: $SDK"
test -d "$SDK" || { echo "找不到 iOS SDK，请先安装 Xcode"; exit 1; }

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
  clang++ -target armv7-apple-ios6.0 -miphoneos-version-min=6.0 \
    -isysroot "$SDK" -I. -O2 -c "${SRCS[@]}" || { echo "$EXE 编译失败"; return 1; }

  # 链接（QQ 客户端需要 CFNetwork/Security/Foundation 框架）
  # 关键：不能用 -undefined dynamic_lookup！它会让 _OBJC_CLASS_$_NSMutableURLRequest
  # 等 ObjC 类符号不写入加载链，iOS6 启动时 dyld 去错误的框架里找符号 → SIGTRAP 崩溃。
  # 必须显式链接所有用到的框架，让链接器解析所有符号（缺框架会在编译期暴露）。
  local FRAMES="-framework UIKit -framework Foundation -framework CoreGraphics -framework QuartzCore -framework CoreFoundation"
  if [ "$EXE" = "QQClient" ]; then
    FRAMES="$FRAMES -framework CFNetwork -framework Security -framework SystemConfiguration"
  fi
  clang++ -target armv7-apple-ios6.0 -miphoneos-version-min=6.0 \
    -isysroot "$SDK" -F"$SDK/System/Library/Frameworks" \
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
