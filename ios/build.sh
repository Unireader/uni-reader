#!/bin/bash
# 编 iOS 版（docs/IOS-PLAN.md §7）。在 Mac 上跑：
#   bash ios/build.sh             # 只验证能不能编过（真机架构、不签名）
#   bash ios/build.sh --install   # 编好、签名、装到接着的 iPhone / iPad 并打开（要先在 Xcode 里登录开发者账号）
#   bash ios/build.sh --register  # 同 --install，另外允许 Xcode 在开发者账号里登记 App ID / 这台设备 / 描述文件（换新设备、描述文件过期时用一次）
#   bash ios/build.sh --test      # 同 --install，装好后在设备上跑自测，报告与截图拷回 build/dev/ios/device-test/（后面加 read / rest / find 只跑一份）
#   bash ios/build.sh --sim       # 模拟器版（要先装 iOS 模拟器运行时）
# 产物都在 build/dev/ios/。第三方包只用本机已有的缓存、不联网；兼容系统自带的 bash 3.2。
set -euo pipefail
cd "$(dirname "$0")/.."
export USER="${USER:-$(whoami)}"
D=build/dev/ios
RES=ios/UniReader.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
mkdir -p "$D"

# UniReaderKit 的两个 Linux 依赖 Xcode 也要解析：从 Mac 版的缓存里拿，不去下载
if [ ! -d "$D/SourcePackages/repositories" ]; then
    mkdir -p "$D/SourcePackages/repositories"
    for r in swift-crypto swift-asn1 swift-toolchain-sqlite; do
        cp -Rc build/dev/SourcePackages/repositories/$r-* "$D/SourcePackages/repositories/"
    done
fi
[ -d build/mdcore/src/apple/CMarkdownEngineNative.xcframework/ios-arm64 ] || {
    echo "Markdown 引擎没有 iOS 的预编译库：先跑 bash scripts/build-mdcore.sh（要装 iOS 的 Rust 目标，脚本开头写着命令）"; exit 1; }
(cd ios && xcodegen generate --quiet)
mkdir -p "$RES" && cp Packages/UniReaderKit/Package.resolved "$RES/Package.resolved"

build() {
    if ! xcodebuild -project ios/UniReader.xcodeproj -scheme UniReader -configuration Debug -derivedDataPath "$D" \
        -disableAutomaticPackageResolution "$@" build > "$D/build.log" 2>&1; then
        echo "编译失败（全文 $D/build.log）："
        grep -E 'error:' "$D/build.log" | sort -u | head -20
        exit 1
    fi
}

case "${1:-}" in
    --install|--register|--test)
        EXTRA=()
        [ "$1" = --register ] && EXTRA=(-allowProvisioningUpdates -allowProvisioningDeviceRegistration)
        T=$(mktemp)
        xcrun devicectl list devices --json-output "$T" > /dev/null
        ID=$(python3 -c 'import json,sys
d=[x for x in json.load(open(sys.argv[1]))["result"]["devices"] if x.get("connectionProperties",{}).get("pairingState")=="paired" and x.get("hardwareProperties",{}).get("platform") in ("iOS","iPadOS") and x["hardwareProperties"].get("reality")!="simulated"]
print(d[0]["hardwareProperties"]["udid"] if len(d)==1 else "")' "$T")
        rm -f "$T"
        [ -n "$ID" ] || { echo "要恰好接着一台配对过的 iPhone / iPad"; exit 1; }
        build -destination "id=$ID" ${EXTRA[@]+"${EXTRA[@]}"}
        APP="$D/Build/Products/Debug-iphoneos/UniReader.app"
        xcrun devicectl device install app --device "$ID" "$APP" > /dev/null
        BID=tech.xvanturing.UniReader.ios
        if [ "$1" = --test ]; then
            rm -rf "$D/device-test"
            # --console：等 App 自己退出（正常约 85 秒）；卡住了 150 秒后不再等
            xcrun devicectl device process launch --device "$ID" --terminate-existing --console \
                --environment-variables "{\"UNIREADER_SELFTEST\":\"device\",\"UNIREADER_SELFTEST_PART\":\"${2:-}\"}" $BID > "$D/device-test.log" 2>&1 &
            P=$!
            for _ in $(seq 1 150); do kill -0 $P 2>/dev/null || break; sleep 1; done
            kill $P 2>/dev/null || true
            xcrun devicectl device copy from --device "$ID" --domain-type appDataContainer --domain-identifier $BID \
                --source tmp/selftest --destination "$D/device-test" > /dev/null 2>&1 || { echo "没拿到报告（$D/device-test.log）"; exit 1; }
            cat "$D/device-test/report.txt"; echo
            [ -f "$D/device-test/exception.txt" ] && grep -E '：' "$D/device-test/exception.txt" | head -5
            xcrun devicectl device process launch --device "$ID" $BID > /dev/null 2>&1 || true
            grep -q '结论：' "$D/device-test/report.txt" || { echo "没跑完：App 中途退出或超时（全文 $D/device-test.log）"; grep -E 'Fatal error|terminated due to' "$D/device-test.log" || true; }
            grep -q '结论：PASS' "$D/device-test/report.txt"
        else
            xcrun devicectl device process launch --device "$ID" $BID > /dev/null
            echo "已装好并打开"
        fi
        ;;
    --sim) build -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO; echo "编译通过：$D/Build/Products/Debug-iphonesimulator/UniReader.app" ;;
    "") build -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO; echo "编译通过：$D/Build/Products/Debug-iphoneos/UniReader.app" ;;
    *) echo "未知参数：$1"; exit 64 ;;
esac
