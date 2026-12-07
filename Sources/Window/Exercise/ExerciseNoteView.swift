import AppKit
import MarkdownEngineNative
import UniCore

/// 题目笔记（`EXERCISE-PLAN.md §12.1`）：练习页上**判完才出现**（同解析，用户 2026-10-27 定——重做错题时笔记先把答案剧透了），
/// 摆在解析下面。
///
/// 2026-12-02 改成**所见即所得、写入即保存**（用户：「练习题的 Notes 也需要开所见即所得」「移除保存按钮，写入即保存」）：
/// - 「笔记」标题 + 一个 Markdown 引擎的编辑区（同整页笔记的 `MarkdownEditorView`：边写边按排版显示，公式 `$…$`、列表、加粗当场画出来），
///   随时点进去就能写；没写过时框里是提示文字。原来的「添加笔记」/「编辑笔记」/「完成」三个按钮和「渲染 ↔ 纯文字输入框」两种样子都去掉了。
/// - **写入即保存**：停手 0.8 秒存一次；换题、这一块藏起来（「再做一次」）、切走标签 / 关窗、退出 App 时都先存下，写了一半的不丢。
///   **删空了例外**（用户 2026-12-07：「存空的时候需要手动点保存，这样也保险一些」）：一律不自动存，标题右边出「保存空笔记」，点了才存。
/// - Esc：存下并把键盘焦点还给练习页（← → / Return 下一题）；输入法正在组字时 Esc 归输入法（取消组字）。
/// - 编辑区随内容长高（72~360 点），再多就框内滚。
/// 排版同作答区：按 frame 手摆，`height(forWidth:)` 与 `layout()` 走同一个 `arrange`。
@MainActor
final class ExerciseNoteView: NSView {
    /// 高度变了（练习页整列重摆）。
    var onHeightChange: () -> Void = {}
    /// 存这道题的笔记（原文，去首尾空白和「没变不写」由执行层做）。
    var onSave: (_ exerciseId: String, _ text: String) -> Void = { _, _ in }
    /// 按了 Esc（练习页把键盘焦点拿回去：← → / Return 下一题）。
    var onEndEditing: () -> Void = {}

    static let fontSize: CGFloat = 14
    static let minEditorHeight: CGFloat = 72
    static let maxEditorHeight: CGFloat = 360
    /// 停手多久存一次。
    static let saveDelay: TimeInterval = 0.8

    private let title = NSTextField(labelWithString: L("Notes"))
    /// 删空了才出现：点了才把这道题的笔记存成空的。
    private let saveEmptyButton = NSButton(title: L("Save Empty Note"), target: nil, action: nil)
    /// 编辑区（离屏测试直接驱动它）。
    let editor: MarkdownEditorView
    private let scroll: NSScrollView
    /// 编辑区上次排出来的高度（已夹在 72~360 里），变了才通知练习页重摆。
    private var editorHeight: CGFloat = 72

    /// 显示的是哪道题的笔记。
    private(set) var exerciseId = ""
    /// 最近一次交出去存的（= 库里应有的；同一段话不重复存）。
    private(set) var savedText = ""
    /// 这道题的笔记在本机已经被取代的版本：打开时的原文、每次存之前的那一版、被外部改掉的那一版。
    /// 刷新时送来的若是其中之一，就是练习页手里的**旧快照**（存下之后它要等库变了的通知、0.3 秒合并之后才重读；
    /// 这期间点收藏 / 看原题 / 判题都会重画一遍），不能拿它换掉编辑区——第一次写的笔记旧值是空的，整篇就没了，
    /// 接着打字再存，库里原来的也丢（用户 2026-12-07 报「编辑练习题笔记的时候 md 内容全部消失了」）。
    private var supersededNotes: Set<String> = []
    private var pendingSave: DispatchWorkItem?
    private var quitObserver: NSObjectProtocol?

    init() {
        MarkdownLook.installStrings()
        let size = Self.fontSize
        let engine = MDEngine(dark: NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua,
                              baseSize: Float(size))
        // 小框：文字与边框之间留 8pt；标题 / 列表用批注的小尺度（同批注编辑框 `MarkdownEditorHost`）
        engine.setPage(top: 8, left: 8, bottom: 8, right: 8, maxWidth: 0)
        MarkdownLook.applyCompact(engine)
        MarkdownLook.applySystem(engine, appearance: NSApp.effectiveAppearance, fontSize: size, background: .textBackgroundColor)
        editor = MarkdownEditorView(engine: engine)
        MarkdownLook.track(editor)   // 中英文自动间距跟设置走
        editor.placeholder = L("Write a note for this question. Use $…$ for formulas.")
        editor.customBlocks = NoteCustomBlocks.make(engine: engine, live: true, host: editor)
        editor.onAppearanceChange = { view in
            MarkdownLook.applySystem(view.engine, appearance: view.effectiveAppearance, fontSize: size,
                                     background: .textBackgroundColor)
            view.refresh()
        }
        scroll = editor.makeScrollView()
        // 系统文本框的样子：凹边框（标准控件属性，不自己画）；底色由引擎按 textBackgroundColor 填
        scroll.borderType = .bezelBorder
        super.init(frame: .zero)
        title.font = .preferredFont(forTextStyle: .headline)
        title.textColor = .labelColor
        editor.onTextChange = { [weak self] _ in
            self?.scheduleSave()
            self?.refreshSaveEmpty()
        }
        saveEmptyButton.target = self
        saveEmptyButton.action = #selector(saveEmptyTapped)
        saveEmptyButton.controlSize = .small
        saveEmptyButton.toolTip = L("A note cleared to empty is not saved automatically. Click to save it empty.")
        saveEmptyButton.isHidden = true
        editor.onLayout = { [weak self] in self?.editorDidLayout() }
        // ⌘ 点链接：网址交给系统；`[[…]]` 这里没有工作区可跳，不动（同原来的只读渲染）
        editor.onLinkClick = { link in
            if link.kind == .url, let url = URL(string: link.target), url.scheme != nil { NSWorkspace.shared.open(url) }
            return true
        }
        editor.keyInterceptor = { [weak self] event in
            // Esc：存下、把焦点还给练习页。输入法正在组字时不拦：那一下 Esc 是取消这次组字，归输入法
            // （拦了的话拼音字母留在框里、光标也被拿走，用户 2026-12-07 报）
            guard event.keyCode == 53, event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty,
                  let self, !self.editor.hasMarkedText() else { return false }
            self.flush()
            self.onEndEditing()
            return true
        }
        quitObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                                              object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush() }
        }
        for v in [title, saveEmptyButton, scroll] as [NSView] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    deinit {
        if let quitObserver { NotificationCenter.default.removeObserver(quitObserver) }
    }

    override var isFlipped: Bool { true }

    // MARK: - 显示

    /// 显示这道题的笔记。换了题：先把上一题写的存下，再换上这一题的。
    /// 同一道题：
    /// - 送来的就是刚存的那一版 → 不动；
    /// - 是本机已被取代的旧版本（旧快照，见 `supersededNotes`）→ 不动，并把本机这一版再交一次存
    ///   （库里已经是它就什么都不写；万一库被同步盖回了旧的，这一下改回来）；
    /// - 别的（Agent / 别的设备改了）→ 本地还有没存的输入就以本地为准，不动；没有才换上。
    func show(note: String, exerciseId id: String) {
        if id != exerciseId {
            flush()
            exerciseId = id
            savedText = note
            supersededNotes = []
            editor.setText(note)
            refreshSaveEmpty()
            heightMayChange()
            return
        }
        guard note != savedText else { return }          // 自己刚存的那一版回推
        if supersededNotes.contains(note) {
            DiagLog.ws("[习题笔记] \(id) 送来的是旧版本（\(note.count) 字），不换编辑区，本机这一版（\(savedText.count) 字）再交一次存")
            onSave(exerciseId, savedText)
            return
        }
        guard currentText == savedText else { return }   // 正在写、还没存：以本地为准
        DiagLog.ws("[习题笔记] \(id) 外面改了笔记：\(savedText.count) 字 → \(note.count) 字，换上")
        supersededNotes.insert(savedText)
        savedText = note
        editor.setText(note)
        refreshSaveEmpty()
        heightMayChange()
    }

    /// 写着的先存下（换题 / 这一块要藏起来 / 切走标签前调）。
    func commit() { flush() }

    /// 切走标签（整个练习页被拆掉）/ 关窗：写着的先存下。
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { flush() }
        super.viewWillMove(toWindow: newWindow)
    }

    /// 编辑区里的字，去掉首尾空白（存的就是这个）。
    private var currentText: String { editor.text.trimmingCharacters(in: .whitespacesAndNewlines) }

    // MARK: - 存

    private func scheduleSave() {
        pendingSave?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.flush() }
        pendingSave = w
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.saveDelay, execute: w)
    }

    /// 写着的交出去存（和上次存的一样就不交；删空了不存，等点「保存空笔记」）。
    private func flush() {
        pendingSave?.cancel()
        pendingSave = nil
        let t = currentText
        guard !exerciseId.isEmpty, t != savedText, !t.isEmpty else { return }
        save(t)
    }

    private func save(_ t: String) {
        supersededNotes.insert(savedText)
        savedText = t
        onSave(exerciseId, t)
        refreshSaveEmpty()
    }

    /// 删空了（原来有字）：还没存。
    private var clearedUnsaved: Bool { !exerciseId.isEmpty && currentText.isEmpty && !savedText.isEmpty }

    private func refreshSaveEmpty() {
        guard saveEmptyButton.isHidden == clearedUnsaved else { return }
        saveEmptyButton.isHidden = !clearedUnsaved
        needsLayout = true
    }

    @objc private func saveEmptyTapped() {
        pendingSave?.cancel()
        pendingSave = nil
        guard clearedUnsaved else { return }
        save("")
    }

    // MARK: - 排版

    /// 编辑区排完一次（打字、换题、公式图到了）：高度变了就让练习页重摆。
    private func editorDidLayout() {
        let h = Self.clampEditor(editor.engine.docHeight)
        if abs(h - editorHeight) > 0.5 { heightMayChange() }
    }

    private func heightMayChange() {
        needsLayout = true
        onHeightChange()
    }

    private static func clampEditor(_ docHeight: CGFloat) -> CGFloat {
        min(maxEditorHeight, max(minEditorHeight, ceil(docHeight) + 2))   // + 凹边框上下各 1
    }

    /// 按宽度 `w` 量编辑区要多高：引擎按编辑区里实际的宽（去掉凹边框左右各 1）排一次。
    private func measureEditor(width w: CGFloat) -> CGFloat {
        editor.engine.layout(width: max(40, w - 2))
        return Self.clampEditor(editor.engine.docHeight)
    }

    func height(forWidth w: CGFloat) -> CGFloat { arrange(width: w, apply: false) }

    override func layout() {
        super.layout()
        _ = arrange(width: bounds.width, apply: true)
    }

    private func arrange(width w: CGFloat, apply: Bool) -> CGFloat {
        var y: CGFloat = 0
        if apply {
            saveEmptyButton.sizeToFit()
            let b = saveEmptyButton.frame.size
            let bw = saveEmptyButton.isHidden ? 0 : b.width
            saveEmptyButton.frame = NSRect(x: w - bw, y: y + (20 - b.height) / 2, width: bw, height: b.height)
            title.frame = NSRect(x: 0, y: y, width: max(0, w - bw - 8), height: 20)
        }
        y += 26
        let h = measureEditor(width: w)
        if apply {
            editorHeight = h
            scroll.frame = NSRect(x: 0, y: y, width: w, height: h)
        }
        y += h
        return y
    }
}
