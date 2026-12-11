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
    /// 小框里的 Markdown 编辑区（批注编辑框、题目笔记、填空 / 主观题作答共用，清理方案 T14 / WF 二·B.8：原来三处各装一遍）：
    /// 文字与边框之间留 8pt、标题 / 列表用批注的小尺度、底色与凹边框跟系统文本框、深浅色跟着换、中英文间距跟设置走、
    /// 公式 / 动画块实时显示。返回编辑区与包着它的滚动视图（凹边框，标准控件属性，不自己画）。
    @MainActor static func makeCompact(fontSize size: CGFloat, placeholder: String) -> (editor: MarkdownEditorView, scroll: NSScrollView) {
        MarkdownLook.installStrings()
        let engine = MDEngine(dark: NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua,
                              baseSize: Float(size))
        engine.setPage(top: 8, left: 8, bottom: 8, right: 8, maxWidth: 0)
        MarkdownLook.applyCompact(engine)
        MarkdownLook.applySystem(engine, appearance: NSApp.effectiveAppearance, fontSize: size, background: .textBackgroundColor)
        let editor = MarkdownEditorView(engine: engine)
        MarkdownLook.track(editor)
        editor.placeholder = placeholder
        editor.customBlocks = NoteCustomBlocks.make(engine: engine, live: true, host: editor)
        editor.onAppearanceChange = { view in
            // 按眼下的字号（批注编辑框开着时字号设置可能已经改过，`MarkdownEditorHost` 跟着换了）
            MarkdownLook.applySystem(view.engine, appearance: view.effectiveAppearance, fontSize: CGFloat(view.engine.baseSize),
                                     background: .textBackgroundColor)
            view.refresh()
        }
        let scroll = editor.makeScrollView()
        scroll.borderType = .bezelBorder
        return (editor, scroll)
    }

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
