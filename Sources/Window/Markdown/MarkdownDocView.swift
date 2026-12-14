import AppKit
import Combine
import MarkdownEngineNative
import UniCore

/// 一篇 Markdown 笔记在阅读窗格里的样子（`MARKDOWN-NOTES-PLAN.md §5` 第二批）：
/// 整篇编辑区（引擎包 markdown-engine-native 的 `MarkdownEditorView`，纯 AppKit）。frontmatter 由引擎画成正文开头的属性面板
/// （2026-12-02 用户定，原来顶上那条 UniReader 自己的「属性」栏 `NotePropertiesView` 去掉了；收起 / 加一项 / 删一项 / 就地改值
/// 引擎 v0.5.0 起都有）。
///
/// 🔴 **正文以文件为真源**（方案红线 §6）：打开时从文件读，改完**自动存**——
///  · 停手 0.8 秒存一次（不是每敲一个字存一次：每次都是一次原子写 + 一次 SQL）；
///  · 视图离开窗口（切标签 / 关窗）、App 退出，立刻补存一次。
/// 这三条缺一不可：只靠防抖，切标签就会丢掉最后不到一秒的输入。
final class MarkdownDocView: NSView {

    /// 正在编辑的是哪一篇（源 + 源内相对路径）。
    private(set) var ref: NoteRef
    let workspace: WorkspaceManager
    /// 编辑区里此刻的正文（打字 800ms 后自动存盘）。
    /// 正文：编辑区报上来的、从外面换的（外部改动、MCP 写入、属性栏）都写这里（WF 一·D3：原来是 SwiftUI 时代的
    /// `ObservableObject` 盒子，三处订它的 `$text`）。
    var text: String { didSet { if text != oldValue { textChanged() } } }
    /// 输入 `[[` 时的候选列表（`NoteLinkCompleter`）。
    private let links: NoteLinkCompleter
    /// 编辑区（```grapher / ```anim 块的实时视图由它按引擎留的地方盖上，见 `FencedBlocks.swift`）。
    private let editor: MarkdownEditorView
    private let scroll: NSScrollView
    /// ⌘F 查找栏挂在这个滚动视图的查找栏位上（`ReaderPaneController.showFindBar`）。
    var findHost: NSScrollView { scroll }
    /// 正文字号（设置 →「编辑框字号」+ 2）；设置改了当场跟着变（`configureEditor` 里的观察）。
    private var fontSize: CGFloat = MarkdownDocView.fontSize
    /// 编辑区最近一次报上来的正文：`text` 与它不同 = 正文是从外面换的（外部改动、MCP 写入、属性栏），要推给编辑区。
    private var editorText: String
    private var bag = Set<AnyCancellable>()
    private var observers: [NSObjectProtocol] = []
    private lazy var autosave = AutosaveScheduler(delay: 0.8) { [weak self] in self?.save() }
    /// 已经落盘的那一版。与 `text` 相同 = 没有待存的改动。
    private var savedText: String
    /// 上一次存盘没做成的原因（盘满、没权限……）；存成了清掉。有它时窗格顶上挂着提示条（`failureBar`）。
    private(set) var saveError: Error?
    /// 关窗时用户选了「不存储」：没存上的这些不要了，别再存、别再问。
    private var discardedUnsaved = false
    private let failureBar = SaveFailureBar()
    /// 顶部让开工具栏的高度（由窗格设）。滚动视图铺满整个视图、正文能滚到工具栏下面（同 PDF 阅读区，用户 2026-12-03），
    /// 这段高度做成滚动视图的顶部内边距：最顶上那一行停在工具栏下沿，往上滚时从玻璃后面透过去（`layout`）。
    var topInset: CGFloat = 0 { didSet { if topInset != oldValue { needsLayout = true } } }
    /// 滚动视图上现在用着的顶部内边距（`layout` 换内边距时据此保持看的位置不变）。
    private var appliedTopInset: CGFloat = 0
    /// 点了正文里指向本工作区的链接（`[[…]]` / 相对路径）：笔记 / 书 / 书页 / 批注，已解析好（`NoteLinkClick`）。
    var onOpenNote: (LinkTarget) -> Void = { _ in }
    /// 工具栏搜索的命中数 / 当前项变了，让阅读窗格刷新查找状态条。
    var onSearchStateChange: () -> Void = {}

    private(set) var searchQuery = ""
    /// 命中几处 / 当前选中的是第几处（引擎的查找状态；光标不在某一处上 = nil）。
    var searchMatchCount: Int { searchQuery.isEmpty ? 0 : editor.engine.findStatus.count }
    var currentSearchIndex: Int? { searchQuery.isEmpty ? nil : editor.engine.findStatus.current }


    /// 各篇笔记上次看到哪儿（键 = `documentId`，App 活着期间有效）。
    ///
    /// 切标签时窗格把整个 `MarkdownDocView` 拆掉、切回来再新建一份（`ReaderPaneController.refresh`），
    /// 滚动位置随之消失，于是每次切回来都在最上面（2026-09-24 用户报）：拆之前记在这里，新建排完版再滚回去。
    final class ScrollMemory {
        static let shared = ScrollMemory()
        var offsets: [String: CGFloat] = [:]
    }

    /// 居中阅读栏宽度：整窗铺开的一行字太长，读不动。笔记小窗不要（常年比它窄）。
    static let readingWidth: CGFloat = 760
    static let inset: CGFloat = 24
    /// 整页阅读比批注小框再大一点。
    private static var fontSize: CGFloat { MarkdownNoteEditor.fontSize + 2 }

    /// 属性面板展开着（所有笔记共用；键是原 UniReader 属性栏 `NotePropertiesView` 用的那个，升级后状态不丢）。
    private static let propertiesExpandedKey = "noteProperties.expanded"
    private static var propertiesExpanded: Bool {
        get { UserDefaults.standard.object(forKey: propertiesExpandedKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: propertiesExpandedKey) }
    }

    /// 文档身份（滚动记忆按它分）。
    private let documentId: String
    /// 顶上那行标题 + 路径。笔记小窗（`NoteWindowController`）不要——窗口标题栏已经写着了。
    private let showsHeader: Bool

    init(ref: NoteRef, workspace: WorkspaceManager, showsHeader: Bool = true) {
        self.ref = ref
        self.workspace = workspace
        self.showsHeader = showsHeader
        let text = workspace.noteBody(ref) ?? ""
        savedText = text
        self.text = text
        editorText = text
        documentId = "md-\(ref.key)"
        let links = NoteLinkCompleter(workspace: workspace, ownKey: ref.key)
        self.links = links

        MarkdownLook.installStrings()
        let size = Self.fontSize
        let appearance = NSApp.effectiveAppearance
        let engine = MDEngine(dark: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua, baseSize: Float(size))
        // 页边 24；标签页里的整页阅读居中、最宽 760（笔记小窗 `showsHeader == false` 不限宽，直接按视口折行）
        engine.setPage(top: Self.inset, left: Self.inset, bottom: Self.inset, right: Self.inset,
                       maxWidth: showsHeader ? Self.readingWidth : 0)
        // 底色 = 阅读背景的纸色或系统文本底色（设置 › 阅读 › Markdown，`MarkdownLook.noteBackground`）
        MarkdownLook.applySystem(engine, appearance: appearance, fontSize: size, background: MarkdownLook.noteBackground)
        editor = MarkdownEditorView(engine: engine)
        // 服务器镜像里的笔记只读（`MARKDOWN-NOTES-PLAN.md §11`）：能选能复制、能点链接，不能改。
        // 🔴 要在建出编辑区**之后**设：`MarkdownEditorView.init` 会把引擎设回可编辑（原来写在前面，被它盖掉，
        // 镜像笔记照样能打字、存盘时才报只读；2026-12-10 自测 `mirrorReadOnly` 查出）
        if workspace.isMirrorSource(ref.sourceID) { engine.setEditable(false) }
        MarkdownLook.track(editor)   // 中英文自动间距跟设置走
        MarkdownLook.trackReading(editor)   // 阅读背景（纸色 / 方格 / 点阵）跟设置走，整页笔记和笔记小窗都在这里
        editor.placeholder = L("Write in Markdown. Type [[ to link a note, a book page or an annotation.")
        editor.images = NoteMarkdownLinks.noteImages(engine: engine, baseURL: workspace.noteURL(ref)?.deletingLastPathComponent(),
                                                wiki: workspace.wiki)
        editor.customBlocks = NoteCustomBlocks.make(engine: engine, live: true, host: editor)
        // frontmatter 属性面板（引擎画）：收起 / 展开所有笔记共用一个状态（沿用原属性栏的键）；
        // 标签页里没有 frontmatter 的笔记也显示一条只有「属性」和「+」的空栏（同原属性栏）。笔记小窗、只读笔记不要空栏。
        editor.propertiesCollapsed = !Self.propertiesExpanded
        editor.showsEmptyPropertiesBar = showsHeader && !workspace.isMirrorSource(ref.sourceID)
        scroll = editor.makeScrollView()
        // 顶部内边距自己管（`layout`，= 工具栏高度）：系统自动算的那份不认我们给的 topInset。
        // 滚到最顶时正文上方、工具栏底下那一段不归编辑区画，由滚动视图铺底色：跟笔记背景同色（`MarkdownLook.noteBackground`，设置变了它跟着换）
        scroll.automaticallyAdjustsContentInsets = false
        scroll.drawsBackground = true
        scroll.backgroundColor = MarkdownLook.noteBackground
        editor.setText(text)
        super.init(frame: .zero)
        Self.all.add(self)
        configureEditor()

        // 2026-11-28 起标签里不再有自己的标题区：笔记名与路径显示在工具栏的窗口标题 / 副标题上（`ReaderWindowController.refreshTitle`，
        // 用户：「md 会有两个标题，加一个路径子标题…全部统一到 toolbar」）；改名走菜单「文件 › 重命名笔记…」/ 侧栏右键。
        addSubview(scroll)
        failureBar.isHidden = true
        failureBar.onRetry = { [weak self] in self?.save() }
        addSubview(failureBar)

        _ = autosave   // 停手 0.8 秒存；退出 App 时补存（关窗走 `viewDidMoveToWindow`，退出不保证走到那里）
        // 文件被外部编辑器改了 → 跟着换成新内容（不用切走再切回来）
        // 同一篇在别处（另一个标签 / 笔记小窗 / MCP）存了 → 跟着换成那一版。
        // 外部改动那条认不出 App 自己写的（`selfWrittenNotes` 会把它当成自己的滤掉），所以另走 `.noteSavedInApp`。
        workspace.events
            .sink { [weak self] e in
                guard let self else { return }
                switch e {
                case .notesChangedOnDisk(let paths):
                    self.reloadFromDisk(ifAmong: paths)
                    self.reloadEmbeds(ifEmbedding: nil)   // 嵌进来的那篇可能被外部编辑器改了
                case .noteSavedInApp(let key, let text):
                    self.applySavedElsewhere(key: key, text: text)
                    if key != self.ref.key { self.reloadEmbeds(ifEmbedding: key) }   // 嵌进来的那篇在别处存了
                default: break
                }
            }
            .store(in: &bag)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    deinit {
        for o in observers { NotificationCenter.default.removeObserver(o) }
    }

    /// 正文变了：排一次自动保存；是从外面换的就推给编辑区（编辑区自己报上来的那一版不用推）；开着查找就刷命中数。
    private func textChanged() {
        autosave.touch()
        if text != editorText {
            editorText = text
            let sel = editor.selectedRange()
            let clip = scroll.contentView
            let y = clip.bounds.origin.y
            // 排查输入法组字中途被打断（2026-12-12）：时间与引擎 InputLog 同一口径（1970 起的秒），带编辑区身份
            DiagLog.ws(String(format: "[IME] %@ 整篇换掉 setText editor=%@ marked=%@ t=%.6f", ref.key,
                              String(describing: ObjectIdentifier(editor)), editor.hasMarkedText() ? "true" : "false",
                              Date().timeIntervalSince1970))
            editor.setText(text)   // 整篇换掉（撤销历史清空、引擎包会滚回顶部）；光标与滚动位置尽量留在原处
            let n = (text as NSString).length
            editor.select(NSRange(location: min(sel.location, n), length: 0), scrollToVisible: false)
            // 范围 [−顶部内边距, 内容高 − clip 高]：最顶上是负的内边距（正文能滚到工具栏下面，见 `layout`）
            let inset = appliedTopInset
            clip.scroll(to: NSPoint(x: 0, y: max(-inset, min(y, editor.frame.height - clip.bounds.height))))
            scroll.reflectScrolledClipView(clip)
        }
        // 引擎每次改动后自己重新匹配（不动光标），这里只让查找状态条刷新命中数
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.searchQuery.isEmpty else { return }
            self.onSearchStateChange()
        }
    }

    /// 编辑区的回调：正文改了、选区变了（`[[` 候选）、点了链接、深浅色、第一次排完版（恢复滚动位置）。
    private func configureEditor() {
        // 右键菜单加「显示全部遮住的内容 / 遮住全部」（同显示菜单，2026-12-14 用户定）
        editor.menuCustomizer = { [weak self] menu, _ in
            guard let self else { return menu }
            menu.addItem(.separator())
            for (title, shown) in [(L("Show All Hidden Content"), true), (L("Hide All Hidden Content"), false)] {
                let item = NSMenuItem(title: title, action: #selector(self.hiddenContentMenu(_:)), keyEquivalent: "")
                item.target = self
                item.tag = shown ? 1 : 0
                menu.addItem(item)
            }
            return menu
        }
        links.attach(to: editor)
        editor.onTextChange = { [weak self] text in
            guard let self else { return }
            self.editorText = text
            self.text = text
            self.links.textChanged()
        }
        editor.onSelectionChange = { [weak self] in self?.links.selectionChanged() }
        editor.onPropertiesCollapsedChange = { collapsed in Self.propertiesExpanded = !collapsed }
        // 单独一行的 `![[笔记]]` / `![[笔记#标题]]`：框出来显示那篇（那一节由引擎自己挑；引擎 v0.10.1，用户 2026-12-02 定只在笔记里接，
        // Agent 回复 / 批注里照旧是链接）。⌘ 点框走 `onLinkClick`（kind = .wiki），和 `[[…]]` 同一条跳转。
        editor.resolveEmbed = { [weak self] target in self?.embeddedMarkdown(target) }
        // 粘贴 / 拖进来的图片（引擎 v0.8.1，用户 2026-12-02 定）：存进笔记所在源根下的 `attachments/`，正文写 `![[文件名]]`
        // （同 Agent 插图）。只读笔记（服务器镜像）不设：图片不插入。
        if !workspace.isMirrorSource(ref.sourceID) {
            editor.onPasteImageMarkdown = { [weak self] image in self?.storePastedImage(image) }
        }
        editor.resolveWiki = { [weak workspace] t in workspace?.wiki.wikiInfo(for: t) ?? MDWikiInfo() }
        // ⌘F 用系统查找栏（引擎 v0.43.0 `usesFindBar`，带替换；2026-12-13 用户定）：挂在编辑区自己的滚动视图上，
        // ⌘F / ⌥⌘F / ⌘G / ⇧⌘G / ⌘E 都交给它。窗口的菜单项落到窗格时也转过来（`performFind`）。
        editor.usesFindBar = true
        // 链到习题的 `unireader://…&ex=` 前面画做没做、对不对（2026-12-12 用户要）
        ExerciseLinkMarks.install(on: editor, workspace: workspace).store(in: &bag)
        editor.onLinkClick = { [weak self] link in
            guard let self else { return false }
            return NoteMarkdownLinks.openNoteLink(link, wiki: self.workspace.wiki) { [weak self] t in self?.openNote(t) }
        }
        editor.onAppearanceChange = { [weak self] view in
            MarkdownLook.applySystem(view.engine, appearance: view.effectiveAppearance, fontSize: self?.fontSize ?? Self.fontSize,
                                     background: MarkdownLook.noteBackground)
            view.refresh()
        }
        // 设置 →「编辑框字号」改了：当场换字号（原来的 SwiftUI 编辑器经 @AppStorage 自动跟着变）
        Prefs.changes(NoteBubble.editorFontSizeKey)
            .sink { [weak self] in
                guard let self, Self.fontSize != self.fontSize else { return }
                self.fontSize = Self.fontSize
                MarkdownLook.applySystem(self.editor.engine, appearance: self.editor.effectiveAppearance,
                                         fontSize: self.fontSize, background: MarkdownLook.noteBackground)
                self.editor.refresh()
            }
            .store(in: &bag)
        var restored = false
        editor.onLayout = { [weak self] in
            guard let self, !restored, self.editor.frame.height > 0 else { return }
            restored = true
            // 记的是「正文顶部往下滚了多少」（同改成内边距之前的口径），换回 clip 的原点要减掉现在的顶部内边距
            guard let y = ScrollMemory.shared.offsets[self.documentId], y > 0 else { return }
            let clip = self.scroll.contentView
            let inset = self.appliedTopInset
            clip.scroll(to: NSPoint(x: 0, y: max(-inset, min(y - inset, self.editor.frame.height - clip.bounds.height))))
            self.scroll.reflectScrolledClipView(clip)
        }
        // 笔记增删 / 改名 / 书库变了：`[[…]]` 全部重问（断链当场接上）
        workspace.wiki.changes
            .sink { [weak self] in
                self?.editor.reloadWiki()
                self?.reloadEmbeds(ifEmbedding: nil)   // 嵌进来的笔记新建 / 改名 / 删了
            }
            .store(in: &bag)
    }

    /// 立刻把待存的改动写下去（切标签 / 关窗 / 退出 / 导出前都要叫一次）。
    func flush() { save() }

    /// 活着的编辑区（弱引用）。MCP 读写笔记时要找「这篇此刻开在哪些编辑器里」——标签页和笔记小窗都算，
    /// 而小窗不挂在阅读窗格上，只问 `ReaderPaneController` 会漏掉它。
    private static let all = NSHashTable<MarkdownDocView>.weakObjects()

    /// 开着的笔记编辑器（标签页 + 小窗）里**还有没存盘的输入**的那几篇——服务器同步开着工作区时只绕开它们（S4）。
    /// 没有未存输入的编辑器不用绕：文件被换掉后它自己会刷新（`reloadFromDisk`，只在没有未存输入时才换）。
    /// 只绕开有未存输入的，才不至于「在这台开着看、另一台改了却一直看不到」（2026-11-03 用户实测撞上）。
    static func unsavedRefs(of workspace: WorkspaceManager) -> [NoteRef] {
        all.allObjects.filter { $0.workspace === workspace && $0.text != $0.savedText }.map(\.ref)
    }

    /// 正显示在窗口里的、编辑这一篇的编辑区（拆下来还没释放的不算）。
    static func editors(showing ref: NoteRef, in workspace: WorkspaceManager) -> [MarkdownDocView] {
        all.allObjects.filter { $0.window != nil && $0.ref == ref && $0.workspace === workspace }
    }

    /// 在 key 窗口里的那个编辑区（笔记小窗是 key 时就是它）。
    static var keyEditor: MarkdownDocView? {
        all.allObjects.first { $0.window?.isKeyWindow == true }
    }

    /// 改名 / 挪目录之前：开着这篇的编辑器（标签页 + 小窗，含刚拆下来还没释放的）先把没存的输入写下去。
    /// 不先存的话，挪走之后它们的自动保存发现旧路径上没文件了、按规矩不存（不能在旧路径上把它建回来），最后那几个字就丢了。
    static func flushEditors(showing ref: NoteRef, in workspace: WorkspaceManager) {
        for e in all.allObjects where e.ref == ref && e.workspace === workspace { e.flush() }
    }

    /// 整个源要搬走之前（引用目录转为导入）：这个源里所有开着的编辑器先存盘。
    static func flushEditors(inSource sourceID: String, in workspace: WorkspaceManager) {
        for e in all.allObjects where e.ref.sourceID == sourceID && e.workspace === workspace { e.flush() }
    }

    /// 这篇改名 / 挪了目录（`ReaderWindowController.noteMoved`）：开着它的编辑器**原地**换到新位置，不重建——
    /// 光标、滚动位置、撤销都留着。引擎那边的文档身份（`documentId`）不动，它只是个不透明的标识。
    static func noteMoved(from old: NoteRef, to new: NoteRef, in workspace: WorkspaceManager) {
        for e in all.allObjects where e.ref == old && e.workspace === workspace {
            e.ref = new
            e.links.ownKey = new.key
        }
    }

    /// 屏幕上这份编辑器的实时正文。可能比文件里领先不到自动保存的 0.8 秒；Agent/MCP 读当前视图用它。
    var currentText: String { text }

    /// MCP 已经把正文原子写入文件后，同步正在显示的编辑器，防止它稍后的自动保存把 Agent 改动盖回去。
    func applySavedText(_ text: String) {
        savedText = text
        if self.text != text { self.text = text }
    }

    /// 外部改了这篇的文件：读回来换上。
    ///
    /// 本地还有没存下去的改动（停手不到 0.8 秒）时**以本地为准**：不换，稍后自动保存照常写盘。
    /// 反过来换成外部那份的话，用户正在打的字会当着他的面消失。
    private func reloadFromDisk(ifAmong paths: Set<String>) {
        guard let url = workspace.noteURL(ref), paths.contains(NoteFileWatcher.canonicalPath(url)) else { return }
        guard let disk = workspace.noteBody(ref), disk != savedText else { return }
        guard text == savedText else {
            DiagLog.ws("[MD] \(ref.key) 外部有改动，但本地还有未保存的输入，保留本地")
            return
        }
        applySavedText(disk)
    }

    /// 同一篇在 App 里别的编辑器存了一版。规则同外部改动：本地有没存的输入就以本地为准。
    /// 自己存的那一次也会收到（`savedText` 还是旧的、正文就是这一版）——走下面那行只是把 `savedText` 对齐，无害。
    private func applySavedElsewhere(key: String, text: String) {
        guard key == ref.key, text != savedText else { return }
        guard self.text == savedText || self.text == text else { return }
        applySavedText(text)
    }

    // MARK: - 正文查找

    /// 遮住的内容（`||答案||`、`> [!hide]`）全部显示 / 全部遮住，只对这一篇（显示菜单、右键菜单）。
    func showAllHidden(_ shown: Bool) { editor.showAllHidden(shown) }
    @objc private func hiddenContentMenu(_ sender: NSMenuItem) { showAllHidden(sender.tag == 1) }

    /// 系统查找栏的一个动作（⌘F 显示、⌥⌘F 替换、下一个 / 上一个…）：焦点先给编辑区，查找栏才挂在它上面。
    func performFind(_ action: NSTextFinder.Action) {
        if window?.firstResponder !== editor { window?.makeFirstResponder(editor) }
        editor.performTextFinderAction(tag: action.rawValue)
    }

    // 下面这一套（`setSearchQuery`）不再接查找栏，只给「打开到某一段并高亮那几个字」用（目录 / 全工作区搜索的命中跳过来）。

    /// 高亮一段字（不改正文）。原来是工具栏搜索框的入口，2026-12-13 起查找换成系统查找栏（`performFind`）。
    ///
    /// 2026-12-02 起交给引擎的查找（v0.23.0，用户定「按显示出来的字找」）：跨格式的字能找到（搜「粗体English」中「**粗体**English」），
    /// 双链显示的名字（如 p.12）能搜到；隐藏的标记、链接网址、双链目标里的字不再算命中（原来自己在原文里找，这些算进命中数却画不出高亮）。
    /// 引擎负责高亮全部命中、选中第一处（从光标往后）；不分大小写。
    func setSearchQuery(_ value: String) {
        let q = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q != searchQuery else { return }
        searchQuery = q
        rebuildSearch()
    }

    func nextSearchMatch() { advanceSearch(backwards: false) }
    func previousSearchMatch() { advanceSearch(backwards: true) }

    private func rebuildSearch() {
        if searchQuery.isEmpty {
            editor.engine.findClear()
            editor.engineDidChange(scroll: false)
        } else {
            editor.engine.find(searchQuery, caseSensitive: false)
            editor.engineDidChange(scroll: true)   // 滚到选中的那一处
        }
        onSearchStateChange()
    }

    private func advanceSearch(backwards: Bool) {
        guard !searchQuery.isEmpty, editor.engine.findNext(backwards: backwards) else { return }
        editor.engineDidChange(scroll: true)
        onSearchStateChange()
    }

    // MARK: - 目录跳转

    /// 滚到正文里第 `ordinal` 个 `#` 标题（序号同 `MarkdownOutline.headings`，目录栏按它列）。
    func revealHeading(ordinal: Int) {
        let source = text as NSString
        let hs = MarkdownOutline.headings(in: text)
        guard hs.indices.contains(ordinal) else { return }
        // 第 n 行的起点
        var loc = 0, line = 0
        while line < hs[ordinal].line, loc < source.length {
            loc = NSMaxRange(source.lineRange(for: NSRange(location: loc, length: 0)))
            line += 1
        }
        guard loc < source.length else { return }
        let range = source.lineRange(for: NSRange(location: loc, length: 0))
        editor.select(NSRange(location: range.location, length: 0), scrollToVisible: false)
        editor.scrollTo(position: range.location)
        window?.makeFirstResponder(editor)
    }

    /// ⌘P 正文命中（`QUICK-OPEN-PLAN.md §8`）：停到第 `line` 行（1 起），再把 `highlight` 填进查找——
    /// 查找选中离光标最近的那一处，也就是这一段里的那个词。刚开的标签编辑区可能过一会儿才建好：找不到就隔 0.1 秒再试，最多 1 秒。
    static func reveal(_ ref: NoteRef, in workspace: WorkspaceManager, line: Int, highlight: String, attempts: Int = 10) {
        if let v = editors(showing: ref, in: workspace).first, !v.text.isEmpty {
            v.reveal(line: line, highlight: highlight)
            return
        }
        guard attempts > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            reveal(ref, in: workspace, line: line, highlight: highlight, attempts: attempts - 1)
        }
    }

    func reveal(line: Int, highlight: String) {
        let source = text as NSString
        var loc = 0, l = 1
        while l < line, loc < source.length {
            loc = NSMaxRange(source.lineRange(for: NSRange(location: loc, length: 0)))
            l += 1
        }
        loc = min(loc, source.length)
        editor.select(NSRange(location: loc, length: 0), scrollToVisible: false)
        editor.scrollTo(position: loc)
        if !highlight.isEmpty {
            // 清掉上一次的查找：同一个词再搜一次也要重新定位——引擎从刚放好的光标往后选第一处（就在这一段里）
            searchQuery = ""
            setSearchQuery(highlight)
        }
        window?.makeFirstResponder(editor)
    }

    /// `![[笔记名]]` / `![[笔记名#标题]]` 嵌进来的那篇的整篇正文（`#标题` 那一节引擎自己挑）。按名字解析同 `[[…]]`（`NoteIndex.note(for:)`
    /// 认锚点、`.md`、路径写法）；那篇开着就用编辑器里的（含没存的输入），否则读文件；找不到 = nil（引擎画划掉的名字）。
    private func embeddedMarkdown(_ target: String) -> String? {
        guard let r = workspace.wiki.note(for: target) else { return nil }
        if r == ref { return text }
        if let live = Self.editors(showing: r, in: workspace).first { return live.currentText }
        return workspace.noteBody(r)
    }

    /// 这篇里单独一行嵌进来的笔记名（`![[名字]]` / `![[名字#标题|别名]]` 取「名字」）。`![[图.png]]` 这类附件不算——
    /// 同引擎的规矩：名字没有扩展名或以 .md 结尾才展开。
    private func embeddedNoteNames() -> [String] {
        guard text.contains("![[") else { return [] }
        return text.split(separator: "\n").compactMap { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("![["), t.hasSuffix("]]"), t.count > 5 else { return nil }
            let inner = t.dropFirst(3).dropLast(2)
            let name = String(inner.split(separator: "|").first?.split(separator: "#").first ?? "")
            let ext = (name as NSString).pathExtension.lowercased()
            return ext.isEmpty || ext == "md" ? name : nil
        }
    }

    /// 嵌进来的笔记可能变了 → 让引擎重问一遍嵌入。`changed` = 存了的那一篇的 key；nil = 说不准是哪篇
    /// （外部编辑器改了文件、笔记增删改名），这篇嵌了笔记就重问。
    /// 给了 `changed` 时只在这篇真嵌了它才重问（2026-12-05 起）：自动保存每 0.8 秒发一次，原来别的笔记只要嵌了**任何**
    /// 一篇笔记，就跟着把全部嵌入重画一遍。名字按 `[[…]]` 的规矩解析（同 `embeddedMarkdown`）。
    private func reloadEmbeds(ifEmbedding changed: String?) {
        let names = embeddedNoteNames()
        guard !names.isEmpty else { return }
        if let changed, !names.contains(where: { workspace.wiki.note(for: $0)?.key == changed }) { return }
        Probe.hit(.mdReloadEmbeds)   // 让引擎重问一遍嵌入（重画嵌进来的笔记）
        editor.reloadEmbeds()
    }

    /// 一张粘贴 / 拖进来的图 → 存进附件目录，返回要插入的 `![[文件名]]`；存不进去 = nil（不插入）。
    /// 截图、浏览器里复制的图：名字用这篇笔记的名字；Finder 里的图片文件：名字用原文件名。
    private func storePastedImage(_ image: MDPastedImage) -> String? {
        let data: Data?
        let base: String
        if let url = image.fileURL {
            data = try? Data(contentsOf: url)
            base = url.deletingPathExtension().lastPathComponent
        } else {
            data = image.data
            base = ref.title
        }
        guard let data, let name = workspace.saveNoteAttachment(data, baseName: base, ext: image.fileExtension, for: ref) else {
            return nil
        }
        return "![[\(name)]]"
    }

    private func save() {
        let text = self.text
        guard !discardedUnsaved, text != savedText, !workspace.isMirrorSource(ref.sourceID) else { return }
        // 文件已经不在了（被删 / 在 App 外改了名）：别自动存——那会把它在旧路径上凭空建回来。
        guard let url = workspace.noteURL(ref), FileManager.default.fileExists(atPath: url.path) else {
            DiagLog.ws("[MD] \(ref.key) 文件已不在，不自动保存")
            return
        }
        do {
            try workspace.saveNoteBody(ref, text: text)
            savedText = text
            setSaveError(nil)
        } catch {
            // 没存上（盘满、没权限）：正文留在编辑器里，窗格顶上说原因、给「重试」；之后再打字也会接着试
            setSaveError(error)
        }
    }

    private func setSaveError(_ error: Error?) {
        saveError = error
        if let error { failureBar.show(error) }
        guard failureBar.isHidden != (error == nil) else { return }
        failureBar.isHidden = error == nil
        needsLayout = true
    }

    /// 存盘失败过、而且编辑器里的正文还没落盘（关窗前要问一句）。
    var hasUnsavedFailure: Bool { saveError != nil && !discardedUnsaved && text != savedText }

    /// 某扇窗口（nil = 所有窗口）里存盘失败、还有没落盘正文的编辑区。
    static func unsavedAfterFailure(in window: NSWindow?) -> [MarkdownDocView] {
        all.allObjects.filter { $0.hasUnsavedFailure && (window == nil || $0.window === window) }
    }

    /// 某扇窗口（nil = 所有开在窗口里的）的编辑区先把还在 800ms 等待里的那几个字当场存一次，再交出存盘失败、还有没落盘正文的那几个。
    private static func saveAndCollectUnsaved(in window: NSWindow?) -> [MarkdownDocView] {
        for e in all.allObjects where window == nil ? e.window != nil : e.window === window { e.save() }
        return unsavedAfterFailure(in: window)
    }

    /// 这扇窗口里有存盘失败、还没落盘的正文：这个标签的内容不能换掉——换掉 = 编辑区拆掉、正文就没了。
    /// 「同一目录共用一个标签」换内容之前问它，有就改开新标签（`TabsModel.openShared`，清理方案 P0-45）。
    static func holdsUnsavedText(in window: NSWindow) -> Bool { !saveAndCollectUnsaved(in: window).isEmpty }

    /// 这扇窗口里开着的编辑区（自测用）。
    static func selfTestEditors(in window: NSWindow) -> [MarkdownDocView] { all.allObjects.filter { $0.window === window } }
    /// 编辑区此刻能不能改字（自测用：服务器镜像里的笔记只读）。
    var selfTestEditable: Bool { editor.engine.isEditable }
    /// 自测：编辑区本身与 `[[` 候选。
    var selfTestEditor: MarkdownEditorView { editor }
    var selfTestLinks: NoteLinkCompleter { links }

    /// 关窗前（`windowShouldClose`）：有没存上的笔记就以 sheet 问一句——重试 / 取消 / 不存储并关闭。
    /// 返回 true = 没什么要问的，直接关；false = 已经在问了，用户选了关（或重试都存上了）再调 `close`。
    static func askBeforeClosing(_ window: NSWindow, close: @escaping () -> Void) -> Bool {
        let pending = saveAndCollectUnsaved(in: window)
        guard !pending.isEmpty else { return true }
        unsavedAlert(pending, destructive: L("Close Without Saving")).beginSheetModal(for: window) { resp in
            if settle(pending, resp) { close() }
        }
        return false
    }

    /// 退出前（`applicationShouldTerminate`）：同上，当场问（退出时没有哪扇窗口是主角）。返回 true = 可以退。
    static func confirmQuit() -> Bool {
        let pending = saveAndCollectUnsaved(in: nil)
        guard !pending.isEmpty else { return true }
        return settle(pending, unsavedAlert(pending, destructive: L("Quit Anyway")).runModal())
    }

    private static func unsavedAlert(_ pending: [MarkdownDocView], destructive: String) -> NSAlert {
        let a = NSAlert()
        a.messageText = L("Some notes haven’t been saved")
        let lines = pending.map { String(format: L("“%@”: %@"), $0.ref.title, $0.saveError?.localizedDescription ?? "") }
        a.informativeText = lines.joined(separator: "\n") + "\n\n" + L("If you close now, the changes that weren’t saved are lost.")
        a.addButton(withTitle: L("Try Again"))
        a.addButton(withTitle: L("Cancel"))
        a.addButton(withTitle: destructive).hasDestructiveAction = true
        return a
    }

    /// 用户的选择：重试（都存上了才算可以关）/ 取消 / 不要了。返回 true = 可以关。
    private static func settle(_ pending: [MarkdownDocView], _ resp: NSApplication.ModalResponse) -> Bool {
        switch resp {
        case .alertFirstButtonReturn:
            for e in pending { e.save() }
            return pending.allSatisfy { !$0.hasUnsavedFailure }
        case .alertThirdButtonReturn:
            for e in pending { e.discardedUnsaved = true }
            return true
        default:
            return false
        }
    }

    private func openNote(_ target: LinkTarget) {
        save()                       // 跳走之前先落盘，别把这一篇最后几个字留在内存里
        onOpenNote(target)
    }

    /// 工具栏副标题上的路径（`ReaderWindowController.refreshTitle`）：引用源在路径前面标上它叫什么，一眼能看出这篇是外部目录里的；
    /// 服务器镜像再注明只读。
    static func displayPath(_ ref: NoteRef, in workspace: WorkspaceManager) -> String {
        let sourceName = workspace.noteSource(id: ref.sourceID)?.name ?? ""
        var path = sourceName.isEmpty ? ref.relPath : "\(sourceName)/\(ref.relPath)"
        if workspace.isMirrorSource(ref.sourceID) { path += " · " + L("Server mirror · read-only") }
        return path
    }

    /// 离开窗口前记下滚到哪儿了（切回来新建的那份排完版滚回去，见 `configureEditor`）。
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { links.close() }   // 候选列表是子窗口，别留在原窗口上
        if newWindow == nil, window != nil, scroll.contentView.bounds.height > 0 {
            let y = scroll.contentView.bounds.origin.y + appliedTopInset   // 从正文顶部算起（见 `configureEditor` 里的恢复）
            ScrollMemory.shared.offsets[documentId] = y
            // 改过名的话（`noteMoved`），下次重建用的是新名字的身份：两份都记，切回来才找得到
            let live = "md-\(ref.key)"
            if live != documentId { ScrollMemory.shared.offsets[live] = y }
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { save() }   // 切标签 / 关窗
    }

    override func layout() {
        super.layout()
        scroll.frame = bounds
        // 没存上的提示条挂在工具栏下沿，正文再往下让出它的高度
        let barHeight = failureBar.isHidden ? 0 : failureBar.height(forWidth: bounds.width)
        failureBar.frame = NSRect(x: 0, y: topInset, width: bounds.width, height: barHeight)
        let top = topInset + barHeight
        guard top != appliedTopInset else { return }
        // 内边距从 a 换成 b：clip 原点同时挪 a − b，工具栏下沿那一行还是原来那一行（在最顶上的仍停在最顶上）
        let clip = scroll.contentView
        let y = clip.bounds.origin.y - (top - appliedTopInset)
        scroll.contentInsets = NSEdgeInsets(top: top, left: 0, bottom: 0, right: 0)
        appliedTopInset = top
        clip.scroll(to: NSPoint(x: 0, y: max(-top, y)))
        scroll.reflectScrolledClipView(clip)
    }

    /// 测试看：提示条显不显示、写的是什么。
    var failureMessage: String? { failureBar.isHidden ? nil : failureBar.message }

    override var isFlipped: Bool { true }
}
