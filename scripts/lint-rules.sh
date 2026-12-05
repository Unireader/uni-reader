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

printf '\n规则：%d 条通过，%d 条不过\n' "$passed" "$failed"
[ $failed -eq 0 ]
