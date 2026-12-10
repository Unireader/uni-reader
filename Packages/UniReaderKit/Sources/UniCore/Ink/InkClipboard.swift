import CoreGraphics
import Foundation
import UniStore

/// 笔迹剪贴板：框选选中的**页内笔迹 + 文字注解** ⇄ 系统剪贴板。这里只管内容的编码 / 解码与坐标换算，
/// 读写系统剪贴板（`NSPasteboard`）在 App 的 `InkClipboard+Pasteboard.swift`。
///
/// 走系统剪贴板而不是 App 内部的一个变量，图的正是它自带的三件事：跨窗口、跨文档、
/// 跨工作区都通；⌘X/⌘C/⌘V 就是系统那三个键；用户拷了别的东西进来我们自然就失效。
///
/// **条目编码直接复用落库那套 payload**（`InkStroke.toNote` / `init?(note:)`）——模型加字段时
/// 剪贴板自动跟着走，不必两处维护；跨版本粘贴也照 `note.payload` 的既有兜底规则解码。
///
/// **两个坐标空间**：页内笔迹是页内归一化（x 相对页宽、y 相对页高），草稿纸笔迹是画布点（可负无界）。
/// 剪贴板记下自己是哪一种（`space`）+ 源页的纵横比（`aspect`），粘贴方按需换算（`scaled`），
/// 于是纸 ↔ 页可以互相粘。
public enum InkClipboard {

    /// 剪贴板内容所处的坐标空间。
    public enum Space: String, Codable { case page, canvas }

    /// 自有剪贴板类型的名字。别的 app 认不得它，粘不进去也粘不坏（另附一份纯文本兜底，见 `plainText`）。
    public static let typeIdentifier = "tech.xvanturing.unireader.ink"

    /// 从剪贴板读回的内容。
    public typealias Clip = (strokes: [InkStroke], notes: [TextNote], space: Space, aspect: Double)

    /// 一条被复制的条目（`kind` 与 `LibNote.kind` 同义：0 文字注解 / 2 页内笔迹）。
    public struct Row: Codable {
        public var kind: Int
        public var page: Int
        public var x: Double, y: Double, w: Double, h: Double
        public var payload: Data
    }

    public struct Payload: Codable {
        public var v = 1
        /// 坐标空间（"page" / "canvas"）。**旧 payload 没有这个键 → page**：手写 `init(from:)`
        /// 而不是靠默认值——合成的解码器遇到缺键会直接抛，那样一份旧内容留在剪贴板里就永远粘不出来
        /// （静默：`read()` 返回 nil，⌘V 一点反应没有）。同 note payload 「新键一律兜底」的既有惯例。
        public var space: String = Space.page.rawValue
        /// 源页的纵横比（页高/页宽）。只有 `space == .page` 时有意义，跨空间粘贴按它折算 y。
        public var aspect: Double = 0
        public var rows: [Row]

        public init(space: Space, aspect: Double, rows: [Row]) {
            self.space = space.rawValue; self.aspect = aspect; self.rows = rows
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            v = try c.decodeIfPresent(Int.self, forKey: .v) ?? 1
            space = try c.decodeIfPresent(String.self, forKey: .space) ?? Space.page.rawValue
            aspect = try c.decodeIfPresent(Double.self, forKey: .aspect) ?? 0
            rows = try c.decode([Row].self, forKey: .rows)
        }
    }

    /// 编码成剪贴板内容；什么都没选（或编不出来）时为 nil。
    /// `space`/`aspect` 由调用方按自己所在的空间填（阅读区 = page + 该页纵横比；草稿纸 = canvas）。
    public static func encode(strokes: [InkStroke], notes: [TextNote] = [], space: Space = .page, aspect: Double = 0) -> Data? {
        var rows: [Row] = []
        // `padId` 一律抹掉再序列化：剪贴板里只有「一团笔迹」，落到纸上还是页上由粘贴方决定
        // （留着它会让草稿纸笔迹以 kind=4 进剪贴板，粘到页里就成了看不见的孤儿）。
        for st in strokes {
            var t = st; t.padId = nil
            if let n = t.toNote(documentId: "clip") { rows.append(row(n)) }
        }
        for tn in notes { if let n = tn.toNote(documentId: "clip") { rows.append(row(n)) } }
        guard !rows.isEmpty else { return nil }
        return try? JSONEncoder().encode(Payload(space: space, aspect: aspect, rows: rows))
    }

    /// 纯文本兜底：选中集里注解的正文，粘到别的 app 里至少还有内容（笔迹没有文本形态）。没有正文时为空串。
    public static func plainText(notes: [TextNote]) -> String {
        notes.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// 解码剪贴板内容。**每条都换新 id**——粘贴出来的是新条目，与源共用 id 的话
    /// 同一篇文档里粘一次就把源覆盖掉了（`persistInk` 按 id 对账）。
    public static func decode(_ data: Data) -> Clip? {
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data) else { return nil }
        var strokes: [InkStroke] = []
        var notes: [TextNote] = []
        for r in payload.rows {
            let note = LibNote(id: UUID().uuidString, documentId: "", kind: r.kind, page: r.page,
                               anchor: CGRect(x: r.x, y: r.y, width: r.w, height: r.h),
                               payload: r.payload, createdAt: .now, updatedAt: .now)
            switch r.kind {
            case InkStroke.noteKind:
                if var st = InkStroke(note: note) { st.padId = nil; strokes.append(st) }
            case TextNote.noteKind:
                if let tn = TextNote(note: note) { notes.append(tn) }
            default:
                break
            }
        }
        guard !strokes.isEmpty || !notes.isEmpty else { return nil }
        return (strokes, notes, Space(rawValue: payload.space) ?? .page, payload.aspect)
    }

    /// 页内归一化 ⇄ 画布点。基准是**三端契约** `ScratchPad.pageRefWidth`：**1 个页宽 = 800 画布点**
    /// （草稿纸上垫着的那一页就是按它铺的，见 `ScratchPad.pageRect`），于是从纸上抄一段公式粘到页边，
    /// 大小与在纸上看到的一致。y 另乘页的纵横比——归一化 y 相对的是页高，不是页宽。
    ///
    /// **线宽不换算**：页内笔迹的 `width` 本来就是「显示点」这个绝对量、与页面大小无关，
    /// 画布点也是绝对量，两边同一个数就是同一个粗细（同橡皮 `eraserRefWidth` 那条换算的口径）。
    public static func scaled(_ strokes: [InkStroke], toCanvas: Bool, aspect: Double) -> [InkStroke] {
        let a = aspect > 0 ? aspect : PageAspect.fallback   // 拿不到页面尺寸时按 A4 兜底（同 pageRect）
        let w = ScratchPad.pageRefWidth
        let sx = toCanvas ? w : 1 / w
        let sy = toCanvas ? w * a : 1 / (w * a)
        return strokes.map { st in
            var t = st
            t.points = st.points.map { InkPoint($0.dx * sx, $0.dy * sy, $0.dz) }
            return t
        }
    }

    private static func row(_ n: LibNote) -> Row {
        Row(kind: n.kind, page: n.page,
            x: n.anchor.minX, y: n.anchor.minY, w: n.anchor.width, h: n.anchor.height,
            payload: n.payload)
    }
}
