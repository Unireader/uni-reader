import Foundation
import XCTest
@testable import UniReader

/// 二进制线格式 Swift 端（`WireCodec`）：
/// 1) 全消息 round-trip 的**字节稳定性**：E1=encode(x)，y=decode(E1)，E2=encode(y)，断言 E1==E2 且 y 非 nil；坏帧不崩、返回 nil；几处尾部可选字段的兼容。
/// 2) canonical 消息的字节向量与仓库里的 `spike/wire-vectors-swift.txt` 逐字节比对（`spike/wire-cross-test.js` 拿它和 JS 端比）。
///    改了线格式要重写向量：`TEST_RUNNER_UNIREADER_WRITE_VECTORS=1 bash scripts/uitest.sh --only WireCodecTests`（xcodebuild 把带 `TEST_RUNNER_` 前缀的变量去掉前缀传进测试）。
/// （由 `spike/wire-codec-test.swift` 迁来，2026-12-06，清理方案第 49 项：原来每跑一次都重写向量文件、从不比对。）
final class WireCodecTests: XCTestCase {
    func testRoundTripAndVectors() throws {
        var pass = 0, fail = 0
        var vectors: [String] = []
        func hex(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined() }

        // —— canonical 消息集（顺序必须与 wire-cross-test.js 一致；数值取 f32 精确值）——
        let canonical: [[String: Any]] = [
            ["type": "auth", "token": "abc123"],
            ["type": "authOK", "session": 0, "udpPort": 0],
            ["type": "authOK", "session": 305419896, "udpPort": 8772],   // 0x12345678
            ["type": "authFail"],
            ["type": "ping", "t": 1700000000000],
            ["type": "pong", "t": 1700000000000],
            ["type": "latency", "ms": 42],
            ["type": "selectDoc", "id": "1A2B"],
            ["type": "pageTurn", "dir": "next"],
            ["type": "mode", "mode": "erase"],
            ["type": "pen", "index": 3],
            ["type": "page", "v": 5, "index": 2, "count": 100, "w": 612, "h": 792],
            ["type": "layout", "docId": "H", "v": "H", "count": 2, "pages": [[612.0, 792.0], [595.0, 842.0]]],
            ["type": "viewport", "page": 3, "frac": 0.5, "seq": 7],
            ["type": "viewport", "page": 3, "frac": 0.25, "force": true],
            // 两项刻意落在**不同工作区**（`ws`）：docs 是跨工作区的混排，客户端按它分组（PROTOCOL §4.2）
            ["type": "docs", "list": [["id": "a", "title": "T1", "ws": "W1"], ["id": "b", "title": "标题", "ws": "内覆盖"]],
             "selected": "a", "following": false],
            ["type": "pens", "list": [["color": "rgba(24,90,210,0.5)", "w": 8, "t": "ballpoint"],
                                      ["color": "rgba(255,214,40,0.25)", "w": 22, "t": "marker"]], "active": 1],
            ["type": "inkCancel"],
            ["type": "strokes", "list": [["page": 1, "pen": ["color": "rgba(20,20,20,1)", "w": 10, "t": "pencil"],
                                          "pts": [[0.5, 0.25, 0.5], [0.75, 0.125, 1.0]]]]],
            ["type": "scroll", "page": 2, "frac": 0.5, "t": 123456],
            ["type": "hover", "page": 1, "nx": 0.5, "ny": 0.25],
            ["type": "hover", "phase": "end"],
            ["type": "ink", "phase": "begin", "page": 0, "pen": ["color": "rgba(24,90,210,0.5)", "w": 8, "t": "ballpoint"],
             "pts": [[0.5, 0.5, 0.5]]],
            ["type": "ink", "phase": "move", "pts": [[0.25, 0.75, 0.5], [0.5, 0.5, 1.0]]],
            ["type": "ink", "phase": "end"],
            ["type": "erase", "phase": "move", "page": 1, "pts": [[0.5, 0.5], [0.25, 0.25]]],
            ["type": "erase", "phase": "end"],
            ["type": "probe", "phase": "begin", "page": 2, "pts": [[0.5, 0.5]]],
            ["type": "probe", "phase": "move", "pts": [[0.25, 0.25]]],
            ["type": "probe", "phase": "end"],
            ["type": "nack", "seqs": [1, 2, 3000000000]],
            // —— 新消息一律**追加在末尾** ——
            // 安卓端 `WireCodecTest.kt` 硬编码了这张表的向量并按**行号**索引（`VECTORS[line-1]`），
            // 往中间插会静默错位掉整套跨语言凭据。
            ["type": "radial", "open": false],
            ["type": "radial", "open": true, "page": 4, "cx": 0.5, "cy": 0.25, "highlight": 2,
             "items": [["kind": "pen", "color": "rgba(24,90,210,0.5)", "w": 8, "t": "ballpoint"],
                       ["kind": "erase", "color": "rgba(0,0,0,1.0)", "w": 0, "t": "ballpoint"],
                       ["kind": "page", "color": "rgba(0,0,0,1.0)", "w": 0, "t": "ballpoint"]]],
            ["type": "radial", "open": true, "page": 0, "cx": 0.25, "cy": 0.75, "highlight": -1, "items": []],
            ["type": "padGeom", "pageW": 1024],
            ["type": "pressRing", "on": false],
            ["type": "pressRing", "on": true, "page": 3, "nx": 0.5, "ny": 0.25],
            ["type": "textNote", "id": "n1", "op": "upsert", "page": 2, "nx": 0.5, "ny": 0.25, "text": "批注"],
            ["type": "textNote", "id": "n1", "op": "delete", "page": 2, "nx": 0.5, "ny": 0.25, "text": ""],
            ["type": "notes", "list": [["id": "n1", "page": 0, "nx": 0.5, "ny": 0.5, "text": "hello"],
                                       ["id": "n2", "page": 3, "nx": 0.25, "ny": 0.75, "text": "笔记"]]],
            ["type": "penset", "list": [["color": "rgba(24,90,210,0.5)", "w": 8, "t": "ballpoint"],
                                        ["color": "rgba(255,214,40,0.25)", "w": 22, "t": "marker"]], "active": 1],
            ["type": "eraser", "size": 0.02, "mode": 1, "ring": 1],
            ["type": "eraser", "size": 0.5, "mode": 0, "ring": 0],
            // ink begin 的尾部 flags：bit0=line（直线/尺子笔）。上面 #23 那条是 line 缺省(=0) 的同款。
            ["type": "ink", "phase": "begin", "page": 0, "pen": ["color": "rgba(24,90,210,0.5)", "w": 8, "t": "ballpoint"],
             "pts": [[0.5, 0.5, 0.5]], "line": true],
            // 多层笔迹（0x3A）：图层表按 sortOrder 排、按下标对齐，active = 当前作画图层下标。
            ["type": "layers", "active": 1, "list": [["r": 255, "g": 149, "b": 0, "visible": true, "name": "老师批注"],
                                                     ["r": 0, "g": 122, "b": 255, "visible": false, "name": "My Notes"]]],
            // 平板发起的图层请求（0x26/0x27/0x28）：Mac 执行后照旧广播 layers 回权威状态。
            ["type": "layerSelect", "index": 1],
            ["type": "layerVisible", "index": 0, "visible": false],
            ["type": "layerAdd"],
            // 平板发起的框选移动提交（0x47）：框选矩形（提交时用于 Mac 复判命中）+ 位移，均页内归一化。
            ["type": "mode", "mode": "lasso"],
            ["type": "lassoMove", "page": 2, "x0": 0.2, "y0": 0.3, "x1": 0.6, "y1": 0.5, "dx": 0.1, "dy": -0.05],
            // 平板直接跳转到指定页码（0x29）：C→S，可靠通道，payload = u32 目标页号。
            ["type": "gotoPage", "page": 42],
            // strokes 的 ackRel（0x36 首字段，PROTOCOL.md §4.2）：Mac 已连续处理到的该客户端 REL seq。
            // 上面 #19 那条是 ackRel 缺省(=0) 的同款——那正是浏览器/没建 UDP 会话时线上的样子。
            ["type": "strokes", "ackRel": 305419896, "list": [["page": 1, "pen": ["color": "rgba(20,20,20,1)", "w": 10, "t": "pencil"],
                                                               "pts": [[0.5, 0.25, 0.5], [0.75, 0.125, 1.0]]]]],
            // 平板打开工作区里尚未打开的文档（0x2A）：库文档 id（不是 docs 的窗口会话 id）。
            ["type": "openDoc", "id": "D1E2F3"],
            // 工作区书库全量镜像（0x3B）：id=库文档 id，open=是否已在某窗口打开。
            ["type": "library", "ws": "阅读", "list": [["id": "A1", "title": "深入理解计算机系统", "open": true],
                                                       ["id": "B2", "title": "SICP", "open": false]]],
            // PDF 目录（0x3C）：先序拍平 + depth；page=-1 是坏书签（线上 hasPage=0）。
            ["type": "toc", "docId": "abc123", "list": [["depth": 0, "page": 0, "frac": 0.0, "label": "第一章"],
                                                        ["depth": 1, "page": 4, "frac": 0.25, "label": "1.1 引言"],
                                                        ["depth": 0, "page": -1, "frac": 0.0, "label": "坏书签"]]],
            // 目录跳转（0x29 带尾部可选 frac）：与上面 #? 的「只跳页」老形态各测一遍。
            ["type": "gotoPage", "page": 7, "frac": 0.5],
            // —— 草稿纸（v8，0x2B/0x2C/0x3D/0x3E）——
            // 列表 + 当前打开第几张（-1 = 没开，线上 0xFFFF）。bg 是 CSS 串，线上拆 r/g/b/a。
            // showPage（v10 尾部 u8）：P1 显式 true、P2 **整个键缺失**（两端都要兜底成 0，别各兜各的）。
            ["type": "scratchpads", "open": 1,
             "list": [["id": "P1", "title": "推导", "page": 3, "nx": 0.25, "ny": 0.5,
                       "bg": "rgba(255,255,255,1.0)", "pattern": "dots", "showPage": true],
                      ["id": "P2", "title": "", "page": 0, "nx": 0.5, "ny": 0.125,
                       "bg": "rgba(250,248,240,1.0)", "pattern": "grid"]]],
            ["type": "scratchpads", "open": -1, "list": []],
            // 纸上笔迹：**无 page 字段**，点集是画布坐标（逻辑点，可负无界）。
            ["type": "scratchStrokes", "ackRel": 7,
             "list": [["pen": ["color": "rgba(20,20,20,1.0)", "w": 10.0, "t": "pencil"],
                       "pts": [[-120.5, 64.25, 0.5], [512.0, -8.125, 1.0]]]]],
            ["type": "scratchOpen", "index": 2],
            ["type": "scratchOpen", "index": -1],
            ["type": "scratchAdd", "page": 5, "nx": 0.75, "ny": 0.25],
            // 改纸样（0x2D）：底色 + 底纹。plain 也要走一遍（编码 0，是最容易被 `?? 1` 兜底吃掉的值）。
            ["type": "scratchPaper", "index": 1, "bg": "rgba(246,236,214,1.0)", "pattern": "grid"],
            ["type": "scratchPaper", "index": 0, "bg": "rgba(255,255,255,1.0)", "pattern": "plain"],
            // —— 环形盘新扇区（radial kind 尾部追加 3=scratchAdd 4=textNote）+ 图钉拖动/新建笔记 ——
            // kind≠0 的项 pen 字段为占位 0（定长惯例），与 #33 的 erase/page 同款。
            ["type": "radial", "open": true, "page": 2, "cx": 0.5, "cy": 0.5, "highlight": 3,
             "items": [["kind": "pen", "color": "rgba(24,90,210,0.5)", "w": 8, "t": "ballpoint"],
                       ["kind": "scratchAdd", "color": "rgba(0,0,0,1.0)", "w": 0, "t": "ballpoint"],
                       ["kind": "textNote", "color": "rgba(0,0,0,1.0)", "w": 0, "t": "ballpoint"]]],
            // 图钉页内拖动（0x2E，C→S）：u16 index · f32 nx · f32 ny。index 大值 + nx/ny 边界值。
            ["type": "scratchMove", "index": 0, "nx": 0, "ny": 1],
            ["type": "scratchMove", "index": 65535, "nx": 1, "ny": 0],
            // 新建文字笔记下发（0x3F，S→C）：u32 page · f32 nx · f32 ny。
            ["type": "noteNew", "page": 0, "nx": 0, "ny": 1],
            ["type": "noteNew", "page": 305419896, "nx": 1, "ny": 0],
            // —— 草稿纸 v10：页面底图开关 + 客户端删除/改名（0x2F / 0x48 / 0x49，均 C→S）——
            ["type": "scratchPageShow", "index": 0, "show": true],
            ["type": "scratchPageShow", "index": 65535, "show": false],
            ["type": "scratchDelete", "index": 0],
            ["type": "scratchDelete", "index": 65535],
            // 改名：非 ASCII 标题 + 空串（空串 = 清掉自定义名，回到「草稿纸 N」兜底显示）。
            ["type": "scratchRename", "index": 3, "title": "第三张·推导"],
            ["type": "scratchRename", "index": 0, "title": ""],
            // —— 框选增强（2026-08-17）：lassoMove/lassoScale 的尾部可选多边形 + 新消息 lassoScale(0x4A) ——
            // 无尾部 = 老形态字节不变（上面 #? 的矩形 lassoMove 已覆盖）；这里测带多边形尾部与新消息两种形态。
            ["type": "lassoMove", "page": 2, "x0": 0.2, "y0": 0.3, "x1": 0.6, "y1": 0.5, "dx": 0.1, "dy": -0.05,
             "poly": [0.2, 0.3, 0.6, 0.3, 0.4, 0.5]],
            ["type": "lassoScale", "page": 1, "x0": 0.2, "y0": 0.3, "x1": 0.6, "y1": 0.5,
             "ax": 0.2, "ay": 0.3, "sx": 1.5, "sy": 0.75],
            ["type": "lassoScale", "page": 1, "x0": 0.2, "y0": 0.3, "x1": 0.6, "y1": 0.5,
             "ax": 0.2, "ay": 0.3, "sx": 1.5, "sy": 0.75,
             "poly": [0.2, 0.3, 0.6, 0.3, 0.6, 0.5, 0.2, 0.5]],
            // —— 文字笔记展开方式（2026-08-27）：textNote / notes 的每条尾部追加 u8 display（0=点击 1=悬浮 2=始终）——
            // display=0 的老形态由上面既有的 textNote/notes 两条覆盖（它们的字节各多了一个 0x00）；
            // 这里专测另外两个值，防止被「缺省即 0」的兜底吃掉（同 scratchPaper 的 pattern=plain 先例）。
            ["type": "textNote", "id": "n3", "op": "upsert", "page": 1, "nx": 0.25, "ny": 0.5,
             "text": "悬浮", "display": 1],
            ["type": "notes", "list": [["id": "n1", "page": 0, "nx": 0.5, "ny": 0.5, "text": "hello", "display": 2],
                                       ["id": "n2", "page": 3, "nx": 0.25, "ny": 0.75, "text": "笔记", "display": 1]]],
            // —— 画板模式（2026-08-28）：canvas(0x4B, S→C) = u8 on · f32 margin（每侧页边宽度 ÷ 页宽）——
            // 关（margin 编 0）/ 起步一档 / 跳过几档三种形态。
            ["type": "canvas", "on": false, "margin": 0],
            ["type": "canvas", "on": true, "margin": 0.5],
            ["type": "canvas", "on": true, "margin": 2.5],
            // C→S 形态（平板请求切开关）：只有 on 有意义，margin 恒 0（页边宽度轮不到客户端定）。
            ["type": "canvas", "on": true, "margin": 0],
            // 追加帧（0x4C）：payload 与 strokes 逐字节相同，只差 opcode 与语义（追加而非整表替换）。
            // 刻意与上面 #32 那条 strokes 用同一份 list：两条向量除首字节外必须完全一样。
            ["type": "strokesAppend", "ackRel": 305419896,
             "list": [["page": 1, "pen": ["color": "rgba(20,20,20,1)", "w": 10, "t": "pencil"],
                       "pts": [[0.5, 0.25, 0.5], [0.75, 0.125, 1.0]]]]],
            // —— 书签（2026-09-02，`REQUIREMENTS.md §1.9`）：bookmarks(0x4D, S→C) / bookmarkEdit(0x4E, C→S) ——
            // docId 与 toc 同口径（内容哈希）；列表恒按「页 → 页内位置 → 建立时刻」有序，客户端不再排。
            ["type": "bookmarks", "docId": "H1", "list": [[String: Any]]()],
            ["type": "bookmarks", "docId": "H1",
             "list": [["id": "B1", "page": 0, "frac": 0, "title": "开头"],
                      ["id": "B2", "page": 41, "frac": 0.5, "title": "证明这一步"]]],
            ["type": "bookmarkEdit", "op": 0, "id": "B3", "page": 7, "frac": 0.25, "title": "定理 3.2"],
            ["type": "bookmarkEdit", "op": 1, "id": "B3", "page": 0, "frac": 0, "title": "改了名"],
            ["type": "bookmarkEdit", "op": 2, "id": "B3", "page": 0, "frac": 0, "title": ""],
            ["type": "undo", "redo": false],
            ["type": "undo", "redo": true],
            ["type": "clip", "op": "copy", "page": 3, "nx": 0.0, "ny": 0.0, "poly": [0.1, 0.2, 0.3, 0.4, 0.5, 0.6]],
            ["type": "clip", "op": "cut", "page": 0, "nx": 0.0, "ny": 0.0],
            ["type": "clip", "op": "paste", "page": 41, "nx": 0.25, "ny": 0.75],
            // —— 画板笔记（v16，PROTOCOL.md §4.8）：boards(0x52 S→C) / boardOpen(0x53) / boardAdd(0x54) / boardImages(0x55 S→C) ——
            ["type": "boards", "kind": 0, "current": "", "list": [[String: Any]]()],
            ["type": "boards", "kind": 2, "current": "B-1",
             "list": [["id": "B-1", "title": "极限草稿"], ["id": "B-2", "title": "Untitled"]]],
            ["type": "boards", "kind": 1, "current": "", "list": [["id": "B-1", "title": "极限草稿"]]],
            ["type": "boardOpen", "id": "B-2"],
            ["type": "boardAdd"],
            ["type": "boardImages", "list": [[String: Any]]()],
            ["type": "boardImages", "list": [["id": "I1", "sha": "abcdef", "x": -120.5, "y": 40.25, "w": 400.0, "h": 300.0]]],
            // —— 分页画板（v17，BOARD-NOTE-PLAN.md §9.5）：boardPages(0x56 S→C) / boardPageAdd(0x57) / boardPageTemplate(0x58)
            //    + boardAdd 的可选尾部（mode=1 分页）——
            ["type": "boardPages", "w": 595.0, "h": 842.0, "list": [[String: Any]]()],
            ["type": "boardPages", "w": 595.0, "h": 842.0,
             "list": [["id": "P1", "template": 0], ["id": "P2", "template": 4], ["id": "P3", "template": 5]]],
            ["type": "boardPageAdd", "count": 1],
            ["type": "boardPageTemplate", "index": 2, "template": 1],
            ["type": "boardAdd", "mode": 1, "w": 842.0, "h": 595.0, "template": 4, "count": 10],
            // —— 画板视口（v19，BOARD-NOTE-PLAN.md §10.1）：boardViewport(0x5B 双向) 存过的 / 没存过（zoom=0）——
            ["type": "boardViewport", "id": "B-1", "x": -120.5, "y": 1688.25, "zoom": 1.5],
            ["type": "boardViewport", "id": "B-2", "x": 0.0, "y": 0.0, "zoom": 0.0],
            // —— 分页画板同步滚动（BOARD-NOTE-PLAN.md §12）：boardScroll(0x5C 双向) 页中 / 顶上留白（frac 为负）——
            ["type": "boardScroll", "id": "B-1", "page": 3, "frac": 0.25, "t": 123456.5],
            ["type": "boardScroll", "id": "B-1", "page": 0, "frac": -0.0625, "t": 0.0],
            // —— 草稿纸 / 画板笔迹追加（0x5D，2026-10-07）：payload 与 scratchStrokes 逐字节相同，只差 opcode 与语义。
            // 刻意与上面那条 scratchStrokes 用同一份 list：两条向量除首字节外必须完全一样。
            ["type": "scratchStrokesAppend", "ackRel": 7,
             "list": [["pen": ["color": "rgba(20,20,20,1.0)", "w": 10.0, "t": "pencil"],
                       "pts": [[-120.5, 64.25, 0.5], [512.0, -8.125, 1.0]]]]],
            // —— 习题（2026-10-11，PROTOCOL.md §4.9）：分组 / 开哪组（含关掉）/ 一组全量（含空）/ 第几题 / 操作 ——
            ["type": "exGroups", "list": [
                ["key": "all", "title": "全部习题", "count": 12, "depth": 0],
                ["key": "wrong", "title": "错题本", "count": 3, "depth": 0],
                ["key": "wrong:doc:D-1", "title": "高数", "count": 3, "depth": 1],
                ["key": "chap:D-1:[\"第二章 导数\"]", "title": "第二章 导数", "count": 5, "depth": 1],
            ]],
            ["type": "exOpen", "scope": "chap:D-1:[\"第二章 导数\"]"],
            ["type": "exOpen", "scope": ""],
            ["type": "exDeck", "scope": "doc:D-1", "title": "高数", "filter": 1, "index": 1, "done": 2, "right": 1,
             "list": [
                ["id": "E-1", "number": "5", "page": 12, "kind": 0, "flags": 11, "chapter": "第二章 › 2.3",
                 "section": "习题 2-3", "stem": "设 $f(x)=x^2$，则 $f'(1)=$",
                 "options": [["key": "A", "text": "$0$"], ["key": "B", "text": "$1$"], ["key": "C", "text": "$2$"]],
                 "answer": "C", "explanation": "求导", "shown": 2, "chosen": "B", "correct": 2,
                 "lastAt": 1760000000000.0, "tries": 3, "rights": 1, "marked": "A", "markedCorrect": 2],
                ["id": "E-2", "number": "", "page": 0, "kind": 1, "flags": 16, "chapter": "", "section": "",
                 "stem": "多选", "options": [["key": "A", "text": "甲"], ["key": "B", "text": "乙"]],
                 "answer": "", "explanation": "", "shown": 0, "chosen": "", "correct": 0,
                 "lastAt": 0.0, "tries": 0, "rights": 0, "marked": "", "markedCorrect": 0],
             ]],
            ["type": "exDeck", "scope": "", "title": "", "filter": 0, "index": 0, "done": 0, "right": 0, "list": [[String: Any]]()],
            ["type": "exIndex", "scope": "wrong", "index": 7],
            ["type": "exAct", "scope": "doc:D-1", "act": 0, "id": "E-1", "arg": "AC", "num": 4200, "ids": [String]()],
            ["type": "exAct", "scope": "starred", "act": 3, "id": "", "arg": "", "num": 2, "ids": ["E-1", "E-2"]],
            // —— 习题顶栏只剩「只看没做过」（2026-10-11）：exDeck 尾部 noFilter = 1（错题本那一支没有这个开关）——
            ["type": "exDeck", "scope": "wrong:doc:D-1", "title": "错题本 · 高数", "filter": 0, "index": 0, "done": 0, "right": 0,
             "list": [[String: Any]](), "noFilter": 1],
            // —— exGroups 尾部 done（2026-11-02，每组做过几道，安卓抽屉显示「已做 / 共」）——
            ["type": "exGroups", "list": [
                ["key": "all", "title": "全部习题", "count": 12, "depth": 0, "done": 5],
                ["key": "wrong", "title": "错题本", "count": 3, "depth": 0, "done": 3],
                ["key": "chap:D-1:[\"第二章 导数\"]", "title": "第二章 导数", "count": 5, "depth": 1, "done": 0],
            ]],
            // —— Markdown 笔记阅读（2026-11-14，PROTOCOL.md §4.10）：正文 + 图片表 / 空笔记 ——
            ["type": "mdNote", "key": "workspace:数学/极限.md", "title": "极限",
             "text": "# 极限\n![[图.png]]\n", "images": [["target": "图.png", "sha": "ab12"]]],
            ["type": "mdNote", "key": "", "title": "", "text": "", "images": [[String: Any]]()],
            // —— 高亮 / 选区批注标记（2026-11-15，PROTOCOL.md §4.11）：一条下划线高亮 + 一条选区批注（两行）/ 空 ——
            ["type": "marks", "list": [
                ["id": "H-1", "kind": 0, "page": 3, "r": 255, "g": 214, "b": 40, "style": 1, "rects": [[0.125, 0.25, 0.5, 0.03125]]],
                ["id": "N-1", "kind": 1, "page": 0, "r": 255, "g": 209, "b": 38, "style": 0,
                 "rects": [[0.1, 0.2, 0.3, 0.02], [0.1, 0.25, 0.15, 0.02]]],
            ]],
            ["type": "marks", "list": [[String: Any]]()],
            // —— notes 尾部（2026-12-01，PROTOCOL.md §4.2）：列表之后 n ×( aw, ah, typeId, r,g,b, icon )。
            // 一条有类型的选区批注 + 一条没类型的点注解（typeId 空串、颜色 0、图标空串）——
            ["type": "notes", "list": [
                ["id": "N-1", "page": 2, "nx": 0.25, "ny": 0.5, "text": "批注", "display": 0,
                 "aw": 0.5, "ah": 0.0625, "typeId": "0A1B2C3D-0000-0000-0000-000000000001",
                 "r": 255, "g": 59, "b": 48, "icon": "exclamationmark.triangle"],
                ["id": "n2", "page": 3, "nx": 0.125, "ny": 0.75, "text": "点", "display": 1,
                 "aw": 0.0, "ah": 0.0, "typeId": "", "r": 0, "g": 0, "b": 0, "icon": ""],
            ]],
            // —— notes 第二段尾部（2026-12-24，PROTOCOL.md §4.2）：手动摆过的图钉 / 卡片，n ×( u8 flags, 6 × f32 )。
            // 图钉拖过 + 卡片只给了宽；只挪了卡片（宽高都给）；没动过（flags 0）——
            ["type": "notes", "list": [
                ["id": "P-1", "page": 1, "nx": 0.25, "ny": 0.5, "text": "摆过", "display": 2,
                 "aw": 0.5, "ah": 0.0625, "typeId": "", "r": 0, "g": 0, "b": 0, "icon": "",
                 "pin": [0.75, 0.125], "card": ["dx": 0.5, "dy": -0.25, "w": 0.375]],
                ["id": "p2", "page": 1, "nx": 0.125, "ny": 0.25, "text": "只挪了卡片", "display": 0,
                 "aw": 0.0, "ah": 0.0, "typeId": "", "r": 0, "g": 0, "b": 0, "icon": "",
                 "card": ["dx": -0.5, "dy": 0.125, "w": 0.25, "h": 0.5]],
                ["id": "p3", "page": 2, "nx": 0.5, "ny": 0.5, "text": "没动过", "display": 1,
                 "aw": 0.0, "ah": 0.0, "typeId": "", "r": 0, "g": 0, "b": 0, "icon": ""],
            ]],
        ]


        // —— 安全性：坏帧不崩、返回 nil ——
        func expectNil(_ name: String, _ d: Data) {
            if WireCodec.decode(d) == nil { pass += 1 } else { print("✗ 安全[\(name)]: 期望 nil"); fail += 1 }
        }

        for (i, msg) in canonical.enumerated() {
            let type = msg["type"] as? String ?? "?"
            guard let e1 = WireCodec.encode(msg) else {
                print("✗ [\(i)] \(type): encode 返回 nil"); fail += 1; vectors.append(""); continue
            }
            vectors.append(hex(e1))
            guard let y = WireCodec.decode(e1) else {
                print("✗ [\(i)] \(type): decode 返回 nil"); fail += 1; continue
            }
            guard let e2 = WireCodec.encode(y) else {
                print("✗ [\(i)] \(type): 二次 encode 返回 nil"); fail += 1; continue
            }
            if e1 == e2 {
                pass += 1
            } else {
                print("✗ [\(i)] \(type): 字节不稳定\n   E1=\(hex(e1))\n   E2=\(hex(e2))"); fail += 1
            }
        }

        expectNil("空", Data())
        expectNil("未知opcode", Data([0xFF]))
        expectNil("ink截断(缺phase)", Data([0x42]))
        expectNil("scroll截断", Data([0x40, 0x01, 0x00]))
        expectNil("str越界", Data([0x01, 0xff, 0xff]))   // auth: len=0xffff 但无内容

        // exDeck 尾部 noFilter 可选：老 Mac 发的帧没有它，照样解得出、按 0（有「只看没做过」）
        let noFilterIdx = canonical.lastIndex { ($0["type"] as? String) == "exDeck" }!
        if let full = WireCodec.encode(canonical[noFilterIdx]),
           (WireCodec.decode(full)?["noFilter"] as? NSNumber)?.intValue == 1,
           (WireCodec.decode(full.dropLast())?["noFilter"] as? NSNumber)?.intValue == 0 {
            pass += 1
        } else {
            print("✗ exDeck 尾部 noFilter 可选"); fail += 1
        }

        // exGroups 尾部 done 可选：去掉尾部（老 Mac）照样解得出、没有 done
        let groupsIdx = canonical.lastIndex { ($0["type"] as? String) == "exGroups" }!
        if let full = WireCodec.encode(canonical[groupsIdx]),
           let g = WireCodec.decode(full)?["list"] as? [[String: Any]], (g[0]["done"] as? NSNumber)?.intValue == 5,
           let old = WireCodec.decode(full.dropLast(6))?["list"] as? [[String: Any]], old.count == 3, old[0]["done"] == nil {
            pass += 1
        } else {
            print("✗ exGroups 尾部 done 可选"); fail += 1
        }

        // notes 尾部可选（2026-12-01）：
        //  ① 去掉尾部 = 老 Mac 的帧：照样解得出、没有 aw；
        //  ② 尾部前面那段与不带尾部字段编出来的字节一模一样 = 旧解码器读完 n 条就停，新 Mac 配旧平板不错位；
        //  ③ 尾部残缺：不连累列表，照样解出 2 条、当没有尾部。
        let notesIdx = canonical.lastIndex { ($0["type"] as? String) == "notes" && (($0["list"] as? [[String: Any]])?.first?["id"] as? String) == "N-1" }!
        let tailKeys: Set<String> = ["aw", "ah", "typeId", "r", "g", "b", "icon"]
        let plainList = (canonical[notesIdx]["list"] as! [[String: Any]]).map { $0.filter { !tailKeys.contains($0.key) } }
        if let full = WireCodec.encode(canonical[notesIdx]),
           let plain = WireCodec.encode(["type": "notes", "list": plainList]),
           full.count > plain.count, full.prefix(plain.count) == plain,
           let a = WireCodec.decode(full)?["list"] as? [[String: Any]],
           (a[0]["aw"] as? NSNumber)?.doubleValue == 0.5, a[0]["typeId"] as? String == "0A1B2C3D-0000-0000-0000-000000000001",
           (a[0]["r"] as? NSNumber)?.intValue == 255, a[0]["icon"] as? String == "exclamationmark.triangle",
           a[1]["typeId"] as? String == "",
           let old = WireCodec.decode(plain)?["list"] as? [[String: Any]], old.count == 2, old[0]["aw"] == nil,
           let cut = WireCodec.decode(full.dropLast(1))?["list"] as? [[String: Any]], cut.count == 2, cut[0]["aw"] == nil,
           cut[1]["text"] as? String == "点" {
            pass += 1
        } else {
            print("✗ notes 尾部可选"); fail += 1
        }

        // notes 第二段尾部（2026-12-24，手动摆过的图钉 / 卡片）：
        //  ① 解得出：图钉、卡片（没给的宽高不出现）、没动过的那条两样都没有；
        //  ② 第二段前面那段与不带 pin / card 编出来的字节一模一样 = 只认第一段的旧平板读完就停，不错位；
        //  ③ 去掉第二段 / 第二段残缺：第一段照认（aw 还在），没有 pin / card。
        let placedIdx = canonical.lastIndex { ($0["type"] as? String) == "notes" && (($0["list"] as? [[String: Any]])?.first?["id"] as? String) == "P-1" }!
        let noPlaceList = (canonical[placedIdx]["list"] as! [[String: Any]]).map { $0.filter { $0.key != "pin" && $0.key != "card" } }
        func dbl(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }
        if let full = WireCodec.encode(canonical[placedIdx]),
           let tail1Only = WireCodec.encode(["type": "notes", "list": noPlaceList]),
           full.count == tail1Only.count + 3 * 25, full.prefix(tail1Only.count) == tail1Only,
           let a = WireCodec.decode(full)?["list"] as? [[String: Any]], a.count == 3,
           let pin = a[0]["pin"] as? [Any], dbl(pin[0]) == 0.75, dbl(pin[1]) == 0.125,
           let c0 = a[0]["card"] as? [String: Any], dbl(c0["dx"]) == 0.5, dbl(c0["dy"]) == -0.25, dbl(c0["w"]) == 0.375, c0["h"] == nil,
           a[1]["pin"] == nil,
           let c1 = a[1]["card"] as? [String: Any], dbl(c1["dx"]) == -0.5, dbl(c1["w"]) == 0.25, dbl(c1["h"]) == 0.5,
           a[2]["pin"] == nil, a[2]["card"] == nil, dbl(a[0]["aw"]) == 0.5,
           let old = WireCodec.decode(tail1Only)?["list"] as? [[String: Any]], old.count == 3, old[0]["pin"] == nil, old[0]["card"] == nil,
           dbl(old[0]["aw"]) == 0.5,
           let cut = WireCodec.decode(full.dropLast(1))?["list"] as? [[String: Any]], cut.count == 3,
           cut[0]["pin"] == nil, cut[1]["card"] == nil, dbl(cut[0]["aw"]) == 0.5, cut[2]["text"] as? String == "没动过" {
            pass += 1
        } else {
            print("✗ notes 第二段尾部（图钉 / 卡片）"); fail += 1
        }

        // mdNote 长正文：超过一段（60000 字节）要切成几段、只在字符边界切，拼回来与原文一字不差
        let long = String(repeating: "极限ab", count: 20000)   // 每组 8 字节 → 160000 字节，切 3 段
        if let e = WireCodec.encode(["type": "mdNote", "key": "k", "title": "t", "text": long, "images": [[String: Any]]()]),
           let y = WireCodec.decode(e), y["text"] as? String == long, WireCodec.mdParts(long).count == 3,
           WireCodec.mdParts(long).allSatisfy({ $0.utf8.count <= WireCodec.mdPartBytes }) {
            pass += 1
        } else {
            print("✗ mdNote 长正文分段"); fail += 1
        }

        XCTAssertEqual(fail, 0, "有消息没过（详情见上面的 ✗ 行）")
        XCTAssertEqual(pass, 138, "跑到的断言条数：canonical 每条一个 + 下面几处兼容性核对（加了用例要跟着改这个数；136 是迁自 spike 时的数，2026-12-24 加 notes 第二段尾部 +2）")
        let out = vectors.joined(separator: "\n") + "\n"
        let file = RepoFiles.url("spike/wire-vectors-swift.txt")
        if ProcessInfo.processInfo.environment["UNIREADER_WRITE_VECTORS"] == "1" {
            try out.write(to: file, atomically: true, encoding: .utf8)
        } else {
            XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), out,
                           "编出来的字节与仓库里的向量不一致：改了线格式就按文件头的办法重写向量，并让 wire-cross-test.js 过")
        }
    }
}
