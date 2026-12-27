#!/bin/bash
# iOS 版自测，在 Mac 上跑（Catalyst：同一份 UIKit 代码直接在 Mac 上运行，不用模拟器、不用签名）：
#   bash ios/selftest.sh          # 编译 → 后台启动 → 打印报告；截图在报告同一目录
#   bash ios/selftest.sh pad      # 输入板：另起一份 Mac 自测副本当服务端（只连 127.0.0.1，端口 18870 起），两头各自核对
# 另起包名、临时家目录，不碰用户的数据，不抢前台。它证明不了触摸手感、Pencil、真机性能。
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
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
APP="$ROOT/$D/Build/Products/Debug-maccatalyst/UniReader.app"
# 分三份同时跑（互不依赖，各有各的家目录与报告）：read = 阅读与标注，rest = 笔记 / 画板 / 习题 / 连服务器，find = 网页 / 文字识别 / 书库搜索 / 备份
run_part() {
    local part=$1 dir="$OUT/$1"
    shift
    mkdir -p "$dir/home"
    open -g -n -W "$APP" "$@" --env UNIREADER_SELFTEST="$dir" --env UNIREADER_SELFTEST_PART="$part" --env CFFIXED_USER_HOME="$dir/home" \
        --stderr "$dir/stderr.log" --args -ApplePersistenceIgnoreState YES -NSApplicationCrashOnExceptions YES &
    for _ in $(seq 1 120); do grep -q '结论：' "$dir/report.txt" 2>/dev/null && break; sleep 0.5; done
    if grep -q '结论：' "$dir/report.txt" 2>/dev/null; then return; fi
    {
        echo "没跑完：崩了或卡住了。停在这一步之后："; tail -5 "$dir/report.txt" 2>/dev/null; echo
        [ -f "$dir/exception.txt" ] && { echo "抛了异常（$dir/exception.txt）："; grep -E '：|UniReader' "$dir/exception.txt" | cut -c1-200 | tail -20; }
        # 只停自己这一份（另一份还在跑）：按这一份独有的输出目录认
        PID=$(lsof -t "$dir/stderr.log" 2>/dev/null | head -1)
        if [ -n "$PID" ]; then sample "$PID" 1 -file "$dir/sample.txt" > /dev/null 2>&1; echo "卡住时的调用栈：$dir/sample.txt"; kill "$PID"
        else grep -vE 'ApplePersistence' "$dir/stderr.log" | tail -15; fi
    } > "$dir/stuck.txt"
}
report() {   # 打印这几份的报告；都过才返回 0
    local rc=0
    for part in "$@"; do
        echo "== $part"
        cat "$OUT/$part/report.txt" 2>/dev/null; echo
        [ -f "$OUT/$part/stuck.txt" ] && cat "$OUT/$part/stuck.txt"
        grep -q '结论：PASS' "$OUT/$part/report.txt" 2>/dev/null || rc=1
    done
    echo "截图：$OUT"
    return $rc
}

if [ "${1:-}" = pad ]; then
    PADDIR="$OUT/pad-host"
    mkdir -p "$PADDIR"
    UNIREADER_SELFTEST_PADPORT=18870 UNIREADER_SELFTEST_PADDIR="$PADDIR" bash scripts/selftest.sh --only padHost > "$OUT/mac.log" 2>&1 & M=$!
    for _ in $(seq 1 360); do [ -f "$PADDIR/host.txt" ] && break; kill -0 $M 2>/dev/null || break; sleep 0.5; done
    [ -f "$PADDIR/host.txt" ] && run_part pad --env "UNIREADER_SELFTEST_PADURL=$(cat "$PADDIR/host.txt")" --env "UNIREADER_SELFTEST_PADDIR=$PADDIR"
    touch "$PADDIR/written" "$PADDIR/done"   # iOS 那头中途停了：别让 Mac 端干等
    wait $M; MAC=$?
    echo "== Mac 端"; cat "$OUT/mac.log"
    report pad && [ $MAC = 0 ]
    exit
fi

# 连服务器的用例要一台临时服务器：只听本机、数据目录在这次的输出目录里，跑完就关；起不来就跳过那几项
ENVS=()
SERVER_PID=""
trap '[ -n "$SERVER_PID" ] && kill "$SERVER_PID" 2>/dev/null' EXIT
if (cd server && swift build --disable-automatic-resolution --product unireader-server > "$OUT/server-build.log" 2>&1); then
    SBIN="$(cd server && swift build --disable-automatic-resolution --show-bin-path)/unireader-server"
    "$SBIN" serve --data "$OUT/server-data" --host 127.0.0.1 --port 18792 --no-discovery > "$OUT/server.log" 2>&1 &
    SERVER_PID=$!
    for _ in $(seq 1 40); do curl -s -o /dev/null http://127.0.0.1:18792/v1/info && break; sleep 0.25; done
    CODE=$("$SBIN" pairing-code --data "$OUT/server-data" 2>/dev/null)
    [ -n "$CODE" ] && ENVS=(--env UNIREADER_SELFTEST_SERVER=http://127.0.0.1:18792 --env "UNIREADER_SELFTEST_PAIRING=$CODE")
else
    echo "临时服务器编不出来（$OUT/server-build.log），连服务器的用例跳过"
fi
run_part read & R=$!
run_part find & F=$!
run_part rest ${ENVS[@]+"${ENVS[@]}"} & S=$!
wait $R $S $F
report read rest find
