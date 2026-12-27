import Combine
import MarkdownEngineNative
import UIKit
import UniCore

/// 一篇 Markdown 笔记：点开就能改，可见即所得（引擎包的编辑区，同 Mac / 安卓）。
///
/// 🔴 正文以文件为真源，规矩同 Mac 的 `MarkdownDocView`：停手 0.8 秒存一次，离开界面 / 退到后台立刻补存；
/// 外面（同步）改了文件就换上，但这里有没存的字时以这里为准；文件已经不在了就不存（不在旧路径上凭空建回来）。
@MainActor
final class MarkdownNoteViewController: UIViewController {
    private(set) var ref: NoteRef
    let workspace: WorkspaceManager
    private(set) var editor: MarkdownEditorView!
    private var scroll: UIScrollView!
    private(set) var links: NoteLinkList!
    /// 已经落盘的那一版。
    private var savedText = ""
    private lazy var autosave = AutosaveScheduler(delay: 0.8) { [weak self] in self?.save() }
    private var readOnly: Bool { workspace.isMirrorSource(ref.sourceID) }
    private var bag = Set<AnyCancellable>()

    init(workspace: WorkspaceManager, ref: NoteRef) {
        self.workspace = workspace
        self.ref = ref
        super.init(nibName: nil, bundle: nil)
        title = workspace.note(ref: ref)?.title ?? ref.title
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    var currentText: String { editor.text }
    var hasUnsaved: Bool { isViewLoaded && contentUnavailableConfiguration == nil && editor.text != savedText }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.largeTitleDisplayMode = .never
        let text = workspace.noteBody(ref)
        savedText = text ?? ""
        (editor, scroll) = NoteText.makeEditor(workspace, text: savedText, compact: false, baseURL: workspace.noteFileURL(ref)?.deletingLastPathComponent()) { [weak self] t in
            (self?.splitViewController as? WorkspaceSplitController)?.open(t)
        }
        editor.engine.propertiesCollapsed = true   // 开头的属性栏先收着，点三角展开
        editor.resolveEmbed = { [weak self] name in self?.embedded(name) }
        editor.onTextChange = { [weak self] _ in
            self?.autosave.touch()
            self?.links?.textChanged()
        }
        editor.onSelectionChange = { [weak self] in self?.links?.selectionChanged() }
        editor.onPasteImageMarkdown = { [weak self] image in self?.store(image) }   // 拖进来的图也走这里
        editor.onLayout = { [weak self] in
            guard self?.pendingPlace != nil else { return }
            DispatchQueue.main.async { if let self, let p = self.pendingPlace { self.reveal(line: p.line, term: p.term) } }   // 等这一轮排版收尾
        }
        editor.usesFindBar = true   // 系统的查找栏，带替换；外接键盘的 ⌘F / ⌘G 也归它
        if readOnly {
            editor.engine.setEditable(false)
            navigationItem.subtitle = L("Server mirror · read-only")
        }
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor), scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            // 左右贴安全区：平板上书库栏浮在内容上面，贴屏幕边的话左边一截被它盖住
            scroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
        ])
        links = NoteLinkList(workspace: workspace, ownKey: ref.key, editor: editor, in: view)
        setContentScrollView(scroll)
        editor.refresh()
        showMissing(text == nil)
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: L("More"), image: UIImage(systemName: "ellipsis"),
                                                            menu: UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] done in done(self?.menu() ?? []) }]))
        MarkdownDocView.register(self)
        workspace.noteWasOpened(ref)
        // 同步拉来了新内容 / 笔记增删改名 / 别处存了同一篇：重读这一篇，双链与嵌入重问
        workspace.$noteTrees.dropFirst().map { _ in }.merge(with: workspace.events.compactMap { e in
            switch e {
            case .notesChangedOnDisk, .noteSavedInApp: return ()
            default: return nil
            }
        }).receive(on: DispatchQueue.main).sink { [weak self] in self?.reloadFromDisk() }.store(in: &bag)
        workspace.wiki.changes.receive(on: DispatchQueue.main).sink { [weak self] in self?.editor.reloadWiki() }.store(in: &bag)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        links.close()
        flush()
    }

    private func showMissing(_ missing: Bool) {
        scroll.isHidden = missing
        guard missing else { contentUnavailableConfiguration = nil; return }
        var c = UIContentUnavailableConfiguration.empty()
        c.image = UIImage(systemName: "doc.questionmark")
        c.text = L("Can’t open this note")
        contentUnavailableConfiguration = c
    }

    // MARK: 存盘与外部改动

    func flush() { if isViewLoaded { autosave.flush() } }

    private func save() {
        let text = editor.text
        guard contentUnavailableConfiguration == nil, text != savedText, !readOnly else { return }
        guard let url = workspace.noteURL(ref), FileManager.default.fileExists(atPath: url.path) else {
            DiagLog.ws("[MD] \(ref.key) 文件已不在，不自动保存")
            return
        }
        do {
            try workspace.saveNoteBody(ref, text: text)
            savedText = text
        } catch { askUnsaved(error) }
    }

    /// 没存上（盘满……）：字还在这里，让用户重试或拷走。界面已经离开时也弹——提示框留着本界面，正文不会丢。
    private func askUnsaved(_ error: Error) {
        let root = view.window?.rootViewController ?? workspace.readers.all.first?.view.window?.rootViewController
            ?? (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow?.rootViewController
        guard root?.presentedViewController is UIAlertController == false else { return }
        let a = UIAlertController(title: ref.title, message: error.localizedDescription, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: L("Retry"), style: .default) { _ in self.save() })
        a.addAction(UIAlertAction(title: L("Copy"), style: .cancel) { _ in UIPasteboard.general.string = self.editor.text })
        root?.present(a, animated: true)
    }

    private func reloadFromDisk() {
        guard let disk = workspace.noteBody(ref) else { return }   // 被删了：字留着看，不存回去
        showMissing(false)
        if disk != savedText {
            if editor.text == savedText { applySavedText(disk) } else if editor.text == disk { savedText = disk } else {
                DiagLog.ws("[MD] \(ref.key) 外部有改动，但本地还有未保存的输入，保留本地")
            }
        }
        if editor.text.contains("![[") { editor.reloadEmbeds() }
    }

    /// 文件已经是 `text` 了：换上，光标与滚动位置尽量留在原处。
    func applySavedText(_ text: String) {
        savedText = text
        guard editor.text != text else { return }
        let at = editor.selectedRange().location, y = scroll.contentOffset.y
        editor.setText(text)
        editor.select(NSRange(location: min(at, (text as NSString).length), length: 0), scrollToVisible: false)
        scroll.layoutIfNeeded()
        let maxY = max(-scroll.adjustedContentInset.top, scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height)
        scroll.contentOffset.y = min(y, maxY)
    }

    /// 从全工作区搜索来：滚到第 `line` 行（1 起），选中那之后的第一个 `term`。不弹键盘。
    func reveal(line: Int, term: String) {
        loadViewIfNeeded()
        // 刚打开的还没排版（宽度没定）：排好了再滚
        guard editor.bounds.width > 0, editor.window != nil else {
            pendingPlace = (line, term)
            return
        }
        pendingPlace = nil
        let s = editor.text as NSString
        var at = 0
        for _ in 1..<max(1, line) where at < s.length { at = NSMaxRange(s.lineRange(for: NSRange(location: at, length: 0))) }
        let hit = s.range(of: term, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], range: NSRange(location: at, length: s.length - at))
        editor.select(hit.location == NSNotFound ? NSRange(location: at, length: 0) : hit, scrollToVisible: false)
        editor.scrollTo(position: hit.location == NSNotFound ? at : hit.location)
    }

    /// 等排好版再去的地方。🔴 别等 `viewDidAppear`：手机上它来的时候编辑区宽度还是 0（2026-12-27 真机自测查出），要等 `onLayout`。
    private var pendingPlace: (line: Int, term: String)?

    /// 这篇改了名：原地换到新位置，光标、撤销都留着。
    func moved(to new: NoteRef) {
        ref = new
        title = new.title
        links.candidates.ownKey = new.key
    }

    private func embedded(_ name: String) -> String? {
        guard let r = workspace.wiki.note(for: name) else { return nil }
        return r == ref ? editor.text : workspace.noteBody(r)
    }

    /// 粘贴来的图存进附件目录，正文写 `![[文件名]]`（位置与写法同 Mac）。
    private func store(_ image: MDPastedImage) -> String? {
        let data = image.data ?? image.fileURL.flatMap { try? Data(contentsOf: $0) }
        let base = image.fileURL?.deletingPathExtension().lastPathComponent ?? ref.title
        return data.flatMap { workspace.saveNoteAttachment($0, baseName: base, ext: image.fileExtension, for: ref) }.map { "![[\($0)]]" }
    }

    // MARK: 菜单

    private func menu() -> [UIMenuElement] {
        var out: [UIMenuElement] = [UIAction(title: L("Find…"), image: UIImage(systemName: "magnifyingglass")) { [weak self] _ in self?.editor.showFindBar() }]
        if editor.text.contains("||") || editor.text.contains("[!hide]") {
            out.append(UIAction(title: L("Show All Hidden Content"), image: UIImage(systemName: "eye")) { [weak self] _ in self?.editor.showAllHidden(true) })
            out.append(UIAction(title: L("Hide All Hidden Content"), image: UIImage(systemName: "eye.slash")) { [weak self] _ in self?.editor.showAllHidden(false) })
        }
        guard !readOnly else { return out }
        out.append(UIAction(title: L("Rename"), image: UIImage(systemName: "pencil")) { [weak self] _ in
            guard let self else { return }
            Alerts.ask(L("Rename Note"), text: self.ref.title, ok: L("Rename"), in: self) { [weak self] name in
                if let self, !name.isEmpty { MarkdownDocView.rename(self.ref, to: name, in: self.workspace, from: self) }
            }
        })
        return out
    }
}
