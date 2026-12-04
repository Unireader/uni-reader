"""视觉模型（mlx-vlm，本机 MLX）跑手写公式样本（`HANDWRITING-MATH-PLAN.md §5`）。
运行（Mac）：build/ink-math-venv-mlx/bin/python spike/ink-math-eval/run_mlx_vlm.py <模型> <结果名> [--stem]
  例：… phxember/Uni-MuMER-Qwen2.5-VL-3B Uni-MuMER-3B --lenient
      … build/models/Uni-MuMER-Qwen3-VL-4B Uni-MuMER-Qwen3-VL-4B（先跑 prep_qwen3vl.py 改配置）
环境：uv venv --python 3.12 build/ink-math-venv-mlx && uv pip install --python build/ink-math-venv-mlx/bin/python mlx-vlm torch torchvision
提示词用 Uni-MuMER 训练时的原句；--stem 时在后面附上这道题的题干（草稿是在演算这道题）。贪心解码（temperature 0）。
"""
import sys, time
from mlx_vlm import load, generate, apply_chat_template
import common

PROMPT = ("I have an image of a handwritten mathematical expression. "
          "Please write out the expression of the formula in the image using LaTeX format.")

repo, label = sys.argv[1], sys.argv[2]
with_stem = "--stem" in sys.argv
# --lenient：放过权重里多出来的参数。Uni-MuMER-Qwen2.5-VL-3B 的配置是输出层与词嵌入共用（tie_word_embeddings），
# 权重里却另存了一份 lm_head，mlx-vlm 严格加载会报「parameters not in model」；已核对那份与词嵌入逐位相同（§5.2），丢掉不影响结果。
model, processor = load(repo, strict="--lenient" not in sys.argv)
config = model.config


def ask(name):
    text = PROMPT
    if with_stem:
        text += ("\nThe handwriting is scratch work for this problem (for context only; transcribe exactly what is written): "
                 + common.stem(name))
    prompt = apply_chat_template(processor, config, text, num_images=1)
    out = generate(model, processor, prompt, image=[common.image(name)], max_tokens=512, temperature=0.0, verbose=False)
    return (out.text if hasattr(out, "text") else str(out)).strip()


items = common.names()
ask(items[0])   # 预热，不计时
rows = []
for n in items:
    t = time.perf_counter()
    latex = ask(n)
    dt = time.perf_counter() - t
    rows.append((n, latex, dt))
    print(f"{n}\t{dt:.2f}s\t{latex}", flush=True)
common.write(label, rows)
