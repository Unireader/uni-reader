import Combine
import Foundation
import UniCore

/// iOS 版的 App 级会话登记。
///
/// 与 Mac 共用的 `DocTabModel` 在会话变化时会通知 `AppModel`：Mac 那边据此把翻页、笔迹、标注发给连着的平板。
/// iOS 版自己就是手持设备、不对外广播，所以这些通知在这里是空的，只留「登记 / 注销会话」。
/// 🔴 落库不走这里（在 `DocTabModel` 的订阅里），空着不会丢数据。
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    private(set) var sessions: [DocSession] = []

    func register(_ s: DocSession) { sessions.append(s) }
    func unregister(_ s: DocSession) { sessions.removeAll { $0 === s } }

    /// 撤销 / 重做一步页内编辑（Mac 上同名的那个还会通知平板）。
    func undoInk(in s: DocSession, redo: Bool) { s.applyInkUndo(redo: redo) }

    func undoScratch(in s: DocSession, redo: Bool) { _ = s.applyScratchUndo(redo: redo) }

    func setActive(_ s: DocSession) {}
    func sessionChanged(_ s: DocSession) {}
    func sessionDocumentChanged(_ s: DocSession) {}
    func macScrolled(_ s: DocSession) {}
    func syncPadMirror(_ s: DocSession) {}
    func scratchStrokesChanged(in s: DocSession) {}
    func broadcastDocs() {}
    func broadcastBoards() {}
    func broadcastMarkdownNote(force: Bool = false) {}
    func broadcastTOC() {}
    func broadcastLayers() {}
    func broadcastBookmarks() {}
    func broadcastScratchPads() {}
    func broadcastScratchStrokes() {}
    func broadcastBoardPages() {}
    func broadcastBoardImages() {}
}
