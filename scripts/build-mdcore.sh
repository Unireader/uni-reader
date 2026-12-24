#!/bin/bash
# 准备 Markdown 引擎包 markdown-engine-native（Swift 包 MarkdownEngineNative + Rust 核心的预编译库）。
#
# 🔴 **xcodegen / xcodebuild 之前先跑一次**：bash scripts/build-mdcore.sh
#    project.yml 按本地路径引用 build/mdcore/src 这个包，包里的 binaryTarget 指向它自己编出来的
#    apple/CMarkdownEngineNative.xcframework——Xcode 解析包时这个文件就得已经在，所以不能放进编译前的脚本阶段。
#    没有改动时一两秒跑完（cargo 不重编、库没变不重新打包），scripts/release.sh / package.sh 开头会自动跑。
#
# 🔴 版本钉在下面的 MDCORE_TAG（相当于 SPM 的 exactVersion），升级引擎只改这一行。
#    源码单独检出到 build/mdcore/src，**不碰** ../markdown-engine-native 那个开发目录（那里随时有没发布的改动）。
#
# 第一次跑会从 GitHub 克隆（联网）；cargo 一律离线，依赖用 ~/.cargo 里已有的缓存。
# 缓存里缺依赖时按报错提示在 build/mdcore/src 里跑一次 scripts/fetch-deps.sh。
# 预编译库含 arm64 + x86_64（正式包是通用包），两个 Rust 目标都要装：rustup target add aarch64-apple-darwin x86_64-apple-darwin
#
# iOS 版（ios/，docs/IOS-PLAN.md）用同一份预编译库：装了 iOS 的三个 Rust 目标就一起编进去，没装就只有 macOS（只编 Mac 版够用）。
#   rustup target add aarch64-apple-ios aarch64-apple-ios-sim aarch64-apple-ios-macabi
#
# --android：再编安卓用的 libmdcore.so（android/ 工程把 build/mdcore/src/android/markdown-engine 当模块引用，
#   docs/ANDROID-MDCORE-PLAN.md §2.1）。编安卓前跑这个；要安卓 SDK + NDK、cargo-ndk、rustup 的 aarch64-linux-android 目标。
#   不带时只编 Mac 的预编译库（发布 / 自测 / CI 都不带）。
set -euo pipefail

ANDROID=0
[ "${1:-}" = "--android" ] && ANDROID=1

MDCORE_TAG="v0.53.0"
MDCORE_URL="https://github.com/markdown-engine-native/markdown-engine-native.git"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/build/mdcore/src"
export PATH="$HOME/.cargo/bin:$PATH"

command -v cargo >/dev/null || { echo "error: 找不到 cargo（Rust 工具链），见 docs/agents/BUILD-DETAILS.md「markdown-engine-native」"; exit 1; }

# ── 1. 检出钉住的 tag ──────────────────────────────────────────────
current=""
if [ -d "$SRC/.git" ]; then
  current="$(git -C "$SRC" describe --tags --exact-match 2>/dev/null || true)"
fi
if [ "$current" != "$MDCORE_TAG" ]; then
  echo "mdcore: 检出 $MDCORE_TAG → $SRC"
  rm -rf "$SRC"
  mkdir -p "$(dirname "$SRC")"
  git clone --quiet --depth 1 --branch "$MDCORE_TAG" "$MDCORE_URL" "$SRC"
fi
if [ -n "$(git -C "$SRC" status --porcelain --untracked-files=no)" ]; then
  echo "error: $SRC 里的源码被改过（应当是 $MDCORE_TAG 原样）。删掉这个目录重跑本脚本。"
  exit 1
fi

# ── 2. 编预编译库（引擎自带的脚本：离线、增量）────────────────────────
# 有 iOS 目标就每次都带上：少带一次会重新打包成没有 iOS 的版本，iOS 版就编不过了
RUSTLIB="$(rustc --print sysroot)/lib/rustlib"
IOS="--ios"
for t in aarch64-apple-ios aarch64-apple-ios-sim aarch64-apple-ios-macabi; do [ -d "$RUSTLIB/$t" ] || IOS=""; done
[ -n "$IOS" ] || echo "mdcore: 没装 iOS 的 Rust 目标，只编 macOS"
if ! bash "$SRC/scripts/build-xcframework.sh" $IOS; then
  echo "error: mdcore 编译失败。若提示缺依赖（offline），先在 $SRC 里跑一次 scripts/fetch-deps.sh"
  exit 1
fi
# ── 3. 安卓的 .so（只在 --android 时）────────────────────────────────
if [ "$ANDROID" = 1 ]; then
  if ! bash "$SRC/scripts/build-android.sh" --lib-only; then
    echo "error: mdcore 安卓库编译失败（要安卓 SDK + NDK、cargo-ndk、rustup target add aarch64-linux-android）"
    exit 1
  fi
fi
echo "mdcore: $MDCORE_TAG 就绪"
