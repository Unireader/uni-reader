import Foundation

/// `note.kind` 的各个值。🔴 跨端契约：安卓按同样的数读写，离线副本 / 服务器同步原样搬；只许加新值，已有的改不得。
/// 原来散在各模型（`TextNote.noteKind` …）、`LibraryStore.imageNoteKind` 与 `TrashStore` / `StatsStore` 的字面量里，
/// 清理方案 §2.3 第 11 条收到这里，各模型的 `noteKind` 都指向这里（测试 `NoteKindTests` 钉住这些数）。
public enum NoteKind {
    /// 文字批注（`TextNote`）。
    public static let text = 0
    /// AI 会话绑定（`AIThread`）。
    public static let aiThread = 1
    /// 页内笔迹（`InkStroke`）。
    public static let ink = 2
    /// 文字高亮（`Highlight`）。
    public static let highlight = 3
    /// 草稿纸上的笔迹（payload 带 `padId`）。
    public static let scratchInk = 4
    /// 书签。
    public static let bookmark = 5
    /// 图片笔记（payload 的 `image` 键指向 `image` 表；引用计数的 SQL 按它数）。
    public static let image = 6
    /// 自建目录项（`CustomTOC`）。
    public static let tocEntry = 7
    /// 回顾点（`ReviewMark`）。
    public static let reviewMark = 8
}

/// `board_item.kind` 的各个值（画板笔记上的东西；同上，跨端契约）。
public enum BoardItemKind {
    /// 一笔笔迹。
    public static let ink = 1
    /// 一张图（引用计数的 SQL 按它数）。
    public static let image = 2
}
