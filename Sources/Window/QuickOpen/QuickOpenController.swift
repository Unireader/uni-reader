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

    let panel: Panel
    let content = FlippedView()
    let icon = NSImageView()
    let field = NSTextField()
    var modeButtons: [NSButton] = []
    let separator = NSBox()
    let scroll = NSScrollView()
    let table = ClickTableView()
    let emptyLabel = NSTextField(labelWithString: L("No Results"))
    weak var reader: ReaderWindowController?
    /// = `light` + `heavy`。
    var all: [QuickOpenItem] = []
    /// 与 `all` 一一对应的已规整可搜内容（弹出后 / 目录到位时算一遍，打字时只比字符串）。
    var allFields: [QuickOpenMatch.Fields] = []
    /// 文件和习题组（少，主线程上弹出后的下一拍算；规整结果按条目记在 `fieldsMemo`）。
    var light: [QuickOpenItem] = []
    var lightFields: [QuickOpenMatch.Fields] = []
    /// 目录项和单道题（几千条，后台建；按工作区记在 `heavyCache`）。
    var heavy: [QuickOpenItem] = []
    var heavyFields: [QuickOpenMatch.Fields] = []
    var fieldsMemo: [FieldsKey: QuickOpenMatch.Fields] = [:]
    /// 按工作区身份作键（库里的 workspace id）：原来用对象地址，工作区关了再开另一个、地址复用时先显示上一个工作区的条目（P0-27）。
    var heavyCache: [String: HeavyCache] = [:]
    /// 每次弹出 / 重取 +1：晚到的后台结果对不上就只进缓存、不动界面。
    var loadGeneration = 0
    var rows: [Row] = []
    /// 当前搜索范围（nil = 全部）。每次弹出回到全部。
    private(set) var mode: Mode?
    /// 点过「显示更多」的组。换范围 / 重新弹出时清掉。
    var expanded: Set<Section> = []

    struct FieldsKey: Hashable {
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

    struct HeavyCache {
        var input: QuickOpenItem.HeavyInput
        var items: [QuickOpenItem]
        var fields: [QuickOpenMatch.Fields]
    }

    // 正文（搜索索引）
    var contentItems: [QuickOpenItem] = []
    var contentKey: String?
    var contentTask: Task<Void, Never>?
    var contentPending = false
    var indexBuilding = false
    var indexKicked = false

    /// 能成为 key（要打字）的无边框浮窗。⌘P（或用户改成的那个键）在这里先截下来收起自己——
    /// 不走菜单那条路：菜单发的通知只有 key 阅读窗认领，面板是 key 时没人接。⌘1–⌘4 换搜索范围也在这里截。
    final class Panel: NSPanel {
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

    /// 焦点一直在输入框里，表格不当第一响应者；单击一行就打开。
    final class ClickTableView: NSTableView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    /// 表格不是第一响应者，系统会把选中行画成灰的「非活动」样式；这里始终按活动样式画（同 `AgentMentionPopup`）。
    final class RowView: NSTableRowView {
        override var isEmphasized: Bool { get { true } set {} }
    }

    override init() {
        panel = Panel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: Self.searchHeight),
                      styleMask: [.borderless], backing: .buffered, defer: true)
        super.init()
        setUpPanelShell()
        setUpInputRow()
        setUpModeButtons()
        setUpResults()
        syncModeUI()
    }

    /// 面板外壳：无边框透明窗口 + 系统玻璃 + 同圆角裁剪；⌘P / 范围快捷键。
    private func setUpPanelShell() {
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

    }

    /// 输入行：放大镜图标 + 输入框。
    private func setUpInputRow() {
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

    }

    /// 范围按钮：系统玻璃圆钮（红线③），选中的那枚用强调色（tintProminence = .primary）。
    private func setUpModeButtons() {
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

    }

    /// 分隔线、结果表、没有结果时的那行字。
    private func setUpResults() {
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
    }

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

    static func symbol(_ name: String, size: CGFloat) -> NSImage? {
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

}
