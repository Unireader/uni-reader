import Foundation

/// 一个标签在显示什么。清理方案 T1 的第一步（P0-11 先用它统一 MCP 的 `get_state` / `get_current_view` 与 Agent 上下文）：
/// 原来「标签在显示什么」各处自己去比 `DocTabModel` 那 7 个互斥的属性，schema 的枚举也是手写的，三处走了样。
/// 现在由 `DocTabModel.content` 算出这一个值，各处都按它分支；MCP 的 `content_type` 就是 `Kind.rawValue`、schema 的枚举取 `Kind.allCases`。
public enum TabContent: Equatable {
    case pdf(documentID: String)
    case markdown(NoteRef)
    case board(UUID)
    case exercises(ExerciseScope)
    case schedule
    case web(String)
    case image(NoteRef)

    /// 种类。🔴 `rawValue` 是对 Agent 的契约（MCP `content_type`），只加不改。
    public enum Kind: String, CaseIterable {
        case empty, pdf, markdown, board, exercises, schedule, web, image
    }

    public var kind: Kind {
        switch self {
        case .pdf: return .pdf
        case .markdown: return .markdown
        case .board: return .board
        case .exercises: return .exercises
        case .schedule: return .schedule
        case .web: return .web
        case .image: return .image
        }
    }

    /// 空标签（nil）算 `.empty`。
    public static func kind(of content: TabContent?) -> Kind { content?.kind ?? .empty }
}
