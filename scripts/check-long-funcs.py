#!/usr/bin/env python3
"""超过 80 行的函数（清理方案 T18 的口径，lint-rules.sh 的 long-funcs 规则调它）。

逻辑函数（算法、处理流程、排版、画法）一律不超过 80 行。以下几类豁免——它们长在内容本身，拆开只是挪位置：
  · 自测用例（Sources/SelfTest/Cases/）：一条用例一个流程，要连着读；
  · UniAnim：跨端「逐行照抄」，超长函数拆分等安卓那轮一起做（清理方案决策 16）；
  · MCP 工具定义（返回 MCPTool 的函数）：长在 schema 与说明文字上，处理部分已各自抽成函数；
  · WireCodec 的 encode… / decode… 分派组：按协议小节一组一个 switch，case 与线格式一一对应。
按花括号配平粗算行数（够用：字符串里的括号先抹掉、// 注释去掉）。有超线的打印出来、退出码 1。
"""
import os, re, sys

LIMIT = 80
ROOTS = ["Sources", "Packages/UniReaderKit/Sources"]
SKIP_DIRS = ("Sources/SelfTest/Cases/", "Packages/UniReaderKit/Sources/UniAnim/")
DECL = re.compile(r'\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:private|fileprivate|public|internal|override|static|final|class|'
                  r'mutating|nonisolated|required|convenience)\s+)*(func\s+([^\s(<]+)|init[?!]?|deinit)')

def exempt(path, name, header):
    if path.startswith(SKIP_DIRS):
        return True
    if "-> MCPTool" in header:
        return True
    if path.endswith("Server/WireCodec.swift") and name and re.match(r'(encode|decode)[A-Z]', name):
        return True
    return False

bad = []
for root in ROOTS:
    for dp, _, files in os.walk(root):
        for fn in files:
            if not fn.endswith(".swift"):
                continue
            path = os.path.join(dp, fn)
            lines = open(path, encoding="utf-8").read().split("\n")
            i = 0
            while i < len(lines):
                m = DECL.match(lines[i])
                if not m or "{" not in "".join(lines[i:i + 8]):
                    i += 1
                    continue
                depth, started, j = 0, False, i
                while j < len(lines):
                    code = re.sub(r'"(?:\\.|[^"\\])*"', '""', lines[j]).split("//")[0]
                    depth += code.count("{") - code.count("}")
                    if "{" in code:
                        started = True
                    if started and depth <= 0:
                        break
                    j += 1
                n = j - i + 1
                header = " ".join(lines[i:i + 4])
                if n > LIMIT and not exempt(path, m.group(2), header):
                    bad.append(f"{path}:{i + 1} {m.group(1)}（{n} 行）")
                i += 1
for b in sorted(bad):
    print(b)
sys.exit(1 if bad else 0)
