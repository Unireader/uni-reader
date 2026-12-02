import AppKit
import MarkdownEngineNative

/// 批注正文 / 图片说明编辑框的几样公共小东西（编辑框本身是引擎包的 `MarkdownEditorView`，由 `MarkdownEditorHost` 装进弹窗）。
///
/// 2026-12-02 起 Markdown 引擎换成 markdown-engine-native（Swift 包 `MarkdownEngineNative`）。原来这个文件里的
/// SwiftUI 包装（`MarkdownNoteEditor` / `MarkdownNoteReader`）、公式渲染器（`NoteLatexRenderer`，公式现在由引擎自己排）、
/// 点气泡链接（`NoteLinkClick`，改由气泡问引擎 `engine.link(at:)`）都去掉了；气泡正文改用 `MarkdownStaticView`。
enum MarkdownNoteEditor {
    /// 编辑框正文字号：设置 → 阅读 →「编辑框字号」（默认 13；气泡默认 12，编辑时略大一点看得清）。
    static var fontSize: CGFloat {
        let v = UserDefaults.standard.integer(forKey: NoteBubble.editorFontSizeKey)
        return v > 0 ? CGFloat(v) : NoteBubble.defaultEditorFont
    }

    /// 打开编辑器就把光标放进去：sheet 一出来它就是 key 窗口，在里面找那个可编辑的 Markdown 编辑区。
    /// 延一拍：`viewDidAppear` 时视图树可能还没挂好。
    static func focusEditor() {
        DispatchQueue.main.async {
            guard let window = NSApp.keyWindow, let root = window.contentView,
                  let editor = firstEditor(in: root) else { return }
            window.makeFirstResponder(editor)
        }
    }

    private static func firstEditor(in view: NSView) -> MarkdownEditorView? {
        if let e = view as? MarkdownEditorView { return e }
        for sub in view.subviews {
            if let hit = firstEditor(in: sub) { return hit }
        }
        return nil
    }
}
