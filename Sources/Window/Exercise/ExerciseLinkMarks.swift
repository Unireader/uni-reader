#if os(macOS)
import AppKit
#else
import UIKit   // iOS 版也编这个文件（docs/IOS-PLAN.md §3）
#endif
import Combine
import MarkdownEngineNative
import UniCore

/// 链到习题的地方显示这道题做没做、对不对（2026-12-12 用户要）：右边「关联」页的卡片、笔记正文里的 `unireader://…&ex=` 链接
/// （引擎 v0.41.0 `resolveLink`，图标画在链接文字前面）。状态口径在 `Exercise.progress`（同练习页）。
@MainActor
enum ExerciseLinkMarks {
    /// 图标、颜色、文字。颜色只给对 / 错（同练习页选项旁的 ✓ ✗）；另两种用默认色（材质底上别用次要色，红线 4）。
    static func mark(_ p: ExerciseProgress) -> (symbol: String, tint: NSColor?, text: String) {
        switch p {
        case .right: return ("checkmark.circle.fill", .systemGreen, L("Correct"))
        case .wrong: return ("xmark.circle.fill", .systemRed, L("Wrong"))
        case .ungraded: return ("questionmark.circle", nil, L("Answered, not marked yet"))
        case .notDone: return ("circle", nil, L("Not done yet"))
        }
    }

    /// 笔记里一条链接怎么显示（引擎排版时按地址原文来问）：链到习题的 → 状态图标 + 悬停「状态 · 题号 题干开头」；
    /// 这道题哪个开着的工作区里都没有 → 画灰；别的链接 → nil（照普通链接画）。
    static func linkInfo(_ raw: String, workspace: WorkspaceManager) -> MDLinkInfo? {
        guard raw.hasPrefix("unireader://"), let url = URL(string: raw), let link = try? DeepLink.parse(url),
              link.markdownId == nil, let id = link.exerciseId else { return nil }   // 同 `DeepLinkRouter` 的次序：md 在 ex 前面
        let places = [workspace] + WorkspaceRegistry.shared.openManagers.filter { $0 !== workspace }
        guard let (ws, e) = places.lazy.compactMap({ ws in ws.exercise(id: id).map { (ws, $0) } }).first else {
            return MDLinkInfo(exists: false, tooltip: String(format: L("Question not found in this workspace: %@"), id))
        }
        let m = mark(ws.exerciseProgress(ids: [id])[id] ?? .notDone)
        return MDLinkInfo(exists: true, tooltip: m.text + " · " + e.label + "  " + e.stemPreview(30),
                          symbolName: m.symbol, symbolColor: m.tint)
    }

    /// 编辑区接上：链接按题的状态画，做完一道题 / 判了对错（`exercisesChanged`）当场重画。返回的订阅由编辑区留着。
    static func install(on editor: MarkdownEditorView, workspace: WorkspaceManager) -> AnyCancellable {
        editor.resolveLink = { [weak workspace] raw in workspace.flatMap { linkInfo(raw, workspace: $0) } }
        return workspace.events
            .filter { $0 == .exerciseAttemptRecorded || $0 == .exercisesChanged }
            .receive(on: DispatchQueue.main)
            .sink { [weak editor] _ in editor?.reloadLinks() }
    }
}
