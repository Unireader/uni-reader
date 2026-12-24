#!/bin/bash
# iOS 版自测，在 Mac 上跑（Catalyst：同一份 UIKit 代码直接在 Mac 上运行，不用模拟器、不用签名）：
#   bash ios/selftest.sh          # 编译 → 后台启动 → 打印报告；截图在报告同一目录
# 另起包名、临时家目录，不碰用户的数据，不抢前台。它证明不了触摸手感、Pencil、真机性能。
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT=$(pwd)
export USER="${USER:-$(whoami)}"
D=build/dev/ios
RES=ios/UniReader.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
bash ios/build.sh || exit 1
echo "编译 Catalyst 版…"
mkdir -p "$RES" && cp Packages/UniReaderKit/Package.resolved "$RES/Package.resolved"
if ! xcodebuild -project ios/UniReader.xcodeproj -scheme UniReader -configuration Debug -derivedDataPath "$D" -disableAutomaticPackageResolution \
    -destination 'generic/platform=macOS,variant=Mac Catalyst' PRODUCT_BUNDLE_IDENTIFIER=tech.xvanturing.UniReader.ios.selftest \
    ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build > "$D/catalyst.log" 2>&1; then
    echo "编译失败（全文 $D/catalyst.log）："; grep -E 'error:' "$D/catalyst.log" | sort -u | head -20; exit 1
fi
OUT=$(mktemp -d /tmp/unireader-ios-selftest.XXXXXX)
mkdir -p "$OUT/home"
APP="$ROOT/$D/Build/Products/Debug-maccatalyst/UniReader.app"
open -g -n -W "$APP" --env UNIREADER_SELFTEST="$OUT" --env CFFIXED_USER_HOME="$OUT/home" --stderr "$OUT/stderr.log" --args -ApplePersistenceIgnoreState YES -NSApplicationCrashOnExceptions YES &
for _ in $(seq 1 45); do grep -q '结论：' "$OUT/report.txt" 2>/dev/null && break; sleep 1; done
if ! grep -q '结论：' "$OUT/report.txt" 2>/dev/null; then
    echo "没跑完：崩了或卡住了。停在这一步之后："; tail -5 "$OUT/report.txt" 2>/dev/null; echo
    [ -f "$OUT/exception.txt" ] && { echo "抛了异常（$OUT/exception.txt）："; grep -E '：|UniReader' "$OUT/exception.txt" | cut -c1-200 | tail -20; }
    PID=$(pgrep -f "$APP/Contents/MacOS/UniReader" | head -1)
    if [ -n "$PID" ]; then sample "$PID" 1 -file "$OUT/sample.txt" > /dev/null 2>&1; echo "卡住时的调用栈：$OUT/sample.txt"; kill "$PID"
    else grep -vE 'ApplePersistence' "$OUT/stderr.log" | tail -15; fi
    exit 1
fi
cat "$OUT/report.txt"; echo; echo "截图：$OUT"
grep -q '结论：PASS' "$OUT/report.txt"
