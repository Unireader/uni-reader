import Combine
import UIKit
import UniCore
import UniStore

/// 日程（`SCHEDULE-PLAN.md`）：上面系统的月历，下面选中那天的事项、过期没做完的、没排日期的。
/// 列哪几行、什么顺序在共用的 `ScheduleRows`，读写在 `WorkspaceManager+Schedule`（和 Mac 同一份）。
@MainActor
final class ScheduleViewController: UICollectionViewController, UICalendarViewDelegate, UICalendarSelectionSingleDateDelegate {
    private let workspace: WorkspaceManager
    private(set) var selectedDay = ScheduleDay.today()
    private var today = ScheduleDay.today()
    let calendarView = UICalendarView()
    private lazy var selection = UICalendarSelectionSingleDate(delegate: self)
    private var data: UICollectionViewDiffableDataSource<String, String>!
    /// 眼下列着的事项（行标识 = 事项 id）与它的小字。
    private var items: [String: (item: LibScheduleItem, subtitle: String)] = [:]
    /// 月历上要标记的：月份 → 那天的事项（看到哪个月读哪个月，库变了清掉）。
    private var months: [String: [String: [LibScheduleItem]]] = [:]
    private lazy var todayItem = UIBarButtonItem(title: L("Today"), primaryAction: UIAction { [weak self] _ in self?.select(ScheduleDay.today()) })
    private var bag = Set<AnyCancellable>()
    private static let calendarSection = "calendar", daySection = "day", emptyRow = "empty"

    init(workspace: WorkspaceManager) {
        self.workspace = workspace
        super.init(collectionViewLayout: UICollectionViewLayout())
        title = L("Schedule")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        collectionView.collectionViewLayout = UICollectionViewCompositionalLayout { [weak self] i, env in
            var c = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
            c.headerMode = i == 0 ? .none : .supplementary
            c.trailingSwipeActionsConfigurationProvider = { self?.swipe(at: $0) }
            return .list(using: c, layoutEnvironment: env)
        }
        calendarView.calendar = ScheduleDay.calendar
        calendarView.timeZone = .current
        calendarView.delegate = self
        calendarView.selectionBehavior = selection
        buildData()
        let plans = UIBarButtonItem(title: L("Plans"), image: UIImage(systemName: "list.bullet.clipboard"),
                                    menu: UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] done in done(self?.planMenus() ?? []) }]))
        let add = UIBarButtonItem(systemItem: .add, primaryAction: UIAction { [weak self] _ in self?.addItem() })
        navigationItem.rightBarButtonItems = [add, plans, todayItem]
        workspace.events.receive(on: DispatchQueue.main).sink { [weak self] e in if case .scheduleChanged = e { self?.changed() } }.store(in: &bag)
        // 过了零点 / 隔天再打开：「今天」跟着变
        NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)
            .sink { [weak self] _ in self?.changed() }.store(in: &bag)
        select(selectedDay)
    }

    private func buildData() {
        let calendar = calendarView
        let month = UICollectionView.CellRegistration<UICollectionViewListCell, String> { c, _, _ in
            guard calendar.superview !== c.contentView else { return }
            calendar.translatesAutoresizingMaskIntoConstraints = false
            c.contentView.addSubview(calendar)
            NSLayoutConstraint.activate([
                calendar.topAnchor.constraint(equalTo: c.contentView.topAnchor), calendar.bottomAnchor.constraint(equalTo: c.contentView.bottomAnchor),
                calendar.leadingAnchor.constraint(equalTo: c.contentView.leadingAnchor, constant: 8),
                calendar.trailingAnchor.constraint(equalTo: c.contentView.trailingAnchor, constant: -8),
            ])
        }
        let row = UICollectionView.CellRegistration<UICollectionViewListCell, String> { [weak self] c, _, id in self?.fill(c, id) }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] c, _, ip in
            guard let self else { return }
            var h = UIListContentConfiguration.header()
            let s = self.data.sectionIdentifier(for: ip.section) ?? ""
            h.text = s != Self.daySection ? s : ScheduleFormat.day(self.selectedDay, today: self.today) + (self.selectedDay == self.today ? " · " + L("Today") : "")
            h.textProperties.color = .label
            c.contentConfiguration = h
        }
        data = .init(collectionView: collectionView) { cv, ip, id in
            cv.dequeueConfiguredReusableCell(using: id == Self.calendarSection ? month : row, for: ip, item: id)
        }
        data.supplementaryViewProvider = { cv, _, ip in cv.dequeueConfiguredReusableSupplementary(using: header, for: ip) }
    }

    // MARK: 显示

    /// 选中一天：月历翻到那个月，下面换成那天的。
    func select(_ day: String) {
        guard let date = ScheduleDay.date(day) else { return }
        selectedDay = day
        let c = Self.components(date)
        if selection.selectedDate?.day != c.day || selection.selectedDate?.month != c.month || selection.selectedDate?.year != c.year {
            selection.setSelected(c, animated: false)
        }
        calendarView.setVisibleDateComponents(c, animated: view.window != nil)
        reload()
    }

    private func changed() {
        today = ScheduleDay.today()
        months = [:]
        reload()
        let v = calendarView.visibleDateComponents
        if let y = v.year, let m = v.month { calendarView.reloadDecorations(forDateComponents: (1...31).map { DateComponents(year: y, month: m, day: $0) }, animated: false) }
    }

    private func reload() {
        todayItem.isHidden = selectedDay == today
        let titles = Dictionary(workspace.schedulePlans.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
        let rows = ScheduleRows.build(day: selectedDay, today: today, dayItems: workspace.scheduleItems(from: selectedDay, to: selectedDay),
                                      overdue: workspace.overdueScheduleItems(before: today), undated: workspace.undatedScheduleItems)
        var snap = NSDiffableDataSourceSnapshot<String, String>()
        snap.appendSections([Self.calendarSection, Self.daySection])
        snap.appendItems([Self.calendarSection], toSection: Self.calendarSection)
        items = [:]
        for r in rows {
            switch r {
            case .header(let t): snap.appendSections([t])
            case .empty: snap.appendItems([Self.emptyRow])
            case .item(let m, let showDay):
                items[m.id] = (m, ScheduleFormat.subtitle(m, planTitle: titles[m.planId], showDay: showDay, today: today))
                snap.appendItems([m.id])
            }
        }
        let old = Set(data.snapshot().itemIdentifiers)
        snap.reconfigureItems(snap.itemIdentifiers.filter { $0 != Self.calendarSection && old.contains($0) })
        if data.snapshot().sectionIdentifiers.contains(Self.daySection) { snap.reloadSections([Self.daySection]) }   // 段头写着是哪天
        data.apply(snap, animatingDifferences: false)
    }

    private func fill(_ cell: UICollectionViewListCell, _ id: String) {
        guard let (m, sub) = items[id] else {
            var c = UIListContentConfiguration.cell()
            c.text = L("Nothing planned for this day.")
            cell.contentConfiguration = c
            cell.accessories = []
            return
        }
        var c = UIListContentConfiguration.subtitleCell()
        c.textProperties.numberOfLines = 3
        if m.isDone {
            c.attributedText = NSAttributedString(string: m.title, attributes: [.strikethroughStyle: NSUnderlineStyle.single.rawValue])
        } else {
            c.text = m.title
        }
        c.secondaryText = sub.isEmpty ? nil : sub
        c.secondaryTextProperties.color = .label
        cell.contentConfiguration = c
        let check = UIButton(configuration: .plain(), primaryAction: UIAction { [weak self] _ in self?.setDone(id, !m.isDone) })
        check.configuration?.image = UIImage(systemName: m.isDone ? "checkmark.circle.fill" : "circle", withConfiguration: UIImage.SymbolConfiguration(textStyle: .title3))
        check.configuration?.contentInsets = .init(top: 6, leading: 6, bottom: 6, trailing: 6)
        check.accessibilityLabel = m.isDone ? L("Mark as Not Done") : L("Mark as Done")
        check.sizeToFit()
        cell.accessories = [.customView(configuration: .init(customView: check, placement: .leading())), .disclosureIndicator()]
    }

    // MARK: 月历

    private static func components(_ d: Date) -> DateComponents { ScheduleDay.calendar.dateComponents([.year, .month, .day], from: d) }

    private static func string(_ c: DateComponents) -> String? {
        guard let y = c.year, let m = c.month, let d = c.day else { return nil }
        let s = String(format: "%04d-%02d-%02d", y, m, d)
        return ScheduleDay.isValid(s) ? s : nil
    }

    func dayItems(_ day: String) -> [LibScheduleItem] {
        let m = ScheduleDay.month(of: day)
        if months[m] == nil { months[m] = Dictionary(grouping: workspace.scheduleItems(from: m + "-01", to: m + "-31"), by: \.day) }
        return months[m]?[day] ?? []
    }

    /// 有安排的日子下面一个点：都做完了是勾，过期没做完是红点。
    func calendarView(_ v: UICalendarView, decorationFor c: DateComponents) -> UICalendarView.Decoration? {
        guard let day = Self.string(c) else { return nil }
        let list = dayItems(day)
        guard !list.isEmpty else { return nil }
        if list.allSatisfy(\.isDone) { return .image(UIImage(systemName: "checkmark"), color: .systemGreen, size: .small) }
        return .default(color: list.contains { $0.isOverdue(today: today) } ? .systemRed : .tintColor, size: .small)
    }

    func dateSelection(_ s: UICalendarSelectionSingleDate, didSelectDate c: DateComponents?) {
        guard let day = c.flatMap(Self.string) else { select(selectedDay); return }   // 再点一下选中的那天：仍然选着
        selectedDay = day
        reload()
    }

    // MARK: 操作

    private func report(_ body: () throws -> Void) {
        do { try body() } catch { Alerts.report(error, in: self) }
    }

    func setDone(_ id: String, _ done: Bool) { report { try workspace.setScheduleDone(ids: [id], done: done) } }

    private func addItem() {
        let nav = UINavigationController(rootViewController: ScheduleItemViewController(workspace: workspace, newOn: selectedDay))
        nav.sheetPresentationController?.detents = [.medium(), .large()]
        present(nav, animated: true)
    }

    override func collectionView(_ cv: UICollectionView, shouldSelectItemAt ip: IndexPath) -> Bool { data.itemIdentifier(for: ip).map { items[$0] != nil } ?? false }
    override func collectionView(_ cv: UICollectionView, shouldHighlightItemAt ip: IndexPath) -> Bool { data.itemIdentifier(for: ip).map { items[$0] != nil } ?? false }

    override func collectionView(_ cv: UICollectionView, didSelectItemAt ip: IndexPath) {
        cv.deselectItem(at: ip, animated: true)
        if let id = data.itemIdentifier(for: ip), let m = items[id]?.item { open(m) }
    }

    func open(_ m: LibScheduleItem) { navigationController?.pushViewController(ScheduleItemViewController(workspace: workspace, item: m), animated: true) }

    override func collectionView(_ cv: UICollectionView, contextMenuConfigurationForItemsAt ips: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let id = ips.first.flatMap(data.itemIdentifier(for:)), let m = items[id]?.item else { return nil }
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in self.map { UIMenu(children: $0.actions(m)) } })
    }

    private func actions(_ m: LibScheduleItem) -> [UIMenuElement] {
        let ws = workspace
        func move(_ title: String, _ day: String, subtitle: String? = nil) -> UIAction {
            UIAction(title: title, subtitle: subtitle, state: m.day == day ? .on : .off) { [weak self] _ in self?.report { try ws.moveScheduleItems(ids: [m.id], to: day) } }
        }
        return [
            UIAction(title: m.isDone ? L("Mark as Not Done") : L("Mark as Done"), image: UIImage(systemName: m.isDone ? "circle" : "checkmark.circle")) { [weak self] _ in self?.setDone(m.id, !m.isDone) },
            UIMenu(title: L("Move To"), image: UIImage(systemName: "calendar"), children: ScheduleFormat.moveTargets(today: today).map { move($0.title, $0.day, subtitle: ScheduleFormat.day($0.day, today: today)) }
                + [move(L("No Date"), "")]),
            UIAction(title: L("Delete…"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in self?.askDelete(items: [m], plan: nil) },
        ]
    }

    private func swipe(at ip: IndexPath) -> UISwipeActionsConfiguration? {
        guard let m = data.itemIdentifier(for: ip).flatMap({ items[$0]?.item }) else { return nil }
        let del = UIContextualAction(style: .destructive, title: L("Delete")) { [weak self] _, _, done in
            self?.askDelete(items: [m], plan: nil)
            done(false)
        }
        let c = UISwipeActionsConfiguration(actions: [del])
        c.performsFirstActionWithFullSwipe = false
        return c
    }

    private func askDelete(items list: [LibScheduleItem], plan: LibSchedulePlan?) {
        let ws = workspace
        let title = plan.map { String(format: L("Delete the plan “%@” and its %d items?"), $0.title, ws.scheduleItems(planId: $0.id).count) }
            ?? String(format: L("Delete “%@”?"), list.first?.title ?? "")
        Alerts.confirm(title, message: L("It moves to the trash of this workspace."), ok: L("Delete"), in: self) { [weak self] in
            self?.report { try ws.trashSchedule(planIds: plan.map { [$0.id] } ?? [], itemIds: list.map(\.id)) }
        }
    }

    // MARK: 计划

    /// 每份计划：做了几件、目标、转到下一件没做的、整份删掉。
    private func planMenus() -> [UIMenuElement] {
        let plans = workspace.schedulePlans, counts = workspace.schedulePlanCounts()
        guard !plans.isEmpty else { return [UIAction(title: L("No plans yet. Ask an agent to make one."), attributes: .disabled) { _ in }] }
        return plans.map { p in
            let c = counts[p.id] ?? (total: 0, done: 0)
            var sub: [UIMenuElement] = []
            if let next = workspace.scheduleItems(planId: p.id).first(where: { !$0.isDone && !$0.day.isEmpty }) {
                sub.append(UIAction(title: L("Go to the Next Item"), subtitle: next.title, image: UIImage(systemName: "arrow.right")) { [weak self] _ in self?.select(next.day) })
            }
            sub.append(UIAction(title: L("Delete Plan…"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in self?.askDelete(items: [], plan: p) })
            let menu = UIMenu(title: p.title, subtitle: "\(c.done) / \(c.total)", children: p.goal.isEmpty ? sub : [UIMenu(title: String(format: L("Goal: %@"), p.goal), options: .displayInline, children: sub)])
            return menu
        }
    }
}
