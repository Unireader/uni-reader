import AppKit
import UniCore

/// 列表：一行一题（`EXERCISE-PLAN.md §4.2`）。双击 = 从这一题开始练；右键：重做（可多选）/ 收藏 / 移出错题本 /
/// 到 PDF 原页 / 在 Agent 中引用（可多选，`ACP-AGENT-PLAN.md §15`）/ 删除。
/// 题干只显示一行纯文本（公式源码原样）——几百行都走引擎渲染太重，看全题去练习页。
@MainActor
final class ExerciseListView: NSView, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    private let deck: ExerciseDeck
    private weak var workspace: WorkspaceManager?
    var onPractice: (Int) -> Void = { _ in }
    var onOpenSource: (Exercise) -> Void = { _ in }
    /// 右键「重做」：这几道题（id）当没答过，从第几行开始练。
    var onRedo: ([String], Int) -> Void = { _, _ in }
    /// 这扇阅读窗口的 id（右键「在 Agent 中引用」往这扇窗的 Agent 页插；拿不到 = 那一项灰掉）。
    var agentWindow: () -> UUID? = { nil }

    private let scroll = NSScrollView()
    private let table = NSTableView()

    private enum Col: String, CaseIterable {
        case number, stem, chapter, tags, page, type, mine, tries, status, note
        var title: String {
            switch self {
            case .number: return L("No.")
            case .stem: return L("Question")
            case .chapter: return L("Chapter")
            case .tags: return L("Tags")
            case .page: return L("Page")
            case .type: return L("Type")
            case .mine: return L("My Answer")
            case .tries: return L("Practiced")
            case .status: return L("Marks")
            case .note: return L("My Note")
            }
        }
        var width: CGFloat {
            switch self {
            case .number: return 56
            case .stem: return 360
            case .chapter: return 140
            case .tags: return 110
            case .page: return 56
            case .type: return 64
            case .mine: return 110
            case .tries: return 110
            case .status: return 56
            case .note: return 160
            }
        }
    }

    init(deck: ExerciseDeck, workspace: WorkspaceManager) {
        self.deck = deck
        self.workspace = workspace
        super.init(frame: .zero)
        for c in Col.allCases {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(c.rawValue))
            col.title = c.title
            col.width = c.width
            col.minWidth = 36
            if c == .stem { col.resizingMask = [.autoresizingMask, .userResizingMask] }
            table.addTableColumn(col)
        }
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.usesAlternatingRowBackgroundColors = true
        table.style = .inset
        table.allowsMultipleSelection = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(doubleClicked)
        let menu = NSMenu()
        menu.delegate = self
        table.menu = menu
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true   // 「总是显示滚动条」时，不够一屏也别画一条
        scroll.automaticallyAdjustsContentInsets = false
        addSubview(scroll)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    /// 底部要让出的高度（原先给底下浮着的标签栏，现恒为 0）：列表照样铺满，最后几行能滚到它上面；滚动条止于它上沿。
    var bottomInset: CGFloat = 0 {
        didSet {
            guard bottomInset != oldValue else { return }
            scroll.contentInsets.bottom = bottomInset
            scroll.scrollerInsets.bottom = bottomInset
        }
    }

    override func layout() {
        super.layout()
        scroll.frame = bounds
        table.sizeLastColumnToFit()
    }

    func reload() {
        table.reloadData()
        if deck.items.indices.contains(deck.index) {
            table.selectRowIndexes(IndexSet(integer: deck.index), byExtendingSelection: false)
            table.scrollRowToVisible(deck.index)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { deck.items.count }

    /// 选中的那几道记进 `deck`：Agent 问「用户选了哪几道」时 `get_current_view` 从那里读（`EXERCISE-PLAN.md §27`）。
    func tableViewSelectionDidChange(_ notification: Notification) {
        deck.selectedIds = table.selectedRowIndexes.compactMap { deck.items.indices.contains($0) ? deck.items[$0].id : nil }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard deck.items.indices.contains(row), let id = tableColumn?.identifier,
              let col = Col(rawValue: id.rawValue) else { return nil }
        let e = deck.items[row]
        let cellID = NSUserInterfaceItemIdentifier("ex.\(col.rawValue)")
        let cell = (tableView.makeView(withIdentifier: cellID, owner: nil) as? NSTableCellView) ?? Self.makeCell(cellID, icons: col == .status)
        switch col {
        case .number: cell.textField?.stringValue = e.number
        case .stem: cell.textField?.stringValue = e.plainStem
        case .chapter:
            cell.textField?.stringValue = e.chapter.last ?? ""
            cell.toolTip = e.chapter.isEmpty ? nil : ExerciseChapter.display(e.chapter)
        case .tags:
            cell.textField?.stringValue = e.tags.joined(separator: " · ")
            cell.toolTip = e.tags.isEmpty ? nil : e.tags.joined(separator: "\n")
        case .page:
            // 跨页的题写成「5–6」（`EXERCISE-PLAN.md §26`）
            // 跳过了起始页（§30）就从原题图真正开始的那页写起
            if let p = e.firstPage, let q = e.lastPage, q > p { cell.textField?.stringValue = "\(p + 1)–\(q + 1)" }
            else { cell.textField?.stringValue = e.firstPage.map { String($0 + 1) } ?? "" }
        case .type:
            if let k = e.payload.passage?.kind {   // 阅读理解 / 完形填空按文章叫（`EXERCISE-PLAN.md §32`）
                cell.textField?.stringValue = k == .cloze ? L("Cloze") : L("Reading")
                break
            }
            switch e.kind {
            case .single: cell.textField?.stringValue = L("Single")
            case .multiple: cell.textField?.stringValue = L("Multiple")
            case .fill: cell.textField?.stringValue = L("Fill-in")
            case .subjective: cell.textField?.stringValue = L("Subjective")
            }
        case .mine:
            // 和练习页显示的是同一份：这一轮答的，否则上次作答，再否则书上的作答
            let a = deck.answer(for: e)
            var mine = a.map { $0.response.summary(e.kind) } ?? ""
            if a != nil, mine.isEmpty, !e.kind.isChoice { mine = L("Handwritten") }   // 空的作答不收，那就是只写在画板上
            if let a, !e.kind.isChoice, a.correct == nil {
                cell.textField?.stringValue = String(format: L("%@ (%@)"), mine, L("not marked"))
            } else {
                cell.textField?.stringValue = a?.correct.map { String(format: L("%@ (%@)"), mine, $0 ? L("right") : L("wrong")) } ?? mine
            }
            cell.textField?.toolTip = mine.count > 12 ? mine : nil
            switch a?.earlier {
            case .book?: cell.toolTip = L("Marked in the book")
            case .practiced?: cell.toolTip = L("Last time")
            case nil: cell.toolTip = a == nil ? nil : L("This round")
            }
        case .tries:
            let s = deck.stats[e.id]
            cell.textField?.stringValue = (s?.attempts ?? 0) == 0 ? "" :
                String(format: L("%d× · %d right"), s?.attempts ?? 0, s?.correct ?? 0)
        case .status:
            var parts: [String] = []
            if e.starred { parts.append("★") }
            if e.wrong { parts.append("✗") }
            cell.textField?.stringValue = parts.joined(separator: " ")
            cell.toolTip = [e.starred ? L("Starred") : nil, e.wrong ? L("In Mistakes") : nil]
                .compactMap { $0 }.joined(separator: " · ")
        case .note:
            // 同练习页：显示着作答的题才露出笔记（「重做上次做错的」里还没重做的题不剧透）
            let shown = !e.note.isEmpty && deck.answer(for: e) != nil
            cell.textField?.stringValue = shown ? Exercise.collapse(e.note) : ""
            cell.textField?.toolTip = shown ? e.note : nil
        }
        return cell
    }

    private static func makeCell(_ id: NSUserInterfaceItemIdentifier, icons: Bool) -> NSTableCellView {
        let cell = NSTableCellView()
        let f = NSTextField(labelWithString: "")
        f.lineBreakMode = .byTruncatingTail
        f.textColor = .labelColor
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
    }

    @objc private func doubleClicked() {
        let row = table.clickedRow
        guard deck.items.indices.contains(row) else { return }
        onPractice(row)
    }

    // MARK: - 右键

    /// 右键作用的那几行：点在选中行上 = 全部选中行；点在别处 = 只那一行。
    private func targetRows() -> [Int] {
        let clicked = table.clickedRow
        guard clicked >= 0 else { return Array(table.selectedRowIndexes) }
        return table.selectedRowIndexes.contains(clicked) ? Array(table.selectedRowIndexes) : [clicked]
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let rows = targetRows().filter { deck.items.indices.contains($0) }
        guard !rows.isEmpty else { return }
        let items = rows.map { deck.items[$0] }
        // 重做：选中的里面有显示着作答的才有（没答过的题直接练就是）
        let redoable = items.filter { deck.answer(for: $0) != nil }.count
        if rows.count == 1 {
            add(menu, L("Practice from Here"), #selector(menuPractice))
            if redoable > 0 { add(menu, L("Try Again"), #selector(menuRedo)) }
            if items[0].documentId != nil, items[0].page != nil {
                add(menu, L("Open Page"), #selector(menuOpen))
                add(menu, L("Set Question Area…"), #selector(menuRegion))
            }
            menu.addItem(.separator())
        } else if redoable > 0 {
            add(menu, String(format: L("Redo %d Questions"), redoable), #selector(menuRedo))
            menu.addItem(.separator())
        }
        let allStarred = items.allSatisfy(\.starred)
        add(menu, allStarred ? L("Unstar") : L("Star"), #selector(menuStar))
        // 章节：一次只能改同一本书里的题（下拉框列的是那本书的目录）
        let docs = Set(items.map { $0.documentId ?? "" })
        if docs.count == 1, let d = docs.first, !d.isEmpty { add(menu, L("Set Chapter…"), #selector(menuChapter)) }
        // 不关联 PDF 的题（`EXERCISE-PLAN.md §33`）：选中的都不关联 PDF → 「移到分组」；有关联着的 → 「解除与 PDF 的关联…」
        if items.allSatisfy({ $0.documentId == nil }) {
            menu.addItem(groupMenuItem(items))
        } else {
            add(menu, L("Unlink from PDF…"), #selector(menuDetach))
        }
        add(menu, rows.count == 1 ? L("Edit Tags…") : L("Add Tags…"), #selector(menuTags))
        if rows.count > 1, items.contains(where: { !$0.tags.isEmpty }) { add(menu, L("Remove Tags…"), #selector(menuRemoveTags)) }
        if items.contains(where: \.wrong) { add(menu, L("Remove from Mistakes"), #selector(menuUnmistake)) }
        if let ws = workspace, let t = ExerciseRecordClear.menuTitle(ids: items.map(\.id), workspace: ws) {
            add(menu, t, #selector(menuClearRecords))
        }
        menu.addItem(.separator())
        // 复制题目（不带答案，按列表里的先后，`ExerciseCopy`）
        menu.addItem(ExerciseCopy.menuItem(items))
        menu.addItem(.separator())
        // 在 Agent 中引用：同侧栏那一项（Agent 关着 / 没工作区时灰掉）
        menu.autoenablesItems = false
        let agent = NSMenuItem(title: L("Reference in Agent"), action: #selector(menuReference), keyEquivalent: "")
        agent.target = self
        agent.image = NSImage(systemSymbolName: "at", accessibilityDescription: nil)
        agent.isEnabled = agentWindow().map { AgentPanelModel.shared.canAttach(from: $0) } == true
        menu.addItem(agent)
        menu.addItem(.separator())
        add(menu, rows.count == 1 ? L("Delete Exercise…") : String(format: L("Delete %d Exercises…"), rows.count),
            #selector(menuDelete))
    }

    private func add(_ menu: NSMenu, _ title: String, _ action: Selector) {
        let it = NSMenuItem(title: title, action: action, keyEquivalent: "")
        it.target = self
        menu.addItem(it)
    }

    @objc private func menuPractice() { if let r = targetRows().first { onPractice(r) } }
    /// 选中的题里显示着作答的那几道重做，从其中第一道开始练。
    @objc private func menuRedo() {
        let rows = targetRows().filter { deck.items.indices.contains($0) && deck.answer(for: deck.items[$0]) != nil }.sorted()
        guard let first = rows.first else { return }
        onRedo(rows.map { deck.items[$0].id }, first)
    }
    @objc private func menuOpen() { if let r = targetRows().first, deck.items.indices.contains(r) { onOpenSource(deck.items[r]) } }

    @objc private func menuRegion() {
        guard let r = targetRows().first, deck.items.indices.contains(r), let ws = workspace, let win = window else { return }
        ExercisePracticeView.pickRegion(deck.items[r], deck: deck, workspace: ws, on: win)
    }

    @objc private func menuStar() {
        let items = targetRows().compactMap { deck.items.indices.contains($0) ? deck.items[$0] : nil }
        let on = !items.allSatisfy(\.starred)
        for e in items { deck.setStarred(e, on) }
    }

    /// 「设置章节…」：读那本书的目录，弹一张表让用户选（按页码自动 / 目录里的某一节 / 不设 / 手填）。
    @objc private func menuChapter() {
        let items = targetRows().compactMap { deck.items.indices.contains($0) ? deck.items[$0] : nil }
        guard let docId = items.first?.documentId, let ws = workspace, let win = window else { return }
        let ids = items.map(\.id)
        ExerciseOriginal.chapters(documentId: docId, workspace: ws) { [weak self, weak win] toc in
            guard let self, let win, win.attachedSheet == nil else { return }
            ExerciseChapterPicker.present(on: win, toc: toc, current: items.count == 1 ? items[0].chapter : nil) { choice in
                guard let ws = self.workspace else { return }
                do {
                    switch choice {
                    case .auto: try ws.autoAssignExerciseChapters(ids: ids, toc: toc)
                    case .path(let p): try ws.setExerciseChapter(ids: ids, p)
                    }
                } catch {
                    Alerts.report(error, in: win)
                }
            }
        }
    }

    /// 「移到分组」子菜单：现有的分组（这几道题都已经在里面的那个打勾）/ 新建分组… / 移出分组。
    /// 分组就是个名字（同书库里给 PDF 分组）：里面没有题了它就不在了。
    private func groupMenuItem(_ items: [Exercise]) -> NSMenuItem {
        let sub = NSMenu()
        let current = Set(items.map { $0.group ?? "" })
        for g in workspace?.exerciseGroupNames ?? [] {
            let it = NSMenuItem(title: g, action: #selector(menuMoveToGroup(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = g
            it.state = current == [g] ? .on : .off
            sub.addItem(it)
        }
        if sub.numberOfItems > 0 { sub.addItem(.separator()) }
        let new = NSMenuItem(title: L("New Group…"), action: #selector(menuNewGroup), keyEquivalent: "")
        new.target = self
        sub.addItem(new)
        if current != [""] {
            let out = NSMenuItem(title: L("Remove from Group"), action: #selector(menuMoveToGroup(_:)), keyEquivalent: "")
            out.target = self
            out.representedObject = ""
            sub.addItem(out)
        }
        let top = NSMenuItem(title: L("Move to Group"), action: nil, keyEquivalent: "")
        top.submenu = sub
        return top
    }

    @objc private func menuMoveToGroup(_ sender: NSMenuItem) {
        guard let g = sender.representedObject as? String else { return }
        let ids = targetRows().compactMap { deck.items.indices.contains($0) ? deck.items[$0].id : nil }
        do { try workspace?.setExerciseGroup(ids: ids, g) } catch { Alerts.report(error, in: window) }
    }

    @objc private func menuNewGroup() {
        let ids = targetRows().compactMap { deck.items.indices.contains($0) ? deck.items[$0].id : nil }
        guard !ids.isEmpty, let win = window else { return }
        let a = NSAlert()
        a.messageText = L("New Group")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = L("Group Name")
        a.accessoryView = field
        a.addButton(withTitle: L("OK"))
        a.addButton(withTitle: L("Cancel"))
        a.window.initialFirstResponder = field
        a.beginSheetModal(for: win) { [weak self] resp in
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard resp == .alertFirstButtonReturn, !name.isEmpty else { return }
            do { try self?.workspace?.setExerciseGroup(ids: ids, name) } catch { Alerts.report(error, in: win) }
        }
    }

    /// 「解除与 PDF 的关联…」：先确认（解除了接不回去）。选中里已经不关联 PDF 的跳过。
    @objc private func menuDetach() {
        let items = targetRows().compactMap { deck.items.indices.contains($0) ? deck.items[$0] : nil }.filter { $0.documentId != nil }
        guard !items.isEmpty, let win = window else { return }
        let ids = items.map(\.id)
        let a = NSAlert()
        a.messageText = ids.count == 1 ? L("Unlink this exercise from its PDF?")
                                       : String(format: L("Unlink %d exercises from their PDF?"), ids.count)
        a.informativeText = L("The questions, your answers, mistakes, stars, notes and tags stay. They move to a group named after the book; the page number and the question area on the page are dropped, so the original question image is no longer available. This can’t be undone.")
        a.addButton(withTitle: L("Unlink"))
        a.addButton(withTitle: L("Cancel"))
        a.beginSheetModal(for: win) { [weak self] resp in
            guard resp == .alertFirstButtonReturn else { return }
            do { try self?.workspace?.detachExercises(ids: ids) } catch { Alerts.report(error, in: win) }
        }
    }

    /// 一道 = 直接编辑它的整组标签；多道 = 把输入的标签并进每一道。
    @objc private func menuTags() {
        let items = targetRows().compactMap { deck.items.indices.contains($0) ? deck.items[$0] : nil }
        guard !items.isEmpty, let win = window else { return }
        let ids = items.map(\.id)
        let single = items.count == 1
        ExerciseTagEditor.present(on: win, kind: single ? .edit : .add, count: items.count,
                                  current: single ? items[0].tags : [], suggestions: deck.availableTags) { [weak self] tags in
            do { try self?.deck.setTags(ids: ids, tags, mode: single ? .replace : .add) } catch { Alerts.report(error, in: win) }
        }
    }

    @objc private func menuRemoveTags() {
        let items = targetRows().compactMap { deck.items.indices.contains($0) ? deck.items[$0] : nil }
        guard !items.isEmpty, let win = window else { return }
        let ids = items.map(\.id)
        ExerciseTagEditor.present(on: win, kind: .remove, count: items.count, current: [],
                                  suggestions: ExerciseTag.all(in: items)) { [weak self] tags in
            do { try self?.deck.setTags(ids: ids, tags, mode: .remove) } catch { Alerts.report(error, in: win) }
        }
    }

    /// 选中的这几道题插进这扇窗 Agent 输入框（`@书名 · 第 N 页 · 题号 X`，发送时附说明，Agent 按 exercise_id 自己读）。
    @objc private func menuReference() {
        let items = targetRows().compactMap { deck.items.indices.contains($0) ? deck.items[$0] : nil }
        guard !items.isEmpty, let ws = workspace, let win = agentWindow() else { return }
        ExercisePracticeView.reference(items, in: ws, from: win, sheetOn: window)
    }

    @objc private func menuUnmistake() {
        for r in targetRows() where deck.items.indices.contains(r) && deck.items[r].wrong { deck.setWrong(deck.items[r], false) }
    }

    @objc private func menuClearRecords() {
        let ids = targetRows().compactMap { deck.items.indices.contains($0) ? deck.items[$0].id : nil }
        guard let ws = workspace else { return }
        ExerciseRecordClear.confirm(ids: ids, workspace: ws, on: window)
    }

    @objc private func menuDelete() {
        let ids = targetRows().compactMap { deck.items.indices.contains($0) ? deck.items[$0].id : nil }
        guard !ids.isEmpty, let win = window else { return }
        let a = NSAlert()
        a.messageText = ids.count == 1 ? L("Delete this exercise?") : String(format: L("Delete %d exercises?"), ids.count)
        a.informativeText = L("Its practice history is deleted too. You can put it back from Recently Deleted.")
        a.addButton(withTitle: L("Delete"))
        a.addButton(withTitle: L("Cancel"))
        a.buttons.first?.hasDestructiveAction = true
        a.beginSheetModal(for: win) { [weak self] resp in
            guard resp == .alertFirstButtonReturn, let ws = self?.workspace else { return }
            do { try ws.trashExercises(ids: ids) } catch { Alerts.report(error, in: win) }
        }
    }
}
