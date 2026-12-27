import MarkdownEngineNative
import UIKit
import UniCore

/// 键盘上方那一排：撤销 / 重做、标题、加粗、列表、待办、双链、收起键盘。只改原文（`MarkdownFormat`），显示由引擎跟着变。
final class MarkdownKeyboardBar: UIToolbar {
    private weak var editor: MarkdownEditorView?
    /// 点了「链接」、光标已经在 `[[` 和 `]]` 中间：候选列表接着弹（`NoteLinkList`）。
    var onLinkInserted: () -> Void = {}
    /// 开始 / 结束输入：这一排跟着键盘出来、收走。
    var onFocus: (Bool) -> Void = { _ in }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onFocus(window != nil)
    }

    init(editor: MarkdownEditorView) {
        self.editor = editor
        super.init(frame: CGRect(x: 0, y: 0, width: 390, height: 44))
        func item(_ title: String, _ symbol: String, _ f: @escaping (MarkdownEditorView) -> Void) -> UIBarButtonItem {
            UIBarButtonItem(title: title, image: UIImage(systemName: symbol), primaryAction: UIAction(title: title, image: UIImage(systemName: symbol)) { [weak self] _ in
                if let e = self?.editor { f(e) }
            })
        }
        func apply(_ make: @escaping (String, NSRange) -> MarkdownFormat) -> (MarkdownEditorView) -> Void {
            { e in
                let c = make(e.text, e.selectedRange())
                e.replace(c.range, with: c.replacement)
                e.select(c.selection)
            }
        }
        items = [
            item(L("Undo"), "arrow.uturn.backward") { if $0.engine.undo() { $0.engineDidChange() } },
            item(L("Redo"), "arrow.uturn.forward") { if $0.engine.redo() { $0.engineDidChange() } },
            .flexibleSpace(),
            item(L("Heading"), "textformat.size", apply { MarkdownFormat.toggleLines($0, $1, .heading) }),
            item(L("Bold"), "bold", apply { MarkdownFormat.wrap($0, $1, open: "**", close: "**") }),
            item(L("List"), "list.bullet", apply { MarkdownFormat.toggleLines($0, $1, .bullet) }),
            item(L("To-do"), "checklist", apply { MarkdownFormat.toggleLines($0, $1, .task) }),
            item(L("Link"), "link") { [weak self] e in
                apply { MarkdownFormat.wrap($0, $1, open: "[[", close: "]]") }(e)
                self?.onLinkInserted()
            },
            .flexibleSpace(),
            item(L("Hide Keyboard"), "keyboard.chevron.compact.down") { _ = $0.resignFirstResponder() },
        ]
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }
}
