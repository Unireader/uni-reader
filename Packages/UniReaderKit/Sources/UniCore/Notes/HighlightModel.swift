import CoreGraphics
import Foundation
import UniStore

/// 一条文字高亮（荧光笔）。2026-12-06 从 App 挪进 UniCore（清理方案 P0-42：撤销栈 `InkPatch` 要认得它）。
///与文字注解(kind=0)区分：高亮无正文、无图钉，只是给选中文字铺一层颜色。
///  · `anchor` = 选区行框归一化包围盒（0~1，页局部，左上原点）。
///  · `rects`  = 逐行归一化框（页局部），铺色用。
///  · `quote`  = 被高亮的原文（Inspector 列表展示 + 复制）。
///  · `color`  = 荧光色（存基色 a=1，渲染时统一降透明）。
///  · `style`  = 铺色 / 画线 / 画框（`HighlightStyle`，定义在 `TextNoteModel.swift`；payload 键 `style`，缺省 fill）。
/// 落 `note` 表 kind=3（挂逻辑文档，全版本共用；payload=JSON 跨平台可读）。
/// 🔴 payload 键集是三端契约：安卓模式1 `LibraryStore.textFills` 直接读它（目前只认 `quote/rects/color`，
/// `style` 它还不认——画线/画框在安卓上暂按铺色画，见 `TODO.md` 已知欠账）。
public struct Highlight: Identifiable, Equatable {
    public var id: UUID = UUID()
    public var page: Int
    public var anchor: CGRect
    public var quote: String
    public var rects: [CGRect]
    public var color: InkColor
    public var style: HighlightStyle = .fill
    public var createdAt: Date = .now
    public var updatedAt: Date = .now

    public init(id: UUID = UUID(), page: Int, anchor: CGRect, quote: String, rects: [CGRect], color: InkColor,
                style: HighlightStyle = .fill, createdAt: Date = .now, updatedAt: Date = .now) {
        self.id = id
        self.page = page
        self.anchor = anchor
        self.quote = quote
        self.rects = rects
        self.color = color
        self.style = style
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

extension String {
    /// 把多行引文折成一行，给 Inspector 那种**紧凑列表**用（高亮条目 / 文字笔记条目共用）。
    ///
    /// 为什么要它：跨行选区的 `quote` 是按行 `\n` 拼出来的（见 `ReaderSurface+Selection`），
    /// 直接塞进 `Text(...).lineLimit(2)` 会在**原文的换行处**断行——一条五行的引文只看得见
    /// 头两行的头两截，读起来莫名其妙（用户 2026-09-03 报）。抹平后交给 SwiftUI 按列宽自己折行，
    /// `lineLimit` 才是「显示两行」的意思。
    ///
    /// 接缝处补不补空格看两边字符：CJK 之间直接接上（原文本来就是连排的，补空格反而多一个洞），
    /// 有一侧是西文就补一个（否则 "the" + "quick" 粘成 "thequick"）。行首尾的空白一律先剪掉。
    public var flattenedQuote: String {
        let lines = split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard var out = lines.first else { return "" }
        for line in lines.dropFirst() {
            if let a = out.last, let b = line.first, a.isCJKLike, b.isCJKLike {
                out += line
            } else {
                out += " " + line
            }
        }
        return out
    }
}

extension Character {
    /// 是否 CJK/全宽字符（0x2E80 起为 CJK 部首/假名/汉字/全宽标点区）。
    /// 这条界与 `OCRTextSelect.charWeights` 是同一条，改一处记得看另一处。
    public var isCJKLike: Bool { (unicodeScalars.first?.value ?? 0) >= 0x2E80 }
}

extension Highlight {
    /// 高亮的笔记类型（对齐 `LibNote.kind`：0 text / 1 chat / 2 ink / 3 highlight）。
    public static let noteKind = NoteKind.highlight

    /// 预设荧光色（存基色，渲染统一 `fillOpacity`）。第一项为默认色。
    public static let palette: [(name: String, color: InkColor)] = [
        ("Yellow", InkColor(r: 255, g: 214, b: 40, a: 1)),
        ("Green",  InkColor(r: 150, g: 220, b: 120, a: 1)),
        ("Blue",   InkColor(r: 120, g: 190, b: 255, a: 1)),
        ("Pink",   InkColor(r: 255, g: 150, b: 190, a: 1)),
    ]
    public static let defaultColor = palette[0].color
    /// 铺色透明度（荧光笔观感，压在文字上仍可读）。
    public static let fillOpacity: Double = 0.38
    /// 画线 / 画框的描边透明度：线要压得住正文，不再像铺色那样降到四成。
    public static let strokeOpacity: Double = 0.9
}

// MARK: - 持久化（note 表，kind=3）

/// 落库到 `note.payload` 的 JSON 形态（页/锚点走 note 列，这里只存其余字段）。
private struct HighlightPayload: Codable {
    var quote: String
    var rects: [[Double]]
    var color: InkColor
    var style: String?      // JSON 键 style（fill/underline/box）；旧 payload 无此键 → fill，零迁移
}

extension Highlight {
    public func toNote(documentId: String) -> LibNote? {
        let payload = HighlightPayload(quote: quote,
                                       rects: rects.map { [$0.minX, $0.minY, $0.width, $0.height] },
                                       color: color,
                                       style: style.rawValue)
        guard let data = try? JSONEncoder().encode(payload) else { return nil }
        return LibNote(id: id.uuidString, documentId: documentId, kind: Self.noteKind,
                       page: page, anchor: anchor, payload: data,
                       createdAt: createdAt, updatedAt: updatedAt)
    }

    public init?(note: LibNote) {
        guard note.kind == Highlight.noteKind,
              let uuid = UUID(uuidString: note.id),
              let p = try? JSONDecoder().decode(HighlightPayload.self, from: note.payload)
        else { return nil }
        let rects: [CGRect] = p.rects.map { (a: [Double]) -> CGRect in
            let x: Double = a.count > 0 ? a[0] : 0
            let y: Double = a.count > 1 ? a[1] : 0
            let w: Double = a.count > 2 ? a[2] : 0
            let h: Double = a.count > 3 ? a[3] : 0
            return CGRect(x: x, y: y, width: w, height: h)
        }
        self.init(id: uuid, page: note.page, anchor: note.anchor, quote: p.quote,
                  rects: rects, color: p.color,
                  style: p.style.flatMap { HighlightStyle(rawValue: $0) } ?? .fill,
                  createdAt: note.createdAt, updatedAt: note.updatedAt)
    }
}
