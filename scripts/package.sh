#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

# 打包 UniReader（本机分发用，不发 GitHub）：xcodegen → archive → Developer ID 导出 → 公证 → staple → zip
# archive / 导出 / 公证（只认 status: Accepted）/ 装订与 release.sh 共用 scripts/lib/macos-build.sh；
# 编译走 -derivedDataPath build/dev（AGENTS.md 产物表），产物 build/UniReader-<版本>.zip
#
# 用法：
#   ./scripts/package.sh                  # 自动递增：小版本号 +1，构建号 +1（如 0.1.11/1 → 0.1.12/2）
#   ./scripts/package.sh 0.2.0            # 打包前把 MARKETING_VERSION 改成 0.2.0（构建号仍自动 +1）
#   ./scripts/package.sh --version 0.2.0  # 同上
#   VERSION=0.2.0 ./scripts/package.sh    # 同上（环境变量方式）
#   ./scripts/package.sh 0.2.0 --build 3  # 同时把 CURRENT_PROJECT_VERSION 改成 3（不自动递增）
#   ./scripts/package.sh --no-bump        # 不改动版本号和构建号，用 project.yml 当前值打包
#
# 优先级：命令行参数 > VERSION/BUILD 环境变量 > 自动递增（--no-bump 时保持 project.yml 当前值）。
#
# 前置条件（只需做一次）：
#   xcrun notarytool store-credentials noticky-notary \
#     --apple-id "<team T8F5T6HKG8 下有权限的 Apple ID>" \
#     --team-id "T8F5T6HKG8"
#   （执行后会安全地交互式提示输入 App 专用密码，去 appleid.apple.com 生成）
#   配置名不同就 NOTARY_PROFILE=<配置名> ./scripts/package.sh ...（与 release.sh 同一个默认值）
#   build/dev/SourcePackages 已解析（打包不联网拉包）

# shellcheck source=scripts/lib/macos-build.sh
source scripts/lib/macos-build.sh

VERSION="${VERSION:-}"
BUILD="${BUILD:-}"
NO_BUMP=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --version)
      VERSION="${2:?--version 需要一个版本号，如 0.2.0}"
      shift 2
      ;;
    --build)
      BUILD="${2:?--build 需要一个构建号，如 3}"
      shift 2
      ;;
    --no-bump)
      NO_BUMP=1
      shift
      ;;
    -*)
      echo "未知选项: $1" >&2
      exit 2
      ;;
    *)
      if [[ -n "$VERSION" ]]; then
        echo "多余的参数: $1（版本号已设为 $VERSION）" >&2
        exit 2
      fi
      VERSION="$1"
      shift
      ;;
  esac
done

CURRENT_VERSION=$(mb_read_setting MARKETING_VERSION)
CURRENT_BUILD=$(mb_read_setting CURRENT_PROJECT_VERSION)

# 未显式指定时自动递增：小版本号 +1、构建号 +1（--no-bump 关闭）
if [[ "$NO_BUMP" -eq 0 ]]; then
  if [[ -z "$VERSION" ]]; then
    if ! [[ "$CURRENT_VERSION" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]]; then
      echo "project.yml 里的 MARKETING_VERSION 格式不对: $CURRENT_VERSION，无法自动递增" >&2
      exit 2
    fi
    LAST="${CURRENT_VERSION##*.}"
    VERSION="${CURRENT_VERSION%.*}.$((LAST + 1))"
  fi
  if [[ -z "$BUILD" ]]; then
    if ! [[ "$CURRENT_BUILD" =~ ^[0-9]+$ ]]; then
      echo "project.yml 里的 CURRENT_PROJECT_VERSION 格式不对: $CURRENT_BUILD，无法自动递增" >&2
      exit 2
    fi
    BUILD=$((CURRENT_BUILD + 1))
  fi
fi

if [[ -n "$VERSION" ]]; then
  if ! [[ "$VERSION" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]]; then
    echo "版本号格式不对: $VERSION（应为 x.y 或 x.y.z）" >&2
    exit 2
  fi
  echo "-> 设置 MARKETING_VERSION = $VERSION"
  mb_set_versions "$VERSION" ""
fi

if [[ -n "$BUILD" ]]; then
  if ! [[ "$BUILD" =~ ^[0-9]+$ ]]; then
    echo "构建号格式不对: $BUILD（应为整数）" >&2
    exit 2
  fi
  echo "-> 设置 CURRENT_PROJECT_VERSION = $BUILD"
  mb_set_versions "" "$BUILD"
fi

# Markdown 引擎包：检出钉住的 tag、编出 arm64 + x86_64 的预编译库（Xcode 解析包前就得在）
echo "-> scripts/build-mdcore.sh"
bash scripts/build-mdcore.sh

echo "-> xcodegen generate"
xcodegen generate

VERSION=$(mb_read_setting MARKETING_VERSION)
BUILD=$(mb_read_setting CURRENT_PROJECT_VERSION)
echo "-> 打包版本: $VERSION (build $BUILD)"
mb_require_packages

FINAL_ZIP="$BUILD_DIR/$SCHEME-$VERSION.zip"
rm -f "$BUILD_DIR/$SCHEME"-*.zip   # 只清本脚本自己的旧 zip；build/dev 不能删（见 AGENTS.md）
mb_archive_export
mb_verify_signature
mb_notarize_app_and_zip "$FINAL_ZIP"

echo ""
echo "完成: $FINAL_ZIP"
echo "拷贝到其他电脑后解压，把 $SCHEME.app 拖进 /Applications 即可（已公证+装订，无需右键打开）。"
