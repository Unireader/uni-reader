#!/bin/bash
# UniReader 自测（Debug 包专用，说明见 docs/SELFTEST.md）。在 Mac 上跑：
#   bash scripts/selftest.sh                  # 编 Debug 包 → 复制成自测副本 → 后台跑全部用例 → 打印报告
#   bash scripts/selftest.sh --no-build       # 不重新编，直接用 build/dev 里现有的包
#   bash scripts/selftest.sh --only ink,tiles # 只跑这几项（键见 Sources/SelfTest/SelfTestCase.swift）
#   bash scripts/selftest.sh --seed 12345     # 随机用例用这个种子（报告抬头写着上一次的种子，照填就重跑同一遍）
#
# 不碰用户的东西：
#   · 副本放在 build/dev/SelfTest/，包名改成 tech.xvanturing.UniReader.selftest —— 偏好设置另存一份，
#     单实例守卫也认不出它，用户开着的 UniReader 不受影响；链接协议 / 文档类型从副本里删掉，不抢 unireader:// 链接
#   · open -g 启动（不抢前台）；CFFIXED_USER_HOME 换成临时家目录，工作区 / 缓存 / 日志都在那里
#   · 模拟输入直接调 App 内部接口，不经过系统事件，鼠标光标不动；会出现一扇窗口，别去点它
# 兼容系统自带的 /bin/bash 3.2。
set -u
cd "$(dirname "$0")/.." || exit 1
ROOT=$(pwd)

BUILD=1
ONLY=""
SEED=""
while [ $# -gt 0 ]; do
    case "$1" in
        --no-build) BUILD=0 ;;
        --only) ONLY="${2:-}"; shift ;;
        --seed) SEED="${2:-}"; shift ;;
        *) echo "未知参数：${1}"; exit 64 ;;
    esac
    shift
done

APP="$ROOT/build/dev/Build/Products/Debug/UniReader.app"
if [ "$BUILD" = 1 ]; then
    echo "编译 Debug 包（build/dev）…"
    mkdir -p build/dev
    # 新增 / 拆分了源文件时工程要重新生成；Markdown 引擎包没编过时 Xcode 解析包会失败（两步没改动时都只要一两秒）
    if ! bash scripts/build-mdcore.sh > build/dev/selftest-mdcore.log 2>&1; then
        echo "Markdown 引擎包没准备好（全文 build/dev/selftest-mdcore.log）"; exit 1
    fi
    if ! USER="${USER:-$(whoami)}" xcodegen generate > build/dev/selftest-xcodegen.log 2>&1; then
        echo "xcodegen 失败（全文 build/dev/selftest-xcodegen.log）"; exit 1
    fi
    if ! xcodebuild -project UniReader.xcodeproj -scheme UniReader -destination 'platform=macOS' \
        -configuration Debug -derivedDataPath build/dev build CODE_SIGNING_ALLOWED=NO -disableAutomaticPackageResolution \
        > build/dev/selftest-build.log 2>&1; then
        echo "编译失败（全文 build/dev/selftest-build.log）："
        grep -E 'error:' build/dev/selftest-build.log | head -20
        exit 1
    fi
fi
[ -d "$APP" ] || { echo "没有 ${APP}，先编译"; exit 1; }

# 自测副本
COPY_DIR="$ROOT/build/dev/SelfTest"
COPY="$COPY_DIR/UniReaderSelfTest.app"
rm -rf "$COPY_DIR"
mkdir -p "$COPY_DIR"
ditto "$APP" "$COPY"
PL="$COPY/Contents/Info.plist"
PB=/usr/libexec/PlistBuddy
"$PB" -c "Set :CFBundleIdentifier tech.xvanturing.UniReader.selftest" "$PL"
"$PB" -c "Set :CFBundleName UniReaderSelfTest" "$PL" 2>/dev/null || "$PB" -c "Add :CFBundleName string UniReaderSelfTest" "$PL"
for k in CFBundleURLTypes CFBundleDocumentTypes UTExportedTypeDeclarations UTImportedTypeDeclarations \
         NSBonjourServices SUFeedURL SUPublicEDKey SUScheduledCheckInterval SUEnableAutomaticChecks; do
    "$PB" -c "Delete :$k" "$PL" 2>/dev/null
done
# 改了 Info.plist：重新做一次临时签名，免得签名与内容对不上
codesign --force --deep -s - "$COPY" >/dev/null 2>&1
# 每次从干净的偏好设置开始（只清自测副本这个包名的那一份，不碰用户的 UniReader）：上一次留下的侧栏收起状态、
# 每次运行各留一份的分组展开记录都会带进下一次，用例互相影响（2026-12-10：侧栏一直收着，点侧栏的用例全落空）
defaults delete tech.xvanturing.UniReader.selftest >/dev/null 2>&1

# 输出目录（Mac 本机 /tmp，只留最近 5 次）
BASE=/tmp/unireader-selftest
mkdir -p "$BASE"
find "$BASE" -maxdepth 1 -name 'run-*' | sort -r | tail -n +5 | while IFS= read -r d; do rm -rf "$d"; done   # 目录名带时间，按名字倒排 = 新的在前
OUT="$BASE/run-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$OUT/home/Library/Logs"
touch "$OUT/home/Library/Logs/UniReader-ws.log"   # 打开工作区 / 窗口那条日志，排查用
touch "$OUT/home/Library/Logs/UniReader-pad.log"  # 平板那条日志（页图 / 收笔对账），排查用

LABEL=$(git rev-parse --short HEAD 2>/dev/null || echo "?")
# 已暂存的、没跟踪的新文件也算（git diff 只看没暂存的）
[ -n "$(git status --porcelain 2>/dev/null)" ] && LABEL="$LABEL+未提交改动"
ARGS=(-UniReaderSelfTest "$OUT" -SelfTestLabel "$LABEL")
[ -n "$ONLY" ] && ARGS+=(-SelfTestOnly "$ONLY")
[ -n "$SEED" ] && ARGS+=(-SelfTestSeed "$SEED")

# 连服务器的用例（键以 server 开头）要一台临时服务器：只听本机 127.0.0.1:18791，数据目录在这次的输出目录里，跑完就关。
# 编不出 / 起不来就不给地址，那几项自己报「跳过」（同端到端 spike/server-client-test.sh 的起法，端口错开）。
SERVER_PID=""
ENVS=(--env "CFFIXED_USER_HOME=$OUT/home")
# 给 iOS 输入板当服务端（`ios/selftest.sh pad` 设这两个变量）：另一组端口，不和用户开着的 UniReader 撞
[ -n "${UNIREADER_SELFTEST_PADPORT:-}" ] && ENVS+=(--env "UNIREADER_SELFTEST_PADPORT=$UNIREADER_SELFTEST_PADPORT" --env "UNIREADER_SELFTEST_PADDIR=${UNIREADER_SELFTEST_PADDIR:-}")
if [ -z "$ONLY" ] || printf '%s' ",$ONLY" | grep -q ',server'; then
    if (cd server && swift build --disable-automatic-resolution --product unireader-server > "$OUT/server-build.log" 2>&1); then
        SBIN="$(cd server && swift build --disable-automatic-resolution --show-bin-path)/unireader-server"
        "$SBIN" serve --data "$OUT/server-data" --host 127.0.0.1 --port 18791 --no-discovery > "$OUT/server.log" 2>&1 &
        SERVER_PID=$!
        for _ in $(seq 1 40); do curl -s -o /dev/null "http://127.0.0.1:18791/v1/info" && break; sleep 0.25; done
        SCODE=$("$SBIN" pairing-code --data "$OUT/server-data" 2>/dev/null)
        [ -n "$SCODE" ] && ENVS+=(--env "UNIREADER_SELFTEST_SERVER=http://127.0.0.1:18791" --env "UNIREADER_SELFTEST_PAIRING=$SCODE")
    else
        echo "临时服务器编不出来（全文 $OUT/server-build.log），连服务器的用例跳过"
    fi
fi

echo "启动自测副本（后台，不抢前台）…输出在 ${OUT}"
open -g -n "${ENVS[@]}" "$COPY" --args "${ARGS[@]}"

# 等它写 done（App 里自带看门狗：7 分钟超时 / 内存超 4GB 就自己退出；这里再多等一会儿兜底）
i=0
while [ ! -f "$OUT/done" ] && [ $i -lt 480 ]; do sleep 1; i=$((i + 1)); done
sleep 1

if [ -f "$OUT/report.txt" ]; then cat "$OUT/report.txt"; else echo "没有报告；进度："; cat "$OUT/progress.log" 2>/dev/null; fi
VERDICT=$(head -1 "$OUT/done" 2>/dev/null || echo "没等到结束")
echo ""
echo "结论：${VERDICT}（全部输出在 ${OUT}）"

# 收拾：还没退出就结束它；LaunchServices 里注销副本
pkill -f "$COPY/Contents/MacOS/" 2>/dev/null
[ -n "$SERVER_PID" ] && kill "$SERVER_PID" 2>/dev/null
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$COPY" >/dev/null 2>&1
[ "$VERDICT" = PASS ]
