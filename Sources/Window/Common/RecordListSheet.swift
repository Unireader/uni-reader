import AppKit
import Combine
import UniCore

/// 「列表 + 编辑一条」的管理窗（Agent 上下文、Agent 记忆共用，清理方案 T14 / WF 三·B6：原来两个控制器同构、各写 260 行）：
/// 上面一张表（可多选），下面编辑选中的那一条（选几条 / 没选 = 不可编辑），底下删除 / 保存 / 各自的按钮，最后「完成」。
/// 「写了就存」：换选中、关窗前改过就先存；别处改了（MCP、同步、回收站放回）下一拍重读，自己写库那一下发出的变化不重读。
///
/// 子类给：几列、表里的字、编辑区几个控件、填编辑区 / 判断改没改 / 存 / 删。全是系统标准控件（红线③）。
@MainActor
class RecordListSheetController: StackPanelController, NSTableViewDataSource, NSTableViewDelegate, NSTextViewDelegate, NSTextFieldDelegate {
    struct Column { let id: String; let title: String; let width: CGFloat }

    let workspace: WorkspaceManager
    let table = NSTableView()
    private let metaLabel = NSTextField(labelWithString: "")
    private let emptyLabel = NSTextField(labelWithString: "")
    private var saveButton: NSButton!
    private var deleteButton: NSButton!
    /// 正在编辑的那一条（换选中 / 关窗前改过就先存）；`addingNew` = 正在写一条新的。
    private(set) var editingId: String?
    private(set) var addingNew = false
    private var observer: AnyCancellable?
    /// 自己在写库：那一下发出的变化不重读（换选中途中重排表格会打乱选中）。
    private var selfWriting = false

    init(workspace: WorkspaceManager) {
        self.workspace = workspace
        super.init(width: 600, inset: 20)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    // MARK: 子类给

    var headlineText: String { "" }
    var captionText: String { "" }
    var emptyText: String { "" }
    var columns: [Column] { [] }
    var tableHeight: CGFloat { 200 }
    /// 哪个工作区事件表示「这类记录变了」。
    var changeEvent: WorkspaceEvent? { nil }
    /// 记录的 id（表里的顺序）。
    var ids: [String] { [] }
    /// 从工作区重读记录。
    func fetch() {}
    func cellText(row: Int, column: String) -> String { "" }
    func cellTooltip(row: Int, column: String) -> String? { nil }
    /// 编辑区的控件（按顺序摆在表格下面，宽 = `inner`）。文字控件的代理设成 `self`，改了就刷新按钮。
    func editorViews() -> [NSView] { [] }
    /// 把第 `row` 条填进编辑区（nil = 清空）。
    func fill(row: Int?) {}
    func setEditable(_ on: Bool) {}
    /// 点「新建」后把光标放进编辑区。
    func focusEditor() {}
    /// 编辑区和第 `row` 条（nil = 在写新的）比，改了没有（新的：写了东西没有）。
    func isDirty(row: Int?) -> Bool { false }
    /// 存第 `row` 条：返回 false = 没存成（原因已经报了 / 响过一声）。改好后子类把自己数组里那一条换成存下的。
    func saveEdit(row: Int) -> Bool { true }
    /// 存一条新的（支持新建的子类给，`newRecordTitle` 非 nil）。
    func saveNew() -> Bool { true }
    /// 「新建」按钮的字；nil = 不支持新建。
    var newRecordTitle: String? { nil }
    var newRecordMeta: String { "" }
    func deleteQuestion(rows: [Int]) -> String { "" }
    func trash(rows: [Int]) throws {}
    /// 编辑区下面那行说明（谁写的、什么时候）。
    func meta(row: Int) -> String { "" }
    /// 底下那行右边多出的按钮（如「带到这段对话」）。
    func extraButtons() -> [NSButton] { [] }
    func updateExtraButtons(selectedRows: [Int]) {}

    // MARK: 搭界面

    override func viewDidLoad() {
        super.viewDidLoad()
        stack.spacing = 12
        stack.addArrangedSubview(headline(headlineText))
        stack.addArrangedSubview(caption(captionText, color: .labelColor))

        for c in columns {
            let col = NSTableColumn(identifier: .init(c.id))
            col.title = c.title
            col.width = c.width
            table.addTableColumn(col)
        }
        table.rowHeight = 26
        table.usesAlternatingRowBackgroundColors = true
        table.dataSource = self
        table.delegate = self
        table.allowsMultipleSelection = true
        let tableScroll = NSScrollView()
        tableScroll.documentView = table
        tableScroll.hasVerticalScroller = true
        tableScroll.borderType = .bezelBorder
        stack.addArrangedSubview(SheetKit.fixed(tableScroll, width: inner, height: tableHeight))
        emptyLabel.stringValue = emptyText
        emptyLabel.textColor = .labelColor
        stack.addArrangedSubview(emptyLabel)

        for v in editorViews() { stack.addArrangedSubview(v) }
        metaLabel.font = .preferredFont(forTextStyle: .callout)
        metaLabel.textColor = .labelColor
        metaLabel.lineBreakMode = .byTruncatingTail
        stack.addArrangedSubview(SheetKit.fixed(metaLabel, width: inner))

        deleteButton = NSButton(title: L("Delete…"), target: self, action: #selector(deleteSelected))
        saveButton = NSButton(title: L("Save Changes"), target: self, action: #selector(saveEdits))
        var trailing: [NSView] = []
        if let t = newRecordTitle { trailing.append(NSButton(title: t, target: self, action: #selector(addNew))) }
        trailing.append(saveButton)
        trailing += extraButtons()
        stack.addArrangedSubview(row([deleteButton, spacer()] + trailing))

        let close = NSButton(title: L("Done"), target: self, action: #selector(close))
        close.keyEquivalent = "\u{1b}"
        close.bezelStyle = .push
        close.controlSize = .large
        stack.addArrangedSubview(row([SheetKit.spacer(), close]))

        // 事件当场在发的那一拍收到（主线程），好认出是不是自己写的
        if let ev = changeEvent {
            observer = workspace.events.sink { [weak self] e in
                guard e == ev, let self, !self.selfWriting else { return }
                DispatchQueue.main.async { [weak self] in self?.reload() }
            }
        }
        reload()
    }

    // MARK: 选中与编辑

    var selectedRows: [Int] { table.selectedRowIndexes.filter { ids.indices.contains($0) } }

    func reload() {
        let all = ids
        let keep = Set(selectedRows.map { all[$0] })
        fetch()
        table.reloadData()
        let now = ids
        let rows = IndexSet(now.indices.filter { keep.contains(now[$0]) })
        if !rows.isEmpty { table.selectRowIndexes(rows, byExtendingSelection: false) }
        else if !now.isEmpty, editingId == nil, !addingNew { table.selectRowIndexes([0], byExtendingSelection: false) }
        emptyLabel.isHidden = !now.isEmpty
        showSelection()
        resize()
    }

    /// 选中一条 = 下面显示它（可改）；在写新的 = 下面空着可写；选中几条 / 没选 = 不可编辑。
    private func showSelection() {
        if addingNew {
            setEditable(true)
            metaLabel.stringValue = newRecordMeta
            updateButtons()
            return
        }
        let sel = selectedRows
        let one = sel.count == 1 ? sel[0] : nil
        let oneId = one.map { ids[$0] }
        if oneId != editingId || one == nil {
            editingId = oneId
            fill(row: one)
        }
        setEditable(one != nil)
        metaLabel.stringValue = one.map(meta(row:)) ?? (sel.count > 1 ? String(format: L("%d selected"), sel.count) : "")
        updateButtons()
    }

    private var editingRow: Int? { editingId.flatMap { ids.firstIndex(of: $0) } }

    private var dirty: Bool {
        if addingNew { return isDirty(row: nil) }
        guard let r = editingRow else { return false }
        return isDirty(row: r)
    }

    func updateButtons() {
        let sel = selectedRows
        deleteButton.isEnabled = !sel.isEmpty && !addingNew
        saveButton.isEnabled = dirty
        updateExtraButtons(selectedRows: sel)
    }

    func textDidChange(_ notification: Notification) { updateButtons() }
    func controlTextDidChange(_ obj: Notification) { updateButtons() }

    // MARK: 动作

    @objc private func addNew() {
        guard commitEdits() else { return }
        editingId = nil
        // 先取消选中再进「写新的」：取消选中会问 `selectionShouldChange` → `commitEdits`，那时没东西可存会把 `addingNew` 清掉
        // （原来的「管理记忆」先设 `addingNew` 再取消选中，点了「新建」有时编辑区不可写；界面测试 `RecordListSheetTests` 抓到的）
        table.deselectAll(nil)
        addingNew = true
        fill(row: nil)
        showSelection()
        focusEditor()
    }

    /// 「保存修改」：写库，再按库里存下的样子重填、重排（改过的排到最前）。
    @objc private func saveEdits() {
        guard commitEdits() else { return }
        editingId = nil
        reload()
    }

    /// 把正在编辑 / 新写的那条写进库，**不碰整张表**（换选中途中也调它）。返回 false = 没存成。
    @discardableResult
    func commitEdits() -> Bool {
        guard dirty else {
            addingNew = false
            return true
        }
        selfWriting = true
        defer { selfWriting = false }
        if addingNew {
            guard saveNew() else { return false }
            addingNew = false
            return true
        }
        guard let r = editingRow else { return true }
        guard saveEdit(row: r) else { return false }
        table.reloadData(forRowIndexes: [r], columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
        return true
    }

    @objc private func deleteSelected() {
        let rows = selectedRows
        guard !rows.isEmpty else { return }
        Alerts.confirm(deleteQuestion(rows: rows), message: L("It moves to Recently Deleted, where you can put it back."),
                       confirm: L("Delete"), destructive: true, in: view.window) { [weak self] in
            guard let self else { return }
            self.selfWriting = true
            do { try self.trash(rows: rows) } catch { Alerts.report(error, in: self.view.window) }
            self.selfWriting = false
            self.editingId = nil
            self.reload()
        }
    }

    @objc func close() {
        guard commitEdits() else { return }
        dismiss(nil)
    }

    // MARK: 表格

    func numberOfRows(in tableView: NSTableView) -> Int { ids.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard ids.indices.contains(row), let col = tableColumn?.identifier.rawValue else { return nil }
        let id = NSUserInterfaceItemIdentifier("cell.\(col)")
        let v = (tableView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView) ?? {
            let cell = NSTableCellView()
            let f = NSTextField(labelWithString: "")
            f.lineBreakMode = .byTruncatingTail
            f.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(f)
            cell.textField = f
            NSLayoutConstraint.activate([
                f.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                f.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                f.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            cell.identifier = id
            return cell
        }()
        v.textField?.stringValue = cellText(row: row, column: col)
        v.toolTip = cellTooltip(row: row, column: col)
        return v
    }

    /// 换选中之前：正在编辑的那条改过就先存下（不弹窗问——「写了就存」）。
    func selectionShouldChange(in tableView: NSTableView) -> Bool { commitEdits() }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if !table.selectedRowIndexes.isEmpty { addingNew = false }
        showSelection()
    }

    /// 原文编辑用的纯文本框（Markdown 按原文编辑，不渲染）。
    func plainTextEditor(font: NSFont, height: CGFloat) -> (NSTextView, NSView) {
        let tv = NSTextView()
        tv.isRichText = false
        tv.font = font
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.allowsUndo = true
        tv.delegate = self
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        tv.textContainerInset = NSSize(width: 4, height: 6)
        let sc = NSScrollView()
        sc.documentView = tv
        sc.hasVerticalScroller = true
        sc.borderType = .bezelBorder
        return (tv, SheetKit.fixed(sc, width: inner, height: height))
    }
}
