"""把 transformers 5 写法的 Qwen3-VL 配置改成 mlx-vlm 0.8.2 认的旧写法（`HANDWRITING-MATH-PLAN.md §5.2`）。
新写法把 rope_theta / mrope_section 收进 text_config.rope_parameters，mlx-vlm 读 text_config.rope_theta 报 missing。
权重不动：输出目录里只有改过的 config.json，其余文件链接到 Hugging Face 缓存。
运行（Mac）：build/ink-math-venv-mlx/bin/python spike/ink-math-eval/prep_qwen3vl.py phxember/Uni-MuMER-Qwen3-VL-4B build/models/Uni-MuMER-Qwen3-VL-4B
"""
import json, os, sys
from huggingface_hub import snapshot_download

repo, out = sys.argv[1], sys.argv[2]
src = snapshot_download(repo)
os.makedirs(out, exist_ok=True)
for f in os.listdir(src):
    dst = os.path.join(out, f)
    if f == "config.json" or os.path.lexists(dst):
        continue
    os.symlink(os.path.realpath(os.path.join(src, f)), dst)
c = json.load(open(os.path.join(src, "config.json")))
t = c["text_config"]
rp = t.get("rope_parameters") or {}
t.setdefault("rope_theta", rp.get("rope_theta", 5000000))
t.setdefault("rope_scaling", {k: v for k, v in rp.items() if k != "rope_theta"})
json.dump(c, open(os.path.join(out, "config.json"), "w"), indent=2)
print("写好", out, "rope_theta", t["rope_theta"], "rope_scaling", t["rope_scaling"])
