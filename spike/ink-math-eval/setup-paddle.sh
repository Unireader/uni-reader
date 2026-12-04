#!/usr/bin/env bash
# 手写公式实测（`HANDWRITING-MATH-PLAN.md §5`）：装 PP-FormulaNet 要用的 Python 环境。由用户在 Mac 上跑（联网装包）。
#   cd <仓库根目录> && bash spike/ink-math-eval/setup-paddle.sh
# 装在 build/ink-math-venv（build/ 不进 git，删掉这个目录就卸干净了）。模型第一次识别时从 Hugging Face 下（S / M / L 一共约 1～2 GB）。
set -euo pipefail
cd "$(dirname "$0")/../.."
VENV=build/ink-math-venv
command -v uv >/dev/null || { echo "缺 uv（brew install uv）"; exit 1; }
uv venv --python 3.12 "$VENV"
# PaddlePaddle 3.x 的 macOS arm64 CPU 版（官方源）
uv pip install --python "$VENV/bin/python" paddlepaddle==3.2.0 --index-url https://www.paddlepaddle.org.cn/packages/stable/cpu/
# paddleocr 默认只带 paddlex[ocr-core]；公式识别（UniMERNet 解码）要的 tokenizers / ftfy 等在 paddlex 的 ocr 依赖组里
uv pip install --python "$VENV/bin/python" paddleocr "paddlex[ocr]"
"$VENV/bin/python" -c "import paddle, paddleocr; print('paddle', paddle.__version__, '· paddleocr', paddleocr.__version__)"
echo "装好了：$VENV"
