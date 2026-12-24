import UIKit
import UniCore

/// Mac 下发的字典（`WireCodec` 解出来的）→ 共用的模型。只管翻译，不留状态。
enum PadWire {
    static func int(_ m: [String: Any], _ k: String) -> Int { (m[k] as? NSNumber)?.intValue ?? 0 }
    static func num(_ m: [String: Any], _ k: String) -> Double { (m[k] as? NSNumber)?.doubleValue ?? 0 }
    static func str(_ m: [String: Any], _ k: String) -> String { m[k] as? String ?? "" }
    static func id(_ m: [String: Any], _ k: String = "id") -> UUID? { UUID(uuidString: str(m, k)) }
    static func list(_ m: [String: Any], _ k: String = "list") -> [[String: Any]] { m[k] as? [[String: Any]] ?? [] }

    static func pen(_ d: [String: Any]) -> PenPreset {
        PenPreset(name: "", color: .parse(d["color"] as? String), width: (d["w"] as? NSNumber)?.doubleValue ?? 8, type: PenBrushType(rawValue: str(d, "t")) ?? .ballpoint)
    }

    /// 编号认不出来的项占着位置（线上按第几张说话），所以给个新编号而不是跳过。
    static func pad(_ d: [String: Any]) -> ScratchPad {
        var p = ScratchPad(anchorPage: int(d, "page"), anchorX: num(d, "nx"), anchorY: num(d, "ny"))
        p.id = id(d) ?? p.id
        p.title = str(d, "title")
        p.bg = .parse(d["bg"] as? String)
        p.pattern = ScratchPattern(rawValue: str(d, "pattern")) ?? .dots
        p.showPage = InkWire.flag(d, "showPage")
        return p
    }

    static func boardImage(_ d: [String: Any]) -> BoardImage? {
        id(d).map { BoardImage(id: $0, image: str(d, "sha"), rect: CGRect(x: num(d, "x"), y: num(d, "y"), width: num(d, "w"), height: num(d, "h"))) }
    }

    static func boardPages(_ m: [String: Any]) -> [BoardPage] {
        let w = num(m, "w"), h = num(m, "h")
        return list(m).enumerated().map { i, d in
            BoardPage(id: id(d) ?? UUID(), sortKey: Double(i), width: w, height: h, template: BoardTemplate(code: int(d, "template")))
        }
    }

    /// 摊平的目录（带层级）→ 树。坏书签（没有页）点了不动。
    static func toc(_ rows: [[String: Any]]) -> [TOCEntry] {
        func build(_ i: inout Int, _ depth: Int) -> [TOCEntry] {
            var out: [TOCEntry] = []
            while i < rows.count, int(rows[i], "depth") >= depth {
                let d = rows[i], page = int(d, "page"), here = int(d, "depth")
                i += 1
                out.append(TOCEntry(label: str(d, "label"), pageIndex: page >= 0 ? page : nil, frac: num(d, "frac"), children: build(&i, here + 1)))
            }
            return out
        }
        var i = 0
        return build(&i, 0)
    }

    static func bookmark(_ d: [String: Any]) -> Bookmark? { id(d).map { Bookmark(id: $0, page: int(d, "page"), frac: num(d, "frac"), title: str(d, "title")) } }

    /// 批注（`notes`）与标记（`marks`：高亮 + 选区批注的逐行框）合起来才是完整的一条批注。
    static func annotations(notes: [[String: Any]], marks: [[String: Any]]) -> (notes: [TextNote], highlights: [Highlight], types: [NoteType]) {
        func rects(_ d: [String: Any]) -> [CGRect] {
            (d["rects"] as? [[NSNumber]] ?? []).filter { $0.count == 4 }.map { CGRect(x: $0[0].doubleValue, y: $0[1].doubleValue, width: $0[2].doubleValue, height: $0[3].doubleValue) }
        }
        func color(_ d: [String: Any]) -> InkColor { InkColor(r: num(d, "r"), g: num(d, "g"), b: num(d, "b"), a: 1) }
        func style(_ d: [String: Any]) -> HighlightStyle { [.fill, .underline, .box, .strike][min(int(d, "style"), 3)] }
        var highlights: [Highlight] = [], spans: [UUID: [String: Any]] = [:]
        for d in marks {
            guard let i = id(d) else { continue }
            if int(d, "kind") == 1 { spans[i] = d; continue }
            let r = rects(d)
            highlights.append(Highlight(id: i, page: int(d, "page"), anchor: r.reduce(.null) { $0.union($1) }, quote: "", rects: r, color: color(d), style: style(d)))
        }
        var types: [UUID: NoteType] = [:]
        let out = notes.compactMap { d -> TextNote? in
            guard let i = id(d) else { return nil }
            let type = id(d, "typeId"), span = spans[i]
            if let type, types[type] == nil {
                let c = color(d)
                let key = NoteType.palette.first { $0.r == c.r && $0.g == c.g && $0.b == c.b }?.key ?? "gray"
                types[type] = NoteType(id: type, name: "", colorKey: key, iconName: str(d, "icon"))
            }
            let pin = (d["pin"] as? [NSNumber]).flatMap { $0.count == 2 ? CGPoint(x: $0[0].doubleValue, y: $0[1].doubleValue) : nil }
            return TextNote(id: i, page: int(d, "page"), anchor: CGRect(x: num(d, "nx"), y: num(d, "ny"), width: num(d, "aw"), height: num(d, "ah")),
                            quote: "", text: str(d, "text"), rects: span.map(rects) ?? [], color: span.map(color), style: span.map(style) ?? .fill,
                            typeId: type, display: .fromWire(UInt8(clamping: int(d, "display"))), pin: pin)
        }
        return (out, highlights, Array(types.values))
    }
}
