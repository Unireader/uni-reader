"""给手写公式识别结果打分（`HANDWRITING-MATH-PLAN.md §5`）。只用标准库，实例 / Mac 都能跑：
  python3 spike/ink-math-eval/score.py build/spike-out/ink-math/pred-*.tsv
指标：完全一致（规整后逐字相同）、字符错误率（规整后的编辑距离 ÷ 答案长度）、平均每段秒数。
规整只抹掉不影响显示的写法差异（空白、\\left/\\right、间距命令、\\dfrac→\\frac、单字符的花括号…），不替模型改错。
"""
import sys, csv, re, os

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
TRUTH = os.path.join(ROOT, "spike", "ink-math-truth.tsv")

SAME = [(r"\\dfrac|\\tfrac", r"\\frac"), (r"\\leqslant|\\le(?![a-z])", r"\\leq"), (r"\\geqslant|\\ge(?![a-z])", r"\\geq"),
        (r"\\ne(?![a-z])", r"\\neq"), (r"\\to(?![a-z])", r"\\rightarrow"), (r"\\mathrm\{d\}", "d"),
        (r"\\operatorname\{([a-z]+)\}", r"\\\1"), (r"\\limits", ""), (r"\\displaystyle", ""),
        (r"\\left|\\right|\\big[lr]?|\\Big[lr]?", ""), (r"\\[,;:!]|\\quad|\\qquad|~", "")]


def norm(s):
    s = s.strip().strip("$")
    s = re.sub(r"^\\\[(.*)\\\]$", r"\1", s, flags=re.S).strip()   # 外面包的 \[ … \]
    s = re.sub(r"^```(?:latex)?\s*(.*?)\s*```$", r"\1", s, flags=re.S).strip().strip("$")   # 视觉模型偶尔包代码块
    for a, b in SAME:
        s = re.sub(a, b, s)
    # 矩阵 / 分段的等价写法：[\begin{matrix}…\end{matrix}] = bmatrix，|…| = vmatrix，\{…\right. = cases
    s = re.sub(r"\\begin\s*\{\s*(cases)\s*\}", r"\\begin{cases}", s)
    s = re.sub(r"\[\s*\\begin\s*\{\s*matrix\s*\}(.*?)\\end\s*\{\s*matrix\s*\}\s*\]", r"\\begin{bmatrix}\1\\end{bmatrix}", s, flags=re.S)
    s = re.sub(r"\|\s*\\begin\s*\{\s*matrix\s*\}(.*?)\\end\s*\{\s*matrix\s*\}\s*\|", r"\\begin{vmatrix}\1\\end{vmatrix}", s, flags=re.S)
    s = re.sub(r"\\\{\s*\\begin\s*\{\s*matrix\s*\}(.*?)\\end\s*\{\s*matrix\s*\}\s*\.?", r"\\begin{cases}\1\\end{cases}", s, flags=re.S)
    s = re.sub(r"\\begin\s*\{\s*(\w+)\s*\}", r"\\begin{\1}", s)
    s = re.sub(r"\\end\s*\{\s*(\w+)\s*\}", r"\\end{\1}", s)
    s = re.sub(r"\s+", "", s)
    # 函数名不带反斜杠（ln、sin…，只差正体 / 斜体）算同一个
    s = re.sub(r"(?<![\\A-Za-z])(arcsin|arccos|arctan|sin|cos|tan|cot|sec|csc|ln|log|lim|exp)(?![A-Za-z])", r"\\\1", s)
    s = re.sub(r"([\^_])\{(\\?[A-Za-z0-9])\}", r"\1\2", s)   # ^{2} → ^2，_{n} → _n
    s = s.rstrip(".,")   # 句末顺手点的点 / 逗号
    return s


def dist(a, b):
    prev = list(range(len(b) + 1))
    for i, ca in enumerate(a, 1):
        cur = [i]
        for j, cb in enumerate(b, 1):
            cur.append(min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (ca != cb)))
        prev = cur
    return prev[-1]


def read(path):
    with open(path, encoding="utf-8") as f:
        return {r["snippet"]: r for r in csv.DictReader(f, delimiter="\t", quoting=csv.QUOTE_NONE)}


def main():
    truth = read(TRUTH)
    print(f"答案 {len(truth)} 段")
    print(f"{'结果文件':40} {'完全一致':>10} {'字符错误率':>10} {'秒/段':>8}")
    for p in sys.argv[1:]:
        pred = read(p)
        exact = 0; err = 0; total = 0; secs = []
        for n, t in truth.items():
            g = norm(t["latex"]); r = norm(pred.get(n, {}).get("latex", ""))
            exact += g == r
            err += dist(g, r); total += len(g)
            s = pred.get(n, {}).get("seconds")
            if s:
                secs.append(float(s))
        sec = f"{sum(secs) / len(secs):.2f}" if secs else "-"
        print(f"{os.path.basename(p):40} {exact:>4}/{len(truth):<5} {err / max(1, total):>10.1%} {sec:>8}")


if __name__ == "__main__":
    main()
