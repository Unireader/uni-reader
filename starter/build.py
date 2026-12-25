#!/usr/bin/env python3
"""生成随 App 一起发的示例工作区（`docs/STARTER-WORKSPACE.md`）。

用法：python3 starter/build.py [mac|ios|android …]      # 不带参数 = 三端都做，每端中英各一份
产物：starter/seed/<平台>/Starter/<zh-Hans|en>/，提交进仓库；App 编译时原样带上，首次打开时拷一份出来用。
中间文件在 build/starter/。要 Mac 上的 Google Chrome（把 HTML 印成 PDF）和 Swift（写库、量文字在页面上的位置）。
"""
import json
import pathlib
import shutil
import subprocess
import sys
import tempfile

import book
import ink

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent
WORK = ROOT / "build/starter"
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"

# 页面上现成的标注：高亮与批注按文字找位置；下划线是一笔手写
TEXT = {
    "zh-Hans": dict(
        underline=(0, "随便划，随便写"), highlight=(2, "夜里用固定节奏的闪光告诉船只自己的位置"), quote=(2, "节奏各不相同"),
        note="这是一条**批注**。\n\n正文可以写 Markdown，也能放公式：$d=3.57\\sqrt{h}$",
        bookmark=(3, .36, "手写练习"), board="灯塔能看多远"),
    "en": dict(
        underline=(0, "Mark it up and write on it"), highlight=(2, "flashing in a fixed rhythm"), quote=(2, "near each other"),
        note="This is a **note**.\n\nNotes can hold Markdown and formulas: $d=3.57\\sqrt{h}$",
        bookmark=(3, .36, "Handwriting practice"), board="How far a lighthouse can be seen"),
}


def pdf(html, out):
    page = WORK / (out.stem + ".html")
    page.write_text(html, encoding="utf-8")
    with tempfile.TemporaryDirectory() as profile:
        subprocess.run([CHROME, "--headless=new", f"--user-data-dir={profile}", "--no-first-run", "--disable-background-networking",
                        "--disable-component-update", "--disable-sync", "--no-pdf-header-footer", "--generate-pdf-document-outline",
                        f"--print-to-pdf={out}", page.as_uri()], check=True, stderr=subprocess.DEVNULL, timeout=120)


def main(platforms):
    WORK.mkdir(parents=True, exist_ok=True)
    specs = []
    for platform in platforms:
        for lang, t in TEXT.items():
            zh = lang == "zh-Hans"
            out = WORK / f"{platform}-{lang}.pdf"
            pdf(book.html(platform, zh), out)
            folder = HERE / "seed" / platform / "Starter" / lang
            shutil.rmtree(folder, ignore_errors=True)
            folder.mkdir(parents=True)
            shutil.copytree(HERE / "notes" / lang, folder / "Notes")
            specs.append(dict(folder=str(folder), pdf=str(out), title=book.TITLE[zh], pageSize=[book.W, book.H], pageCount=6,
                              underline=t["underline"], highlight=t["highlight"], quote=t["quote"], note=t["note"],
                              notePinX=404 / book.W, bookmark=t["bookmark"], page4=ink.page4(), boardTitle=t["board"], board=ink.board(1 if platform == "mac" else .5)))
    spec = WORK / "spec.json"
    spec.write_text(json.dumps(specs, ensure_ascii=False), encoding="utf-8")
    subprocess.run(["swift", "run", "-q", "--package-path", str(ROOT / "Packages/UniReaderKit"), "StarterSeed", str(spec)], check=True)


if __name__ == "__main__":
    main(sys.argv[1:] or ["mac", "ios", "android"])
