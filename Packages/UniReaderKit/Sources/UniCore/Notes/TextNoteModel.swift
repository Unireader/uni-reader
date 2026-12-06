import CoreGraphics
import Foundation
import UniStore

/// 一条文字注解（便签）。锚定到某页的一段选区：
///  · `anchor` = 选区行框的归一化包围盒（0~1，页局部，左上原点）——与手写笔迹同约定，渲染高亮/图钉直接用。
///  · `rects`  = 逐行归一化框（页局部），用于在页面上精确高亮被注解的文字（feat 2）。
///  · `quote`  = 被选中的原文（可能跨页；注解锚到选区起始页，原文完整保留）。
///  · `text`   = 用户写的批注内容。
/// 落 `note` 表 kind=0（挂逻辑文档，全版本共用；payload=JSON 跨平台可读）。
/// 一条笔记的来源。目前只有一种：从 AI 面板里选中一段回答回填过来的。
///
/// 有了它，笔记能**点回原对话**，也能筛出「哪些笔记是 AI 来的」。
/// 旧 payload 没有这个键 → nil，**零迁移**（与 `type_id` 完全同一个先例）。
public struct NoteSource: Equatable {
    public static let aiKind = "ai"
    /// 外部 Agent 经 MCP 写进来的（`MCP-PLAN.md §9.2`）：`provider` = 客户端名（如 claude-code），`url` 空串。
    public static let agentKind = "agent"

    public var kind: String            // "ai"（AI 面板回填）/ "agent"（MCP 写入）
    public var provider: String        // AIProvider.id / MCP 客户端名
    public var url: String             // 那次对话的唯一链接；agent 来源为空串
    public var threadId: UUID?         // 对应的 AIThread（note kind=1）；解绑过就可能为 nil
    public var at: Date

    public var isAI: Bool { kind == Self.aiKind }
    public var isAgent: Bool { kind == Self.agentKind }

    public init(kind: String, provider: String, url: String, threadId: UUID? = nil, at: Date) {
        self.kind = kind
        self.provider = provider
        self.url = url
        self.threadId = threadId
        self.at = at
    }
}

/// 一条文字笔记在页面上**怎么展开正文**（每条笔记自己的属性，三端同款语义）。
///
/// 线上是 u8（`notes`/`textNote`，见 `PROTOCOL.md`）、payload 里是同名小写串；
/// 旧 payload 无 `display` 键 → `.tap`，**零迁移**（与 `type_id`/`source` 同一个先例）。
/// 🔴 只许尾部追加新态：安卓/网页按数值解码，中间插一个会把老数据整体错位。
public enum NoteDisplay: String, Codable, CaseIterable {
    case tap        // 点图钉展开/收起气泡（默认；气泡右上角铅笔进编辑器）
    case hover      // 指针（Mac）/ 笔（平板）悬停在图钉上才展开；手指没有悬停 → 当 tap 用
    case always     // 始终展开

    public var wire: UInt8 {
        switch self {
        case .tap: return 0
        case .hover: return 1
        case .always: return 2
        }
    }

    /// 线上 u8 → 模式；未知值（跨端版本错位/手改坏）一律回落 `.tap`（与解析不出 payload 同口径）。
    public static func fromWire(_ v: UInt8) -> NoteDisplay {
        switch v {
        case 1: return .hover
        case 2: return .always
        default: return .tap
        }
    }
}

public struct TextNote: Identifiable, Equatable {
    public var id: UUID = UUID()
    public var page: Int
    public var anchor: CGRect          // 归一化包围盒 0~1（页局部，左上原点）
    public var quote: String           // 选中的原文
    public var text: String            // 用户批注
    public var rects: [CGRect]         // 选区逐行归一化框（页局部）——渲染精确高亮用
    public var color: InkColor?        // 显式铺色（`Highlight.palette` 那几色）；nil = 按类型色 / 通用暖黄（2026-09-16 起启用，图钉仍按类型色）
    public var style: HighlightStyle = .fill   // 选区上怎么画（铺色/画线/画框）；点注解无行框，此字段无意义
    public var typeId: UUID? = nil     // 笔记类型（工作区 NoteType.id）；nil/未知 = 通用
    public var source: NoteSource? = nil   // 来源（AI 回填）；nil = 用户自己写的
    public var display: NoteDisplay = .tap // 页面上怎么展开正文（每条自己的属性）
    public var card: NoteCard? = nil       // 气泡卡片手动摆过的位置 / 大小；nil = 自动规则
    /// 图钉手动拖到的位置（页内归一化的图钉**中心**，2026-11-10，`REQUIREMENTS.md §1.2`）；nil = 自动规则
    /// （选区批注落在选区末端右侧）。只对选区批注有意义：点批注的图钉就是锚点，拖它改的是 `anchor`。
    /// `anchor` / `rects` 的含义不变（选区在哪、铺色铺在哪），所以不认这个键的旧版本只是把图钉画回自动位置。
    public var pin: CGPoint? = nil
    public var createdAt: Date = .now
    public var updatedAt: Date = .now

    public init(
        id: UUID = UUID(),
        page: Int,
        anchor: CGRect,
        quote: String,
        text: String,
        rects: [CGRect],
        color: InkColor? = nil,
        style: HighlightStyle = .fill,
        typeId: UUID? = nil,
        source: NoteSource? = nil,
        display: NoteDisplay = .tap,
        card: NoteCard? = nil,
        pin: CGPoint? = nil,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.page = page
        self.anchor = anchor
        self.quote = quote
        self.text = text
        self.rects = rects
        self.color = color
        self.style = style
        self.typeId = typeId
        self.source = source
        self.display = display
        self.card = card
        self.pin = pin
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

// MARK: - 持久化（note 表，kind=0）

/// 落库到 `note.payload` 的 JSON 形态（页/锚点走 note 列，这里只存其余字段）。
/// rects 用显式 `[x, y, w, h]` 数组，保证 Windows/Android 端易读。
private struct TextNotePayload: Codable {
    public var quote: String
    public var text: String
    public var rects: [[Double]]
    public var color: InkColor?
    public var style: String?      // JSON 键 style（fill/underline/box）；旧 payload 无此键 → fill，零迁移
    public var typeId: String?     // JSON 键 type_id；旧 payload 无此键 → nil（通用），零迁移
    public var source: Src?        // JSON 键 source；旧 payload 无此键 → nil，同样零迁移
    public var display: String?    // JSON 键 display（tap/hover/always）；旧 payload 无此键 → tap，零迁移
    public var card: NoteCard?     // JSON 键 card（{dx, dy, w?, h?}）；旧 payload 无此键 → nil，零迁移
    public var pin: [Double]?      // JSON 键 pin（[x, y]，页内归一化的图钉中心）；旧 payload 无此键 → nil（自动位置），零迁移

    public struct Src: Codable {
        public var kind: String
        public var provider: String
        public var url: String
        public var threadId: String?
        public var at: String      // ISO-8601，跨平台可读（同 AIThread 的 contexts）

        enum CodingKeys: String, CodingKey {
            case kind, provider, url, at
            case threadId = "thread_id"
        }
    }

    enum CodingKeys: String, CodingKey {
        case quote, text, rects, color, style, source, display, card, pin
        case typeId = "type_id"
    }
}

extension TextNote {
    /// 文字注解的笔记类型（对齐 `LibNote.kind`：0 text / 1 chat / 2 ink）。
    public static let noteKind = NoteKind.text

    /// 序列化为一条 text 笔记（挂逻辑文档，全版本共用）。
    public func toNote(documentId: String) -> LibNote? {
        let payload = TextNotePayload(quote: quote, text: text,
                                      rects: rects.map { [$0.minX, $0.minY, $0.width, $0.height] },
                                      color: color, style: style.rawValue, typeId: typeId?.uuidString,
                                      source: source.map {
                                          TextNotePayload.Src(kind: $0.kind, provider: $0.provider,
                                                              url: $0.url,
                                                              threadId: $0.threadId?.uuidString,
                                                              at: ISO.string($0.at))
                                      },
                                      display: display.rawValue, card: card,
                                      pin: pin.map { [Double($0.x), Double($0.y)] })
        guard let data = try? JSONEncoder().encode(payload) else { return nil }
        return LibNote(id: id.uuidString, documentId: documentId, kind: Self.noteKind,
                       page: page, anchor: anchor, payload: data,
                       createdAt: createdAt, updatedAt: updatedAt)
    }

    /// 从一条 text 笔记复原（id/page/anchor 取 note 列，其余取 payload）。类型不符或损坏返回 nil。
    public init?(note: LibNote) {
        guard note.kind == TextNote.noteKind,
              let uuid = UUID(uuidString: note.id),
              let p = try? JSONDecoder().decode(TextNotePayload.self, from: note.payload)
        else { return nil }
        let rects: [CGRect] = p.rects.map { (a: [Double]) -> CGRect in
            let x: Double = a.count > 0 ? a[0] : 0
            let y: Double = a.count > 1 ? a[1] : 0
            let w: Double = a.count > 2 ? a[2] : 0
            let h: Double = a.count > 3 ? a[3] : 0
            return CGRect(x: x, y: y, width: w, height: h)
        }
        let src = p.source.map {
            NoteSource(kind: $0.kind, provider: $0.provider, url: $0.url,
                       threadId: $0.threadId.flatMap { UUID(uuidString: $0) },
                       at: ISO.date($0.at) ?? note.createdAt)
        }
        self.init(id: uuid, page: note.page, anchor: note.anchor, quote: p.quote, text: p.text,
                  rects: rects, color: p.color,
                  style: p.style.flatMap { HighlightStyle(rawValue: $0) } ?? .fill,
                  typeId: p.typeId.flatMap { UUID(uuidString: $0) },
                  source: src, display: p.display.flatMap { NoteDisplay(rawValue: $0) } ?? .tap, card: p.card,
                  pin: p.pin.flatMap { $0.count == 2 ? CGPoint(x: $0[0], y: $0[1]) : nil },
                  createdAt: note.createdAt, updatedAt: note.updatedAt)
    }
}
