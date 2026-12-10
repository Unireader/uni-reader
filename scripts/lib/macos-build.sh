# shellcheck shell=bash
# package.sh 与 release.sh 共用的「读改版本号 / archive + 导出 / 校验签名 / 公证 / 装订 / 打 zip」
# （清理方案 T17：原来两边各写一遍、已经走样——package.sh 的 archive 没带 -derivedDataPath、
# 没有 -disableAutomaticPackageResolution、不看公证结果）。由调用方 source；调用前已 cd 到仓库根目录。
#
# 约定的变量（调用方可在 source 之前覆盖）：
PROJECT_YML="${PROJECT_YML:-project.yml}"
PROJECT="${PROJECT:-UniReader.xcodeproj}"
SCHEME="${SCHEME:-UniReader}"
PRODUCT="${PRODUCT:-UniReader}"
TEAM_ID="${TEAM_ID:-T8F5T6HKG8}"
NOTARY_PROFILE="${NOTARY_PROFILE:-noticky-notary}"
BUILD_DIR="${BUILD_DIR:-build}"
# 编译一律 -derivedDataPath build/dev（AGENTS.md 产物表）：SPM 包缓存也在这里，配合
# -disableAutomaticPackageResolution 打包时不联网拉包
DERIVED_DATA="${DERIVED_DATA:-$BUILD_DIR/dev}"
ARCHIVE="${ARCHIVE:-$BUILD_DIR/$PRODUCT.xcarchive}"
EXPORT_DIR="${EXPORT_DIR:-$BUILD_DIR/export}"
EXPORT_OPTIONS="${EXPORT_OPTIONS:-scripts/exportOptions.plist}"
APP="$EXPORT_DIR/$PRODUCT.app"

mb_fail() { echo "ERROR: $*" >&2; exit 1; }

# project.yml 里某个设置的值（MARKETING_VERSION / CURRENT_PROJECT_VERSION）
mb_read_setting() { grep -m1 "$1:" "$PROJECT_YML" | sed -E 's/.*"([^"]*)".*/\1/'; }

# 写回版本号与构建号（空串 = 不改那一项）
mb_set_versions() {
  local version="$1" build="$2"
  if [[ -n "$version" ]]; then
    sed -i '' -E "s/MARKETING_VERSION: \"[^\"]*\"/MARKETING_VERSION: \"$version\"/" "$PROJECT_YML"
  fi
  if [[ -n "$build" ]]; then
    sed -i '' -E "s/CURRENT_PROJECT_VERSION: \"[^\"]*\"/CURRENT_PROJECT_VERSION: \"$build\"/" "$PROJECT_YML"
  fi
}

# SPM 包缓存要在（-disableAutomaticPackageResolution 下不会现场解析）
mb_require_packages() {
  [[ -d "$DERIVED_DATA/SourcePackages/checkouts" ]] \
    || mb_fail "SPM 包缓存不存在，先跑：xcodegen generate && xcodebuild -project $PROJECT -scheme $SCHEME -derivedDataPath $DERIVED_DATA -resolvePackageDependencies"
}

# Release archive + Developer ID 导出。只清本流程自己的中间产物；build/dev 不能删（见 AGENTS.md）
mb_archive_export() {
  rm -rf "$ARCHIVE" "$EXPORT_DIR"
  mkdir -p "$EXPORT_DIR"
  echo "==> archive（Release）"
  xcodebuild archive -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
    -destination "generic/platform=macOS" -archivePath "$ARCHIVE" \
    -derivedDataPath "$DERIVED_DATA" -disableAutomaticPackageResolution -quiet
  [[ -d "$ARCHIVE" ]] || mb_fail "没有生成 archive: $ARCHIVE"
  echo "==> 导出（Developer ID 签名）"
  xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$EXPORT_DIR" \
    -exportOptionsPlist "$EXPORT_OPTIONS" -quiet
  [[ -d "$APP" ]] || mb_fail "导出的 app 不存在: $APP"
}

mb_verify_signature() {
  echo "==> 校验签名"
  codesign --verify --deep --strict --verbose=2 "$APP"
  codesign -dv --verbose=2 "$APP" 2>&1 | grep -E "^(Authority|TeamIdentifier)=|flags=" || true
  # 管道末尾别用 grep -q：pipefail 下前面的命令可能因 SIGPIPE 被判失败
  codesign -dv "$APP" 2>&1 | grep "TeamIdentifier=$TEAM_ID" >/dev/null || mb_fail "签名的 TeamIdentifier 不是 $TEAM_ID"
}

# 提交公证并等结果；只认输出里的 status: Accepted（不依赖 notarytool 的退出码）
mb_notarize() {
  local file="$1" log="$2" id
  echo "==> 提交公证：$(basename "$file")（等待结果，通常几分钟）"
  xcrun notarytool submit "$file" --keychain-profile "$NOTARY_PROFILE" --wait 2>&1 | tee "$log" || true
  if ! grep -q "status: Accepted" "$log"; then
    id="$(grep -m1 -E '^id: ' "$log" | sed 's/^id: //' || true)"
    echo "ERROR: 公证没通过：${file}（完整输出 ${log}）" >&2
    echo "       查看原因: xcrun notarytool log ${id:-<submission-id>} --keychain-profile $NOTARY_PROFILE" >&2
    exit 1
  fi
}

# 公证 app → 装订 → 打最终 zip（$1）
mb_notarize_app_and_zip() {
  local zip="$1" tmp
  tmp="$EXPORT_DIR/$(basename "$zip" .zip)-notarize.zip"
  ditto -c -k --sequesterRsrc --keepParent "$APP" "$tmp"
  mb_notarize "$tmp" "$EXPORT_DIR/notary-app.log"
  rm -f "$tmp"
  echo "==> 装订公证票据到 app"
  xcrun stapler staple "$APP"
  xcrun stapler validate "$APP"
  spctl -a -t exec -vv "$APP" 2>&1 || true
  echo "==> 打最终 zip"
  rm -f "$zip"
  ditto -c -k --sequesterRsrc --keepParent "$APP" "$zip"
}
