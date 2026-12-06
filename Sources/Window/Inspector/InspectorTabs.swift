import Foundation
import UniCore

// Inspector 的页与「笔记」页的分区（清理方案 §2.3 第 10 条：原来混在阅读区的 `ReaderSupportTypes.swift` 里）。

/// Inspector 顶部分段的各页。`agent` = Agent 对话（2026-09-19 起 Agent 面板只住在这里，不再有浮层 / 独立窗口）。
enum InspectorTab: Hashable { case info, thumbnails, contents, notes, links, today, agent }

/// 「笔记」页的二级分区（文字 / 高亮 / 图片 / 书签 / 笔迹 / 草稿纸 / AI 全堆一页太多，一次只显示一类）。
enum NotesSection: String, CaseIterable, Identifiable {
    case text, highlight, image, bookmark, review, ink, scratch, ai

    var id: String { rawValue }

    /// 二级分区栏是图标分段（面板窄，七个字标签排不下）。文字标签仍给辅助功能与块标题用。
    var icon: String {
        switch self {
        case .text: return "note.text"
        case .highlight: return "highlighter"
        case .image: return "photo"
        case .bookmark: return "bookmark"
        case .review: return "arrow.trianglehead.2.clockwise"
        case .ink: return "scribble"
        case .scratch: return "square.and.pencil"
        case .ai: return "bubble.left.and.bubble.right"
        }
    }

    var title: String {
        switch self {
        case .text: return L("Text Notes")
        case .highlight: return L("Highlights")
        case .image: return L("Image Notes")
        case .bookmark: return L("Bookmarks")
        case .review: return L("Reviews")
        case .ink: return L("Ink")
        case .scratch: return L("Scratchpads")
        case .ai: return L("AI Chats")
        }
    }
}
