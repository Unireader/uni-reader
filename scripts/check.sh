#!/bin/bash
# 一条命令跑完全部自动检查（清理方案 §2.5，第 52 项）。任何一项失败退出码非 0，最后列出每一项的结果。
# 兼容 macOS 自带的 bash 3.2（不用关联数组）。每一项的完整输出在 /tmp/unireader-check/run-<时间>/<项>.log。
#
# 用法：bash scripts/check.sh [--selftest] [--linux] [--device] [--only 项名]
#   默认：模块测试（含优化编译下的快慢比较）、服务器测试、界面测试、保留的集成脚本、工程规矩 lint
#   --selftest  再跑自测（scripts/selftest.sh，会先编 App，约 1 分钟）
#   --linux     服务器的 Linux 交叉编译（改了 UniStore / UniSync 必跑）
#   --device    平板经 USB 接着（adb devices 恰好一台）时跑安卓 ↔ 服务器端到端
#   --only 名   只跑这一项（名字见下面 step 的第一个参数）
#
# 🔴 只用测试端口 / 本机回环：假 OCR 服务 127.0.0.1:8790、临时服务器 18790、UDP harness 18770~18772、MCP 测试 18773；
#    不碰用户正开着的 App（它占 8770~8772 / 8773），不连用户本机的真 OCR 服务（ocr-local 的真服务组要 UNIREADER_REAL_OCR=1）。
cd "$(dirname "$0")/.." || exit 2

SELFTEST=0; LINUX=0; DEVICE=0; ONLY=""
while [ $# -gt 0 ]; do
    case "$1" in
        --selftest) SELFTEST=1 ;;
        --linux) LINUX=1 ;;
        --device) DEVICE=1 ;;
        --only) shift; ONLY="$1" ;;
        *) echo "不认识的参数：$1"; exit 2 ;;
    esac
    shift
done

RUN="/tmp/unireader-check/run-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$RUN"
NODE="$(command -v node || find "$HOME/.nvm/versions/node" -path "*/bin/node" 2>/dev/null | sort | tail -1)"   # 非登录 shell 里 nvm 的 node 不在 PATH 上
names=(); marks=(); notes=(); failed=0

# step <名字> <从日志里摘结果的正则> <命令…>
step() {
    local name="$1" pat="$2"
    shift 2
    if [ -n "$ONLY" ] && [ "$ONLY" != "$name" ]; then return; fi
    local log="$RUN/$name.log" t0 rc note
    printf '== %s … ' "$name"
    t0=$(date +%s)
    "$@" > "$log" 2>&1
    rc=$?
    note=$(grep -E "$pat" "$log" | tail -3 | tr '\n' ' ' | sed 's/  */ /g' | cut -c1-200)
    if [ $rc -eq 0 ]; then
        printf '✔（%ss）\n' $(( $(date +%s) - t0 ))
        marks+=("✔")
    else
        printf '✘（%ss，退出码 %s）\n' $(( $(date +%s) - t0 )) "$rc"
        marks+=("✘")
        failed=$((failed + 1))
        note="$note → $log"
    fi
    names+=("$name"); notes+=("$note")
}

module_tests() {
    # 并发线程池压到 1 条（LIBDISPATCH_COOPERATIVE_POOL_STRICT）：「开 Task + 原地死等」这类测试在核少的机器上会把整个测试进程卡死
    # （2026-12-07 GitHub 的 macOS 机器卡了半小时），本机核多碰不上，这样跑提交前就能卡出来
    LIBDISPATCH_COOPERATIVE_POOL_STRICT=1 swift test --disable-automatic-resolution --package-path Packages/UniReaderKit || return 1
    # 「至少快几倍」只在优化编译下比才有意义（§2.4）
    swift test --disable-automatic-resolution --package-path Packages/UniReaderKit -c release --filter InkPayloadFastTimingTests
}

server_tests() { (cd server && swift test --disable-automatic-resolution); }

ui_tests() { /bin/bash scripts/uitest.sh; }

wire_cross() { "$NODE" spike/wire-cross-test.js; }

udp_client() { "$NODE" spike/udp-client-test.js; }

server_client() { bash spike/server-client-test.sh; }

# 本机 OCR 接入：起假服务 → App 那几个文件带 import UniCore，只把用到的编成小模块 → 编、跑 → 收掉假服务
ocr_local() {
    local m="$RUN/ocr-local" u=Packages/UniReaderKit/Sources/UniCore rc
    mkdir -p "$m"
    python3 spike/ocr-stub-server.py 8790 > "$m/stub.log" 2>&1 &
    local stub=$!
    sleep 1
    swiftc -wmo -parse-as-library -emit-module -emit-object -module-name UniCore "$u/OCR/TextRun.swift" "$u/OCR/OCRTextSelect.swift" \
        "$u/Support/L.swift" -emit-module-path "$m/UniCore.swiftmodule" -o "$m/UniCore.o" \
    && cp spike/ocr-local-test.swift "$m/main.swift" \
    && swiftc -I "$m" Sources/Support/Keychain.swift Sources/App/PaddleOCR.swift Sources/App/LocalOCR.swift Sources/App/OCRBackend.swift \
        "$m/main.swift" "$m/UniCore.o" -o "$m/t" \
    && "$m/t"
    rc=$?
    kill $stub 2>/dev/null
    wait $stub 2>/dev/null   # 收掉，别让 shell 打「Terminated」
    return $rc
}

lint() { bash scripts/lint-rules.sh; }

release_lib() { bash scripts/tests/release-lib-test.sh && shellcheck -x scripts/package.sh scripts/release.sh scripts/lib/macos-build.sh scripts/tests/release-lib-test.sh; }

check_docs() { bash scripts/check-docs.sh; }

selftest() { bash scripts/selftest.sh; }

linux_build() { bash server/scripts/build-linux.sh; }

android_e2e() {
    local n
    n=$(adb devices 2>/dev/null | awk 'NR > 1 && $2 == "device"' | wc -l | tr -d ' ')
    if [ "$n" != "1" ]; then echo "adb devices 里有 $n 台设备，要恰好一台"; return 1; fi
    bash spike/android-server-e2e.sh
}

step module   'Test run with|failed' module_tests
step server   'Executed [0-9]+ tests|error:' server_tests
step uitest   '^结论|Executed [0-9]+ tests|编译失败' ui_tests
step wire-cross '通过|失败' wire_cross
step udp-client '通过|失败|✗' udp_client
step server-client '^结果|不过' server_client
step ocr-local '通过|失败|跳过' ocr_local
step lint     '^规则|✘' lint
step release-lib '^结果|✗|SC[0-9]' release_lib
[ -f scripts/check-docs.sh ] && step docs '通过|不过|✘' check_docs
[ $SELFTEST -eq 1 ] && step selftest '^结果|^结论' selftest
[ $LINUX -eq 1 ] && step linux 'Build of product|error:' linux_build
[ $DEVICE -eq 1 ] && step android-e2e '通过|失败|PASS|FAIL' android_e2e

echo
echo "—— 结果（全部输出在 ${RUN}）——"
i=0
while [ $i -lt ${#names[@]} ]; do
    printf '%s %-14s %s\n' "${marks[$i]}" "${names[$i]}" "${notes[$i]}"
    i=$((i + 1))
done
[ $failed -eq 0 ] && echo "结论：全部通过" || echo "结论：$failed 项不过"
[ $failed -eq 0 ]
