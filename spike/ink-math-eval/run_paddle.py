"""PP-FormulaNet 跑手写公式样本（`HANDWRITING-MATH-PLAN.md §5`）。
运行（Mac，先跑 setup-paddle.sh）：
  build/ink-math-venv/bin/python spike/ink-math-eval/run_paddle.py [模型名…]
默认跑 PP-FormulaNet_plus-S / -M / -L。输入：spike/ink-math-truth.tsv 里列的段（build/spike-out/ink-math/snippets/<段>.png）。
输出：build/spike-out/ink-math/pred-<模型名>.tsv（snippet / latex / 秒），再用 score.py 打分。
"""
import sys, time, csv, os

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
TRUTH = os.path.join(ROOT, "spike", "ink-math-truth.tsv")
SNIP = os.path.join(ROOT, "build", "spike-out", "ink-math", "snippets")
OUT = os.path.join(ROOT, "build", "spike-out", "ink-math")


def names():
    with open(TRUTH, encoding="utf-8") as f:
        return [r["snippet"] for r in csv.DictReader(f, delimiter="\t", quoting=csv.QUOTE_NONE)]


def formula_of(res):
    """结果对象里取 LaTeX：不同版本的结果有的直接是字典、有的包在 json["res"] 里。"""
    for get in (lambda r: r["rec_formula"], lambda r: r.json["res"]["rec_formula"], lambda r: r.json["rec_formula"]):
        try:
            v = get(res)
            if isinstance(v, str):
                return v
        except Exception:
            pass
    return ""


def main():
    from paddleocr import FormulaRecognition
    models = sys.argv[1:] or ["PP-FormulaNet_plus-S", "PP-FormulaNet_plus-M", "PP-FormulaNet_plus-L"]
    items = names()
    for m in models:
        print(f"== {m}（第一次会先下载模型）", flush=True)
        model = FormulaRecognition(model_name=m)
        model.predict(input=os.path.join(SNIP, items[0] + ".png"), batch_size=1)  # 预热，不计时
        rows = []
        for n in items:
            t = time.perf_counter()
            out = list(model.predict(input=os.path.join(SNIP, n + ".png"), batch_size=1))
            dt = time.perf_counter() - t
            latex = formula_of(out[0]) if out else ""
            rows.append((n, latex.replace("\t", " ").replace("\n", " "), f"{dt:.3f}"))
            print(f"{n}\t{dt:.2f}s\t{latex}", flush=True)
        path = os.path.join(OUT, f"pred-{m}.tsv")
        with open(path, "w", encoding="utf-8") as f:
            f.write("snippet\tlatex\tseconds\n")
            for r in rows:
                f.write("\t".join(r) + "\n")
        print(f"→ {path}")


if __name__ == "__main__":
    main()
