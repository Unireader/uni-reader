#!/usr/bin/env python3
"""文档与代码对得上（清理方案第 88 项，`scripts/check-docs.sh` 调它；`check.sh` 里跑）。

查六件事，任一不过退出码 1：
  ① `REQUIREMENTS.md §9` 每条的验证引用真实存在：S: spike/ 下的文件、U: 测试类（模块测试 / 界面测试）、T: 自测键、
     X: 服务器测试类、A: 安卓测试类、L: lint 规则、M: `MANUAL-CHECKS.md` 的条目；
  ② `spike/MANIFEST.tsv` 里「保留（集成 / 向量 / 夹具 / 生成器）」的每一项至少被一个 R- 引用（数据类与工具不要求）；
  ③ 「文件名 §N」引用都能在那份文档里找到 `## N` / `### N.M` 标题；「文件名「节名」」引用能找到含这几个字的标题或加粗条目；
  ④ `docs/agents/STRUCTURE.md`「按目录的文件清单」覆盖每个 `Sources/**/*.swift` 与 `Packages/UniReaderKit/Sources/**/*.swift`，表里的文件都存在；
  ⑤ 代码注释里不再出现已删掉的类型名（`STALE_TYPES`）；写来历的句子（含「替代 SwiftUI」「原 SwiftUI」「SwiftUI 版」等）放行；
  ⑥ `HISTORY.md` 索引的条目数 = `history/<月>.md` 里 `## ` 标题数。
"""
import os, re, sys, glob

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(ROOT)
bad = []

def read(p):
    with open(p, encoding="utf-8") as f:
        return f.read()

def swift_files(*roots):
    out = []
    for r in roots:
        for dp, _, fs in os.walk(r):
            out += [os.path.join(dp, f) for f in fs if f.endswith(".swift")]
    return sorted(out)

# ---------- ① R- 验证引用 ----------
req = read("docs/REQUIREMENTS.md")
sec9 = req[req.index("## 9. 需求清单与验证"):]
rows = [l for l in sec9.split("\n") if l.startswith("| R-")]
test_src = "\n".join(read(f) for f in swift_files("Tests", "Packages/UniReaderKit/Tests"))
server_src = "\n".join(read(f) for f in swift_files("server/Tests"))
selftest_keys = set(re.findall(r'\.init\(key: "([A-Za-z0-9]+)"', read("Sources/SelfTest/SelfTestCase.swift")))
lint = read("scripts/lint-rules.sh")
lint_rules = set(re.findall(r'^rule ([a-z0-9-]+) ', lint, re.M)) | set(re.findall(r'^require ([a-z0-9-]+) ', lint, re.M)) \
    | set(re.findall(r"printf '✔ ([a-z0-9-]+)", lint))
manual = read("docs/MANUAL-CHECKS.md")
manual_ids = set(re.findall(r'^### (M-\d{3})', manual, re.M))
android_tests = {os.path.splitext(os.path.basename(p))[0] for p in glob.glob("android/app/src/test/**/*.kt", recursive=True)}
referenced_spike = set()
seen_ids = set()
for l in rows:
    cells = [c.strip() for c in l.strip().strip("|").split("|")]
    rid, verify = cells[0], cells[3]
    if rid in seen_ids: bad.append(f"① {rid} 编号重复")
    seen_ids.add(rid)
    for kind, name in re.findall(r'\b([SUTXALM]): ([A-Za-z0-9_.\-]+)', verify):
        ok = True
        if kind == "S":
            ok = os.path.exists(os.path.join("spike", name)); referenced_spike.add(name)
        elif kind == "U":
            ok = re.search(r'\b(class|struct) ' + re.escape(name) + r'\b', test_src) is not None
        elif kind == "T":
            ok = name in selftest_keys
        elif kind == "X":
            ok = re.search(r'\b(class|struct) ' + re.escape(name) + r'\b', server_src) is not None
        elif kind == "A":
            ok = name in android_tests or not os.path.isdir("android")   # 安卓子仓库不在时不查
        elif kind == "L":
            ok = name in lint_rules
        elif kind == "M":
            ok = name in manual_ids
        if not ok: bad.append(f"① {rid} 的验证引用 {kind}: {name} 不存在")

# ---------- ② MANIFEST 保留项被引用 ----------
for line in read("spike/MANIFEST.tsv").split("\n"):
    if line.startswith("#") or "\t" not in line: continue
    name, cls = line.split("\t")[:2]
    if cls.startswith("保留") and not any(k in cls for k in ("数据",)) and name not in referenced_spike:
        bad.append(f"② spike/{name}（{cls}）没有被任何 R- 引用")

# ---------- ③ § 与节名引用 ----------
DOC_DIRS = ["docs", "docs/agents"]
def find_doc(name, prefix=""):
    if prefix:
        for base in (prefix, "docs/" + prefix):
            p = os.path.join(base, name)
            if os.path.exists(p): return p
        return None
    for d in DOC_DIRS:
        p = os.path.join(d, name)
        if os.path.exists(p): return p
    if name in ("AGENTS.md",): return "AGENTS.md"
    return None
headings_cache = {}
def headings(p):
    if p not in headings_cache:
        text = read(p)
        hs = re.findall(r'^#{1,6} +(.*)$', text, re.M)
        bolds = re.findall(r'\*\*([^*\n]{2,80})\*\*', text)
        headings_cache[p] = (hs, bolds, text)
    return headings_cache[p]
scan = ["AGENTS.md", "server/AGENTS.md"] + glob.glob("docs/*.md") + glob.glob("docs/agents/*.md") \
    + swift_files("Sources", "Packages/UniReaderKit/Sources") + glob.glob("scripts/*.sh") + glob.glob("scripts/*.py")
# 前面可以带目录（`records/`、`agents/`、`android/docs/agents/` 等）：按目录找那份文档
SEC = re.compile(r'`?((?:[A-Za-z0-9_.-]+/)*)([A-Z][A-Z0-9-]+\.md)`? ?§ ?(\d+(?:\.\d+)*)')
NAMED = re.compile(r'`?((?:[A-Za-z0-9_.-]+/)*)([A-Z][A-Z0-9-]+\.md)`? ?「([^」\n]{1,40})」')
for f in scan:
    if f.endswith("CLEANUP-PLAN.md") or f.endswith("check-docs.py"): continue   # 方案本身引用的是审计时的旧状态
    text = read(f)
    for m in SEC.finditer(text):
        prefix, doc, num = m.group(1), m.group(2), m.group(3)
        p = find_doc(doc, prefix)
        if not p: continue          # 找不到那份文档（安卓 / 服务器子仓库不在、已归档的）不查
        def has(path):
            return any(re.match(r'(?:[^\d]{0,8})?' + re.escape(num) + r'(?:[.\s、：:]|$)', h) for h in headings(path)[0])
        # 超长文档的按日期实现记录挪在 records/<同名>.md，编号一致（`docs/README.md`）
        rec = os.path.join("docs/records", doc)
        if not (has(p) or (os.path.exists(rec) and has(rec))):
            line = text.count("\n", 0, m.start()) + 1
            bad.append(f"③ {f}:{line} 引用 {doc} §{num}，那份文档里没有这一节")
    for m in NAMED.finditer(text):
        prefix, doc, name = m.group(1), m.group(2), m.group(3)
        p = find_doc(doc, prefix)
        if not p: continue
        hs, bolds, body = headings(p)
        key = name.strip()
        if not (any(key in h for h in hs) or any(key in b for b in bolds) or key in body):
            line = text.count("\n", 0, m.start()) + 1
            bad.append(f"③ {f}:{line} 引用 {prefix}{doc}「{name}」，那份文档里找不到")

# ---------- ④ STRUCTURE 文件清单 ----------
st = read("docs/agents/STRUCTURE.md")
if "按目录的文件清单" not in st:
    bad.append("④ STRUCTURE.md 没有「按目录的文件清单」一节")
else:
    listed = set(re.findall(r'^\| `([^`]+\.swift)` \|', st[st.index("按目录的文件清单"):], re.M))
    actual = set(swift_files("Sources", "Packages/UniReaderKit/Sources"))
    for f in sorted(actual - listed): bad.append(f"④ {f} 不在 STRUCTURE.md 的文件清单里")
    for f in sorted(listed - actual): bad.append(f"④ STRUCTURE.md 清单里的 {f} 不存在")

# ---------- ⑤ 注释里的已删类型名 ----------
STALE_TYPES = """ContentView RootView PageStreamView PageStreamSupport ReaderSurface PageCellView RefPageStream RefWindowView ReaderPane
ThumbnailListView InspectorView RadialMenuView ScratchCanvasLayers ScratchPadOverlay PenRackView LayerManagerView InlinePanelHeader
AgentChatView AIWebArea NoteBubbleView ImageBubbleView NoteEditorSheet ImageNoteEditorSheet ImageViewerSheet NoteTypeManagerView
BookmarkNameSheet ImageNoteViews ServerPanel WindowAccessor ToolbarPopovers JumpHistoryView DocPickerView MirrorSheets NotePropertiesView
SidebarView TOCListView PenToolbar RefScratch WindowCloser WindowLifecycle isStrayWindow ZoomAnim PageBuckets AIInlineLayer AIPanelView
AgentInlineLayer WikiLinkService AgentMarkdown MarkdownNoteReader MarkdownDisplayRenderer""".split()
HISTORY_OK = re.compile(r'原来这个文件|去掉了|原 UniReader|原来顶上|替代 SwiftUI|原 SwiftUI|SwiftUI 版|SwiftUI 时|SwiftUI 的 `|旧引擎|原来的 SwiftUI|改写成 AppKit|AppKit 版|移植自|迁移前|SwiftUI 那版')
stale = re.compile(r'\b(' + "|".join(STALE_TYPES) + r')\b')
for f in swift_files("Sources", "Packages/UniReaderKit/Sources"):
    prev = ""
    for i, line in enumerate(read(f).split("\n"), 1):
        c = line.find("//")
        if c < 0: prev = ""; continue
        comment = line[c:]
        m = stale.search(comment)
        # 来历句子可能折到下一行：上一行注释是来历句也放行
        if m and not HISTORY_OK.search(comment) and not HISTORY_OK.search(prev):
            bad.append(f"⑤ {f}:{i} 注释里还在说已删的 {m.group(1)}")
        prev = comment

# ---------- ⑥ HISTORY 条目数 ----------
for mon, n in re.findall(r'\| (\d{4}-\d\d) \| \[`history/\1\.md`\]\(history/\1\.md\) \| (\d+) \|', read("docs/HISTORY.md")):
    real = sum(1 for l in read(f"docs/history/{mon}.md").split("\n") if l.startswith("## "))
    if int(n) != real: bad.append(f"⑥ HISTORY.md 写 {mon} 有 {n} 条，实际 {real} 条")

for b in bad: print(b)
print(f"\n文档检查：{len(bad)} 处不过" if bad else "文档检查：全部通过")
sys.exit(1 if bad else 0)
