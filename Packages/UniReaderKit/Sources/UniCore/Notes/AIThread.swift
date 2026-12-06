import CoreGraphics
import Foundation
import UniStore

/// 一条「AI 会话绑定」（note 表 **kind=1**）：旧版网页 AI 面板把平台上的一次网页对话钉到文档某页的记录
/// （只存链接、标题，不存对话正文）。网页 AI 2026-12-06 整块删掉了（清理方案第 57 项，决策 1），
/// 不再有新的写入；库里已有的照旧保留、跟着同步，MCP `list_annotations` 的 `ai_thread` 还读得出来，回收站照常归档。
/// 所以这里只有**读**：从 note 行复原。
public struct AIThread: Identifiable, Equatable {
    /// 会话可用性：当年打开时落地链接已不像一个会话（被重定向回首页 / 登录页）就标 `suspect`。
    public enum State: Int {
        case ok = 0
        case suspect = 1
    }

    public let id: UUID
    public let page: Int
    /// 归一化 0~1（页局部，左上原点）；`.zero` = 没指向具体区域。
    public let anchor: CGRect
    /// 平台 id（如 `deepseek`）。
    public let provider: String
    /// 会话链接（绑定的核心）。
    public let url: String
    public let title: String
    public let state: State
    public let createdAt: Date

    public static let noteKind = NoteKind.aiThread

    /// 从一条 kind=1 的笔记复原（id / page / anchor 取 note 列，其余取 payload）。类型不符或损坏 → nil。
    /// payload 里另有 `contexts`（往对话里发过的截图 / 引文）与 `last_opened_at`，没人再用，解码时略过。
    public init?(note: LibNote) {
        guard note.kind == Self.noteKind, let uuid = UUID(uuidString: note.id),
              let p = try? JSONDecoder().decode(Payload.self, from: note.payload) else { return nil }
        id = uuid
        page = note.page
        anchor = note.anchor
        provider = p.provider
        url = p.url
        title = p.title
        state = State(rawValue: p.state) ?? .ok
        createdAt = note.createdAt
    }

    /// `note.payload` 的 JSON（旧版写下的形态，只取用得着的几项）。
    private struct Payload: Decodable {
        var provider: String
        var url: String
        var title: String
        var state: Int
    }
}
