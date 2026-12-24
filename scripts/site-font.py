#!/usr/bin/env python3
"""裁剪项目主页（site/）的标题字体：只留标题里用到的字。

改了主页的标题文字后跑一次（要 fontTools，用 ~/.agents/_internal/_tmp/.venv/bin/python）：
    python scripts/site-font.py <ResourceHanRoundedCN-Bold.ttf>
只检查现有字体缺不缺字（不要原字体）：
    python scripts/site-font.py --check

原字体：思源圆体 v0.990（SIL OFL 1.1），https://github.com/CyanoHao/Resource-Han-Rounded/releases 的 RHR-CN 包。
"""
import re
import sys
from html import unescape
from pathlib import Path

from fontTools import subset
from fontTools.ttLib import TTFont

SITE = Path(__file__).resolve().parent.parent / "site"
FONT = SITE / "fonts" / "heading.woff"
# 用标题字体的元素：h1~h3（.brand 只有英文字母，已在基本字符里），同 style.css
HEADING = re.compile(r"<(h[1-3])\b[^>]*>(.*?)</\1>", re.S)


def used_characters() -> set[str]:
    chars = {chr(c) for c in range(0x20, 0x7F)} | {"\u00a0"}
    for page in (SITE / "index.html", SITE / "zh" / "index.html"):
        for match in HEADING.finditer(page.read_text(encoding="utf-8")):
            chars |= set(unescape(re.sub(r"<[^>]+>", "", match[2])))
    return {c for c in chars if c >= " "}


def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__)
        return 2
    chars = used_characters()
    if sys.argv[1] != "--check":
        options = subset.Options()
        options.flavor = "woff"
        options.layout_features = ["kern", "tnum", "palt", "halt"]
        options.name_IDs = [0, 1, 2, 13, 14]
        font = subset.load_font(sys.argv[1], options)
        subsetter = subset.Subsetter(options)
        subsetter.populate(text="".join(chars))
        subsetter.subset(font)
        subset.save_font(font, str(FONT), options)
    missing = sorted(c for c in chars if ord(c) not in TTFont(FONT).getBestCmap())
    if missing:
        print("标题字体缺字：" + " ".join(missing))
        return 1
    print(f"标题字体齐全：{len(chars)} 个字，{FONT.stat().st_size // 1024} KB")
    return 0


if __name__ == "__main__":
    sys.exit(main())
