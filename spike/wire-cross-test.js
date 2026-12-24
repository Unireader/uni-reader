// 二进制线格式 跨语言一致性测试（node）。
// 前置：先跑 Swift 端生成向量：
//   bash scripts/uitest.sh --only WireCodecTests（界面测试 Tests/UniReaderTests/WireCodecTests.swift；重写向量加 TEST_RUNNER_UNIREADER_WRITE_VECTORS=1）
// 再跑（项目根目录）：
//   node spike/wire-cross-test.js
// 做两件事：
//   1) JS 自身 round-trip 字节稳定：encode(x) === encode(decode(encode(x)))。
//   2) 与 Swift 导出的 spike/wire-vectors-swift.txt 逐条逐字节比对，证明两端编码结果**字节级一致**。
"use strict";
const fs = require("fs");
const path = require("path");
const Wire = require(path.join(__dirname, "wire.js"));

function hex(u8) { return Buffer.from(u8).toString("hex"); }

// —— canonical 消息集（顺序/数值必须与 Tests/UniReaderTests/WireCodecTests.swift 完全一致）——
const canonical = [
  { type: "auth", token: "abc123" },
  { type: "authOK", session: 0, udpPort: 0 },
  { type: "authOK", session: 305419896, udpPort: 8772 },   // 0x12345678
  { type: "authFail" },
  { type: "ping", t: 1700000000000 },
  { type: "pong", t: 1700000000000 },
  { type: "latency", ms: 42 },
  { type: "selectDoc", id: "1A2B" },
  { type: "pageTurn", dir: "next" },
  { type: "mode", mode: "erase" },
  { type: "pen", index: 3 },
  { type: "page", v: 5, index: 2, count: 100, w: 612, h: 792 },
  { type: "layout", docId: "H", v: "H", count: 2, pages: [[612, 792], [595, 842]] },
  { type: "viewport", page: 3, frac: 0.5, seq: 7 },
  { type: "viewport", page: 3, frac: 0.25, force: true },
  // 两项刻意落在**不同工作区**（ws）：docs 是跨工作区的混排，客户端按它分组（PROTOCOL §4.2）
  { type: "docs", list: [{ id: "a", title: "T1", ws: "W1" }, { id: "b", title: "标题", ws: "内覆盖" }], selected: "a", following: false },
  { type: "pens", list: [{ color: "rgba(24,90,210,0.5)", w: 8, t: "ballpoint" },
                          { color: "rgba(255,214,40,0.25)", w: 22, t: "marker" }], active: 1 },
  { type: "inkCancel" },
  { type: "strokes", list: [{ page: 1, pen: { color: "rgba(20,20,20,1)", w: 10, t: "pencil" },
                              pts: [[0.5, 0.25, 0.5], [0.75, 0.125, 1]] }] },
  { type: "scroll", page: 2, frac: 0.5, t: 123456 },
  { type: "hover", page: 1, nx: 0.5, ny: 0.25 },
  { type: "hover", phase: "end" },
  { type: "ink", phase: "begin", page: 0, pen: { color: "rgba(24,90,210,0.5)", w: 8, t: "ballpoint" }, pts: [[0.5, 0.5, 0.5]] },
  { type: "ink", phase: "move", pts: [[0.25, 0.75, 0.5], [0.5, 0.5, 1]] },
  { type: "ink", phase: "end" },
  { type: "erase", phase: "move", page: 1, pts: [[0.5, 0.5], [0.25, 0.25]] },
  { type: "erase", phase: "end" },
  { type: "probe", phase: "begin", page: 2, pts: [[0.5, 0.5]] },
  { type: "probe", phase: "move", pts: [[0.25, 0.25]] },
  { type: "probe", phase: "end" },
  { type: "nack", seqs: [1, 2, 3000000000] },
  // —— 新消息一律**追加在末尾**（安卓 WireCodecTest.kt 按行号索引这张表，往中间插会错位）——
  { type: "radial", open: false },
  { type: "radial", open: true, page: 4, cx: 0.5, cy: 0.25, highlight: 2,
    items: [{ kind: "pen", color: "rgba(24,90,210,0.5)", w: 8, t: "ballpoint" },
            { kind: "erase", color: "rgba(0,0,0,1)", w: 0, t: "ballpoint" },
            { kind: "page", color: "rgba(0,0,0,1)", w: 0, t: "ballpoint" }] },
  { type: "radial", open: true, page: 0, cx: 0.25, cy: 0.75, highlight: -1, items: [] },
  { type: "padGeom", pageW: 1024 },
  { type: "pressRing", on: false },
  { type: "pressRing", on: true, page: 3, nx: 0.5, ny: 0.25 },
  { type: "textNote", id: "n1", op: "upsert", page: 2, nx: 0.5, ny: 0.25, text: "批注" },
  { type: "textNote", id: "n1", op: "delete", page: 2, nx: 0.5, ny: 0.25, text: "" },
  { type: "notes", list: [{ id: "n1", page: 0, nx: 0.5, ny: 0.5, text: "hello" },
                          { id: "n2", page: 3, nx: 0.25, ny: 0.75, text: "笔记" }] },
  { type: "penset", list: [{ color: "rgba(24,90,210,0.5)", w: 8, t: "ballpoint" },
                            { color: "rgba(255,214,40,0.25)", w: 22, t: "marker" }], active: 1 },
  { type: "eraser", size: 0.02, mode: 1, ring: 1 },
  { type: "eraser", size: 0.5, mode: 0, ring: 0 },
  // ink begin 的尾部 flags：bit0=line（直线/尺子笔）。上面 #23 那条是 line 缺省(=0) 的同款。
  { type: "ink", phase: "begin", page: 0, pen: { color: "rgba(24,90,210,0.5)", w: 8, t: "ballpoint" },
    pts: [[0.5, 0.5, 0.5]], line: true },
  // 多层笔迹（0x3A）：图层表按 sortOrder 排、按下标对齐，active = 当前作画图层下标。
  { type: "layers", active: 1, list: [{ r: 255, g: 149, b: 0, visible: true, name: "老师批注" },
                                       { r: 0, g: 122, b: 255, visible: false, name: "My Notes" }] },
  // 平板发起的图层请求（0x26/0x27/0x28）：Mac 执行后照旧广播 layers 回权威状态。
  { type: "layerSelect", index: 1 },
  { type: "layerVisible", index: 0, visible: false },
  { type: "layerAdd" },
  // 平板发起的框选移动提交（0x47）：框选矩形（提交时用于 Mac 复判命中）+ 位移，均页内归一化。
  { type: "mode", mode: "lasso" },
  { type: "lassoMove", page: 2, x0: 0.2, y0: 0.3, x1: 0.6, y1: 0.5, dx: 0.1, dy: -0.05 },
  { type: "gotoPage", page: 42 },
  // strokes 的 ackRel（0x36 首字段，PROTOCOL.md §4.2）：Mac 已连续处理到的该客户端 REL seq。
  // 上面 #19 那条是 ackRel 缺省(=0) 的同款——浏览器不走 UDP，线上收到的恒是那个样子。
  { type: "strokes", ackRel: 305419896, list: [{ page: 1, pen: { color: "rgba(20,20,20,1)", w: 10, t: "pencil" },
                                                 pts: [[0.5, 0.25, 0.5], [0.75, 0.125, 1.0]] }] },
  // 平板打开工作区里尚未打开的文档（0x2A）：库文档 id（不是 docs 的窗口会话 id）。
  { type: "openDoc", id: "D1E2F3" },
  // 工作区书库全量镜像（0x3B）：id=库文档 id，open=是否已在某窗口打开。
  { type: "library", ws: "阅读", list: [{ id: "A1", title: "深入理解计算机系统", open: true },
                                        { id: "B2", title: "SICP", open: false }] },
  // PDF 目录（0x3C）：先序拍平 + depth；page=-1 是坏书签（线上 hasPage=0）。
  { type: "toc", docId: "abc123", list: [{ depth: 0, page: 0, frac: 0.0, label: "第一章" },
                                         { depth: 1, page: 4, frac: 0.25, label: "1.1 引言" },
                                         { depth: 0, page: -1, frac: 0.0, label: "坏书签" }] },
  // 目录跳转（0x29 带尾部可选 frac）：与上面那条「只跳页」的老形态各测一遍。
  { type: "gotoPage", page: 7, frac: 0.5 },
  // —— 草稿纸（v8，0x2B/0x2C/0x3D/0x3E）——
  // 列表 + 当前打开第几张（-1 = 没开，线上 0xFFFF）。bg 是 CSS 串，线上拆 r/g/b/a。
  // showPage（v10 尾部 u8）：P1 显式 true、P2 **整个键缺失**（两端都要兜底成 0，别各兜各的）。
  { type: "scratchpads", open: 1,
    list: [{ id: "P1", title: "推导", page: 3, nx: 0.25, ny: 0.5,
             bg: "rgba(255,255,255,1.0)", pattern: "dots", showPage: true },
           { id: "P2", title: "", page: 0, nx: 0.5, ny: 0.125,
             bg: "rgba(250,248,240,1.0)", pattern: "grid" }] },
  { type: "scratchpads", open: -1, list: [] },
  // 纸上笔迹：**无 page 字段**，点集是画布坐标（逻辑点，可负无界）。
  { type: "scratchStrokes", ackRel: 7,
    list: [{ pen: { color: "rgba(20,20,20,1.0)", w: 10.0, t: "pencil" },
             pts: [[-120.5, 64.25, 0.5], [512.0, -8.125, 1.0]] }] },
  { type: "scratchOpen", index: 2 },
  { type: "scratchOpen", index: -1 },
  { type: "scratchAdd", page: 5, nx: 0.75, ny: 0.25 },
  // 改纸样（0x2D）：底色 + 底纹。plain 也要走一遍（编码 0，最容易被 `?? 1` 兜底吃掉）。
  { type: "scratchPaper", index: 1, bg: "rgba(246,236,214,1.0)", pattern: "grid" },
  { type: "scratchPaper", index: 0, bg: "rgba(255,255,255,1.0)", pattern: "plain" },
  // —— 环形盘新扇区（radial kind 尾部追加 3=scratchAdd 4=textNote）+ 图钉拖动/新建笔记 ——
  // kind≠0 的项 pen 字段为占位 0（定长惯例），与 #33 的 erase/page 同款。
  { type: "radial", open: true, page: 2, cx: 0.5, cy: 0.5, highlight: 3,
    items: [{ kind: "pen", color: "rgba(24,90,210,0.5)", w: 8, t: "ballpoint" },
            { kind: "scratchAdd", color: "rgba(0,0,0,1)", w: 0, t: "ballpoint" },
            { kind: "textNote", color: "rgba(0,0,0,1)", w: 0, t: "ballpoint" }] },
  // 图钉页内拖动（0x2E，C→S）：u16 index · f32 nx · f32 ny。index 大值 + nx/ny 边界值。
  { type: "scratchMove", index: 0, nx: 0, ny: 1 },
  { type: "scratchMove", index: 65535, nx: 1, ny: 0 },
  // 新建文字笔记下发（0x3F，S→C）：u32 page · f32 nx · f32 ny。
  { type: "noteNew", page: 0, nx: 0, ny: 1 },
  { type: "noteNew", page: 305419896, nx: 1, ny: 0 },
  // —— 草稿纸 v10：页面底图开关 + 客户端删除/改名（0x2F / 0x48 / 0x49，均 C→S）——
  { type: "scratchPageShow", index: 0, show: true },
  { type: "scratchPageShow", index: 65535, show: false },
  { type: "scratchDelete", index: 0 },
  { type: "scratchDelete", index: 65535 },
  // 改名：非 ASCII 标题 + 空串（空串 = 清掉自定义名，回到「草稿纸 N」兜底显示）。
  { type: "scratchRename", index: 3, title: "第三张·推导" },
  { type: "scratchRename", index: 0, title: "" },
  // —— 框选增强（2026-08-17）：lassoMove/lassoScale 的尾部可选多边形 + 新消息 lassoScale(0x4A) ——
  // 无尾部 = 老形态字节不变（上面矩形 lassoMove 已覆盖）；这里测带多边形尾部与新消息两种形态。
  { type: "lassoMove", page: 2, x0: 0.2, y0: 0.3, x1: 0.6, y1: 0.5, dx: 0.1, dy: -0.05,
    poly: [0.2, 0.3, 0.6, 0.3, 0.4, 0.5] },
  { type: "lassoScale", page: 1, x0: 0.2, y0: 0.3, x1: 0.6, y1: 0.5,
    ax: 0.2, ay: 0.3, sx: 1.5, sy: 0.75 },
  { type: "lassoScale", page: 1, x0: 0.2, y0: 0.3, x1: 0.6, y1: 0.5,
    ax: 0.2, ay: 0.3, sx: 1.5, sy: 0.75,
    poly: [0.2, 0.3, 0.6, 0.3, 0.6, 0.5, 0.2, 0.5] },
  // —— 文字笔记展开方式（2026-08-27）：textNote / notes 的每条尾部追加 u8 display（0=点击 1=悬浮 2=始终）——
  // display=0 的老形态由上面既有的两条覆盖；这里专测另外两个值不被「缺省即 0」吃掉。
  { type: "textNote", id: "n3", op: "upsert", page: 1, nx: 0.25, ny: 0.5, text: "悬浮", display: 1 },
  { type: "notes", list: [{ id: "n1", page: 0, nx: 0.5, ny: 0.5, text: "hello", display: 2 },
                          { id: "n2", page: 3, nx: 0.25, ny: 0.75, text: "笔记", display: 1 }] },
  // —— 画板模式（2026-08-28）：canvas(0x4B, S→C) = u8 on · f32 margin（每侧页边宽度 ÷ 页宽）——
  { type: "canvas", on: false, margin: 0 },
  { type: "canvas", on: true, margin: 0.5 },
  { type: "canvas", on: true, margin: 2.5 },
  { type: "canvas", on: true, margin: 0 },   // C→S：只有 on 有意义
  // 追加帧（0x4C）：payload 与 strokes 逐字节相同，只差 opcode 与语义（追加而非整表替换）
  { type: "strokesAppend", ackRel: 305419896,
    list: [{ page: 1, pen: { color: "rgba(20,20,20,1)", w: 10, t: "pencil" },
             pts: [[0.5, 0.25, 0.5], [0.75, 0.125, 1.0]] }] },
  // 书签（2026-09-02，REQUIREMENTS.md §1.9）：bookmarks(0x4D, S→C) / bookmarkEdit(0x4E, C→S)
  { type: "bookmarks", docId: "H1", list: [] },
  { type: "bookmarks", docId: "H1",
    list: [{ id: "B1", page: 0, frac: 0, title: "开头" },
           { id: "B2", page: 41, frac: 0.5, title: "证明这一步" }] },
  { type: "bookmarkEdit", op: 0, id: "B3", page: 7, frac: 0.25, title: "定理 3.2" },
  { type: "bookmarkEdit", op: 1, id: "B3", page: 0, frac: 0, title: "改了名" },
  { type: "bookmarkEdit", op: 2, id: "B3", page: 0, frac: 0, title: "" },
  { type: "undo", redo: false },
  { type: "undo", redo: true },
  { type: "clip", op: "copy", page: 3, nx: 0, ny: 0, poly: [0.1, 0.2, 0.3, 0.4, 0.5, 0.6] },
  { type: "clip", op: "cut", page: 0, nx: 0, ny: 0 },
  { type: "clip", op: "paste", page: 41, nx: 0.25, ny: 0.75 },
  // —— 画板笔记（v16，PROTOCOL.md §4.8）——
  { type: "boards", kind: 0, current: "", list: [] },
  { type: "boards", kind: 2, current: "B-1",
    list: [{ id: "B-1", title: "极限草稿" }, { id: "B-2", title: "Untitled" }] },
  { type: "boards", kind: 1, current: "", list: [{ id: "B-1", title: "极限草稿" }] },
  { type: "boardOpen", id: "B-2" },
  { type: "boardAdd" },
  { type: "boardImages", list: [] },
  { type: "boardImages", list: [{ id: "I1", sha: "abcdef", x: -120.5, y: 40.25, w: 400, h: 300 }] },
  // —— 分页画板（v17）——
  { type: "boardPages", w: 595, h: 842, list: [] },
  { type: "boardPages", w: 595, h: 842,
    list: [{ id: "P1", template: 0 }, { id: "P2", template: 4 }, { id: "P3", template: 5 }] },
  { type: "boardPageAdd", count: 1 },
  { type: "boardPageTemplate", index: 2, template: 1 },
  { type: "boardAdd", mode: 1, w: 842, h: 595, template: 4, count: 10 },
  // —— 画板视口（v19）——
  { type: "boardViewport", id: "B-1", x: -120.5, y: 1688.25, zoom: 1.5 },
  { type: "boardViewport", id: "B-2", x: 0, y: 0, zoom: 0 },
  // —— 分页画板同步滚动 ——
  { type: "boardScroll", id: "B-1", page: 3, frac: 0.25, t: 123456.5 },
  { type: "boardScroll", id: "B-1", page: 0, frac: -0.0625, t: 0 },
  // —— 草稿纸 / 画板笔迹追加（0x5D）：与上面那条 scratchStrokes 同一份 list，除首字节外逐字节相同 ——
  { type: "scratchStrokesAppend", ackRel: 7,
    list: [{ pen: { color: "rgba(20,20,20,1.0)", w: 10.0, t: "pencil" },
             pts: [[-120.5, 64.25, 0.5], [512.0, -8.125, 1.0]] }] },
  // —— 习题（2026-10-11，PROTOCOL.md §4.9）——
  { type: "exGroups", list: [
    { key: "all", title: "全部习题", count: 12, depth: 0 },
    { key: "wrong", title: "错题本", count: 3, depth: 0 },
    { key: "wrong:doc:D-1", title: "高数", count: 3, depth: 1 },
    { key: "chap:D-1:[\"第二章 导数\"]", title: "第二章 导数", count: 5, depth: 1 },
  ] },
  { type: "exOpen", scope: "chap:D-1:[\"第二章 导数\"]" },
  { type: "exOpen", scope: "" },
  { type: "exDeck", scope: "doc:D-1", title: "高数", filter: 1, index: 1, done: 2, right: 1, list: [
    { id: "E-1", number: "5", page: 12, kind: 0, flags: 11, chapter: "第二章 › 2.3", section: "习题 2-3",
      stem: "设 $f(x)=x^2$，则 $f'(1)=$",
      options: [{ key: "A", text: "$0$" }, { key: "B", text: "$1$" }, { key: "C", text: "$2$" }],
      answer: "C", explanation: "求导", shown: 2, chosen: "B", correct: 2,
      lastAt: 1760000000000, tries: 3, rights: 1, marked: "A", markedCorrect: 2 },
    { id: "E-2", number: "", page: 0, kind: 1, flags: 16, chapter: "", section: "",
      stem: "多选", options: [{ key: "A", text: "甲" }, { key: "B", text: "乙" }],
      answer: "", explanation: "", shown: 0, chosen: "", correct: 0,
      lastAt: 0, tries: 0, rights: 0, marked: "", markedCorrect: 0 },
  ] },
  { type: "exDeck", scope: "", title: "", filter: 0, index: 0, done: 0, right: 0, list: [] },
  { type: "exIndex", scope: "wrong", index: 7 },
  { type: "exAct", scope: "doc:D-1", act: 0, id: "E-1", arg: "AC", num: 4200, ids: [] },
  { type: "exAct", scope: "starred", act: 3, id: "", arg: "", num: 2, ids: ["E-1", "E-2"] },
  // —— 习题顶栏只剩「只看没做过」（2026-10-11）：exDeck 尾部 noFilter = 1（错题本那一支没有这个开关）——
  { type: "exDeck", scope: "wrong:doc:D-1", title: "错题本 · 高数", filter: 0, index: 0, done: 0, right: 0,
    list: [], noFilter: 1 },
  // —— exGroups 尾部 done（2026-11-02，每组做过几道，安卓抽屉显示「已做 / 共」）——
  { type: "exGroups", list: [
    { key: "all", title: "全部习题", count: 12, depth: 0, done: 5 },
    { key: "wrong", title: "错题本", count: 3, depth: 0, done: 3 },
    { key: "chap:D-1:[\"第二章 导数\"]", title: "第二章 导数", count: 5, depth: 1, done: 0 },
  ] },
  // —— Markdown 笔记阅读（2026-11-14，PROTOCOL.md §4.10）——
  { type: "mdNote", key: "workspace:数学/极限.md", title: "极限",
    text: "# 极限\n![[图.png]]\n", images: [{ target: "图.png", sha: "ab12" }] },
  { type: "mdNote", key: "", title: "", text: "", images: [] },
  // —— 高亮 / 选区批注标记（2026-11-15，PROTOCOL.md §4.11）——
  { type: "marks", list: [
    { id: "H-1", kind: 0, page: 3, r: 255, g: 214, b: 40, style: 1, rects: [[0.125, 0.25, 0.5, 0.03125]] },
    { id: "N-1", kind: 1, page: 0, r: 255, g: 209, b: 38, style: 0,
      rects: [[0.1, 0.2, 0.3, 0.02], [0.1, 0.25, 0.15, 0.02]] },
  ] },
  { type: "marks", list: [] },
  // —— notes 尾部（2026-12-01，PROTOCOL.md §4.2）：一条有类型的选区批注 + 一条没类型的点注解 ——
  { type: "notes", list: [
    { id: "N-1", page: 2, nx: 0.25, ny: 0.5, text: "批注", display: 0,
      aw: 0.5, ah: 0.0625, typeId: "0A1B2C3D-0000-0000-0000-000000000001",
      r: 255, g: 59, b: 48, icon: "exclamationmark.triangle" },
    { id: "n2", page: 3, nx: 0.125, ny: 0.75, text: "点", display: 1,
      aw: 0, ah: 0, typeId: "", r: 0, g: 0, b: 0, icon: "" },
  ] },
  // —— notes 第二段尾部（2026-12-24，PROTOCOL.md §4.2）：手动摆过的图钉 / 卡片 ——
  { type: "notes", list: [
    { id: "P-1", page: 1, nx: 0.25, ny: 0.5, text: "摆过", display: 2,
      aw: 0.5, ah: 0.0625, typeId: "", r: 0, g: 0, b: 0, icon: "",
      pin: [0.75, 0.125], card: { dx: 0.5, dy: -0.25, w: 0.375 } },
    { id: "p2", page: 1, nx: 0.125, ny: 0.25, text: "只挪了卡片", display: 0,
      aw: 0, ah: 0, typeId: "", r: 0, g: 0, b: 0, icon: "",
      card: { dx: -0.5, dy: 0.125, w: 0.25, h: 0.5 } },
    { id: "p3", page: 2, nx: 0.5, ny: 0.5, text: "没动过", display: 1,
      aw: 0, ah: 0, typeId: "", r: 0, g: 0, b: 0, icon: "" },
  ] },
];

let pass = 0, fail = 0;

// JS 自身 round-trip 字节稳定
const jsHex = canonical.map(function (msg, i) {
  const e1 = Wire.encode(msg);
  if (!e1) { console.log("✗ [" + i + "] " + msg.type + ": encode 返回 null"); fail++; return ""; }
  const h1 = hex(e1);
  const y = Wire.decode(e1.buffer.slice(e1.byteOffset, e1.byteOffset + e1.byteLength));
  if (!y) { console.log("✗ [" + i + "] " + msg.type + ": decode 返回 null"); fail++; return h1; }
  const h2 = hex(Wire.encode(y));
  if (h1 !== h2) { console.log("✗ [" + i + "] " + msg.type + ": JS 字节不稳定\n   E1=" + h1 + "\n   E2=" + h2); fail++; }
  else pass++;
  return h1;
});

// exDeck 尾部 noFilter 可选：老 Mac 发的帧没有它，照样解得出、按 0（有「只看没做过」）
(function () {
  let idx = canonical.length - 1;
  while (canonical[idx].type !== "exDeck") idx--;
  const full = Wire.encode(canonical[idx]);
  const dec = function (u8) { return Wire.decode(u8.buffer.slice(u8.byteOffset, u8.byteOffset + u8.byteLength)); };
  const a = dec(full), b = dec(full.subarray(0, full.length - 1));
  if (a && a.noFilter === 1 && b && b.noFilter === 0) pass++;
  else { console.log("✗ exDeck 尾部 noFilter 可选"); fail++; }
  // exGroups 尾部 done 可选（2026-11-02）：去掉尾部（老 Mac）照样解得出、没有 done
  let gi = canonical.length - 1;
  while (canonical[gi].type !== "exGroups") gi--;
  const g = Wire.encode(canonical[gi]);
  const ga = dec(g), gb = dec(g.subarray(0, g.length - 6));
  if (ga && ga.list[0].done === 5 && gb && gb.list.length === 3 && gb.list[0].done === undefined) pass++;
  else { console.log("✗ exGroups 尾部 done 可选"); fail++; }
  // notes 尾部可选（2026-12-01）：尾部前面那段 = 不带尾部字段编出来的字节（旧解码器读完 n 条就停）；
  // 去掉尾部照样解、没有 aw；尾部残缺不连累列表
  let ni = canonical.length - 1;
  while (!(canonical[ni].type === "notes" && canonical[ni].list[0].id === "N-1")) ni--;
  const nfull = Wire.encode(canonical[ni]);
  const nplain = Wire.encode({ type: "notes", list: canonical[ni].list.map(function (x) {
    return { id: x.id, page: x.page, nx: x.nx, ny: x.ny, text: x.text, display: x.display };
  }) });
  const na = dec(nfull), nold = dec(nplain), ncut = dec(nfull.subarray(0, nfull.length - 1));
  if (nfull.length > nplain.length && hex(nfull.subarray(0, nplain.length)) === hex(nplain) &&
      na && na.list[0].aw === 0.5 && na.list[0].typeId === "0A1B2C3D-0000-0000-0000-000000000001" &&
      na.list[0].r === 255 && na.list[0].icon === "exclamationmark.triangle" && na.list[1].typeId === "" &&
      nold && nold.list.length === 2 && nold.list[0].aw === undefined &&
      ncut && ncut.list.length === 2 && ncut.list[0].aw === undefined && ncut.list[1].text === "点") pass++;
  else { console.log("✗ notes 尾部可选"); fail++; }
  // notes 第二段尾部（2026-12-24，手动摆过的图钉 / 卡片）：解得出；前面那段 = 不带 pin / card 编出来的字节；
  // 去掉 / 残缺时第一段照认、没有 pin / card
  let pi = canonical.length - 1;
  while (!(canonical[pi].type === "notes" && canonical[pi].list[0].id === "P-1")) pi--;
  const pfull = Wire.encode(canonical[pi]);
  const ptail1 = Wire.encode({ type: "notes", list: canonical[pi].list.map(function (x) {
    const y = Object.assign({}, x); delete y.pin; delete y.card; return y;
  }) });
  const pa = dec(pfull), pold = dec(ptail1), pcut = dec(pfull.subarray(0, pfull.length - 1));
  if (pfull.length === ptail1.length + 3 * 25 && hex(pfull.subarray(0, ptail1.length)) === hex(ptail1) &&
      pa && pa.list.length === 3 && pa.list[0].pin[0] === 0.75 && pa.list[0].pin[1] === 0.125 &&
      pa.list[0].card.dx === 0.5 && pa.list[0].card.dy === -0.25 && pa.list[0].card.w === 0.375 && pa.list[0].card.h === undefined &&
      pa.list[1].pin === undefined && pa.list[1].card.dx === -0.5 && pa.list[1].card.w === 0.25 && pa.list[1].card.h === 0.5 &&
      pa.list[2].pin === undefined && pa.list[2].card === undefined && pa.list[0].aw === 0.5 &&
      pold && pold.list[0].pin === undefined && pold.list[0].card === undefined && pold.list[0].aw === 0.5 &&
      pcut && pcut.list.length === 3 && pcut.list[0].pin === undefined && pcut.list[1].card === undefined &&
      pcut.list[0].aw === 0.5 && pcut.list[2].text === "没动过") pass++;
  else { console.log("✗ notes 第二段尾部（图钉 / 卡片）"); fail++; }
})();

// 与 Swift 向量比对
const vpath = path.join(__dirname, "wire-vectors-swift.txt");
if (!fs.existsSync(vpath)) {
  console.log("⚠ 缺 " + vpath);
  console.log("  请先跑：TEST_RUNNER_UNIREADER_WRITE_VECTORS=1 bash scripts/uitest.sh --only WireCodecTests");
  process.exit(1);
}
const swiftHex = fs.readFileSync(vpath, "utf8").replace(/\n$/, "").split("\n");
if (swiftHex.length !== canonical.length) {
  console.log("✗ 向量条数不符：swift=" + swiftHex.length + " js=" + canonical.length); fail++;
}
for (let i = 0; i < canonical.length; i++) {
  if (jsHex[i] === swiftHex[i]) pass++;
  else {
    console.log("✗ [" + i + "] " + canonical[i].type + ": Swift↔JS 字节不一致\n   swift=" + swiftHex[i] + "\n   js   =" + jsHex[i]);
    fail++;
  }
}

console.log("—");
console.log("JS round-trip + 跨语言比对: " + pass + " 通过, " + fail + " 失败");
process.exit(fail === 0 ? 0 : 1);
