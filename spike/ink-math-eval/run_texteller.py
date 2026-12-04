"""TexTeller 跑手写公式样本（`HANDWRITING-MATH-PLAN.md §5`）。
运行（Mac）：build/ink-math-venv-tt/bin/python spike/ink-math-eval/run_texteller.py
环境：uv venv --python 3.12 build/ink-math-venv-tt && uv pip install --python build/ink-math-venv-tt/bin/python texteller
模型第一次从 Hugging Face 下（OleehyO/TexTeller）。输出 build/spike-out/ink-math/pred-TexTeller.tsv。
"""
import time, torch
from texteller import load_model, load_tokenizer, img2latex
import common

device = torch.device("mps") if torch.backends.mps.is_available() else torch.device("cpu")
print("设备", device, flush=True)
model, tok = load_model(), load_tokenizer()
items = common.names()
img2latex(model, tok, [common.image(items[0])], device=device)   # 预热，不计时
rows = []
for n in items:
    t = time.perf_counter()
    latex = img2latex(model, tok, [common.image(n)], device=device)[0]
    dt = time.perf_counter() - t
    rows.append((n, latex, dt))
    print(f"{n}\t{dt:.2f}s\t{latex}", flush=True)
common.write("TexTeller", rows)
