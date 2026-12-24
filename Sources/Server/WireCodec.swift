import Foundation

/// 二进制线格式编解码器（契约见 `PROTOCOL.md`；安卓 `WireCodec.kt` 与测试用的 `spike/wire.js` 逐字节一致）。
///
/// 设计：**换序列化器、不换对象模型**。上层（`AppModel`/`handleInk`/各 `broadcast*`）仍在
/// `[String: Any]` 上工作，`WireCodec` 只是 `JSONSerialization` 的替身——
/// - `encode([String:Any]) -> Data?`：把 Mac→平板 的字典打成二进制帧。
/// - `decode(Data) -> [String:Any]?`：把平板→Mac 的二进制帧解成**与旧 JSON 同形**的字典
///   （数字→`NSNumber`、点集→`[[NSNumber]]`、`pen`→`[String:Any]`，故 `handleInk` 零改动）。
///
/// 全部小端。一帧 = `[u8 opcode][payload]`。仅依赖 Foundation（自带 CSS 颜色解析，
/// 不牵扯 `InkModel`）；测试是界面测试 `WireCodecTests`（原 `spike/wire-codec-test.swift`）。
enum WireCodec {

    // MARK: opcode / 枚举映射

    enum Op {
        static let auth: UInt8 = 0x01, authOK: UInt8 = 0x02, authFail: UInt8 = 0x03
        static let ping: UInt8 = 0x10, pong: UInt8 = 0x11, latency: UInt8 = 0x12
        static let selectDoc: UInt8 = 0x20, pageTurn: UInt8 = 0x21, mode: UInt8 = 0x22, pen: UInt8 = 0x23
        static let textNote: UInt8 = 0x24
        static let penset: UInt8 = 0x25
        static let layerSelect: UInt8 = 0x26, layerVisible: UInt8 = 0x27, layerAdd: UInt8 = 0x28, gotoPage: UInt8 = 0x29
        static let openDoc: UInt8 = 0x2A
        static let scratchOpen: UInt8 = 0x2B, scratchAdd: UInt8 = 0x2C, scratchPaper: UInt8 = 0x2D
        static let scratchMove: UInt8 = 0x2E, scratchPageShow: UInt8 = 0x2F
        static let scratchDelete: UInt8 = 0x48, scratchRename: UInt8 = 0x49
        static let lassoScale: UInt8 = 0x4A
        static let page: UInt8 = 0x30, layout: UInt8 = 0x31, viewport: UInt8 = 0x32
        static let docs: UInt8 = 0x33, pens: UInt8 = 0x34, inkCancel: UInt8 = 0x35, strokes: UInt8 = 0x36
        static let radial: UInt8 = 0x37, pressRing: UInt8 = 0x38, notes: UInt8 = 0x39
        static let layers: UInt8 = 0x3A, library: UInt8 = 0x3B, toc: UInt8 = 0x3C
        static let bookmarks: UInt8 = 0x4D, bookmarkEdit: UInt8 = 0x4E
        static let scratchPads: UInt8 = 0x3D, scratchStrokes: UInt8 = 0x3E
        static let noteNew: UInt8 = 0x3F
        static let canvas: UInt8 = 0x4B
        /// 与 `strokes` 逐字节相同，语义是「追加」（`PROTOCOL.md §4.2`）
        static let strokesAppend: UInt8 = 0x4C
        static let scroll: UInt8 = 0x40, hover: UInt8 = 0x41, ink: UInt8 = 0x42, erase: UInt8 = 0x43, probe: UInt8 = 0x44
        static let padGeom: UInt8 = 0x45
        static let eraser: UInt8 = 0x46
        static let lassoMove: UInt8 = 0x47
        static let undo: UInt8 = 0x4F
        static let nack: UInt8 = 0x50
        static let clip: UInt8 = 0x51
        /// 画板笔记（v16，`PROTOCOL.md §4.8`）
        static let boards: UInt8 = 0x52, boardOpen: UInt8 = 0x53, boardAdd: UInt8 = 0x54, boardImages: UInt8 = 0x55
        /// 分页画板（v17，`BOARD-NOTE-PLAN.md §9.5`）
        static let boardPages: UInt8 = 0x56, boardPageAdd: UInt8 = 0x57, boardPageTemplate: UInt8 = 0x58
        /// 书写锁定开关（双向，同 `eraser` 一个 opcode 两个方向都用）。
        static let lock: UInt8 = 0x59
        static let relInk: UInt8 = 0x5A
        /// 画板视口（双向，`BOARD-NOTE-PLAN.md §10.1`）：S→C = 库里存的，C→S = 平板停手后回传。
        static let boardViewport: UInt8 = 0x5B
        /// 分页画板同步滚动（双向，`BOARD-NOTE-PLAN.md §12`）：`str id · u32 page · f32 frac · f64 t`。
        static let boardScroll: UInt8 = 0x5C
        /// 草稿纸 / 画板笔迹的追加（S→C）：payload 与 `scratchStrokes` 逐字节相同，语义是「追加到镜像末尾」
        /// （同 `strokesAppend` 之于 `strokes`，`PROTOCOL.md §4.4`）。
        static let scratchStrokesAppend: UInt8 = 0x5D
        /// 习题（2026-10-11，`PROTOCOL.md §4.9`）：分组 / 平板开哪组 / 一组的全量 / 第几题（双向）/ 平板的操作。
        static let exGroups: UInt8 = 0x5E, exOpen: UInt8 = 0x5F, exDeck: UInt8 = 0x60
        static let exIndex: UInt8 = 0x61, exAct: UInt8 = 0x62
        /// Markdown 笔记阅读（S→C，2026-11-14，`PROTOCOL.md §4.10`）：被跟随的 md 标签那一篇的正文 + 图片表。
        static let mdNote: UInt8 = 0x63
        /// 高亮与选区批注的标记（S→C，2026-11-15，`PROTOCOL.md §4.11`）：当前文档全部的逐行框 + 颜色 + 画法，全量镜像。
        static let marks: UInt8 = 0x64
    }

    /// `mdNote` 正文每段的上限（字节）：`str` 一条最长 65535，留点余量。
    static let mdPartBytes = 60000

    /// 正文按 UTF-8 切段：每段 ≤ `mdPartBytes` 字节，只在字符边界切（不切进一个多字节字符的中间）。
    static func mdParts(_ text: String) -> [String] {
        let b = Array(text.utf8)
        var out: [String] = []
        var i = 0
        while i < b.count {
            var j = min(b.count, i + mdPartBytes)
            while j < b.count, j > i, b[j] & 0xC0 == 0x80 { j -= 1 }   // 退到下一个字符的开头
            out.append(String(decoding: b[i..<j], as: UTF8.self))
            i = j
        }
        return out
    }

    private static let brushes = ["ballpoint", "fountain", "marker", "pencil"]
    private static let modes = ["note", "erase", "page", "lasso"]
    /// 剪贴板动作：`0=copy 1=cut 2=paste`（只许尾部追加，越界回退 copy）。
    private static let clipOps = ["copy", "cut", "paste"]
    static func clipOpCode(_ o: String) -> UInt8 { UInt8(clipOps.firstIndex(of: o) ?? 0) }
    static func clipOpName(_ c: UInt8) -> String { Int(c) < clipOps.count ? clipOps[Int(c)] : "copy" }
    /// 草稿纸底纹：`0=plain 1=dots 2=grid`（同 brush/mode 的编码惯例，越界回退 dots）。
    private static let patterns = ["plain", "dots", "grid"]
    static func patternCode(_ p: String) -> UInt8 { UInt8(patterns.firstIndex(of: p) ?? 1) }
    static func patternName(_ c: UInt8) -> String { Int(c) < patterns.count ? patterns[Int(c)] : "dots" }
    /// 环形盘扇区类型：`0=pen 1=erase 2=page 3=scratchAdd 4=textNote`（只许尾部追加）。
    private static let radialKinds = ["pen", "erase", "page", "scratchAdd", "textNote"]
    static func radialKindCode(_ k: String) -> UInt8 { UInt8(radialKinds.firstIndex(of: k) ?? 0) }
    static func radialKindName(_ c: UInt8) -> String { Int(c) < radialKinds.count ? radialKinds[Int(c)] : "pen" }
    /// `highlight` 线上用 u16 表示，`0xFFFF` = 无高亮（中心取消区），对象模型里是 -1。
    static let radialNoHighlight = 0xFFFF
    /// 草稿纸「没打开任何一张」的线上哨兵（`scratchpads.open` / `scratchOpen.index`），对象模型里同样是 -1。
    static let scratchNoOpen = 0xFFFF
    private static let phaseBegin: UInt8 = 0, phaseMove: UInt8 = 1, phaseEnd: UInt8 = 2

    static func brushCode(_ t: String) -> UInt8 { UInt8(brushes.firstIndex(of: t) ?? 0) }
    static func brushName(_ c: UInt8) -> String { Int(c) < brushes.count ? brushes[Int(c)] : "ballpoint" }
    static func modeCode(_ m: String) -> UInt8 { UInt8(modes.firstIndex(of: m) ?? 0) }
    static func modeName(_ c: UInt8) -> String { Int(c) < modes.count ? modes[Int(c)] : "note" }
    static func phaseCode(_ p: String) -> UInt8 { p == "begin" ? phaseBegin : (p == "end" ? phaseEnd : phaseMove) }

    /// `"rgba(24,90,210,0.95)"` → (r,g,b,a)；与 `spike/wire.js` 的 `parseColor` 同规则。
    static func parseColor(_ css: String) -> (UInt8, UInt8, UInt8, Float) {
        guard let open = css.firstIndex(of: "("), let close = css.firstIndex(of: ")"), open < close else {
            return (0, 0, 0, 1)
        }
        let parts = css[css.index(after: open)..<close]
            .split(separator: ",")
            .map { Double($0.trimmingCharacters(in: .whitespaces)) ?? 0 }
        let r = UInt8(clamping: Int(parts.count > 0 ? parts[0] : 0))
        let g = UInt8(clamping: Int(parts.count > 1 ? parts[1] : 0))
        let b = UInt8(clamping: Int(parts.count > 2 ? parts[2] : 0))
        let a = Float(parts.count > 3 ? parts[3] : 1)
        return (r, g, b, a)
    }
    static func cssColor(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: Float) -> String {
        "rgba(\(r),\(g),\(b),\(a))"
    }

    // MARK: - 从 [String: Any] 取值（兼容 NSNumber / Int / Double / Bool）

    private static func num(_ v: Any?) -> Double {
        if let n = v as? NSNumber { return n.doubleValue }
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        return 0
    }
    private static func intOf(_ v: Any?) -> Int { Int(num(v)) }
    private static func boolOf(_ v: Any?) -> Bool {
        if let b = v as? Bool { return b }
        if let n = v as? NSNumber { return n.boolValue }
        return false
    }
    private static func strOf(_ v: Any?) -> String { v as? String ?? "" }
    /// 把任意点集（`[[Float]]`/`[[Double]]`/`[[NSNumber]]`/`[[Any]]`）规整为 `[[Double]]`。
    /// `[[Float]]` 是笔迹镜像（`AppModel.strokeDicts`）的形态：`InkPoint` 本身就是 Float，线上也是 f32，
    /// 中间这一趟 Double 只是 `[String: Any]` 对象模型的过路费，不丢精度。
    private static func pairsOf(_ v: Any?) -> [[Double]] {
        if let a = v as? [[Float]] { return a.map { $0.map(Double.init) } }
        if let a = v as? [[Double]] { return a }
        if let a = v as? [[NSNumber]] { return a.map { $0.map { $0.doubleValue } } }
        if let a = v as? [[Any]] { return a.map { $0.map { num($0) } } }
        return []
    }
    /// 把扁平数组（`[Double]`/`[NSNumber]`/`[Any]`）规整为 `[Double]`（lasso 多边形尾部用）。
    private static func floatsOf(_ v: Any?) -> [Double] {
        if let a = v as? [Double] { return a }
        if let a = v as? [NSNumber] { return a.map { $0.doubleValue } }
        if let a = v as? [Any] { return a.map { num($0) } }
        return []
    }

    // MARK: - Writer

    private struct BW {
        var d = Data()
        mutating func u8(_ v: UInt8) { d.append(v) }
        mutating func putU32(_ x: UInt32) {
            d.append(UInt8(x & 0xff)); d.append(UInt8((x >> 8) & 0xff))
            d.append(UInt8((x >> 16) & 0xff)); d.append(UInt8((x >> 24) & 0xff))
        }
        mutating func u16(_ v: Int) {
            let x = UInt16(truncatingIfNeeded: v)
            d.append(UInt8(x & 0xff)); d.append(UInt8((x >> 8) & 0xff))
        }
        mutating func u32(_ v: Int) { putU32(UInt32(truncatingIfNeeded: v)) }
        mutating func f32(_ v: Double) { putU32(Float(v).bitPattern) }
        mutating func f64(_ v: Double) {
            let x = v.bitPattern
            for i in 0..<8 { d.append(UInt8((x >> (UInt64(i) * 8)) & 0xff)) }
        }
        mutating func str(_ s: String) {
            let b = Array(s.utf8.prefix(65535))
            u16(b.count); d.append(contentsOf: b)
        }
        mutating func pen(color: String, w: Double, t: String) {
            let (r, g, b, a) = WireCodec.parseColor(color)
            u8(r); u8(g); u8(b); f32(Double(a)); f32(w); u8(WireCodec.brushCode(t))
        }
        mutating func pts(_ arr: [[Double]], dim: Int) {
            u16(arr.count)
            for p in arr {
                f32(p.count > 0 ? p[0] : 0); f32(p.count > 1 ? p[1] : 0)
                if dim == 3 { f32(p.count > 2 ? p[2] : 0.5) }
            }
        }
        /// 尾部可选多边形（lassoMove/lassoScale，PROTOCOL.md §4.1）：扁平数组 [x0,y0,x1,y1,…]，
        /// 缺省/<3 点一律不写（老形态字节不变）。
        mutating func polyTail(_ poly: [Double]) {
            guard poly.count >= 6 else { return }
            u16(poly.count / 2)
            for v in poly { f32(v) }
        }
    }

    private static func penDict(_ v: Any?) -> (String, Double, String) {
        let p = v as? [String: Any]
        return (strOf(p?["color"]), num(p?["w"]), strOf(p?["t"]))
    }

    /// 编码一条 Mac→平板（及测试用的平板→Mac）字典为二进制帧。未知 type 返回 nil。
    static func encode(_ o: [String: Any]) -> Data? {
        var w = BW()
        let type = o["type"] as? String ?? ""
        for encodeGroup in encoders where encodeGroup(type, o, &w) { return w.d }
        return nil
    }

    /// 按 `PROTOCOL.md §4` 的小节分组；每组认得自己那几种消息就写进 `w` 并返回 true（清理方案 T18：原来一个 400 行的 switch）。
    private static let encoders: [(String, [String: Any], inout BW) -> Bool] = [
        encodeControl, encodeStateDocument, encodeStateInk, encodeStream, encodeScratch, encodeBoard, encodeExercise, encodeReading,
    ]

    /// 编码：握手 / 心跳 / 控制（`PROTOCOL.md §4.1`）
    private static func encodeControl(_ type: String, _ o: [String: Any], _ w: inout BW) -> Bool {
        switch type {
        case "auth": w.u8(Op.auth); w.str(strOf(o["token"]))
        case "authOK":
            w.u8(Op.authOK)
            w.u32(intOf(o["session"]))          // UDP 会话号（无 UDP 的旧端编 0）
            w.u16(intOf(o["udpPort"]))
        case "authFail": w.u8(Op.authFail)
        case "ping": w.u8(Op.ping); w.f64(num(o["t"]))
        case "pong": w.u8(Op.pong); w.f64(num(o["t"]))
        case "latency": w.u8(Op.latency); w.f32(num(o["ms"]))
        case "selectDoc": w.u8(Op.selectDoc); w.str(strOf(o["id"]))
        case "pageTurn": w.u8(Op.pageTurn); w.u8(strOf(o["dir"]) == "prev" ? 0 : 1)
        case "gotoPage":
            // frac 是尾部可选 f32（PROTOCOL.md §4.1）：0/缺省一律省略，「只跳页」的老形态字节不变。
            w.u8(Op.gotoPage); w.u32(intOf(o["page"]))
            let frac = num(o["frac"])
            if frac != 0 { w.f32(frac) }
        case "openDoc": w.u8(Op.openDoc); w.str(strOf(o["id"]))
        case "mode": w.u8(Op.mode); w.u8(modeCode(strOf(o["mode"])))
        case "pen": w.u8(Op.pen); w.u16(intOf(o["index"]))
        case "penset":
            // 平板改笔宽后上行（C→S）：payload 布局与 `pens` 完全相同。
            w.u8(Op.penset); w.u16(intOf(o["active"]))
            let list = o["list"] as? [[String: Any]] ?? []
            w.u16(list.count)
            for p in list { w.pen(color: strOf(p["color"]), w: num(p["w"]), t: strOf(p["t"])) }
        case "eraser":
            w.u8(Op.eraser); w.f32(num(o["size"]))
            w.u8(UInt8(clamping: o["mode"] == nil ? 1 : intOf(o["mode"])))   // 0=整笔 1=局部（默认局部）
            w.u8(o["ring"] == nil ? 1 : (boolOf(o["ring"]) ? 1 : 0))          // 尺寸圆环（默认开）
        case "lock":
            w.u8(Op.lock); w.u8(boolOf(o["on"]) ? 1 : 0)
        case "relInk":
            w.u8(Op.relInk); w.u8(boolOf(o["on"]) ? 1 : 0)
        case "textNote":
            w.u8(Op.textNote); w.str(strOf(o["id"]))
            w.u8(strOf(o["op"]) == "delete" ? 1 : 0)
            w.u32(intOf(o["page"])); w.f32(num(o["nx"])); w.f32(num(o["ny"])); w.str(strOf(o["text"]))
            w.u8(UInt8(clamping: intOf(o["display"])))                        // 展开方式 0=tap 1=hover 2=always
        case "padGeom": w.u8(Op.padGeom); w.f32(num(o["pageW"]))
        case "lassoMove":
            w.u8(Op.lassoMove); w.u32(intOf(o["page"]))
            w.f32(num(o["x0"])); w.f32(num(o["y0"])); w.f32(num(o["x1"])); w.f32(num(o["y1"]))
            w.f32(num(o["dx"])); w.f32(num(o["dy"]))
            w.polyTail(floatsOf(o["poly"]))   // 尾部可选多边形（PROTOCOL.md §4.1）：缺省 = 老形态字节不变
        case "lassoScale":
            w.u8(Op.lassoScale); w.u32(intOf(o["page"]))
            w.f32(num(o["x0"])); w.f32(num(o["y0"])); w.f32(num(o["x1"])); w.f32(num(o["y1"]))
            w.f32(num(o["ax"])); w.f32(num(o["ay"])); w.f32(num(o["sx"])); w.f32(num(o["sy"]))
            w.polyTail(floatsOf(o["poly"]))
        // 撤销/重做：平板只发一个意图，栈在 Mac（`PROTOCOL.md §4.1`）
        case "undo": w.u8(Op.undo); w.u8(boolOf(o["redo"]) ? 1 : 0)
        // 剪贴板：copy/cut 带选区多边形（同 lassoMove），paste 带落点
        case "clip":
            w.u8(Op.clip); w.u8(clipOpCode(strOf(o["op"])))
            w.u32(intOf(o["page"])); w.f32(num(o["nx"])); w.f32(num(o["ny"]))
            w.polyTail(floatsOf(o["poly"]))
        case "layerSelect": w.u8(Op.layerSelect); w.u16(intOf(o["index"]))
        case "layerVisible": w.u8(Op.layerVisible); w.u16(intOf(o["index"])); w.u8(boolOf(o["visible"]) ? 1 : 0)
        case "layerAdd": w.u8(Op.layerAdd)
        // 画板笔记（v16，`PROTOCOL.md §4.8`）
        default: return false
        }
        return true
    }

    /// 编码：Mac→平板 状态下发——文档、页、目录、书签（§4.2）
    private static func encodeStateDocument(_ type: String, _ o: [String: Any], _ w: inout BW) -> Bool {
        switch type {
        case "page":
            w.u8(Op.page); w.u32(intOf(o["v"])); w.u32(intOf(o["index"]))
            w.u32(intOf(o["count"])); w.f32(num(o["w"])); w.f32(num(o["h"]))
        case "layout":
            w.u8(Op.layout); w.str(strOf(o["docId"])); w.str(strOf(o["v"]))
            let pages = pairsOf(o["pages"]); let c = intOf(o["count"])
            w.u32(c != 0 ? c : pages.count)
            for p in pages { w.f32(p.count > 0 ? p[0] : 0); w.f32(p.count > 1 ? p[1] : 0) }
        case "viewport":
            w.u8(Op.viewport); w.u32(intOf(o["page"])); w.f32(num(o["frac"]))
            w.u32(intOf(o["seq"])); w.u8(boolOf(o["force"]) ? 1 : 0)
        case "docs":
            w.u8(Op.docs); w.u8(boolOf(o["following"]) ? 1 : 0); w.str(strOf(o["selected"]))
            let list = o["list"] as? [[String: Any]] ?? []
            w.u16(list.count)
            for d in list { w.str(strOf(d["id"])); w.str(strOf(d["title"])); w.str(strOf(d["ws"])) }
        case "library":
            w.u8(Op.library); w.str(strOf(o["ws"]))
            let list = o["list"] as? [[String: Any]] ?? []
            w.u16(list.count)
            for d in list { w.str(strOf(d["id"])); w.str(strOf(d["title"])); w.u8(boolOf(d["open"]) ? 1 : 0) }
        case "toc":
            w.u8(Op.toc); w.str(strOf(o["docId"]))
            let list = o["list"] as? [[String: Any]] ?? []
            w.u16(list.count)
            for e in list {
                w.u8(UInt8(clamping: intOf(e["depth"])))
                let page = intOf(e["page"])                      // 坏书签在对象模型里是 -1
                w.u8(page >= 0 ? 1 : 0)
                w.u32(max(0, page)); w.f32(num(e["frac"])); w.str(strOf(e["label"]))
            }
        // 书签（`REQUIREMENTS.md §1.9`）。`docId` 与 toc 同一口径（内容哈希），客户端必须核对。
        // 列表恒按「页 → 页内位置 → 建立时刻」有序，客户端直接用、不要再排。
        case "bookmarks":
            w.u8(Op.bookmarks); w.str(strOf(o["docId"]))
            let list = o["list"] as? [[String: Any]] ?? []
            w.u16(list.count)
            for b in list {
                w.str(strOf(b["id"])); w.u32(intOf(b["page"]))
                w.f32(num(b["frac"])); w.str(strOf(b["title"]))
            }
        case "bookmarkEdit":
            w.u8(Op.bookmarkEdit)
            w.u8(UInt8(clamping: intOf(o["op"])))
            w.str(strOf(o["id"])); w.u32(intOf(o["page"]))
            w.f32(num(o["frac"])); w.str(strOf(o["title"]))
        // 草稿纸（v8）。`open` = 当前打开的是 list 里第几张，`0xFFFF` = 没开（对象模型里 -1，
        // 与 radial 的 highlight 同惯例）。`bg` 走 pen 同款 r/g/b/a 拆包，线上不传 CSS 串。
        default: return false
        }
        return true
    }

    /// 编码：Mac→平板 状态下发——笔迹、笔与图层、选笔盘（§4.2）
    private static func encodeStateInk(_ type: String, _ o: [String: Any], _ w: inout BW) -> Bool {
        switch type {
        case "notes":
            w.u8(Op.notes)
            let list = o["list"] as? [[String: Any]] ?? []
            w.u16(list.count)
            for n in list {
                w.str(strOf(n["id"])); w.u32(intOf(n["page"]))
                w.f32(num(n["nx"])); w.f32(num(n["ny"])); w.str(strOf(n["text"]))
                w.u8(UInt8(clamping: intOf(n["display"])))                    // 同上，逐条自己的展开方式
            }
            // 可选尾部（2026-12-01，`PROTOCOL.md §4.2`）：整张列表之后再跟 n 条「锚点宽高 + 类型」，与上面同序。
            // 放在列表之后而不是逐条追加：旧解码器只读 n 条、不管后面的字节，新 Mac 配旧平板照样能解。
            // 哪一条都没给 `aw` = 不写（老格式字节不变）。
            // 第二段尾部（2026-12-24）：手动摆过的图钉 / 卡片，接在第一段之后——所以有它就一定先写第一段。
            let placed = list.contains(where: { $0["pin"] != nil || $0["card"] != nil })
            if placed || list.contains(where: { $0["aw"] != nil }) {
                for n in list {
                    w.f32(num(n["aw"])); w.f32(num(n["ah"]))
                    w.str(strOf(n["typeId"]))                                 // 空串 = 没设类型（通用）
                    w.u8(UInt8(clamping: intOf(n["r"]))); w.u8(UInt8(clamping: intOf(n["g"])))
                    w.u8(UInt8(clamping: intOf(n["b"])))
                    w.str(strOf(n["icon"]))                                   // 类型图标（SF Symbol 名）
                }
            }
            // 第二段：n ×( u8 flags, f32 pinX, pinY, f32 dx, dy, w, h )，每条定长 25 字节、与上面同序；没有的那几格编 0。
            // flags：bit0 有 pin、bit1 有 card、bit2 card 给了 w、bit3 card 给了 h。哪一条都没摆过 = 不写。
            if placed {
                for n in list {
                    let pin = n["pin"] as? [Any], card = n["card"] as? [String: Any]
                    var flags: UInt8 = 0
                    if let pin, pin.count == 2 { flags |= 1 }
                    if let card {
                        flags |= 2
                        if card["w"] != nil { flags |= 4 }
                        if card["h"] != nil { flags |= 8 }
                    }
                    w.u8(flags)
                    w.f32(flags & 1 != 0 ? num(pin?[0]) : 0); w.f32(flags & 1 != 0 ? num(pin?[1]) : 0)
                    w.f32(num(card?["dx"])); w.f32(num(card?["dy"]))
                    w.f32(num(card?["w"])); w.f32(num(card?["h"]))
                }
            }
        case "pens":
            w.u8(Op.pens); w.u16(intOf(o["active"]))
            let list = o["list"] as? [[String: Any]] ?? []
            w.u16(list.count)
            for p in list { w.pen(color: strOf(p["color"]), w: num(p["w"]), t: strOf(p["t"])) }
        case "layers":
            w.u8(Op.layers); w.u16(intOf(o["active"]))
            let list = o["list"] as? [[String: Any]] ?? []
            w.u16(list.count)
            for l in list {
                w.u8(UInt8(clamping: intOf(l["r"]))); w.u8(UInt8(clamping: intOf(l["g"]))); w.u8(UInt8(clamping: intOf(l["b"])))
                w.u8(boolOf(l["visible"]) ? 1 : 0)
                w.str(strOf(l["name"]))
            }
        case "inkCancel": w.u8(Op.inkCancel)
        // 两者 payload 逐字节相同，只差语义（整表替换 / 追加），故共用一段编码
        case "strokes", "strokesAppend":
            w.u8(type == "strokes" ? Op.strokes : Op.strokesAppend)
            w.u32(intOf(o["ackRel"]))   // 按收件人填，见 LANServer.rawSend / PROTOCOL.md §4.2
            let list = o["list"] as? [[String: Any]] ?? []
            w.u32(list.count)
            for s in list {
                w.u32(intOf(s["page"]))
                let (c, ww, t) = penDict(s["pen"])
                w.pen(color: c, w: ww, t: t)
                w.pts(pairsOf(s["pts"]), dim: 3)
            }
        case "radial":
            w.u8(Op.radial)
            guard boolOf(o["open"]) else { w.u8(0); break }
            w.u8(1)
            w.u32(intOf(o["page"])); w.f32(num(o["cx"])); w.f32(num(o["cy"]))
            let hl = intOf(o["highlight"])
            w.u16(hl < 0 ? radialNoHighlight : hl)
            let items = o["items"] as? [[String: Any]] ?? []
            w.u16(items.count)
            for it in items {
                w.u8(radialKindCode(strOf(it["kind"])))
                w.pen(color: strOf(it["color"]), w: num(it["w"]), t: strOf(it["t"]))
            }
        case "pressRing":
            w.u8(Op.pressRing)
            guard boolOf(o["on"]) else { w.u8(0); break }
            w.u8(1); w.u32(intOf(o["page"])); w.f32(num(o["nx"])); w.f32(num(o["ny"]))
        // 画板模式：on + 每侧页边宽度（页宽的倍数）。定长 5 字节，on=0 时 margin 编 0。
        case "canvas": w.u8(Op.canvas); w.u8(boolOf(o["on"]) ? 1 : 0); w.f32(num(o["margin"]))
        case "nack":
            w.u8(Op.nack)
            let seqs = (o["seqs"] as? [Any] ?? []).map { intOf($0) }
            w.u16(seqs.count)
            for s in seqs { w.u32(s) }
        default: return false
        }
        return true
    }

    /// 编码：平板→Mac 实时流（§4.3）
    private static func encodeStream(_ type: String, _ o: [String: Any], _ w: inout BW) -> Bool {
        switch type {
        case "scroll": w.u8(Op.scroll); w.u32(intOf(o["page"])); w.f32(num(o["frac"])); w.f64(num(o["t"]))
        case "hover":
            w.u8(Op.hover)
            if strOf(o["phase"]) == "end" { w.u8(phaseEnd) }
            else { w.u8(phaseMove); w.u32(intOf(o["page"])); w.f32(num(o["nx"])); w.f32(num(o["ny"])) }
        case "ink":
            w.u8(Op.ink); let ph = strOf(o["phase"]); w.u8(phaseCode(ph))
            if ph == "begin" {
                w.u32(intOf(o["page"]))
                let (c, ww, t) = penDict(o["pen"]); w.pen(color: c, w: ww, t: t)
                w.pts(pairsOf(o["pts"]), dim: 3)
                w.u8(boolOf(o["line"]) ? 1 : 0)   // begin 末尾 flags（bit0=line 直线/尺子笔），见 PROTOCOL.md §4.3
            } else if ph == "move" { w.pts(pairsOf(o["pts"]), dim: 3) }
        case "erase":
            w.u8(Op.erase); let ph = strOf(o["phase"]); w.u8(phaseCode(ph))
            if ph == "move" { w.u32(intOf(o["page"])); w.pts(pairsOf(o["pts"]), dim: 2) }
        case "probe":
            w.u8(Op.probe); let ph = strOf(o["phase"]); w.u8(phaseCode(ph))
            if ph == "begin" { w.u32(intOf(o["page"])); w.pts(pairsOf(o["pts"]), dim: 2) }
            else if ph == "move" { w.pts(pairsOf(o["pts"]), dim: 2) }
        default: return false
        }
        return true
    }

    /// 编码：草稿纸（§4.4）
    private static func encodeScratch(_ type: String, _ o: [String: Any], _ w: inout BW) -> Bool {
        switch type {
        case "scratchpads":
            w.u8(Op.scratchPads)
            let open = intOf(o["open"])
            w.u16(open < 0 ? scratchNoOpen : open)
            let list = o["list"] as? [[String: Any]] ?? []
            w.u16(list.count)
            for p in list {
                w.str(strOf(p["id"])); w.str(strOf(p["title"]))
                w.u32(intOf(p["page"])); w.f32(num(p["nx"])); w.f32(num(p["ny"]))
                let (r, g, b, a) = parseColor(strOf(p["bg"]))
                w.u8(r); w.u8(g); w.u8(b); w.f32(Double(a))
                w.u8(patternCode(strOf(p["pattern"])))   // 底纹（v9）
                w.u8(boolOf(p["showPage"]) ? 1 : 0)      // 页面底图开关（v10）
            }
        case "scratchStrokes", "scratchStrokesAppend":
            // 当前打开那张纸上的全量笔迹。**没有 page 字段**——画布不属于任何一页，点集是画布坐标
            // （逻辑点，可负无界，见 ScratchPad 坐标系契约）。ackRel 语义同 `strokes`。
            // 追加帧 payload 逐字节相同，只是语义换成「追加」。
            w.u8(type == "scratchStrokes" ? Op.scratchStrokes : Op.scratchStrokesAppend)
            w.u32(intOf(o["ackRel"]))
            let list = o["list"] as? [[String: Any]] ?? []
            w.u32(list.count)
            for s in list {
                let (c, ww, t) = penDict(s["pen"])
                w.pen(color: c, w: ww, t: t)
                w.pts(pairsOf(s["pts"]), dim: 3)
            }
        case "scratchOpen": w.u8(Op.scratchOpen); w.u16(intOf(o["index"]) < 0 ? scratchNoOpen : intOf(o["index"]))
        case "scratchAdd":
            w.u8(Op.scratchAdd); w.u32(intOf(o["page"])); w.f32(num(o["nx"])); w.f32(num(o["ny"]))
        case "noteNew":
            // Mac 判盘提交「新建文字笔记」扇区后下发（S→C）：平板在该页该处点开文字笔记编辑器。
            w.u8(Op.noteNew); w.u32(intOf(o["page"])); w.f32(num(o["nx"])); w.f32(num(o["ny"]))
        case "scratchPaper":
            // 改第 index 张纸的纸样（底色 + 底纹）。Mac 判定后回推 scratchpads，两端自然一致。
            w.u8(Op.scratchPaper); w.u16(intOf(o["index"]))
            let (pr, pg, pb, pa) = parseColor(strOf(o["bg"]))
            w.u8(pr); w.u8(pg); w.u8(pb); w.f32(Double(pa))
            w.u8(patternCode(strOf(o["pattern"])))
        case "scratchMove":
            // 页内拖动图钉：挪第 index 张纸的锚点（页不变，nx/ny 页内归一化）。Mac 判定后回推 scratchpads。
            w.u8(Op.scratchMove); w.u16(intOf(o["index"]))
            w.f32(num(o["nx"])); w.f32(num(o["ny"]))
        case "scratchPageShow":
            // 页面底图开关（第 index 张纸要不要垫它锚定的那一页；几何契约见 PROTOCOL.md §4.4）。
            w.u8(Op.scratchPageShow); w.u16(intOf(o["index"])); w.u8(boolOf(o["show"]) ? 1 : 0)
        case "scratchDelete":
            // 删第 index 张纸（连同纸上笔迹）。Mac 判定 + 落库后回推 scratchpads/scratchStrokes。
            w.u8(Op.scratchDelete); w.u16(intOf(o["index"]))
        case "scratchRename":
            // 改第 index 张纸的名字（空串 = 回到「草稿纸 N」兜底名）。
            w.u8(Op.scratchRename); w.u16(intOf(o["index"])); w.str(strOf(o["title"]))
        default: return false
        }
        return true
    }

    /// 编码：画板笔记（§4.8）
    private static func encodeBoard(_ type: String, _ o: [String: Any], _ w: inout BW) -> Bool {
        switch type {
        case "boards":
            // kind：0=PDF（或空标签）1=Markdown 笔记 2=画板笔记；current = kind=2 时是哪一篇
            w.u8(Op.boards); w.u8(UInt8(clamping: intOf(o["kind"]))); w.str(strOf(o["current"]))
            let list = o["list"] as? [[String: Any]] ?? []
            w.u16(list.count)
            for b in list { w.str(strOf(b["id"])); w.str(strOf(b["title"])) }
        case "boardOpen": w.u8(Op.boardOpen); w.str(strOf(o["id"]))
        case "boardAdd":
            w.u8(Op.boardAdd)
            // 可选尾部（v17）：分页画板的参数。无限画布 / 老客户端 = 空 payload（字节不变）
            if intOf(o["mode"]) == 1 {
                w.u8(1); w.f32(num(o["w"])); w.f32(num(o["h"]))
                w.u8(UInt8(clamping: intOf(o["template"]))); w.u16(intOf(o["count"]))
            }
        case "boardPages":
            w.u8(Op.boardPages); w.f32(num(o["w"])); w.f32(num(o["h"]))
            let list = o["list"] as? [[String: Any]] ?? []
            w.u16(list.count)
            for p in list { w.str(strOf(p["id"])); w.u8(UInt8(clamping: intOf(p["template"]))) }
        case "boardPageAdd": w.u8(Op.boardPageAdd); w.u16(intOf(o["count"]))
        case "boardPageTemplate":
            w.u8(Op.boardPageTemplate); w.u16(intOf(o["index"])); w.u8(UInt8(clamping: intOf(o["template"])))
        case "boardViewport":
            w.u8(Op.boardViewport); w.str(strOf(o["id"]))
            w.f32(num(o["x"])); w.f32(num(o["y"])); w.f32(num(o["zoom"]))
        case "boardScroll":
            w.u8(Op.boardScroll); w.str(strOf(o["id"]))
            w.u32(intOf(o["page"])); w.f32(num(o["frac"])); w.f64(num(o["t"]))
        case "boardImages":
            w.u8(Op.boardImages)
            let list = o["list"] as? [[String: Any]] ?? []
            w.u16(list.count)
            for im in list {
                w.str(strOf(im["id"])); w.str(strOf(im["sha"]))
                w.f32(num(im["x"])); w.f32(num(im["y"])); w.f32(num(im["w"])); w.f32(num(im["h"]))
            }
        // 习题（`PROTOCOL.md §4.9`）
        default: return false
        }
        return true
    }

    /// 编码：习题（§4.9）
    private static func encodeExercise(_ type: String, _ o: [String: Any], _ w: inout BW) -> Bool {
        switch type {
        case "exGroups":
            w.u8(Op.exGroups)
            let list = o["list"] as? [[String: Any]] ?? []
            w.u16(list.count)
            for g in list {
                w.str(strOf(g["key"])); w.str(strOf(g["title"]))
                w.u16(intOf(g["count"])); w.u8(UInt8(clamping: intOf(g["depth"])))
            }
            // 可选尾部（2026-11-02）：每组做过几道，与上面同序 n × u16。哪一组都没给 `done` = 不写（老格式字节不变）
            if list.contains(where: { $0["done"] != nil }) {
                for g in list { w.u16(intOf(g["done"])) }
            }
        case "exOpen": w.u8(Op.exOpen); w.str(strOf(o["scope"]))
        case "exDeck":
            w.u8(Op.exDeck); w.str(strOf(o["scope"])); w.str(strOf(o["title"]))
            w.u8(UInt8(clamping: intOf(o["filter"]))); w.u16(intOf(o["index"]))
            w.u16(intOf(o["done"])); w.u16(intOf(o["right"]))
            let list = o["list"] as? [[String: Any]] ?? []
            w.u16(list.count)
            for e in list {
                w.str(strOf(e["id"])); w.str(strOf(e["number"])); w.u32(intOf(e["page"]))
                w.u8(UInt8(clamping: intOf(e["kind"]))); w.u8(UInt8(clamping: intOf(e["flags"])))
                w.str(strOf(e["chapter"])); w.str(strOf(e["section"])); w.str(strOf(e["stem"]))
                let opts = e["options"] as? [[String: Any]] ?? []
                w.u8(UInt8(clamping: opts.count))
                for op in opts.prefix(255) { w.str(strOf(op["key"])); w.str(strOf(op["text"])) }
                w.str(strOf(e["answer"])); w.str(strOf(e["explanation"]))
                w.u8(UInt8(clamping: intOf(e["shown"]))); w.str(strOf(e["chosen"]))
                w.u8(UInt8(clamping: intOf(e["correct"]))); w.f64(num(e["lastAt"]))
                w.u16(intOf(e["tries"])); w.u16(intOf(e["rights"]))
                w.str(strOf(e["marked"])); w.u8(UInt8(clamping: intOf(e["markedCorrect"])))
            }
            w.u8(UInt8(clamping: intOf(o["noFilter"])))   // 尾部（2026-10-11）：1 = 这一组没有「只看没做过」
        case "exIndex": w.u8(Op.exIndex); w.str(strOf(o["scope"])); w.u16(intOf(o["index"]))
        case "exAct":
            w.u8(Op.exAct); w.str(strOf(o["scope"])); w.u8(UInt8(clamping: intOf(o["act"])))
            w.str(strOf(o["id"])); w.str(strOf(o["arg"])); w.u32(intOf(o["num"]))
            let ids = (o["ids"] as? [Any] ?? []).map { strOf($0) }
            w.u16(ids.count)
            for s in ids { w.str(s) }
        default: return false
        }
        return true
    }

    /// 编码：Markdown 笔记阅读与高亮标记（§4.10 / §4.11）
    private static func encodeReading(_ type: String, _ o: [String: Any], _ w: inout BW) -> Bool {
        switch type {
        case "mdNote":
            w.u8(Op.mdNote); w.str(strOf(o["key"])); w.str(strOf(o["title"]))
            let parts = mdParts(strOf(o["text"]))
            w.u16(parts.count)
            for p in parts { w.str(p) }
            let imgs = o["images"] as? [[String: Any]] ?? []
            w.u16(imgs.count)
            for im in imgs { w.str(strOf(im["target"])); w.str(strOf(im["sha"])) }
        case "marks":
            w.u8(Op.marks)
            let list = o["list"] as? [[String: Any]] ?? []
            w.u16(list.count)
            for m in list {
                w.str(strOf(m["id"])); w.u8(UInt8(clamping: intOf(m["kind"]))); w.u32(intOf(m["page"]))
                w.u8(UInt8(clamping: intOf(m["r"]))); w.u8(UInt8(clamping: intOf(m["g"]))); w.u8(UInt8(clamping: intOf(m["b"])))
                w.u8(UInt8(clamping: intOf(m["style"])))
                let rects = (m["rects"] as? [[Any]]) ?? []
                w.u16(rects.count)
                for r in rects { for k in 0..<4 { w.f32(k < r.count ? num(r[k]) : 0) } }
            }
        default: return false
        }
        return true
    }

    // MARK: - Reader

    private struct BR {
        let d: [UInt8]; var n = 0; var ok = true
        init(_ data: Data) { d = [UInt8](data) }
        var remaining: Int { d.count - n }
        mutating func need(_ k: Int) -> Bool {
            if k < 0 || n + k > d.count { ok = false; return false }
            return true
        }
        mutating func u8() -> UInt8 { guard need(1) else { return 0 }; let v = d[n]; n += 1; return v }
        mutating func u16() -> Int { guard need(2) else { return 0 }; let v = Int(d[n]) | (Int(d[n + 1]) << 8); n += 2; return v }
        mutating func u32raw() -> UInt32 {
            guard need(4) else { return 0 }
            let v = UInt32(d[n]) | (UInt32(d[n + 1]) << 8) | (UInt32(d[n + 2]) << 16) | (UInt32(d[n + 3]) << 24)
            n += 4; return v
        }
        mutating func u32() -> Int { Int(u32raw()) }
        mutating func f32() -> Double { Double(Float(bitPattern: u32raw())) }
        mutating func f64() -> Double {
            guard need(8) else { return 0 }
            var x: UInt64 = 0
            for i in 0..<8 { x |= UInt64(d[n + i]) << (UInt64(i) * 8) }
            n += 8; return Double(bitPattern: x)
        }
        mutating func str() -> String {
            let L = u16(); guard need(L) else { return "" }
            let s = String(decoding: d[n..<n + L], as: UTF8.self); n += L; return s
        }
        mutating func pen() -> [String: Any] {
            let r = u8(), g = u8(), b = u8(); let a = f32(); let w = f32(); let t = u8()
            return ["color": WireCodec.cssColor(r, g, b, Float(a)), "w": NSNumber(value: w), "t": WireCodec.brushName(t)]
        }
        mutating func pts(_ dim: Int) -> [[NSNumber]] {
            let m = u16()
            guard need(m * dim * 4) else { return [] }
            var out = [[NSNumber]](); out.reserveCapacity(m)
            for _ in 0..<m {
                let x = f32(), y = f32()
                if dim == 3 { let p = f32(); out.append([NSNumber(value: x), NSNumber(value: y), NSNumber(value: p)]) }
                else { out.append([NSNumber(value: x), NSNumber(value: y)]) }
            }
            return out
        }
        /// 尾部可选多边形（lassoMove/lassoScale）：无尾部/残缺 → nil（调用方按矩形命中兜底）。
        mutating func polyTail() -> [NSNumber]? {
            guard remaining >= 2 else { return nil }
            let m = u16()
            guard m >= 3, need(m * 8) else { return nil }
            var out = [NSNumber](); out.reserveCapacity(m * 2)
            for _ in 0..<(m * 2) { out.append(NSNumber(value: f32())) }
            return out
        }
    }

    /// 解码一帧为字典（形状同旧 JSON）。空/越界/未知 opcode → nil。
    static func decode(_ data: Data) -> [String: Any]? {
        guard !data.isEmpty else { return nil }
        var r = BR(data)
        let op = r.u8()
        var out: [String: Any]?
        for decodeGroup in decoders where decodeGroup(op, &r, &out) { return r.ok ? out : nil }
        return nil   // 未知 opcode：丢弃
    }

    /// 同 `encoders`：每组认得自己那几种 opcode 就读出字典放进 `out` 并返回 true。
    private static let decoders: [(UInt8, inout BR, inout [String: Any]?) -> Bool] = [
        decodeControl, decodeStateDocument, decodeStateInk, decodeStream, decodeScratch, decodeBoard, decodeExercise, decodeReading,
    ]

    /// 解码：握手 / 心跳 / 控制（`PROTOCOL.md §4.1`）
    private static func decodeControl(_ op: UInt8, _ r: inout BR, _ out: inout [String: Any]?) -> Bool {
        switch op {
        case Op.auth: out = ["type": "auth", "token": r.str()]
        case Op.authOK:
            // v1 起 authOK 带 [u32 session][u16 udpPort]；兼容空 payload（旧端/无 UDP → 0）。
            if r.remaining >= 6 {
                out = ["type": "authOK", "session": NSNumber(value: r.u32raw()),
                       "udpPort": NSNumber(value: r.u16())]
            } else {
                out = ["type": "authOK", "session": NSNumber(value: 0), "udpPort": NSNumber(value: 0)]
            }
        case Op.authFail: out = ["type": "authFail"]
        case Op.ping: out = ["type": "ping", "t": NSNumber(value: r.f64())]
        case Op.pong: out = ["type": "pong", "t": NSNumber(value: r.f64())]
        case Op.latency: out = ["type": "latency", "ms": NSNumber(value: r.f32())]
        case Op.selectDoc: out = ["type": "selectDoc", "id": r.str()]
        case Op.pageTurn: out = ["type": "pageTurn", "dir": r.u8() == 0 ? "prev" : "next"]
        case Op.gotoPage:
            // 尾部可选 f32 frac：4 字节 payload = 老形态（只跳页，frac 补 0）。
            let page = r.u32()
            let frac = r.remaining >= 4 ? r.f32() : 0
            out = ["type": "gotoPage", "page": NSNumber(value: page), "frac": NSNumber(value: frac)]
        case Op.openDoc: out = ["type": "openDoc", "id": r.str()]
        case Op.mode: out = ["type": "mode", "mode": modeName(r.u8())]
        case Op.pen: out = ["type": "pen", "index": NSNumber(value: r.u16())]
        case Op.penset:
            let active = r.u16(), n = r.u16()
            var list = [[String: Any]](); list.reserveCapacity(n)
            for _ in 0..<n { list.append(r.pen()) }
            out = ["type": "penset", "list": list, "active": NSNumber(value: active)]
        case Op.eraser:
            out = ["type": "eraser", "size": NSNumber(value: r.f32()),
                   "mode": NSNumber(value: r.u8()), "ring": NSNumber(value: r.u8())]
        case Op.lock:
            out = ["type": "lock", "on": NSNumber(value: r.u8() != 0)]
        case Op.relInk:
            out = ["type": "relInk", "on": NSNumber(value: r.u8() != 0)]
        case Op.textNote:
            let id = r.str(), opRaw = r.u8()
            let page = r.u32(), nx = r.f32(), ny = r.f32(), text = r.str(), display = r.u8()
            out = ["type": "textNote", "id": id, "op": opRaw == 1 ? "delete" : "upsert",
                   "page": NSNumber(value: page), "nx": NSNumber(value: nx),
                   "ny": NSNumber(value: ny), "text": text,
                   "display": NSNumber(value: display)]
        case Op.padGeom: out = ["type": "padGeom", "pageW": NSNumber(value: r.f32())]
        case Op.lassoMove:
            let lmPage = r.u32()
            let lmX0 = r.f32(), lmY0 = r.f32(), lmX1 = r.f32(), lmY1 = r.f32()
            let lmDx = r.f32(), lmDy = r.f32()
            out = ["type": "lassoMove", "page": NSNumber(value: lmPage),
                   "x0": NSNumber(value: lmX0), "y0": NSNumber(value: lmY0),
                   "x1": NSNumber(value: lmX1), "y1": NSNumber(value: lmY1),
                   "dx": NSNumber(value: lmDx), "dy": NSNumber(value: lmDy)]
            if let poly = r.polyTail() { out?["poly"] = poly }
        case Op.lassoScale:
            let lsPage = r.u32()
            let lsX0 = r.f32(), lsY0 = r.f32(), lsX1 = r.f32(), lsY1 = r.f32()
            let lsAx = r.f32(), lsAy = r.f32(), lsSx = r.f32(), lsSy = r.f32()
            out = ["type": "lassoScale", "page": NSNumber(value: lsPage),
                   "x0": NSNumber(value: lsX0), "y0": NSNumber(value: lsY0),
                   "x1": NSNumber(value: lsX1), "y1": NSNumber(value: lsY1),
                   "ax": NSNumber(value: lsAx), "ay": NSNumber(value: lsAy),
                   "sx": NSNumber(value: lsSx), "sy": NSNumber(value: lsSy)]
            if let poly = r.polyTail() { out?["poly"] = poly }
        case Op.undo: out = ["type": "undo", "redo": r.u8() == 1]
        case Op.clip:
            let clOp = clipOpName(r.u8())
            let clPage = r.u32(), clNx = r.f32(), clNy = r.f32()
            out = ["type": "clip", "op": clOp, "page": NSNumber(value: clPage),
                   "nx": NSNumber(value: clNx), "ny": NSNumber(value: clNy)]
            if let poly = r.polyTail() { out?["poly"] = poly }
        case Op.layerSelect: out = ["type": "layerSelect", "index": NSNumber(value: r.u16())]
        case Op.layerVisible:
            let lvIdx = r.u16(), lvVisible = r.u8() == 1
            out = ["type": "layerVisible", "index": NSNumber(value: lvIdx), "visible": lvVisible]
        case Op.layerAdd: out = ["type": "layerAdd"]
        default: return false
        }
        return true
    }

    /// 解码：Mac→平板 状态下发——文档、页、目录、书签（§4.2）
    private static func decodeStateDocument(_ op: UInt8, _ r: inout BR, _ out: inout [String: Any]?) -> Bool {
        switch op {
        case Op.page:
            let v = r.u32(), idx = r.u32(), cnt = r.u32(), pw = r.f32(), ph = r.f32()
            out = ["type": "page", "v": NSNumber(value: v), "index": NSNumber(value: idx),
                   "count": NSNumber(value: cnt), "w": NSNumber(value: pw), "h": NSNumber(value: ph)]
        case Op.layout:
            let docId = r.str(), v = r.str(), count = r.u32()
            var pages = [[NSNumber]](); pages.reserveCapacity(max(0, count))
            if r.need(count * 8) {
                for _ in 0..<max(0, count) { pages.append([NSNumber(value: r.f32()), NSNumber(value: r.f32())]) }
            }
            out = ["type": "layout", "docId": docId, "v": v, "count": NSNumber(value: count), "pages": pages]
        case Op.viewport:
            let page = r.u32(), frac = r.f32(), seq = r.u32(), force = r.u8() == 1
            out = ["type": "viewport", "page": NSNumber(value: page), "frac": NSNumber(value: frac),
                   "seq": NSNumber(value: seq), "force": force]
        case Op.docs:
            let following = r.u8() == 1, selected = r.str(), n = r.u16()
            var list = [[String: Any]](); list.reserveCapacity(n)
            for _ in 0..<n { list.append(["id": r.str(), "title": r.str(), "ws": r.str()]) }
            out = ["type": "docs", "list": list, "selected": selected, "following": following]
        case Op.library:
            let ws = r.str(), n = r.u16()
            var list = [[String: Any]](); list.reserveCapacity(n)
            for _ in 0..<n { list.append(["id": r.str(), "title": r.str(), "open": r.u8() == 1]) }
            out = ["type": "library", "ws": ws, "list": list]
        case Op.toc:
            let docId = r.str(), n = r.u16()
            var list = [[String: Any]](); list.reserveCapacity(n)
            for _ in 0..<n {
                let depth = r.u8(), hasPage = r.u8() == 1, page = r.u32(), frac = r.f32(), label = r.str()
                // 坏书签（hasPage=0）在对象模型里是 page = -1：客户端据此渲染成不可点的灰行。
                list.append(["depth": NSNumber(value: depth), "page": NSNumber(value: hasPage ? page : -1),
                             "frac": NSNumber(value: frac), "label": label])
            }
            out = ["type": "toc", "docId": docId, "list": list]
        case Op.bookmarks:
            let docId = r.str(), n = r.u16()
            var list = [[String: Any]](); list.reserveCapacity(n)
            for _ in 0..<n {
                let id = r.str(), page = r.u32(), frac = r.f32(), title = r.str()
                list.append(["id": id, "page": NSNumber(value: page),
                             "frac": NSNumber(value: frac), "title": title])
            }
            out = ["type": "bookmarks", "docId": docId, "list": list]
        case Op.bookmarkEdit:
            let op0 = r.u8(), id = r.str(), page = r.u32(), frac = r.f32(), title = r.str()
            out = ["type": "bookmarkEdit", "op": NSNumber(value: op0), "id": id,
                   "page": NSNumber(value: page), "frac": NSNumber(value: frac), "title": title]
        default: return false
        }
        return true
    }

    /// 解码：Mac→平板 状态下发——笔迹、笔与图层、选笔盘（§4.2）
    private static func decodeStateInk(_ op: UInt8, _ r: inout BR, _ out: inout [String: Any]?) -> Bool {
        switch op {
        case Op.notes:
            let n = r.u16()
            var list = [[String: Any]](); list.reserveCapacity(n)
            for _ in 0..<n {
                let id = r.str(), page = r.u32(), nx = r.f32(), ny = r.f32()
                let text = r.str(), display = r.u8()
                list.append(["id": id, "page": NSNumber(value: page),
                             "nx": NSNumber(value: nx), "ny": NSNumber(value: ny),
                             "text": text, "display": NSNumber(value: display)])
            }
            // 可选尾部（2026-12-01）：n ×( f32 aw, f32 ah, str typeId, u8 r, u8 g, u8 b, str icon )。
            // 老 Mac 不发 = 没有这些键；残缺的尾部整段不认（不连累前面的列表），在副本上读、读完整了才并进去。
            if r.ok, n > 0, r.remaining > 0 {
                var t = r
                var tail = [[String: Any]](); tail.reserveCapacity(n)
                for _ in 0..<n where t.ok {
                    let aw = t.f32(), ah = t.f32(), typeId = t.str()
                    let cr = t.u8(), cg = t.u8(), cb = t.u8(), icon = t.str()
                    tail.append(["aw": NSNumber(value: aw), "ah": NSNumber(value: ah), "typeId": typeId,
                                 "r": NSNumber(value: cr), "g": NSNumber(value: cg), "b": NSNumber(value: cb),
                                 "icon": icon])
                }
                if t.ok, tail.count == n {
                    for i in 0..<n { list[i].merge(tail[i]) { _, new in new } }
                    r = t
                    // 第二段尾部（2026-12-24）：n ×( u8 flags, 6 × f32 )，每条 25 字节。不够 n 条 = 没有 / 残缺，整段不认。
                    if r.remaining >= n * 25 {
                        for i in 0..<n {
                            let flags = r.u8()
                            let px = r.f32(), py = r.f32(), dx = r.f32(), dy = r.f32(), cw = r.f32(), ch = r.f32()
                            if flags & 1 != 0 { list[i]["pin"] = [NSNumber(value: px), NSNumber(value: py)] }
                            if flags & 2 != 0 {
                                var card: [String: Any] = ["dx": NSNumber(value: dx), "dy": NSNumber(value: dy)]
                                if flags & 4 != 0 { card["w"] = NSNumber(value: cw) }
                                if flags & 8 != 0 { card["h"] = NSNumber(value: ch) }
                                list[i]["card"] = card
                            }
                        }
                    }
                }
            }
            out = ["type": "notes", "list": list]
        case Op.pens:
            let active = r.u16(), n = r.u16()
            var list = [[String: Any]](); list.reserveCapacity(n)
            for _ in 0..<n { list.append(r.pen()) }
            out = ["type": "pens", "list": list, "active": NSNumber(value: active)]
        case Op.layers:
            let active = r.u16(), n = r.u16()
            var list = [[String: Any]](); list.reserveCapacity(n)
            for _ in 0..<n {
                let cr = r.u8(), cg = r.u8(), cb = r.u8(), visible = r.u8() == 1
                list.append(["r": NSNumber(value: cr), "g": NSNumber(value: cg), "b": NSNumber(value: cb),
                             "visible": visible, "name": r.str()])
            }
            out = ["type": "layers", "list": list, "active": NSNumber(value: active)]
        case Op.inkCancel: out = ["type": "inkCancel"]
        case Op.strokes, Op.strokesAppend:
            let ackRel = r.u32()
            let n = r.u32()
            var list = [[String: Any]](); list.reserveCapacity(max(0, n))
            for _ in 0..<max(0, n) {
                let page = r.u32(); let pen = r.pen(); let pts = r.pts(3)
                list.append(["page": NSNumber(value: page), "pen": pen, "pts": pts])
            }
            out = ["type": op == Op.strokes ? "strokes" : "strokesAppend",
                   "ackRel": NSNumber(value: ackRel), "list": list]
        case Op.radial:
            if r.u8() == 0 { out = ["type": "radial", "open": false]; break }
            let page = r.u32(), cx = r.f32(), cy = r.f32()
            let hlRaw = r.u16(), n = r.u16()
            var items = [[String: Any]](); items.reserveCapacity(n)
            for _ in 0..<n {
                let kind = radialKindName(r.u8())
                var p = r.pen(); p["kind"] = kind
                items.append(p)
            }
            out = ["type": "radial", "open": true, "page": NSNumber(value: page),
                   "cx": NSNumber(value: cx), "cy": NSNumber(value: cy),
                   "highlight": NSNumber(value: hlRaw == radialNoHighlight ? -1 : hlRaw),
                   "items": items]
        case Op.pressRing:
            if r.u8() == 0 { out = ["type": "pressRing", "on": false]; break }
            let page = r.u32(), nx = r.f32(), ny = r.f32()
            out = ["type": "pressRing", "on": true, "page": NSNumber(value: page),
                   "nx": NSNumber(value: nx), "ny": NSNumber(value: ny)]
        case Op.canvas:
            let cvOn = r.u8() != 0
            out = ["type": "canvas", "on": cvOn, "margin": NSNumber(value: r.f32())]
        case Op.nack:
            let n = r.u16()
            var seqs = [NSNumber](); seqs.reserveCapacity(n)
            if r.need(n * 4) { for _ in 0..<n { seqs.append(NSNumber(value: r.u32raw())) } }
            out = ["type": "nack", "seqs": seqs]
        // 习题（`PROTOCOL.md §4.9`）
        default: return false
        }
        return true
    }

    /// 解码：平板→Mac 实时流（§4.3）
    private static func decodeStream(_ op: UInt8, _ r: inout BR, _ out: inout [String: Any]?) -> Bool {
        switch op {
        case Op.scroll:
            let page = r.u32(), frac = r.f32(), t = r.f64()
            out = ["type": "scroll", "page": NSNumber(value: page), "frac": NSNumber(value: frac), "t": NSNumber(value: t)]
        case Op.hover:
            let ph = r.u8()
            if ph == phaseEnd { out = ["type": "hover", "phase": "end"] }
            else {
                let page = r.u32(), nx = r.f32(), ny = r.f32()
                out = ["type": "hover", "page": NSNumber(value: page), "nx": NSNumber(value: nx), "ny": NSNumber(value: ny)]
            }
        case Op.ink:
            let ph = r.u8()
            if ph == phaseBegin {
                let page = r.u32(); let pen = r.pen(); let pts = r.pts(3)
                // flags 是 begin 末尾的**可选**字节（老客户端不发）：缺就是 line=0，读完 pts 即止。
                let flags = r.remaining >= 1 ? r.u8() : 0
                out = ["type": "ink", "phase": "begin", "page": NSNumber(value: page), "pen": pen, "pts": pts,
                       "line": (flags & 1) == 1]
            } else if ph == phaseMove {
                out = ["type": "ink", "phase": "move", "pts": r.pts(3)]
            } else { out = ["type": "ink", "phase": "end"] }
        case Op.erase:
            let ph = r.u8()
            if ph == phaseMove {
                let page = r.u32(); let pts = r.pts(2)
                out = ["type": "erase", "phase": "move", "page": NSNumber(value: page), "pts": pts]
            } else { out = ["type": "erase", "phase": "end"] }
        case Op.probe:
            let ph = r.u8()
            if ph == phaseBegin {
                let page = r.u32(); let pts = r.pts(2)
                out = ["type": "probe", "phase": "begin", "page": NSNumber(value: page), "pts": pts]
            } else if ph == phaseMove {
                out = ["type": "probe", "phase": "move", "pts": r.pts(2)]
            } else { out = ["type": "probe", "phase": "end"] }
        default: return false
        }
        return true
    }

    /// 解码：草稿纸（§4.4）
    private static func decodeScratch(_ op: UInt8, _ r: inout BR, _ out: inout [String: Any]?) -> Bool {
        switch op {
        case Op.scratchPads:
            let openRaw = r.u16(), n = r.u16()
            var list = [[String: Any]](); list.reserveCapacity(n)
            for _ in 0..<n {
                let id = r.str(), title = r.str()
                let page = r.u32(), nx = r.f32(), ny = r.f32()
                let bgR = r.u8(), bgG = r.u8(), bgB = r.u8(); let bgA = r.f32()
                let pat = patternName(r.u8())
                let showPage = r.u8() != 0   // 页面底图开关（v10）
                list.append(["id": id, "title": title, "page": NSNumber(value: page),
                             "nx": NSNumber(value: nx), "ny": NSNumber(value: ny),
                             "bg": cssColor(bgR, bgG, bgB, Float(bgA)), "pattern": pat,
                             "showPage": showPage])
            }
            out = ["type": "scratchpads",
                   "open": NSNumber(value: openRaw == scratchNoOpen ? -1 : openRaw), "list": list]
        case Op.scratchStrokes, Op.scratchStrokesAppend:
            let ackRel = r.u32()
            let n = r.u32()
            var list = [[String: Any]](); list.reserveCapacity(max(0, n))
            for _ in 0..<max(0, n) {
                let pen = r.pen(); let pts = r.pts(3)
                list.append(["pen": pen, "pts": pts])
            }
            out = ["type": op == Op.scratchStrokes ? "scratchStrokes" : "scratchStrokesAppend",
                   "ackRel": NSNumber(value: ackRel), "list": list]
        case Op.scratchOpen:
            let idx = r.u16()
            out = ["type": "scratchOpen", "index": NSNumber(value: idx == scratchNoOpen ? -1 : idx)]
        case Op.scratchAdd:
            out = ["type": "scratchAdd", "page": NSNumber(value: r.u32()),
                   "nx": NSNumber(value: r.f32()), "ny": NSNumber(value: r.f32())]
        case Op.noteNew:
            out = ["type": "noteNew", "page": NSNumber(value: r.u32()),
                   "nx": NSNumber(value: r.f32()), "ny": NSNumber(value: r.f32())]
        case Op.scratchPaper:
            let idx = r.u16()
            let pr = r.u8(), pg = r.u8(), pb = r.u8(); let pa = r.f32()
            out = ["type": "scratchPaper", "index": NSNumber(value: idx),
                   "bg": cssColor(pr, pg, pb, Float(pa)), "pattern": patternName(r.u8())]
        case Op.scratchMove:
            out = ["type": "scratchMove", "index": NSNumber(value: r.u16()),
                   "nx": NSNumber(value: r.f32()), "ny": NSNumber(value: r.f32())]
        case Op.scratchPageShow:
            out = ["type": "scratchPageShow", "index": NSNumber(value: r.u16()), "show": r.u8() != 0]
        case Op.scratchDelete:
            out = ["type": "scratchDelete", "index": NSNumber(value: r.u16())]
        case Op.scratchRename:
            out = ["type": "scratchRename", "index": NSNumber(value: r.u16()), "title": r.str()]
        default: return false
        }
        return true
    }

    /// 解码：画板笔记（§4.8）
    private static func decodeBoard(_ op: UInt8, _ r: inout BR, _ out: inout [String: Any]?) -> Bool {
        switch op {
        case Op.boards:
            let kind = r.u8(), current = r.str(), n = r.u16()
            var list = [[String: Any]](); list.reserveCapacity(n)
            for _ in 0..<n { let id = r.str(), title = r.str(); list.append(["id": id, "title": title]) }
            out = ["type": "boards", "kind": NSNumber(value: kind), "current": current, "list": list]
        case Op.boardOpen: out = ["type": "boardOpen", "id": r.str()]
        case Op.boardAdd:
            out = ["type": "boardAdd"]
            if r.remaining >= 1 {   // 可选尾部（v17）：mode · w · h · template · count
                let mode = r.u8(), w = r.f32(), h = r.f32(), t = r.u8(), n = r.u16()
                out = ["type": "boardAdd", "mode": NSNumber(value: mode), "w": NSNumber(value: w),
                       "h": NSNumber(value: h), "template": NSNumber(value: t), "count": NSNumber(value: n)]
            }
        case Op.boardPages:
            let w = r.f32(), h = r.f32(), n = r.u16()
            var list = [[String: Any]](); list.reserveCapacity(n)
            for _ in 0..<n { let id = r.str(); list.append(["id": id, "template": NSNumber(value: r.u8())]) }
            out = ["type": "boardPages", "w": NSNumber(value: w), "h": NSNumber(value: h), "list": list]
        case Op.boardPageAdd: out = ["type": "boardPageAdd", "count": NSNumber(value: r.u16())]
        case Op.boardPageTemplate:
            let i = r.u16(), t = r.u8()
            out = ["type": "boardPageTemplate", "index": NSNumber(value: i), "template": NSNumber(value: t)]
        case Op.boardViewport:
            let id = r.str(), x = r.f32(), y = r.f32(), z = r.f32()
            out = ["type": "boardViewport", "id": id, "x": NSNumber(value: x), "y": NSNumber(value: y),
                   "zoom": NSNumber(value: z)]
        case Op.boardScroll:
            let id = r.str(), page = r.u32(), frac = r.f32(), t = r.f64()
            out = ["type": "boardScroll", "id": id, "page": NSNumber(value: page), "frac": NSNumber(value: frac),
                   "t": NSNumber(value: t)]
        case Op.boardImages:
            let n = r.u16()
            var list = [[String: Any]](); list.reserveCapacity(n)
            for _ in 0..<n {
                let id = r.str(), sha = r.str()
                let x = r.f32(), y = r.f32(), w = r.f32(), h = r.f32()
                list.append(["id": id, "sha": sha, "x": NSNumber(value: x), "y": NSNumber(value: y),
                             "w": NSNumber(value: w), "h": NSNumber(value: h)])
            }
            out = ["type": "boardImages", "list": list]
        default: return false
        }
        return true
    }

    /// 解码：习题（§4.9）
    private static func decodeExercise(_ op: UInt8, _ r: inout BR, _ out: inout [String: Any]?) -> Bool {
        switch op {
        case Op.exGroups:
            let n = r.u16()
            var list = [[String: Any]](); list.reserveCapacity(n)
            for _ in 0..<n {
                let key = r.str(), title = r.str(), count = r.u16(), depth = r.u8()
                list.append(["key": key, "title": title, "count": NSNumber(value: count), "depth": NSNumber(value: depth)])
            }
            if n > 0, r.remaining >= 2 * n {   // 可选尾部 done（老 Mac 不发）
                for i in 0..<n { list[i]["done"] = NSNumber(value: r.u16()) }
            }
            out = ["type": "exGroups", "list": list]
        case Op.exOpen: out = ["type": "exOpen", "scope": r.str()]
        case Op.exDeck:
            let scope = r.str(), title = r.str(), filter = r.u8(), index = r.u16(), done = r.u16(), right = r.u16()
            let n = r.u16()
            var list = [[String: Any]](); list.reserveCapacity(n)
            for _ in 0..<n where r.ok {
                let id = r.str(), number = r.str(), page = r.u32(), kind = r.u8(), flags = r.u8()
                let chapter = r.str(), section = r.str(), stem = r.str()
                let m = r.u8()
                var opts = [[String: Any]](); opts.reserveCapacity(Int(m))
                for _ in 0..<m { let k = r.str(), t = r.str(); opts.append(["key": k, "text": t]) }
                let answer = r.str(), explanation = r.str()
                let shown = r.u8(), chosen = r.str(), correct = r.u8(), lastAt = r.f64()
                let tries = r.u16(), rights = r.u16(), marked = r.str(), markedCorrect = r.u8()
                list.append(["id": id, "number": number, "page": NSNumber(value: page), "kind": NSNumber(value: kind),
                             "flags": NSNumber(value: flags), "chapter": chapter, "section": section, "stem": stem,
                             "options": opts, "answer": answer, "explanation": explanation,
                             "shown": NSNumber(value: shown), "chosen": chosen, "correct": NSNumber(value: correct),
                             "lastAt": NSNumber(value: lastAt), "tries": NSNumber(value: tries),
                             "rights": NSNumber(value: rights), "marked": marked,
                             "markedCorrect": NSNumber(value: markedCorrect)])
            }
            let noFilter = r.remaining >= 1 ? r.u8() : 0   // 可选尾部：老 Mac 不发 = 有筛选
            out = ["type": "exDeck", "scope": scope, "title": title, "filter": NSNumber(value: filter),
                   "index": NSNumber(value: index), "done": NSNumber(value: done), "right": NSNumber(value: right),
                   "list": list, "noFilter": NSNumber(value: noFilter)]
        case Op.exIndex:
            let scope = r.str(), index = r.u16()
            out = ["type": "exIndex", "scope": scope, "index": NSNumber(value: index)]
        case Op.exAct:
            let scope = r.str(), act = r.u8(), id = r.str(), arg = r.str(), num = r.u32(), n = r.u16()
            var ids = [String](); ids.reserveCapacity(n)
            for _ in 0..<n where r.ok { ids.append(r.str()) }
            out = ["type": "exAct", "scope": scope, "act": NSNumber(value: act), "id": id, "arg": arg,
                   "num": NSNumber(value: num), "ids": ids]
        default: return false
        }
        return true
    }

    /// 解码：Markdown 笔记阅读与高亮标记（§4.10 / §4.11）
    private static func decodeReading(_ op: UInt8, _ r: inout BR, _ out: inout [String: Any]?) -> Bool {
        switch op {
        case Op.mdNote:
            let key = r.str(), title = r.str(), n = r.u16()
            var text = ""
            for _ in 0..<n where r.ok { text += r.str() }
            let m = r.u16()
            var imgs = [[String: Any]](); imgs.reserveCapacity(m)
            for _ in 0..<m where r.ok { imgs.append(["target": r.str(), "sha": r.str()]) }
            out = ["type": "mdNote", "key": key, "title": title, "text": text, "images": imgs]
        case Op.marks:
            let n = r.u16()
            var list = [[String: Any]](); list.reserveCapacity(n)
            for _ in 0..<n where r.ok {
                let id = r.str(), kind = r.u8(), page = r.u32()
                let cr = r.u8(), cg = r.u8(), cb = r.u8(), style = r.u8(), nr = r.u16()
                var rects = [[NSNumber]]()
                if r.need(nr * 16) {
                    rects.reserveCapacity(nr)
                    for _ in 0..<nr { rects.append([NSNumber(value: r.f32()), NSNumber(value: r.f32()),
                                                    NSNumber(value: r.f32()), NSNumber(value: r.f32())]) }
                }
                list.append(["id": id, "kind": NSNumber(value: kind), "page": NSNumber(value: page),
                             "r": NSNumber(value: cr), "g": NSNumber(value: cg), "b": NSNumber(value: cb),
                             "style": NSNumber(value: style), "rects": rects])
            }
            out = ["type": "marks", "list": list]

        default: return false
        }
        return true
    }
}
