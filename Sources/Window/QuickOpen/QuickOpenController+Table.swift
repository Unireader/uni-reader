import AppKit
import UniCore

/// 快速打开的键盘操作与结果表格（行视图）（清理方案 T18 / WC C4 从 QuickOpenController 拆出）。
extension QuickOpenController {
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

    var selectedItem: QuickOpenItem? {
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

    @objc func clicked() {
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
    func open(_ item: QuickOpenItem) {
        guard let c = reader else { close(); return }
        close()
        switch item.target {
        case .document(let id): _ = c.tabs.open(id)
        case .markdown(let ref): c.tabs.openMarkdown(ref)
        case .board(let id): c.tabs.openBoard(id)
        case .web(let id): _ = c.tabs.openWebDoc(id)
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
        case .web: return L("Web Pages")
        case .exercises: return L("Exercises")
        case .toc: return L("Contents")
        case .content: return indexBuilding ? String(format: L("%@ · index still building"), L("In Text")) : L("In Text")
        }
    }

    /// 组头：类别名（12pt 粗）+ 右边「显示更多 / 收起」（系统玻璃小按钮）。
    private final class HeaderCell: NSTableCellView {
        static let id = NSUserInterfaceItemIdentifier("quickOpenHeader")
        let title = NSTextField(labelWithString: "")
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
        let symbol = NSImageView()
        let title = NSTextField(labelWithString: "")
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
