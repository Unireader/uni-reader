import AppKit
import MarkdownEngineNative
import UniCore

/// 输入 `[[` 时的候选列表（`MARKDOWN-NOTES-PLAN.md §12`；2026-11-12 扩到书 / 书页 / 批注 / 笔记段落，`KNOWLEDGE-LINKS-PLAN.md §3`）。
/// 整页笔记、笔记小窗、批注编辑框、图片笔记说明框都用它。
///
/// 候选三层（`NoteLinkCandidates`，与 iOS 共用），按这个顺序排：
///  ① 名字对得上的：笔记、书（`[[书名]]`），以及**同一工作区开着的 PDF 正在看的那一页**（`[[书名#page=N]]`，边看书边记笔记最常用）；
///     打了 `书名#12` / `书名#page=12` 就给那本书的第 12 页；
///  ② 按正文搜出来的（两个字起，走全工作区搜索索引 `SearchIndex`，停手 0.15 秒再查）：书里的某页 → `[[书名#page=N]]`、
///     批注 → `[引文](unireader://…&note=…)`（批注没有名字，用 Markdown 链接，文字取它的前几个字）、笔记里的某一段 → `[[笔记名#标题]]`。
///
/// 接在 Markdown 引擎包的编辑区（`MarkdownEditorView`）上（`attach(to:)`）：宿主在编辑区的 `onTextChange` / `onSelectionChange`
/// 里转调 `textChanged()` / `selectionChanged()`，这里按光标前的源码认出「正在打一条 `[[…]]`」（`NoteLinkCandidates.typing`，两端共用）；
/// 列表开着时 ↑↓ / 回车 / Esc 由编辑区的 `keyInterceptor` 先交给这里；选中后用 `editor.replace` 把那一段换掉（一步撤销）。这里做三件事：
/// 按已经打的字从工作区的笔记里挑候选、摆出列表（与 Agent 输入框 `@` 的候选是同一块 `AgentMentionPopup`：
/// 不抢焦点的子窗口，系统菜单材质）、选中后把整条换成 `[[笔记名]]`。
///
/// 🔴 写回去的只有**用户此刻正在打的那一条**（红线 9：自动维护不改正文；这是用户自己的编辑）。写的是名字、不带 `|id`
/// （按名字解析，见 `WorkspaceWikiIndex`）。
///
/// 2026-12-02 引擎换成 markdown-engine-native：原来那套引擎回调（`onInlineSelectionChange` / `pendingInlineReplacement`…）没有了，
/// 「光标在不在一条 `[[…]]` 里」改由这里按源码认。
@MainActor
final class NoteLinkCompleter {
    /// 光标正在一条刚打的 `[[…]]` 里。
    struct Typing: Equatable {
        /// 从 `[[` 起到光标；光标后面紧跟着 `]]`（引擎自动配对补上的）也算进来。选中候选后整段换掉。
        var range: NSRange
        /// 这段源码（如 `[[极限]]`）。
        var placeholder: String
        /// `[[` 到光标这一段在屏幕上的矩形（列表贴着它弹）。
        var anchor: NSRect
    }

    /// 列哪些、选中后写什么（与 iOS 共用）。
    private let candidates: NoteLinkCandidates
    /// 正在编辑的这一篇的 `NoteRef.key`（候选里不列自己）。改名后由 `MarkdownDocView.noteMoved` 换成新的。
    var ownKey: String {
        get { candidates.ownKey }
        set { candidates.ownKey = newValue }
    }
    /// 接着的编辑区（选中候选后由它写回去）。
    private(set) weak var editor: MarkdownEditorView?

    private let popup = AgentMentionPopup()
    private var selection: Typing?
    /// 在哪一条 `[[…]]` 上按过 Esc（记它 `[[` 的位置）：还在这一条里就不再弹，换了一条（另起的 `[[`）照常弹。
    /// 原来是个开关、只在「光标离开」时清掉：一次插进一整段（粘贴）另起一条 `[[` 时中间没离开过，新那条也弹不出来
    /// （2026-12-10 自测 `linkComplete` 查出）。
    private var dismissedAt: Int?

    init(workspace: WorkspaceManager, ownKey: String) {
        candidates = NoteLinkCandidates(workspace: workspace, ownKey: ownKey)
        candidates.onSearched = { [weak self] in self?.refresh() }
        popup.onPick = { [weak self] in self?.pick($0) }
    }

    /// 接上编辑区：它的按键先给这里看一眼（列表开着时 ↑↓ / 回车 / Esc 归列表）。
    func attach(to editor: MarkdownEditorView) {
        self.editor = editor
        editor.keyInterceptor = { [weak self] event in self?.intercept(event) ?? false }
    }

    /// 宿主转调：正文改了（打字、粘贴…）。只在**打字**时才认进入，点进一条现成的链接不弹。
    func textChanged() { update(typed: true) }

    /// 宿主转调：选区变了（光标挪了）。已经在一条 `[[…]]` 里时跟着挪 / 退出。
    func selectionChanged() { update(typed: false) }

    private func update(typed: Bool) {
        guard typed || selection != nil else { return }
        state(typing())
    }

    private func typing() -> Typing? {
        guard let editor, editor.window != nil, !editor.hasMarkedText(), let t = NoteLinkCandidates.typing(in: editor.engine) else { return nil }
        return Typing(range: t.range, placeholder: t.text, anchor: editor.screenRect(for: t.head))
    }

    /// 光标进了 / 出了（nil）一条正在打的 `[[…]]`，或它的位置变了。
    private func state(_ state: Typing?) {
        guard let state else {
            selection = nil
            dismissedAt = nil
            candidates.reset()
            popup.hide()
            return
        }
        selection = state
        refresh()
    }

    /// 列表开着时的 ↑ ↓ / 回车 / Esc（输入法组字时、带修饰键时不管）。返回 true = 这一下归列表。
    private func intercept(_ e: NSEvent) -> Bool {
        guard popup.isShown, selection != nil, editor?.hasMarkedText() == false,
              e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return false }
        switch e.keyCode {
        case 126: popup.move(-1)
        case 125: popup.move(1)
        case 36, 76:
            guard let m = popup.selectedItem else { return false }
            pick(m)
        case 53:
            dismissedAt = selection?.range.location
            popup.hide()
        default:
            return false
        }
        return true
    }

    /// 编辑区要拆了 / 切走了。
    func close() {
        selection = nil
        popup.hide()
    }

    private func refresh() {
        guard let selection, dismissedAt != selection.range.location, let window = editor?.window else { popup.hide(); return }
        let list = candidates.list(for: selection.placeholder)
        guard !list.isEmpty else { popup.hide(); return }
        popup.show(list, anchor: selection.anchor, parent: window, below: true)
    }

    private func pick(_ m: AgentMention) {
        guard let selection else { return }
        popup.hide()
        editor?.replace(selection.range, with: candidates.text(for: m))
    }
}

#if DEBUG
extension NoteLinkCompleter {
    /// 自测：候选列表开着时的位置（关着 = nil）。
    var selfTestPopupFrame: NSRect? { popup.selfTestFrame }
    /// 自测：正在打的那条 `[[…]]` 在屏幕上的矩形（列表贴着它弹）。
    var selfTestAnchor: NSRect? { selection?.anchor }
}
#endif
