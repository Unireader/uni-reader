import AppKit
import UniCore

/// ⌘P 快速打开（`QUICK-OPEN-PLAN.md`，用户 2026-10-31 要的「像聚焦搜索那样」）：浮在**当前窗口上方居中**的一块玻璃，
/// 上面一个大号输入框、下面是结果；搜当前窗口工作区里的 PDF / Markdown 笔记 / 画板 / 习题 / 目录项 / 正文。
///
/// 2026-12-02 照 Spotlight 重做（§8，用户：「现在匹配的太乱了」「参考 spotlight 的方案」）：
/// - 结果**按类别分组**，组头是系统的分组行（滚动时吸顶）：最佳匹配 / PDF / Markdown 笔记 / 画板 / 习题 / 目录 / 正文；
///   每组先列几条，组头「显示更多」展开（匹配与分组在 `QuickOpenMatch`）；
/// - 输入框右边四枚玻璃圆钮 = 搜索范围（文件名 / 正文 / 目录 / 习题，⌘1–⌘4，再按一次回到全部），选中时左边的放大镜换成那一类的图标；
/// - 正文 = 全工作区搜索索引（`SearchIndex`：PDF 每页文字、笔记、批注），停手 0.15 秒再查，结果回来接在最后一组；
/// - 输入里也认 `kind:pdf`、`name:…`（Spotlight 的写法），见 `QuickOpenMatch.parse`。
///
/// - 外观全用系统件：`NSGlassEffectView`（系统玻璃）+ 无边框输入框 + 玻璃按钮 + `.inset` 表格的系统选中样式与分组行 + SF Symbols。
///   玻璃上的字一律 `labelColor`，层级用字号区分（红线④）。
/// - 是阅读窗的子窗口（跟着窗口走），能成为 key（要打字）；失去 key（点了别处 / 切走 App）就收起。
/// - 键盘：↑↓（⌃P / ⌃N）选、⌘↑ / ⌘↓ 跳到上 / 下一组、回车打开、⌘1–⌘4 换范围；
///   Esc：先清输入，再退出范围，再收起；输入框空着时按删除键 = 退出范围；再按一次 ⌘P 收起；鼠标单击一行直接打开。
/// - 打开 = 侧栏单击那一行（`TabsModel.open` / `openMarkdown` / `openBoard` / `openExercises`）；正文命中跳到那一页 / 那一行并填好查找。
@MainActor
final class QuickOpenController: NSObject, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    typealias Mode = QuickOpenMatch.Mode
    typealias Section = QuickOpenMatch.Section

    static let shared = QuickOpenController()

    static let width: CGFloat = 640
    static let searchHeight: CGFloat = 54
    static let rowHeight: CGFloat = 44
    static let headerHeight: CGFloat = 28
    static let maxListHeight: CGFloat = 8 * 44 + 12
    static let cornerRadius: CGFloat = 22
    static let modeButtonSize: CGFloat = 30
    static let modeButtonGap: CGFloat = 6

    /// 列表的一行：组头或一条结果。
    enum Row: Equatable {
        case header(Section, total: Int, shown: Int)
        case item(QuickOpenItem)

        var item: QuickOpenItem? { if case .item(let i) = self { return i }; return nil }
    }

    private let panel: Panel
    private let content = FlippedView()
    private let icon = NSImageView()
    let field = NSTextField()
    private var modeButtons: [NSButton] = []
    private let separator = NSBox()
    private let scroll = NSScrollView()
    private let table = ClickTableView()
    private let emptyLabel = NSTextField(labelWithString: L("No Results"))
    private weak var reader: ReaderWindowController?
    /// = `light` + `heavy`。
    private var all: [QuickOpenItem] = []
    /// 与 `all` 一一对应的已规整可搜内容（弹出后 / 目录到位时算一遍，打字时只比字符串）。
    private var allFields: [QuickOpenMatch.Fields] = []
    /// 文件和习题组（少，主线程上弹出后的下一拍算；规整结果按条目记在 `fieldsMemo`）。
    private var light: [QuickOpenItem] = []
    private var lightFields: [QuickOpenMatch.Fields] = []
    /// 目录项和单道题（几千条，后台建；按工作区记在 `heavyCache`）。
    private var heavy: [QuickOpenItem] = []
    private var heavyFields: [QuickOpenMatch.Fields] = []
    private var fieldsMemo: [FieldsKey: QuickOpenMatch.Fields] = [:]
    /// 按工作区身份作键（库里的 workspace id）：原来用对象地址，工作区关了再开另一个、地址复用时先显示上一个工作区的条目（P0-27）。
    private var heavyCache: [String: HeavyCache] = [:]
    /// 每次弹出 / 重取 +1：晚到的后台结果对不上就只进缓存、不动界面。
    private var loadGeneration = 0
    private(set) var rows: [Row] = []
    /// 当前搜索范围（nil = 全部）。每次弹出回到全部。
    private(set) var mode: Mode?
    /// 点过「显示更多」的组。换范围 / 重新弹出时清掉。
    private var expanded: Set<Section> = []

    private struct FieldsKey: Hashable {
        var kind: QuickOpenMatch.Kind
        var name: String
        var context: String
        var keys: [String]
        var aliases: [String]
        var pinyin: Bool
        var fuzzy: Bool
        var needsOwnHit: Bool
        init(_ i: QuickOpenItem) {
            kind = i.kind; name = i.matchName ?? i.title; context = i.context; keys = i.keys; aliases = i.aliases
            pinyin = i.pinyin; fuzzy = i.fuzzy; needsOwnHit = i.needsOwnHit
        }
    }

    private struct HeavyCache {
        var input: QuickOpenItem.HeavyInput
        var items: [QuickOpenItem]
        var fields: [QuickOpenMatch.Fields]
    }

    // 正文（搜索索引）
    private var contentItems: [QuickOpenItem] = []
    private var contentKey: String?
    private var contentTask: Task<Void, Never>?
    private var contentPending = false
    private var indexBuilding = false
    private var indexKicked = false

    /// 能成为 key（要打字）的无边框浮窗。⌘P（或用户改成的那个键）在这里先截下来收起自己——
    /// 不走菜单那条路：菜单发的通知只有 key 阅读窗认领，面板是 key 时没人接。⌘1–⌘4 换搜索范围也在这里截。
    private final class Panel: NSPanel {
        var onToggleKey: (() -> Void)?
        var onModeKey: ((Int) -> Void)?
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if let c = KeyCombo(event: event), c == Shortcuts.shared.combo(for: .quickOpen) {
                onToggleKey?()
                return true
            }
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
               let ch = event.charactersIgnoringModifiers, let n = Int(ch), (1...Mode.allCases.count).contains(n) {
                onModeKey?(n - 1)
                return true
            }
            return super.performKeyEquivalent(with: event)
        }
    }

    /// 从上往下排版（搜索行在顶上，高度随结果变时顶边不动）。
    final class FlippedView: NSView {
        override var isFlipped: Bool { true }
    }

    /// 焦点一直在输入框里，表格不当第一响应者；单击一行就打开。
    private final class ClickTableView: NSTableView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    /// 表格不是第一响应者，系统会把选中行画成灰的「非活动」样式；这里始终按活动样式画（同 `AgentMentionPopup`）。
    private final class RowView: NSTableRowView {
        override var isEmphasized: Bool { get { true } set {} }
    }

    override init() {
        panel = Panel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: Self.searchHeight),
                      styleMask: [.borderless], backing: .buffered, defer: true)
        super.init()
        panel.isReleasedWhenClosed = false
        panel.hasShadow = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.delegate = self
        panel.onToggleKey = { [weak self] in self?.close() }
        panel.onModeKey = { [weak self] i in self?.toggleMode(Mode(rawValue: i)) }

        let glass = NSGlassEffectView()
        glass.cornerRadius = Self.cornerRadius
        glass.contentView = content
        // 外面再包一层按同一圆角裁剪的容器：无边框透明窗口的阴影按窗口里画出的形状算，玻璃是系统合成的，
        // 不裁的话四个角会被当成方的，圆角外露出一圈方角（用户 2026-11-28 截图报「四周有瑕疵」）
        let clip = NSView()
        clip.wantsLayer = true
        clip.layer?.cornerRadius = Self.cornerRadius
        clip.layer?.cornerCurve = .continuous
        clip.layer?.masksToBounds = true
        glass.frame = clip.bounds
        glass.autoresizingMask = [.width, .height]
        clip.addSubview(glass)
        panel.contentView = clip

        icon.contentTintColor = .labelColor
        content.addSubview(icon)

        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 20)
        field.textColor = .labelColor
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = self
        field.toolTip = L("Tip: kind:pdf, kind:note or kind:board shows one format only; name:… matches names only")
        content.addSubview(field)

        // 范围按钮：系统玻璃圆钮（红线③），选中的那枚用强调色（tintProminence = .primary）
        for m in Mode.allCases {
            let b = NSButton(image: Self.symbol(Self.modeSymbol(m), size: 14) ?? NSImage(), target: self, action: #selector(modeClicked(_:)))
            b.bezelStyle = .glass
            b.borderShape = .circle
            b.imagePosition = .imageOnly
            b.tag = m.rawValue
            b.toolTip = Self.modeTip(m)
            b.setAccessibilityLabel(Self.modeTip(m))
            content.addSubview(b)
            modeButtons.append(b)
        }

        separator.boxType = .separator
        content.addSubview(separator)

        let col = NSTableColumn(identifier: .init("item"))
        table.addTableColumn(col)
        table.headerView = nil
        table.style = .inset
        table.backgroundColor = .clear
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        table.refusesFirstResponder = true
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        content.addSubview(scroll)

        emptyLabel.font = .systemFont(ofSize: 14)
        emptyLabel.textColor = .labelColor
        emptyLabel.alignment = .center
        emptyLabel.lineBreakMode = .byTruncatingTail
        content.addSubview(emptyLabel)
        syncModeUI()
    }

    var isShown: Bool { panel.isVisible }

    // MARK: 开 / 关

    /// ⌘P：开着就收起，否则在这扇阅读窗上方居中弹出（每次弹出现取一遍工作区里的东西）。
    func toggle(for c: ReaderWindowController) {
        if panel.isVisible { close(); return }
        show(for: c)
    }

    /// 在这扇阅读窗上方弹出（已经开着就换到这扇、清空重来）。新建标签（⌘N / ⌘T / 标签栏「+」）也用它。
    func show(for c: ReaderWindowController) {
        if panel.isVisible { close() }
        guard let win = c.window else { return }
        reader = c
        field.stringValue = ""
        mode = nil
        expanded = []
        resetContent()
        indexKicked = false
        syncModeUI()
        // 弹出时不算条目：先空着把面板摆出来，下一拍再取（`reload`）
        loadGeneration += 1
        all = []; allFields = []; light = []; lightFields = []; heavy = []; heavyFields = []
        rows = []
        table.reloadData()
        // 顶边：窗口顶往下约六分之一（至少让开工具栏），左右居中；放不进屏幕就往里挪
        let wf = win.frame
        let w = min(Self.width, max(360, wf.width - 48))
        let top = wf.maxY - max(80, wf.height * 0.16)
        var x = wf.midX - w / 2
        if let screen = (win.screen ?? NSScreen.main)?.visibleFrame {
            x = min(max(x, screen.minX + 8), screen.maxX - w - 8)
        }
        panel.setFrame(NSRect(x: x, y: top - Self.searchHeight, width: w, height: Self.searchHeight), display: false)
        if panel.parent !== win {
            panel.parent?.removeChildWindow(panel)
            win.addChildWindow(panel, ordered: .above)
        }
        resize()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
        refreshShadow()
        let gen = loadGeneration
        DispatchQueue.main.async { [weak self, weak c] in
            guard let self, let c, self.panel.isVisible, self.reader === c, self.loadGeneration == gen else { return }
            self.reload(keepSelection: true)
        }
    }

    /// 收起，焦点交还给原来那扇阅读窗。
    func close() {
        guard panel.isVisible else { return }
        contentTask?.cancel()
        let parent = panel.parent
        parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        parent?.makeKey()
    }

    func windowDidResignKey(_ notification: Notification) { close() }

    // MARK: 范围

    static func modeSymbol(_ m: Mode?) -> String {
        switch m {
        case nil: return "magnifyingglass"
        case .files?: return "doc.on.doc"
        case .content?: return "text.magnifyingglass"
        case .toc?: return "list.bullet"
        case .exercises?: return "questionmark.square"
        }
    }

    static func modeTip(_ m: Mode) -> String {
        switch m {
        case .files: return L("File Names (⌘1)")
        case .content: return L("Text (⌘2)")
        case .toc: return L("Contents (⌘3)")
        case .exercises: return L("Exercises (⌘4)")
        }
    }

    static func placeholder(_ m: Mode?) -> String {
        switch m {
        case nil: return L("Search files, text, contents and exercises")
        case .files?: return L("Search file names")
        case .content?: return L("Search the text of PDFs, notes and annotations")
        case .toc?: return L("Search contents")
        case .exercises?: return L("Search exercises")
        }
    }

    private static func symbol(_ name: String, size: CGFloat) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .regular))
    }

    @objc private func modeClicked(_ sender: NSButton) {
        toggleMode(Mode(rawValue: sender.tag))
        panel.makeFirstResponder(field)
    }

    /// 换到这个范围；已经是它 = 回到全部。
    func toggleMode(_ m: Mode?) {
        setMode(m == mode ? nil : m)
    }

    func setMode(_ m: Mode?) {
        guard m != mode else { return }
        mode = m
        expanded = []
        syncModeUI()
        refilter()
    }

    private func syncModeUI() {
        icon.image = Self.symbol(Self.modeSymbol(mode), size: 18)
        field.placeholderString = Self.placeholder(mode)
        for b in modeButtons {
            let on = b.tag == mode?.rawValue
            b.state = on ? .on : .off
            b.tintProminence = on ? .primary : .automatic
            b.contentTintColor = on ? nil : .labelColor
        }
    }

    // MARK: 过滤 / 排版

    /// 重取工作区里的全部条目。文件和习题组当场取（规整结果按条目记住）；目录项和单道题主线程只取原料，
    /// 条目在后台建、按工作区缓存：有缓存先用缓存，后台对一遍原料，变了才重建、换上（2026-12-04，`QUICK-OPEN-PLAN.md §9`）。
    /// PDF 自带目录在后台解析，到位后再进来一次（保住当前选中的那条）。
    private func reload(keepSelection: Bool) {
        guard let c = reader else { return }
        let ws = c.workspace
        loadGeneration += 1
        let gen = loadGeneration
        light = QuickOpenItem.all(in: ws)
        if fieldsMemo.count > 20_000 { fieldsMemo = [:] }
        lightFields = light.map { item in
            let key = FieldsKey(item)
            if let f = fieldsMemo[key] { return f }
            let f = item.fields
            fieldsMemo[key] = f
            return f
        }
        let toc = QuickOpenTOCCache.shared.entries(in: ws) { [weak self, weak c] in
            guard let self, let c, self.panel.isVisible, self.reader === c else { return }
            self.reload(keepSelection: true)
        }
        let input = QuickOpenItem.heavyInput(in: ws, toc: toc)
        let wsKey = ws.store?.workspaceId ?? ws.folder?.path ?? ""
        let cached = heavyCache[wsKey]
        if let cached { heavy = cached.items; heavyFields = cached.fields }
        combine()
        refilter(keepSelection: keepSelection)
        Task.detached(priority: .userInitiated) { [weak self, weak c] in
            if let cached, cached.input == input { return }
            let items = QuickOpenItem.heavyItems(input)
            let fields = items.map(\.fields)
            await MainActor.run {
                guard let self else { return }
                self.heavyCache[wsKey] = HeavyCache(input: input, items: items, fields: fields)
                guard let c, self.loadGeneration == gen, self.panel.isVisible, self.reader === c else { return }
                self.heavy = items
                self.heavyFields = fields
                self.combine()
                self.refilter(keepSelection: true)
            }
        }
    }

    private func combine() {
        all = light + heavy
        allFields = lightFields + heavyFields
    }

    private func refilter(keepSelection: Bool = false) {
        let q = QuickOpenMatch.parse(field.stringValue)
        updateContent(q)
        rebuildRows(q, keepSelection: keepSelection)
    }

    /// 这一组列几条：全部里每组先列几条（最佳匹配 1 条），点了「显示更多」或选了范围 = 全列。
    private func cap(_ s: Section, browsing: Bool) -> Int {
        if mode != nil || expanded.contains(s) { return 500 }
        switch s {
        case .top: return 1
        case .recent: return browsing ? 20 : 5
        case .exercises: return browsing ? 8 : 5
        default: return 5
        }
    }

    private func rebuildRows(_ q: QuickOpenMatch.Query, keepSelection: Bool) {
        let prev = keepSelection ? selectedItem : nil
        var groups: [(section: Section, items: [QuickOpenItem], total: Int)] = []
        if q.isEmpty {
            groups = browse(q)
        } else {
            for g in QuickOpenMatch.groups(allFields, query: q, mode: mode, topHit: mode == nil,
                                           limit: { self.cap($0, browsing: false) }) {
                groups.append((g.section, g.items.map { all[$0] }, g.total))
            }
            if QuickOpenMatch.contentKinds(q, mode: mode) != nil, !contentItems.isEmpty {
                groups.append((.content, Array(contentItems.prefix(cap(.content, browsing: false))), contentItems.count))
            }
        }
        rows = groups.flatMap { g in [Row.header(g.section, total: g.total, shown: g.items.count)] + g.items.map(Row.item) }
        table.reloadData()
        // 先定结果区的高再滚：弹出时结果区高 0（条目下一拍才取），在 0 高里「滚到可见」会把整列推下去，组头吸顶盖住第一行
        resize()
        let row = prev.flatMap { p in rows.firstIndex(of: .item(p)) } ?? rows.firstIndex { $0.item != nil }
        if let row {
            table.selectRowIndexes([row], byExtendingSelection: false)
            reveal(row)
        } else {
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    /// 把这一行滚进可见区。组头吸顶（分组行），顶上总压着一个组头高：往上滚时给它让出位置，
    /// 组里第一行就连组头一起露出来；`scrollRowToVisible` 不知道吸顶的组头，会把行停在组头底下。
    private func reveal(_ row: Int) {
        let r = table.rect(ofRow: row)
        let clip = scroll.contentView
        var origin = clip.bounds.origin
        if !rows[..<row].contains(where: { $0.item != nil }) {
            origin.y = 0   // 第一组的第一行：滚到最顶（连表格样式自带的上边距）
        } else if r.minY - Self.headerHeight < origin.y {
            origin.y = max(0, r.minY - Self.headerHeight)
        } else if r.maxY > origin.y + clip.bounds.height {
            origin.y = r.maxY - clip.bounds.height
        } else {
            return
        }
        clip.scroll(to: origin)
        scroll.reflectScrolledClipView(clip)
    }

    /// 没输入（或只写了 `kind:`）：最近打开的文件、习题各组；选了目录范围 = 当前这本书的目录。
    private func browse(_ q: QuickOpenMatch.Query) -> [(section: Section, items: [QuickOpenItem], total: Int)] {
        let kinds = QuickOpenMatch.itemKinds(q, mode: mode)
        let narrowed = kinds != nil
        var out: [(section: Section, items: [QuickOpenItem], total: Int)] = []
        let fileKinds: Set<QuickOpenMatch.Kind> = [.pdf, .markdown, .board]
        let files = all.filter { fileKinds.contains($0.kind) && (kinds?.contains($0.kind) ?? true) }
        if !files.isEmpty {
            out.append((.recent, Array(files.prefix(narrowed ? 500 : cap(.recent, browsing: true))), files.count))
        }
        if kinds?.contains(.exerciseGroup) ?? true {
            let groups = all.filter { $0.kind == .exerciseGroup }
            if !groups.isEmpty {
                out.append((.exercises, Array(groups.prefix(narrowed ? 500 : cap(.exercises, browsing: true))), groups.count))
            }
        }
        if kinds?.contains(.toc) == true, let id = reader?.tabs.tab.docID {
            let toc = all.filter { if case .toc(let d, _, _, _) = $0.target { return d == id }; return false }
            if !toc.isEmpty { out.append((.toc, toc, toc.count)) }
        }
        return out
    }

    /// 结果区为空时那一行字；nil = 不显示结果区。
    private var emptyMessage: String? {
        guard rows.isEmpty else { return nil }
        let q = QuickOpenMatch.parse(field.stringValue)
        if q.isEmpty {
            switch mode {
            case .content?: return L("Type words to find in PDFs, notes and annotations")
            case .toc?: return L("Open a PDF to browse its contents here, or type to search all contents")
            default: return field.stringValue.isEmpty ? nil : L("No Results")
            }
        }
        return contentPending ? L("Searching…") : L("No Results")
    }

    /// 结果区的高：各行高度相加（最多约 8 行，再多就滚）；空着有提示 = 一行；没输入也没东西 = 不显示。
    var listHeight: CGFloat {
        if !rows.isEmpty {
            let h = rows.reduce(CGFloat(0)) { $0 + ($1.item == nil ? Self.headerHeight : Self.rowHeight) }
            return min(h + 12, Self.maxListHeight)
        }
        return emptyMessage == nil ? 0 : Self.rowHeight
    }

    /// 高度随结果变，顶边不动。
    private func resize() {
        let list = listHeight
        let h = Self.searchHeight + (list > 0 ? 1 + list : 0)
        var f = panel.frame
        f.origin.y = f.maxY - h
        f.size.height = h
        panel.setFrame(f, display: true)
        layoutContent(width: f.width)
        refreshShadow()
    }

    /// 阴影按窗口内容的形状算、且不会自己跟着变：改了高度 / 刚弹出都要重算。当场算一次，
    /// 下一拍玻璃画好了再算一次（当场那次用的可能还是旧画面）。
    private func refreshShadow() {
        panel.invalidateShadow()
        DispatchQueue.main.async { [weak self] in self?.panel.invalidateShadow() }
    }

    /// 摆各部件（`content` 是翻转坐标，从上往下）。离屏测试直接调它。
    func layoutContent(width: CGFloat) {
        let list = listHeight
        let h = Self.searchHeight + (list > 0 ? 1 + list : 0)
        content.frame = NSRect(x: 0, y: 0, width: width, height: h)
        icon.frame = NSRect(x: 18, y: (Self.searchHeight - 24) / 2, width: 24, height: 24)
        let s = Self.modeButtonSize, gap = Self.modeButtonGap
        let buttonsWidth = CGFloat(modeButtons.count) * s + CGFloat(max(0, modeButtons.count - 1)) * gap
        var x = width - 14 - buttonsWidth
        for b in modeButtons {
            b.frame = NSRect(x: x, y: (Self.searchHeight - s) / 2, width: s, height: s)
            x += s + gap
        }
        let fh = ceil(field.intrinsicContentSize.height)
        field.frame = NSRect(x: 52, y: (Self.searchHeight - fh) / 2, width: max(60, width - 52 - 14 - buttonsWidth - 10), height: fh)
        separator.isHidden = list == 0
        separator.frame = NSRect(x: 0, y: Self.searchHeight, width: width, height: 1)
        let listRect = NSRect(x: 0, y: Self.searchHeight + 1, width: width, height: list)
        scroll.isHidden = rows.isEmpty
        scroll.frame = listRect
        let message = emptyMessage
        emptyLabel.isHidden = message == nil
        emptyLabel.stringValue = message ?? ""
        let lh = ceil(emptyLabel.intrinsicContentSize.height)
        emptyLabel.frame = NSRect(x: 16, y: listRect.minY + (list - lh) / 2, width: width - 32, height: lh)
    }

    // MARK: 正文（搜索索引）

    private func resetContent() {
        contentTask?.cancel()
        contentTask = nil
        contentItems = []
        contentKey = nil
        contentPending = false
        indexBuilding = false
    }

    /// 按这次的输入决定要不要查正文；要查就停手 0.15 秒再查，结果回来重排（保住选中的那条）。
    /// 上一轮的结果留到新结果回来再换（打字时不一闪一闪）。
    private func updateContent(_ q: QuickOpenMatch.Query) {
        guard let kinds = QuickOpenMatch.contentKinds(q, mode: mode), let c = reader,
              q.pieces.reduce(0, { $0 + $1.whole.count }) >= (mode == .content ? 1 : 2) else {
            resetContent()
            return
        }
        let limit = mode == .content ? 100 : 30
        let key = q.text + "|" + kinds.sorted().joined(separator: ",") + "|\(limit)"
        guard key != contentKey else { return }
        contentKey = key
        contentTask?.cancel()
        let ws = c.workspace
        guard let id = SearchSources.indexID(ws), let index = try? SearchIndex.shared(workspaceID: id) else {
            contentPending = false
            return
        }
        contentPending = true
        if !indexKicked {
            // 索引在后台对一遍（不等）：刚改的笔记 / 新加的批注也能搜到
            indexKicked = true
            let sources = SearchSources.all(for: ws)
            Task { _ = await index.refresh(sources, budget: 0, embedder: SemanticSearchSettings.current()) }
        }
        let text = q.text
        // 打开后填进查找框的词：输入里最长的那一段（查找框按整串找，多段拼起来找不到）
        let term = text.split(whereSeparator: { $0.isWhitespace }).map(String.init).max { $0.count < $1.count } ?? text
        contentTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            let r = await index.keyword(text, filter: .init(kinds: kinds), limit: limit)
            let building = await index.progress.building
            guard let self, !Task.isCancelled, self.contentKey == key else { return }
            // 「每个词都要出现」没有结果时索引会退回「任一词」——⌘P 不要这种（同 Spotlight：每个词都要中）
            self.contentItems = r.relaxed ? [] : r.hits.compactMap { QuickOpenItem.content($0, in: ws, terms: r.terms, term: term) }
            self.contentPending = false
            self.indexBuilding = building
            self.rebuildRows(QuickOpenMatch.parse(self.field.stringValue), keepSelection: true)
        }
    }

    // MARK: 键盘

    func controlTextDidChange(_ obj: Notification) { refilter() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.moveUp(_:)): move(-1); return true
        case #selector(NSResponder.moveDown(_:)): move(1); return true
        case #selector(NSResponder.moveToBeginningOfDocument(_:)): jumpSection(-1); return true
        case #selector(NSResponder.moveToEndOfDocument(_:)): jumpSection(1); return true
        case #selector(NSResponder.insertNewline(_:)):
            if let item = selectedItem { open(item) }
            return true
        case #selector(NSResponder.deleteBackward(_:)):
            // 输入框空着时按删除键 = 退出范围（同 Spotlight）
            if field.stringValue.isEmpty, mode != nil { setMode(nil); return true }
            return false
        case #selector(NSResponder.cancelOperation(_:)):
            // Esc：先清输入，再退出范围，最后收起
            if !field.stringValue.isEmpty {
                field.stringValue = ""
                refilter()
            } else if mode != nil {
                setMode(nil)
            } else {
                close()
            }
            return true
        default: return false
        }
    }

    private var selectedItem: QuickOpenItem? {
        rows.indices.contains(table.selectedRow) ? rows[table.selectedRow].item : nil
    }

    private func select(_ row: Int) {
        table.selectRowIndexes([row], byExtendingSelection: false)
        reveal(row)
    }

    /// ↑ / ↓：在结果行之间循环移动（跳过组头）。
    private func move(_ delta: Int) {
        let items = rows.indices.filter { rows[$0].item != nil }
        guard !items.isEmpty else { return }
        let cur = items.firstIndex(of: table.selectedRow) ?? (delta > 0 ? -1 : 0)
        select(items[((cur + delta) % items.count + items.count) % items.count])
    }

    /// ⌘↓ / ⌘↑：跳到下一组 / 上一组的第一条（同 Spotlight）。
    private func jumpSection(_ delta: Int) {
        let firsts = rows.indices.filter { i in rows[i].item != nil && (i == 0 || rows[i - 1].item == nil) }
        guard !firsts.isEmpty else { return }
        let sel = table.selectedRow
        let cur = firsts.lastIndex { $0 <= sel } ?? 0
        let next = max(0, min(firsts.count - 1, cur + delta))
        select(firsts[next])
    }

    @objc private func clicked() {
        guard rows.indices.contains(table.clickedRow), let item = rows[table.clickedRow].item else { return }
        open(item)
    }

    @objc private func toggleExpanded(_ sender: NSButton) {
        guard let s = Section(rawValue: sender.tag) else { return }
        if expanded.contains(s) { expanded.remove(s) } else { expanded.insert(s) }
        rebuildRows(QuickOpenMatch.parse(field.stringValue), keepSelection: true)
        panel.makeFirstResponder(field)
    }

    /// 同侧栏单击那一行。先收起（焦点回到阅读窗）再开。
    private func open(_ item: QuickOpenItem) {
        guard let c = reader else { close(); return }
        close()
        switch item.target {
        case .document(let id): _ = c.tabs.open(id)
        case .markdown(let ref): c.tabs.openMarkdown(ref)
        case .board(let id): c.tabs.openBoard(id)
        case .exercises(let scope): c.tabs.openExercises(scope)
        case .exercise(let id, let scope):
            _ = try? AppDelegate.shared?.showExercises(scope, at: id, mode: nil, in: c.workspace, window: c, activate: false)
        case .toc(let id, let page, let frac, let label):
            c.tabs.open(id).session.jump(page: page, frac: frac, kind: .toc, label: label)
        case .page(let id, let page, let term):
            // 同 Spotlight 打开 PDF 时带上搜索词：先跳到这一页，再把词填进查找——查找会停到离当前位置最近的那一处（就在这一页）
            let s = c.tabs.open(id).session
            s.jump(page: page, frac: 0, kind: .search, label: term, origin: "search")
            if !term.isEmpty {
                s.searchQuery = term
                s.scheduleSearch()
            }
        case .notePlace(let ref, let line, let term):
            c.tabs.openMarkdown(ref)
            MarkdownDocView.reveal(ref, in: c.workspace, line: line, highlight: term)
        case .annotation(let id, let page, _):
            c.tabs.open(id).session.jump(page: page, frac: 0, kind: .list)
        }
    }

    // MARK: 表格

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { rows[row].item == nil }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        rows[row].item == nil ? Self.headerHeight : Self.rowHeight
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { rows[row].item != nil }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        rows[row].item == nil ? NSTableRowView() : RowView()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .item(let item):
            let cell = (tableView.makeView(withIdentifier: Cell.id, owner: nil) as? Cell) ?? Cell()
            cell.show(item)
            return cell
        case .header(let section, let total, let shown):
            let cell = (tableView.makeView(withIdentifier: HeaderCell.id, owner: nil) as? HeaderCell) ?? HeaderCell()
            let expandable = mode == nil && (total > shown || expanded.contains(section))
            cell.show(title: sectionTitle(section), more: expandable ? (expanded.contains(section) ? L("Show Less")
                        : String(format: L("Show More (%d)"), total)) : nil,
                      tag: section.rawValue, target: self, action: #selector(toggleExpanded(_:)))
            return cell
        }
    }

    private func sectionTitle(_ s: Section) -> String {
        switch s {
        case .top: return L("Top Hit")
        case .recent: return L("Recently Opened")
        case .pdf: return "PDF"
        case .markdown: return L("Markdown Notes")
        case .board: return L("Boards")
        case .exercises: return L("Exercises")
        case .toc: return L("Contents")
        case .content: return indexBuilding ? String(format: L("%@ · index still building"), L("In Text")) : L("In Text")
        }
    }

    /// 组头：类别名（12pt 粗）+ 右边「显示更多 / 收起」（系统玻璃小按钮）。
    private final class HeaderCell: NSTableCellView {
        static let id = NSUserInterfaceItemIdentifier("quickOpenHeader")
        private let title = NSTextField(labelWithString: "")
        private let more = NSButton(title: "", target: nil, action: nil)

        init() {
            super.init(frame: .zero)
            identifier = Self.id
            title.font = .systemFont(ofSize: 12, weight: .semibold)
            title.textColor = .labelColor
            title.lineBreakMode = .byTruncatingTail
            more.bezelStyle = .glass
            more.controlSize = .small
            more.font = .systemFont(ofSize: NSFont.systemFontSize(for: .small))
            more.contentTintColor = .labelColor
            for v in [title, more] as [NSView] {
                v.translatesAutoresizingMaskIntoConstraints = false
                addSubview(v)
            }
            title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            NSLayoutConstraint.activate([
                title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
                title.centerYAnchor.constraint(equalTo: centerYAnchor),
                title.trailingAnchor.constraint(lessThanOrEqualTo: more.leadingAnchor, constant: -8),
                more.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
                more.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

        func show(title t: String, more m: String?, tag: Int, target: AnyObject, action: Selector) {
            title.stringValue = t
            more.isHidden = m == nil
            more.title = m ?? ""
            more.tag = tag
            more.target = target
            more.action = action
        }
    }

    /// 一行：图标 + 名字（14pt）+ 第二行（11pt）。都用 `labelColor`，层级靠字号（红线④）。
    private final class Cell: NSTableCellView {
        static let id = NSUserInterfaceItemIdentifier("quickOpenCell")
        private let symbol = NSImageView()
        private let title = NSTextField(labelWithString: "")
        private let detail = NSTextField(labelWithString: "")

        init() {
            super.init(frame: .zero)
            identifier = Self.id
            symbol.contentTintColor = .labelColor
            symbol.symbolConfiguration = .init(pointSize: 16, weight: .regular)
            title.font = .systemFont(ofSize: 14)
            title.textColor = .labelColor
            title.lineBreakMode = .byTruncatingMiddle
            detail.font = .systemFont(ofSize: 11)
            detail.textColor = .labelColor
            detail.lineBreakMode = .byTruncatingTail
            for v in [symbol, title, detail] as [NSView] {
                v.translatesAutoresizingMaskIntoConstraints = false
                addSubview(v)
            }
            title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            NSLayoutConstraint.activate([
                symbol.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
                symbol.centerYAnchor.constraint(equalTo: centerYAnchor),
                symbol.widthAnchor.constraint(equalToConstant: 22),
                title.leadingAnchor.constraint(equalTo: symbol.trailingAnchor, constant: 10),
                title.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
                title.bottomAnchor.constraint(equalTo: centerYAnchor, constant: 1),
                detail.leadingAnchor.constraint(equalTo: title.leadingAnchor),
                detail.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
                detail.topAnchor.constraint(equalTo: centerYAnchor, constant: 2),
            ])
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

        func show(_ item: QuickOpenItem) {
            symbol.image = NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil)
            title.stringValue = item.title
            detail.stringValue = item.detail
        }
    }
}
