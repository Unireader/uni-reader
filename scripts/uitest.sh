#!/bin/bash
# UniReader 界面测试（离屏视图 / 图层，Debug 包专用；说明见 docs/SELFTEST.md「界面测试」）。在 Mac 上跑：
#   bash scripts/uitest.sh                          # 编测试包 → 复制成另起包名的宿主 → 跑全部界面测试
#   bash scripts/uitest.sh --no-build               # 不重新编，用 build/dev 里现有的测试包
#   bash scripts/uitest.sh --only AgentQueueViewTests,AgentPlanViewTests   # 只跑这几组
#   bash scripts/uitest.sh --samples /tmp/samples   # 顺便出样张（给人看观感用；平时不写图）
#
# 不碰用户的东西（同 scripts/selftest.sh）：
#   · 宿主是复制出来的 tech.xvanturing.UniReader.uitest —— 偏好设置另存一份，单实例守卫认不出它，用户开着的 UniReader 不受影响；
#     链接协议 / 文档类型从副本里删掉，不抢 unireader:// 链接；不在程序坞出现（LSUIElement）
#   · CFFIXED_USER_HOME 换成临时家目录；App 被测试拉起时不建菜单 / 窗口、不开服务（Sources/SelfTest/TestHost.swift）
# 兼容系统自带的 /bin/bash 3.2。
set -u
cd "$(dirname "$0")/.." || exit 1
ROOT=$(pwd)

BUILD=1
ONLY=""
SAMPLES=""
while [ $# -gt 0 ]; do
    case "$1" in
        --no-build) BUILD=0 ;;
        --only) ONLY="${2:-}"; shift ;;
        --samples) SAMPLES="${2:-}"; shift ;;
        *) echo "未知参数：${1}"; exit 64 ;;
    esac
    shift
done

PRODUCTS="$ROOT/build/dev/Build/Products"
if [ "$BUILD" = 1 ]; then
    echo "编译测试包（build/dev）…"
    mkdir -p build/dev
    if ! xcodebuild build-for-testing -project UniReader.xcodeproj -scheme UniReader -destination 'platform=macOS' \
        -configuration Debug -derivedDataPath build/dev -disableAutomaticPackageResolution CODE_SIGNING_ALLOWED=NO \
        > build/dev/uitest-build.log 2>&1; then
        echo "编译失败（全文 build/dev/uitest-build.log）："
        grep -E 'error:' build/dev/uitest-build.log | sort -u | head -20
        exit 1
    fi
fi
XCTESTRUN=$(ls -t "$PRODUCTS"/UniReader_*.xctestrun 2>/dev/null | head -1)
[ -n "$XCTESTRUN" ] || { echo "没有 $PRODUCTS/UniReader_*.xctestrun，先编译"; exit 1; }
[ -d "$PRODUCTS/Debug/UniReader.app/Contents/PlugIns/UniReaderTests.xctest" ] || { echo "App 里没有测试包，先编译"; exit 1; }

# 宿主副本
HOST_ID=tech.xvanturing.UniReader.uitest
COPY_DIR="$PRODUCTS/UITest"
COPY="$COPY_DIR/UniReaderUITest.app"
rm -rf "$COPY_DIR"
mkdir -p "$COPY_DIR"
ditto "$PRODUCTS/Debug/UniReader.app" "$COPY"
PL="$COPY/Contents/Info.plist"
PB=/usr/libexec/PlistBuddy
"$PB" -c "Set :CFBundleIdentifier $HOST_ID" "$PL"
"$PB" -c "Set :CFBundleName UniReaderUITest" "$PL" 2>/dev/null || "$PB" -c "Add :CFBundleName string UniReaderUITest" "$PL"
for k in CFBundleURLTypes CFBundleDocumentTypes UTExportedTypeDeclarations UTImportedTypeDeclarations \
         NSBonjourServices SUFeedURL SUPublicEDKey SUScheduledCheckInterval SUEnableAutomaticChecks; do
    "$PB" -c "Delete :$k" "$PL" 2>/dev/null
done
"$PB" -c "Add :LSUIElement bool true" "$PL" 2>/dev/null || "$PB" -c "Set :LSUIElement true" "$PL"
# 改了 Info.plist：重新做一次临时签名（连同里面的测试包），免得签名与内容对不上
codesign --force --deep -s - "$COPY" >/dev/null 2>&1

# 输出目录（Mac 本机 /tmp，只留最近 5 次）
BASE=/tmp/unireader-uitest
mkdir -p "$BASE"
ls -dt "$BASE"/run-* 2>/dev/null | tail -n +5 | while IFS= read -r d; do rm -rf "$d"; done
OUT="$BASE/run-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$OUT/home"

# 测试运行描述：宿主换成副本，家目录换成临时的
RUN="$PRODUCTS/UniReader-uitest.xctestrun"
cp "$XCTESTRUN" "$RUN"
K=":UniReaderTests"
"$PB" -c "Set $K:TestHostPath __TESTROOT__/UITest/UniReaderUITest.app" "$RUN"
"$PB" -c "Set $K:TestHostBundleIdentifier $HOST_ID" "$RUN"
for dict in EnvironmentVariables TestingEnvironmentVariables; do
    "$PB" -c "Add $K:$dict:CFFIXED_USER_HOME string $OUT/home" "$RUN"
    [ -n "$SAMPLES" ] && "$PB" -c "Add $K:$dict:UNIREADER_SAMPLES string $SAMPLES" "$RUN"
done
[ -n "$SAMPLES" ] && mkdir -p "$SAMPLES"

ARGS=(test-without-building -xctestrun "$RUN" -destination 'platform=macOS' -resultBundlePath "$OUT/result.xcresult")
if [ -n "$ONLY" ]; then
    OLD_IFS=$IFS; IFS=,
    for t in $ONLY; do ARGS+=(-only-testing "UniReaderTests/$t"); done
    IFS=$OLD_IFS
fi

echo "跑界面测试（宿主 ${HOST_ID}）…输出在 ${OUT}"
xcodebuild "${ARGS[@]}" > "$OUT/test.log" 2>&1
RC=$?
grep -E '^(✘|✔ Suite|✔ Test run|✘ Test run)|recorded an issue|error:|\*\* TEST' "$OUT/test.log" | grep -v '^✔ Suite.*started' | head -80
[ -n "$SAMPLES" ] && echo "样张在 ${SAMPLES}"
# 一个测试都没跑也算失败（新加的测试文件没 `xcodegen generate` 就不在测试包里；--only 写错了名字也是这样）
if [ $RC = 0 ] && ! grep -qE 'Executed [1-9][0-9]* test|Test run with [1-9][0-9]* test' "$OUT/test.log"; then
    echo "一个测试都没跑：新加的测试文件要先 xcodegen generate；--only 的名字要和测试组一致"
    RC=1
fi
# 用例测完把窗口留在屏上（`TestWindowGuard` 打的标记）：后面的用例占着主线程，那扇窗口会转彩虹圈（2026-12-13 用户报）
if grep -q '⚠️ 留下窗口' "$OUT/test.log"; then
    grep '⚠️ 留下窗口' "$OUT/test.log" | sort -u | head -20
    RC=1
fi
echo ""
if [ $RC = 0 ]; then echo "结论：PASS（全文 $OUT/test.log）"; else echo "结论：FAIL（全文 $OUT/test.log）"; fi

# 收拾：宿主还没退出就结束它；LaunchServices 里注销副本
pkill -f "$COPY/Contents/MacOS/" 2>/dev/null
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$COPY" >/dev/null 2>&1
exit $RC
