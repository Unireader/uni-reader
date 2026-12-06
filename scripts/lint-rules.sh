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
    local hits line file ok a bad=""
    hits=$(grep -rnE --include='*.swift' "$pattern" "${dirs[@]}" 2>/dev/null)
    while IFS= read -r line; do
        [ -z "$line" ] && continue
        file="${line%%:*}"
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

printf '\n规则：%d 条通过，%d 条不过\n' "$passed" "$failed"
[ $failed -eq 0 ]
