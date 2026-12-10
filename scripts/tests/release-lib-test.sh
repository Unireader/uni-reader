#!/usr/bin/env bash
# scripts/lib/ 的发版共用件测试（清理方案 T17）：读改版本号、appcast 插入。不编译、不签名、不联网，几秒跑完。
# 用法：bash scripts/tests/release-lib-test.sh（check.sh 里也跑）
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fails=0
check() { if [[ "$2" == "$3" ]]; then echo "  ✓ $1"; else echo "  ✗ $1：期望 [$3]，实际 [$2]"; fails=$((fails + 1)); fi; }

echo "版本号读写"
cat > "$TMP/project.yml" <<'YML'
settings:
  base:
    MARKETING_VERSION: "0.3.43"
    CURRENT_PROJECT_VERSION: "57"
YML
(
  cd "$TMP"
  PROJECT_YML=project.yml
  # shellcheck source=scripts/lib/macos-build.sh
  source "$ROOT/scripts/lib/macos-build.sh"
  echo "$(mb_read_setting MARKETING_VERSION) $(mb_read_setting CURRENT_PROJECT_VERSION)" > got1
  mb_set_versions "0.3.44" ""
  echo "$(mb_read_setting MARKETING_VERSION) $(mb_read_setting CURRENT_PROJECT_VERSION)" > got2
  mb_set_versions "" "58"
  echo "$(mb_read_setting MARKETING_VERSION) $(mb_read_setting CURRENT_PROJECT_VERSION)" > got3
  echo "$APP" > got4
)
check "读出当前值" "$(cat "$TMP/got1")" "0.3.43 57"
check "只改版本号" "$(cat "$TMP/got2")" "0.3.44 57"
check "只改构建号" "$(cat "$TMP/got3")" "0.3.44 58"
check "导出的 app 在 build/export 下" "$(cat "$TMP/got4")" "build/export/UniReader.app"

echo "appcast 插入"
MARKER="<!-- BEGIN-ITEMS (release.sh inserts new entries here, newest first) -->"
printf '<rss>\n  <channel>\n    %s\n    <item>旧的</item>\n  </channel>\n</rss>\n' "$MARKER" > "$TMP/appcast.xml"
# shellcheck disable=SC2016  # 反引号是发布日志里的 Markdown 代码，不是命令
printf '<!-- lang:zh -->\n## 中文\n- 修好 **粗体** 与 `代码` <空>\n<!-- lang:en -->\n## English\n- Fixed https://example.com\n' > "$TMP/notes.md"
python3 "$ROOT/scripts/lib/appcast-insert.py" "$TMP/appcast.xml" "$MARKER" v0.3.44 0.3.44 58 SIG== 1234 \
  https://dl/x.zip https://rel/v0.3.44 "$TMP/notes.md"
check "新条目在标记行之后、旧条目之前" "$(grep -n -E 'BEGIN-ITEMS|<title>v0.3.44|旧的' "$TMP/appcast.xml" | cut -d: -f1 | tr '\n' ' ')" "3 5 26 "
check "签名与长度" "$(grep -c 'length="1234" type="application/octet-stream" sparkle:edSignature="SIG=="' "$TMP/appcast.xml")" "1"
check "按语言拆成两段" "$(grep -c '<description xml:lang=' "$TMP/appcast.xml")" "2"
check "尖括号先转义" "$(grep -c '&lt;空&gt;' "$TMP/appcast.xml")" "1"
check "版本号 / 构建号" "$(grep -c -E '<sparkle:version>58</sparkle:version>|<sparkle:shortVersionString>0.3.44<' "$TMP/appcast.xml")" "2"
printf '<rss/>\n' > "$TMP/bad.xml"
if python3 "$ROOT/scripts/lib/appcast-insert.py" "$TMP/bad.xml" "$MARKER" v1 1 1 s 1 u l "$TMP/notes.md" 2>/dev/null; then
  check "没有标记行就拒绝写" "写了" "拒绝"
else
  check "没有标记行就拒绝写" "$(cat "$TMP/bad.xml")" "<rss/>"
fi

if [[ $fails -eq 0 ]]; then echo "结果：全部通过"; else echo "结果：$fails 条不过"; exit 1; fi
