import Combine
import UIKit
import UniCore

/// 回顾点列表：这本书的或整个工作区的，按标签 / 期号筛；看完点一下，期号往后推（`docs/TOC-REVIEW-PLAN.md §3`，规则同 Mac 的 Inspector）。
@MainActor
final class ReviewListViewController: UITableViewController {
    private let session: DocSession
    private let workspace: WorkspaceManager
    /// 点了别的书里的一条。
    private let openOther: (ReviewMark) -> Void
    /// 只在内存，全 App 共用一份。
    static var filter = ReviewFilter()
    private(set) var shown: [ReviewMark] = []
    private var source: [ReviewMark] = []
    private var bag = Set<AnyCancellable>()

    init(session: DocSession, workspace: WorkspaceManager, openOther: @escaping (ReviewMark) -> Void) {
        self.session = session
        self.workspace = workspace
        self.openOther = openOther
        super.init(style: .plain)
        title = L("Reviews")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "row")
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        navigationItem.rightBarButtonItems = [
            UIBarButtonItem(title: L("Add Review Point"), image: UIImage(systemName: "plus"), primaryAction: UIAction { [weak self] _ in self?.add() }),
            UIBarButtonItem(title: L("Filter"), image: UIImage(systemName: "line.3.horizontal.decrease"),
                            menu: UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] done in done(self?.filterMenu() ?? []) }])),
        ]
        workspace.events.receive(on: DispatchQueue.main).sink { [weak self] e in if case .reviewMarksChanged = e { self?.reload() } }.store(in: &bag)
        reload()
    }

    private func reload() {
        let f = Self.filter, titles = Dictionary(workspace.documents.map { ($0.id, $0.title) }) { a, _ in a }
        source = f.wholeWorkspace ? workspace.allReviewMarks() : session.documentId.map { workspace.reviewMarks(documentId: $0) } ?? []
        shown = source.filter(f.matches).sorted { a, b in
            if a.period != b.period { return a.period < b.period }
            if a.documentId != b.documentId { return (titles[a.documentId] ?? "").localizedStandardCompare(titles[b.documentId] ?? "") == .orderedAscending }
            return ReviewMark.before(a, b)
        }
        var c = UIContentUnavailableConfiguration.empty()
        c.image = UIImage(systemName: "arrow.trianglehead.clockwise")
        c.text = source.isEmpty ? L("No review points yet.") : L("No review points match the filter.")
        contentUnavailableConfiguration = shown.isEmpty ? c : nil
        navigationItem.subtitle = ([f.wholeWorkspace ? L("Whole Workspace") : L("This Document")] + [f.tag, f.period.map { String(format: L("Period %d"), $0) }].compactMap { $0 })
            .joined(separator: " · ")
        tableView.reloadData()
    }

    // MARK: 筛选

    private func filterMenu() -> [UIMenuElement] {
        let f = Self.filter
        func set(_ title: String, on: Bool, _ change: @escaping (inout ReviewFilter) -> Void) -> UIAction {
            UIAction(title: title, state: on ? .on : .off) { [weak self] _ in change(&Self.filter); self?.reload() }
        }
        let tags = Set(source.map(\.tag)).union(f.tag.map { [$0] } ?? []).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let periods = Set(source.filter { f.tag == nil || $0.tag == f.tag }.map(\.period)).union(f.period.map { [$0] } ?? []).sorted()
        let step = ReviewMark.advanceStep
        return [
            UIMenu(options: .displayInline, children: [set(L("This Document"), on: !f.wholeWorkspace) { $0.wholeWorkspace = false },
                                                       set(L("Whole Workspace"), on: f.wholeWorkspace) { $0.wholeWorkspace = true }]),
            UIMenu(title: L("Tag"), subtitle: f.tag, image: UIImage(systemName: "tag"),
                   children: [set(L("All Tags"), on: f.tag == nil) { $0.tag = nil }] + tags.map { t in set(t, on: f.tag == t) { $0.tag = t } }),
            UIMenu(title: L("Period"), subtitle: f.period.map { "\($0)" }, image: UIImage(systemName: "number"),
                   children: [set(L("All Periods"), on: f.period == nil) { $0.period = nil }]
                       + periods.map { p in set(String(format: L("Period %d"), p), on: f.period == p) { $0.period = p } }),
            UIMenu(title: String(format: L("Move %d period(s) when reviewed"), step), image: UIImage(systemName: "forward"),
                   children: Set([1, 2, 3, 5, 7, 10, step]).sorted().map { n in
                       UIAction(title: "\(n)", state: n == step ? .on : .off) { [weak self] _ in ReviewMark.advanceStep = n; self?.reload() }
                   }),
        ]
    }

    // MARK: 操作

    private func add() {
        guard let id = session.documentId else { return }
        let at = session.currentMark
        let m = ReviewMark(documentId: id, page: at.page, frac: at.frac, tag: ReviewMark.lastTag, period: ReviewMark.lastPeriod)
        push(TOCReviewForms.review(m, isNew: true, hint: TOCReviewForms.hint(session, page: at.page), workspace: workspace) { [weak self] in Alerts.report($0, in: self) })
    }

    private func push(_ vc: UIViewController) { navigationController?.pushViewController(vc, animated: true) }

    func advance(_ m: ReviewMark) {
        var x = m
        x.advance(by: ReviewMark.advanceStep)
        do { try workspace.saveReviewMarks([x]) } catch { Alerts.report(error, in: self) }
    }

    private func edit(_ m: ReviewMark) {
        push(TOCReviewForms.review(m, isNew: false, hint: place(m, book: true), workspace: workspace) { [weak self] in Alerts.report($0, in: self) })
    }

    private func delete(_ m: ReviewMark) { do { try workspace.deleteReviewMarks([m]) } catch { Alerts.report(error, in: self) } }

    private func place(_ m: ReviewMark, book: Bool) -> String {
        ([book ? workspace.document(id: m.documentId)?.title : nil, String(format: L("Page %d"), m.page + 1)] as [String?]).compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: 表格

    override func tableView(_ t: UITableView, numberOfRowsInSection s: Int) -> Int { shown.count }

    override func tableView(_ t: UITableView, cellForRowAt ip: IndexPath) -> UITableViewCell {
        let cell = t.dequeueReusableCell(withIdentifier: "row", for: ip), m = shown[ip.row]
        var c = UIListContentConfiguration.subtitleCell()
        c.text = "\(m.tag) · \(String(format: L("Period %d"), m.period))"
        c.textProperties.font = .preferredFont(forTextStyle: .headline)
        let foot = place(m, book: Self.filter.wholeWorkspace) + (m.reviews > 0 ? " · " + String(format: L("Reviewed %d time(s)"), m.reviews) : "")
        c.secondaryText = m.remark.isEmpty ? foot : m.remark + "\n" + foot
        c.secondaryTextProperties.color = .label
        c.secondaryTextProperties.numberOfLines = 5
        cell.contentConfiguration = c
        let done = UIButton(configuration: .plain(), primaryAction: UIAction { [weak self] _ in self?.advance(m) })
        done.configuration?.image = UIImage(systemName: "checkmark.circle")
        done.configuration?.preferredSymbolConfigurationForImage = .init(textStyle: .title2)
        done.accessibilityLabel = String(format: L("Reviewed — move to period %d"), m.period + ReviewMark.advanceStep)
        done.frame.size = CGSize(width: 44, height: 44)
        cell.accessoryView = done
        return cell
    }

    override func tableView(_ t: UITableView, didSelectRowAt ip: IndexPath) {
        let m = shown[ip.row]
        dismiss(animated: true)
        if m.documentId == session.documentId { session.jump(page: m.page, frac: m.frac, kind: .list, label: m.tag) } else { openOther(m) }
    }

    override func tableView(_ t: UITableView, trailingSwipeActionsConfigurationForRowAt ip: IndexPath) -> UISwipeActionsConfiguration? {
        let m = shown[ip.row]
        return .init(actions: [UIContextualAction(style: .destructive, title: L("Delete")) { [weak self] _, _, done in self?.delete(m); done(true) },
                               UIContextualAction(style: .normal, title: L("Edit")) { [weak self] _, _, done in self?.edit(m); done(true) }])
    }
}
