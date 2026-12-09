import AppKit
import UniCore
import WebKit
import MarkdownEngineNative

/// 编辑菜单（撤销 / 重做 / 剪切 / 拷贝 / 粘贴 / 删除 / 全选）与阅读区单键快捷键的落点（清理方案第 67 项）。
///
/// 原来编辑菜单发七个通知，每个阅读区 / 草稿纸各自收了再看自己是不是前台；单键是每个视图一个本地事件监听。
/// 现在走响应者链（`spike/responder-chain-probe.swift` 实测定的落点）：菜单项 `target = nil`、用标准动作——
///  · 剪切 / 拷贝 / 粘贴 / 删除 / 全选：文字框、网页、Markdown 编辑区当第一响应者时它们自己接；否则一路落到窗口控制器
///    （窗口的 nextResponder，`ReaderWindowController+Edit`）；
///  · 撤销 / 重做：`NSWindow` 本身就接这两个动作（用自己的 `undoManager`），落不到窗口控制器，所以由阅读窗口自己接
///    （`ReaderNSWindow`）：焦点在文字框 / 网页里照系统的来，否则归这里；
///  · 单键：阅读窗口的 `sendEvent` 先问这里（焦点不在能打字的地方时）。
/// 窗格按「眼下显示的是谁」给出落点：开着的草稿纸 / 画板 / 习题的草稿纸，否则阅读区（`ReaderPaneController.editSurface`）。
@MainActor
protocol EditSurface: AnyObject {
    /// 撤销菜单项的标题与可用性看它。
    var undoStack: InkUndoStack { get }
    func editUndo(redo: Bool)
    func editCut()
    func editCopy()
    func editPaste()
    func editDelete()
    func editSelectAll()
    /// 没有打字焦点时的一次按键：接了返回 true（不再往下发）。
    func handleKey(_ event: NSEvent) -> Bool
}

extension NSWindow {
    /// 第一响应者落在能打字的地方：文字框的字段编辑器、Markdown 编辑区与只读正文（都不是 `NSText`）、网页（也不是）。
    /// 这时阅读区 / 草稿纸的单键不抢（在 AI 面板网页里打字被抢走，用户 2026-08-26 报过）。
    var typingHasFocus: Bool {
        firstResponder is NSText || firstResponder is MarkdownEditorView || firstResponder is MarkdownStaticView
            || firstResponderInWebView
    }

    /// 撤销该交给窗口自己的 `undoManager`：文字框（字段编辑器把撤销记在窗口上）、网页。
    /// Markdown 编辑区自己接 `undo:`，到不了窗口。
    var undoBelongsToText: Bool { firstResponder is NSText || firstResponderInWebView }

    private var firstResponderInWebView: Bool {
        var view = firstResponder as? NSView
        while let v = view {
            if v is WKWebView { return true }
            view = v.superview
        }
        return false
    }
}
