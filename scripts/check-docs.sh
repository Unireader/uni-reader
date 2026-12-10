#!/bin/bash
# 文档与代码对得上（清理方案第 88 项）：查什么写在 scripts/check-docs.py 开头。用法：bash scripts/check-docs.sh
cd "$(dirname "$0")/.." || exit 2
exec python3 scripts/check-docs.py
