#!/usr/bin/env bash
# 手写公式实测（`HANDWRITING-MATH-PLAN.md §5`）：按当时的确切版本恢复 Python 环境。由用户在 Mac 上跑（联网装包）。
#   cd <仓库根目录> && bash spike/ink-math-eval/restore-envs.sh [paddle] [mlx] [texteller]      # 不写 = 三个都装，约 3.9 GB
# 三个环境 2026-12-23 删掉腾地方，版本清单是删之前导出的 requirements-<名字>.txt（Python 3.12.11）。
set -euo pipefail
cd "$(dirname "$0")/../.."
command -v uv >/dev/null || { echo "缺 uv（brew install uv）"; exit 1; }
[ $# -gt 0 ] || set -- paddle mlx texteller

for name in "$@"; do
  case "$name" in
    paddle)    venv=build/ink-math-venv ;;
    mlx)       venv=build/ink-math-venv-mlx ;;
    texteller) venv=build/ink-math-venv-tt ;;
    *) echo "不认识：$name（可选 paddle / mlx / texteller）"; exit 1 ;;
  esac
  req="spike/ink-math-eval/requirements-$name.txt"
  echo "== $name → $venv"
  uv venv --python 3.12.11 "$venv"
  if [ "$name" = paddle ]; then
    # PaddlePaddle 的 macOS arm64 CPU 版走官方源，其余走 PyPI
    uv pip install --python "$venv/bin/python" "$(grep '^paddlepaddle==' "$req")" \
      --index-url https://www.paddlepaddle.org.cn/packages/stable/cpu/
  fi
  uv pip install --python "$venv/bin/python" -r "$req"
done
echo "装好了：$*"
