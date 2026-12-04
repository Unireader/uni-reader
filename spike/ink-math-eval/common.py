"""手写公式实测各识别脚本共用：样本清单、图片路径、写结果（`HANDWRITING-MATH-PLAN.md §5`）。"""
import csv, os

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
TRUTH = os.path.join(ROOT, "spike", "ink-math-truth.tsv")
SNIP = os.path.join(ROOT, "build", "spike-out", "ink-math", "snippets")
BOARDS = os.path.join(ROOT, "build", "spike-out", "ink-math", "boards")
OUT = os.path.join(ROOT, "build", "spike-out", "ink-math")


def names():
    with open(TRUTH, encoding="utf-8") as f:
        return [r["snippet"] for r in csv.DictReader(f, delimiter="\t", quoting=csv.QUOTE_NONE)]


def image(name):
    return os.path.join(SNIP, name + ".png")


def stem(name):
    """这段所在那道题的题干（导出时写进 boards/<题目 id>.json；段名前 8 位 = 题目 id 前 8 位）。"""
    import json, glob
    hit = glob.glob(os.path.join(BOARDS, name[:8] + "*.json"))
    return json.load(open(hit[0], encoding="utf-8")).get("stem", "") if hit else ""


def write(label, rows):
    path = os.path.join(OUT, f"pred-{label}.tsv")
    with open(path, "w", encoding="utf-8") as f:
        f.write("snippet\tlatex\tseconds\n")
        for n, latex, sec in rows:
            f.write(f"{n}\t{latex.replace(chr(9), ' ').replace(chr(10), ' ')}\t{sec:.3f}\n")
    print(f"→ {path}")
