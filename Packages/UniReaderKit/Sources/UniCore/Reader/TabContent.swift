import Foundation
import UniStore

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

    // MARK: - 键（清理方案 65.1：原来侧栏选中键、标签存档键、导航各写一份）

    /// 侧栏 / 标签栏的选中键：PDF 是裸的库文档 id，其余带前缀（侧栏同一张表里列几类，得能区分）。
    public var rowID: String {
        switch self {
        case .pdf(let id): return id
        case .markdown(let ref): return Self.markdownPrefix + ref.key
        case .board(let id): return BoardNote.rowPrefix + id.uuidString
        case .exercises(let scope): return scope.rowID
        case .schedule: return ScheduleFocus.rowID
        case .web(let id): return LibWebDoc.rowPrefix + id
        case .image(let ref): return Self.imagePrefix + ref.key
        }
    }

    /// 从选中键认回来。带前缀却认不出（坏 UUID、空 id）→ nil；不带任何已知前缀的非空串 = PDF 的库文档 id。
    public init?(rowID: String) {
        if let c = Self.prefixed(rowID) { self = c; return }
        guard !rowID.isEmpty, !Self.hasKnownPrefix(rowID) else { return nil }
        self = .pdf(documentID: rowID)
    }

    /// 存进标签组记录（`UserDefaults`，`TabsModel.persist`）的键：与选中键相同，只是 PDF 也带前缀 `pdf:`，
    /// 存档里每一项都认得出是哪一类。🔴 存下来的格式，改了旧存档就认不出。
    public var storageKey: String {
        if case .pdf(let id) = self { return Self.pdfPrefix + id }
        return rowID
    }

    /// 从存档键认回来；认不出（含不带前缀的裸 id）→ nil。
    public init?(storageKey key: String) {
        if key.hasPrefix(Self.pdfPrefix) {
            let id = String(key.dropFirst(Self.pdfPrefix.count))
            guard !id.isEmpty else { return nil }
            self = .pdf(documentID: id)
        } else if let c = Self.prefixed(key) {
            self = c
        } else {
            return nil
        }
    }

    static let pdfPrefix = "pdf:"
    static let markdownPrefix = "md:"
    static let imagePrefix = "img:"

    private static func hasKnownPrefix(_ key: String) -> Bool {
        key == ScheduleFocus.rowID || [pdfPrefix, markdownPrefix, imagePrefix, BoardNote.rowPrefix,
                                       ExerciseScope.rowPrefix, LibWebDoc.rowPrefix].contains { key.hasPrefix($0) }
    }

    /// 带前缀的几类（PDF 以外）。
    private static func prefixed(_ key: String) -> TabContent? {
        if key == ScheduleFocus.rowID { return .schedule }
        if key.hasPrefix(ExerciseScope.rowPrefix) { return ExerciseScope(rowID: key).map { .exercises($0) } }
        if key.hasPrefix(LibWebDoc.rowPrefix) {
            let id = String(key.dropFirst(LibWebDoc.rowPrefix.count))
            return id.isEmpty ? nil : .web(id)
        }
        if key.hasPrefix(BoardNote.rowPrefix) {
            return UUID(uuidString: String(key.dropFirst(BoardNote.rowPrefix.count))).map { .board($0) }
        }
        if key.hasPrefix(markdownPrefix) { return NoteRef(key: String(key.dropFirst(markdownPrefix.count))).map { .markdown($0) } }
        if key.hasPrefix(imagePrefix) { return NoteRef(key: String(key.dropFirst(imagePrefix.count))).map { .image($0) } }
        return nil
    }
}
