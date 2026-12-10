#!/bin/bash
# 用 grep 查的工程规矩（清理方案 §2.5 第 5 条；docs/CLEANUP-PLAN.md）。任何一条不过，退出码非 0。
# 每条规则：名字、正则、要查的目录、允许出现的文件（白名单，相对仓库根目录，写明理由）。
# 兼容 macOS 自带的 bash 3.2 和 BSD grep：不用关联数组、不用 grep -P。
# 用法：bash scripts/lint-rules.sh
cd "$(dirname "$0")/.." || exit 2

failed=0
passed=0

# rule <名字> <说明> <扩展正则> <目录…> -- <白名单文件…>
rule() {
    local name="$1" why="$2" pattern="$3"
    shift 3
    local dirs=() allow=()
    while [ $# -gt 0 ] && [ "$1" != "--" ]; do dirs+=("$1"); shift; done
    [ "$1" = "--" ] && shift
    allow=("$@")
    local hits line file ok a code bad=""
    hits=$(grep -rnE --include='*.swift' "$pattern" "${dirs[@]}" 2>/dev/null)
    while IFS= read -r line; do
        [ -z "$line" ] && continue
        file="${line%%:*}"
        # 只出现在注释里的不算：去掉 `file:行号:` 和行内 `//` 之后的部分再比一次（`//` 前面是空白或行首才算注释，免得把网址切了）
        code="${line#*:}"; code="${code#*:}"
        code=$(printf '%s' "$code" | sed -E 's#(^|[[:space:]])//.*$##')
        printf '%s' "$code" | grep -qE "$pattern" || continue
        ok=0
        for a in "${allow[@]}"; do [ "$file" = "$a" ] && ok=1; done
        [ $ok -eq 0 ] && bad="$bad$line"$'\n'
    done <<< "$hits"
    if [ -n "$bad" ]; then
        printf '✘ %s：%s\n%s' "$name" "$why" "$bad"
        failed=$((failed + 1))
    else
        printf '✔ %s\n' "$name"
        passed=$((passed + 1))
    fi
}

# P0-8：addCursorRect 收到 .null / NaN / 空矩形会抛异常、App 直接退出；一律走 addSafeCursorRect（先过 CursorRect.usable）。
rule cursor-rect "别直接调 addCursorRect(，用 addSafeCursorRect（PITFALLS「光标区域」）" \
    'addCursorRect\(' Sources Packages/UniReaderKit/Sources -- \
    Sources/App/NSView+SafeCursorRect.swift

# P0-17 / 红线 ④：材质 / 玻璃底上的次要色系统画得极淡、看不见。决策 8：浮窗、侧栏、sheet、弹出框都算材质底。
# 层级用字号 / 字重表达；「不可用」：图标 isEnabled = false，文字 disabledControlTextColor（文字标签设 isEnabled 不会变淡）。
# 确有非材质底的例外加进白名单并写明理由。
rule secondary-color "界面里别用 secondaryLabelColor / tertiaryLabelColor，颜色一律 labelColor（AGENTS.md 红线 ④）" \
    'secondaryLabelColor|tertiaryLabelColor' Sources/Window Sources/Reader --

# P0-29 / PITFALLS「侧栏拖拽排序别用 .gap 反馈」：放下后整表 / 整树重载时，.gap 藏起来的行视图被复用到别的行上 → 空白行。
rule drag-gap "表格 / 大纲的拖动反馈别用 .gap，用 .regular（PITFALLS「侧栏拖拽」）" \
    'draggingDestinationFeedbackStyle *= *\.gap' Sources --

# P0-43 / 决策 9：浮层的边和阴影由系统画（系统玻璃 GlassShell），App 不自己画投影；用户规矩「界面扁平、严禁拟物」。
rule no-shadow "别自己画投影（NSShadow / 图层 shadow*），浮层用 GlassShell（系统玻璃，边和阴影由系统画）" \
    'NSShadow\(|\.shadowOpacity|\.shadowRadius|\.shadowPath|\.shadowColor *=|\.shadowOffset *=|[^a-zA-Z]shadow *= *[{N]' Sources --

# 用户 2026-12-10：测试里不许抢前台。把 App / 窗口拿到前面一律走 AppFront（测试副本里不激活、窗口压在最后面）。
rule front-only-here "别直接调 NSApp.activate / makeKeyAndOrderFront / showWindow / orderFront(nil)，走 AppFront（Sources/App/AppFront.swift）" \
    'NSApp\.activate|NSApplication\.shared\.activate|makeKeyAndOrderFront|orderFrontRegardless|\.showWindow\(|\.orderFront\(nil\)' Sources -- \
    Sources/App/AppFront.swift

# require <名字> <说明> <扩展正则> <文件…>：这些文件里**必须**出现。
require() {
    local name="$1" why="$2" pattern="$3"
    shift 3
    local f bad=""
    for f in "$@"; do grep -qE "$pattern" "$f" 2>/dev/null || bad="$bad$f"$'\n'; done
    if [ -n "$bad" ]; then printf '✘ %s：%s\n%s' "$name" "$why" "$bad"; failed=$((failed + 1))
    else printf '✔ %s\n' "$name"; passed=$((passed + 1)); fi
}

# —— 以下按清理方案 §2.5 第 5 条（DOC §2.4）加，2026-12-06 第 52 项 ——

# 红线 ①：阅读区严禁 PDFView（PDFKit 只用 PDFDocument / PDFPage 解析与出图）
rule pdfview "别用 PDFView（AGENTS.md 红线 ①）" '\bPDFView\b' Sources --

# 红线 ②：SwiftUI 只用在设置窗每页表单（Sources/Settings/，装表单的窗口壳 SettingsWindowController 也在那里，没有白名单）
rule swiftui-import "SwiftUI 只许出现在 Sources/Settings/（AGENTS.md 红线 ②）" '^import SwiftUI' Sources/App Sources/Agent Sources/AI \
    Sources/Anim Sources/Markdown Sources/MCP Sources/Reader Sources/Search Sources/Server Sources/ServerSync Sources/Support Sources/Window --

# 设置项的键只定义一次（清理方案 T9）：设置页的 @AppStorage 引用读取方旁边的常量，不写字符串字面量
rule appstorage-literal "设置页的 @AppStorage 引用读取方定义的键常量（如 BackupService.enabledKey），别写字面量（清理方案 T9）" \
    '@AppStorage\("' Sources/Settings --

# 红线 ⑥：存储弃用 SwiftData
rule swiftdata "别用 SwiftData，存储用工作区 SQLite（AGENTS.md 红线 ⑥）" '^import SwiftData' Sources Packages/UniReaderKit/Sources server/Sources --

# 本机语义模型（MLX）只经 LocalEmbedding 这一个入口（PITFALLS「本机语义搜索」）
rule mlx-import "MLX 只许在 Search/LocalEmbedding.swift 里用（PITFALLS「本机语义搜索」）" '^import MLX' Sources -- \
    Sources/Search/LocalEmbedding.swift

# 滚动条：异步高度变化后只能 needsLayout + reflectScrolledClipView，别手动 tile()（PITFALLS「滚动条」）。
# 白名单：ReaderView 的 retileIfScrollersOverlapContent 是 legacy 滚动条压住内容时的修正，不是那一种情况
rule scroll-tile "别手动 tile()，异步高度变化后 needsLayout + reflectScrolledClipView（PITFALLS「滚动条」）" '\.tile\(\)' Sources -- \
    Sources/Reader/ReaderView.swift

# 「重排 + 钉回」只走 ReaderView.relayout { }（AGENTS.md「已知关键坑」）。
# 白名单：relayout 本身；ReaderView 的首次落位同一语义（flag 由 defer 收），改走 relayout 会多一次 geometryChanged、动首帧显示，要先与用户确认（红线 ⑧）
rule relayouting "relayouting = true 只在 ReaderView.relayout { } 里（AGENTS.md「已知关键坑」）" 'relayouting = true' Sources -- \
    Sources/Reader/ReaderView+Zoom.swift Sources/Reader/ReaderView.swift

# OCR 引擎选择只在 OCRBackend，别在调用处比 "paddle" 字面量（AGENTS.md「OCR 引擎」）
rule paddle-literal "别比 \"paddle\" 字面量，问 OCRBackend.current（AGENTS.md「OCR 引擎」）" '"paddle"' Sources -- \
    Sources/App/OCRBackend.swift

# OCR 文字一律消费 ocrVisibleRuns（已滤水印块），ocrRuns 只给落库（AGENTS.md「OCR」）。
# 白名单：DocSession 自己（读写缓存）；自测 leaveContent 核对缓存有没有清空
rule ocr-runs "消费 OCR 文字用 DocSession.ocrVisibleRuns(page:)，别直接读 ocrRuns（AGENTS.md「OCR」）" '\.ocrRuns\b' Sources -- \
    Sources/App/DocSession.swift Sources/App/DocSession+OCR.swift Sources/SelfTest/Cases/TabCases.swift

# 测试里别写死结构版本号（P0-0 改成 == LibraryStore.schemaVersion）
rule owc-send "别从外面戳别的对象的 objectWillChange.send()：工作区用 stateChanged()，一次性命令直接调拥有者（AGENTS.md「变化通知」，清理方案 66.5）" \
    '[A-Za-z0-9_)\]]\.objectWillChange\.send\(\)' Sources -- \
    Sources/App/DocSession+OCR.swift `# 闭包里的 self.objectWillChange（OCR 水印掩码变了）` \
    Sources/MCP/MCPServer.swift `# 闭包里的 self.objectWillChange（本机地址列表变了）`

rule id-prefix "通知名 / 队列名 / 拖放类型等标识一律 tech.xvanturing.unireader. 前缀（用户规矩：包名前缀一律 tech.xvanturing.，清理方案 66.11）" \
    '"com\.xvan\.' Sources --

rule schema-literal "别写死 schemaVersion == 数字，比 LibraryStore.schemaVersion" 'schemaVersion *== *[0-9]' Sources Packages server/Sources server/Tests spike Tests --

# 红线 ⑤：显示页图的窗口 colorSpace 必须 = 页图色彩空间（sRGB）。新开带页图的窗口加进这里
require window-srgb "带页图的窗口要设 win.colorSpace = .sRGB（AGENTS.md 红线 ⑤）" 'colorSpace = \.sRGB' \
    Sources/Window/ReaderWindowController.swift Sources/Window/RefWindowController.swift

# 埋点的键（第 54 项，AM D.5）：埋点与检查共用 ProbeKey 枚举，改名编译器管；这里管「删了埋点、枚举还在」——
# 那样「应为 0」的检查永远通过。每个键都要有埋点（App 代码里 Probe.hit / time / elapsed），也都要有测试读它（自测或界面测试）。
probe_bad=""
while IFS= read -r k; do
    grep -rqE "Probe\.(hit|time|elapsed)\(\.$k\b" --include='*.swift' --exclude-dir=SelfTest Sources || probe_bad="${probe_bad}${k}：App 代码里没有埋点"$'\n'
    grep -rqE "\.$k\b" --include='*.swift' Sources/SelfTest Tests/UniReaderTests || probe_bad="${probe_bad}${k}：自测 / 界面测试里没人读"$'\n'
done < <(sed -nE 's/^ *case ([a-zA-Z]+) = ".*/\1/p' Sources/Support/Probe.swift)
if [ -n "$probe_bad" ]; then printf '✘ probe-keys：ProbeKey 的每个键都要有埋点、有测试读（Sources/Support/Probe.swift）\n%s' "$probe_bad"; failed=$((failed + 1))
else printf '✔ probe-keys\n'; passed=$((passed + 1)); fi

# 纯逻辑模块只给外面真正用到的加 public（第 55 项，Package.swift 开头的规矩）：按名字查，规则写在脚本开头
if public_bad=$(python3 scripts/check-public.py); then printf '✔ public-unused\n'; passed=$((passed + 1))
else printf '✘ public-unused：Packages/UniReaderKit 里这些 public 外面没用到，去掉（编译器要求的在行末写 // public：原因）\n%s\n' "$public_bad"; failed=$((failed + 1)); fi

# 函数不超过 80 行（清理方案 T18）：豁免哪几类、为什么，写在脚本开头
if long_bad=$(python3 scripts/check-long-funcs.py); then printf '✔ long-funcs\n'; passed=$((passed + 1))
else printf '✘ long-funcs：这些函数超过 80 行，按主题拆开（豁免的几类见 scripts/check-long-funcs.py 开头）\n%s\n' "$long_bad"; failed=$((failed + 1)); fi

# 本地化文字：同一个键在一份 Localizable.strings 里只许出现一次（第 94 项）——重了的话后一条盖前一条，
# 2026-12-07 查出诊断页的 Pages / Ink 把检查器的「页数」盖成了「页图」，读代码看不出来
strings_bad=""
for f in Sources/*.lproj/Localizable.strings; do
    # 整条管道按字节比（LC_ALL=C）：macOS 的 sort / uniq 按 UTF-8 排序规则会把「Add Note」和「Add Note…」当成同一个
    d=$(LC_ALL=C grep -oE '^"([^"\\]|\\.)*"[[:space:]]*=' "$f" | LC_ALL=C sed -E 's/[[:space:]]*=$//' | LC_ALL=C sort | LC_ALL=C uniq -d | tr '\n' ' ')
    [ -n "$d" ] && strings_bad="${strings_bad}${f}：${d}"$'\n'
done
if [ -n "$strings_bad" ]; then printf '✘ strings-dup：Localizable.strings 里同一个键出现了不止一次（后一条盖前一条）\n%s' "$strings_bad"; failed=$((failed + 1))
else printf '✔ strings-dup\n'; passed=$((passed + 1)); fi

# spike/ 里每个文件都登记在 spike/MANIFEST.tsv（清理方案 §2.5）
manifest_bad=""
for f in spike/*; do
    b="${f#spike/}"
    [ "$b" = "MANIFEST.tsv" ] && continue
    cut -f1 spike/MANIFEST.tsv | grep -qxF "$b" || manifest_bad="$manifest_bad$b"$'\n'
done
if [ -n "$manifest_bad" ]; then printf '✘ spike-manifest：spike/ 里新加的文件要在 spike/MANIFEST.tsv 登记\n%s' "$manifest_bad"; failed=$((failed + 1))
else printf '✔ spike-manifest\n'; passed=$((passed + 1)); fi

printf '\n规则：%d 条通过，%d 条不过\n' "$passed" "$failed"
[ $failed -eq 0 ]
