import AppKit
import Combine
import PDFKit
import UniCore
import UniformTypeIdentifiers
import UniStore
import UniSync
import UniSyncClient

/// 阅读窗口：上屏前一刻的钩子（`NATIVE-TABS-PLAN.md §10`）。切标签不靠它（那是 `ReaderTabGroups` 观察系统标签组），
/// 只兜「后台标签没被选中就直接上屏」：界面还没建就先建。`order(_:relativeTo:)` 是所有上屏方式的必经之处。
final class ReaderNSWindow: NSWindow {
    var beforeOrderIn: (() -> Void)?

    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        // 不看 `isVisible`：没选中的标签窗口一直算可见（`NSWindow.isSelectedTab`）。钩子自己幂等
        if place != .out { beforeOrderIn?() }
        super.order(place, relativeTo: otherWin)
    }

    private var reader: ReaderWindowController? { windowController as? ReaderWindowController }

    // MARK: 单键与撤销 / 重做（`EditSurface`，清理方案第 67 项）

    /// 单键快捷键（选笔、橡皮、框选里的 Esc / ⌫…）：焦点不在能打字的地方时，派发前先问标签眼下显示的那一个。
    /// 原来每个阅读区 / 草稿纸各装一个本地事件监听、各自再判断是不是前台窗口；按键只发给 key 窗口，这里不用再判。
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, !typingHasFocus, reader?.handleKey(event) == true { return }
        super.sendEvent(event)
    }

    /// 撤销 / 重做：`NSWindow` 自己就接这两个动作（用窗口的 `undoManager`），菜单走响应者链落不到窗口控制器
    /// （`spike/responder-chain-probe.swift` 实测），所以在这里分：焦点在文字框 / 网页里照系统的来，否则归标签的编辑落点
    /// （阅读区 / 草稿纸的 `InkUndoStack`；侧栏拿着焦点时也是它，与原来一致）。
    @objc func undo(_ sender: Any?) { performUndo(redo: false) }
    @objc func redo(_ sender: Any?) { performUndo(redo: true) }

    private func performUndo(redo: Bool) {
        if undoBelongsToText {
            if redo { undoManager?.redo() } else { undoManager?.undo() }
            return
        }
        reader?.editSurface?.editUndo(redo: redo)
    }

    /// 撤销 / 重做的标题跟着栈顶那一步走（「撤销 移动」/「撤销 擦除」），与系统 App 的惯例一致。
    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let action = menuItem.action
        guard action == #selector(undo(_:)) || action == #selector(redo(_:)) else { return super.validateMenuItem(menuItem) }
        let redo = action == #selector(redo(_:))
        if undoBelongsToText {
            menuItem.title = (redo ? undoManager?.redoMenuItemTitle : undoManager?.undoMenuItemTitle) ?? (redo ? L("Redo") : L("Undo"))
            return redo ? undoManager?.canRedo == true : undoManager?.canUndo == true
        }
        let base = redo ? L("Redo") : L("Undo")
        let stack = reader?.editSurface?.undoStack
        let label = redo ? stack?.redoLabel : stack?.undoLabel
        menuItem.title = label.map { "\(base) \(L($0))" } ?? base
        return label != nil
    }
}
