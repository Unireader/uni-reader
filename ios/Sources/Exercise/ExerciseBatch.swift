import UIKit
import UniCore

/// 对一道或几道题做的事：收藏、标签、章节、分组、解除与书的关联、移出错题本、清做题记录、复制、删除。
/// 题目列表里长按一行、或「选择」几行后的菜单共用；哪些在什么时候出现同 Mac 的列表右键。
@MainActor
struct ExerciseBatch {
    let items: [Exercise]
    let deck: ExerciseDeck
    let workspace: WorkspaceManager
    weak var host: UIViewController?

    private var ids: [String] { items.map(\.id) }

    private func run(_ f: () throws -> Void) { do { try f() } catch { Alerts.report(error, in: host) } }

    func menu() -> [UIMenuElement] {
        guard !items.isEmpty else { return [] }
        var edit: [UIMenuElement] = [star()]
        let docs = Set(items.map { $0.documentId ?? "" })
        // 章节一次只能改同一本书里的（列的是那本书的目录）
        if docs.count == 1, let d = docs.first, !d.isEmpty {
            edit.append(UIAction(title: L("Set Chapter…"), image: UIImage(systemName: "list.bullet.indent")) { _ in askChapter(d) })
        }
        if items.count == 1, let e = items.first, e.documentId != nil, e.page != nil {
            edit.append(UIAction(title: L("Set Question Area…"), image: UIImage(systemName: "crop")) { _ in
                guard let host else { return }
                ExerciseRegionViewController.present(e, workspace: workspace, from: host) { region, next, skip in
                    run { try deck.setRegion(id: e.id, region, next: next, skip: skip) }
                }
            })
        }
        if items.allSatisfy({ $0.documentId == nil }) { edit.append(groupMenu()) } else {
            edit.append(UIAction(title: L("Unlink from PDF…"), image: UIImage(systemName: "link.badge.plus")) { _ in askDetach() })
        }
        edit.append(UIAction(title: L("Add Tags…"), image: UIImage(systemName: "tag")) { _ in askTags() })
        let tags = ExerciseTag.all(in: items)
        if !tags.isEmpty {
            edit.append(UIMenu(title: L("Remove Tags"), image: UIImage(systemName: "tag.slash"), children: tags.map { t in
                UIAction(title: t) { _ in run { try deck.setTags(ids: ids, [t], mode: .remove) } }
            }))
        }
        if items.contains(where: \.wrong) {
            edit.append(UIAction(title: L("Remove from Mistakes"), image: UIImage(systemName: "bookmark.slash")) { _ in
                for e in items where e.wrong { deck.setWrong(e, false) }
            })
        }
        let done = workspace.exercisesWithAttempts(ids: ids)
        if !done.isEmpty {
            edit.append(UIAction(title: done.count == 1 ? L("Clear Practice Record…") : String(format: L("Clear Practice Records of %d Exercises…"), done.count),
                                 image: UIImage(systemName: "eraser")) { _ in askClear(done) })
        }
        return [
            UIMenu(options: .displayInline, children: edit),
            UIAction(title: L("Copy Question"), image: UIImage(systemName: "doc.on.doc")) { _ in UIPasteboard.general.string = ExerciseCopyText.text(items) },
            UIAction(title: items.count == 1 ? L("Delete Exercise…") : String(format: L("Delete %d Exercises…"), items.count), image: UIImage(systemName: "trash"),
                     attributes: .destructive) { _ in askDelete() },
        ]
    }

    private func star() -> UIAction {
        let on = !items.allSatisfy(\.starred)
        return UIAction(title: on ? L("Star") : L("Unstar"), image: UIImage(systemName: on ? "star" : "star.slash")) { _ in
            for e in items where e.starred != on { deck.setStarred(e, on) }
        }
    }

    /// 分组就是个名字：里面没有题了它就不在了。
    private func groupMenu() -> UIMenu {
        let current = Set(items.map { $0.group ?? "" })
        func move(_ g: String) { run { try workspace.setExerciseGroup(ids: ids, g) } }
        var out: [UIMenuElement] = workspace.exerciseGroupNames.map { g in UIAction(title: g, state: current == [g] ? .on : .off) { _ in move(g) } }
        out.append(UIAction(title: L("New Group…"), image: UIImage(systemName: "plus")) { _ in
            Alerts.ask(L("New Group"), placeholder: L("Group Name"), ok: L("Create"), in: host) { if !$0.isEmpty { move($0) } }
        })
        if current != [""] { out.append(UIAction(title: L("Remove from Group"), image: UIImage(systemName: "minus.circle")) { _ in move("") }) }
        return UIMenu(title: L("Move to Group"), image: UIImage(systemName: "folder"), children: out)
    }

    private func askChapter(_ doc: String) {
        ExerciseOriginal.chapters(documentId: doc, workspace: workspace) { toc in
            guard let host else { return }
            ExerciseChapterPicker(toc: toc, current: items.count == 1 ? items[0].chapter : nil) { choice in setChapter(choice, toc: toc) }.present(from: host)
        }
    }

    func setChapter(_ choice: ExerciseChapterPicker.Choice, toc: [ExerciseChapterNode]) {
        run {
            switch choice {
            case .auto: try workspace.autoAssignExerciseChapters(ids: ids, toc: toc)
            case .path(let p): try workspace.setExerciseChapter(ids: ids, p)
            }
        }
    }

    private func askTags() {
        Alerts.ask(items.count == 1 ? L("Add Tags") : String(format: L("Add Tags to %d Questions"), items.count), ok: L("Add"), in: host) { text in
            let tags = ExerciseTag.clean(text.components(separatedBy: CharacterSet(charactersIn: ",，;；")))
            if !tags.isEmpty { run { try deck.setTags(ids: ids, tags, mode: .add) } }
        }
    }

    private func askDetach() {
        let linked = items.filter { $0.documentId != nil }.map(\.id)
        Alerts.confirm(linked.count == 1 ? L("Unlink this exercise from its PDF?") : String(format: L("Unlink %d exercises from their PDF?"), linked.count),
                       message: L("Your answers and notes stay; the page number and original image are dropped. This can’t be undone."), ok: L("Unlink"), in: host) {
            run { try workspace.detachExercises(ids: linked) }
        }
    }

    private func askClear(_ done: [String]) {
        Alerts.confirm(done.count == 1 ? L("Clear the practice record of this exercise?") : String(format: L("Clear the practice records of %d exercises?"), done.count),
                       message: L("You can put it back from Recently Deleted."), ok: L("Clear"), in: host) {
            run { _ = try workspace.clearExerciseAttempts(ids: done) }
        }
    }

    func askDelete() {
        Alerts.confirm(items.count == 1 ? L("Delete this exercise?") : String(format: L("Delete %d exercises?"), items.count),
                       message: L("Its practice history is deleted too. You can put it back from Recently Deleted."), ok: L("Delete"), in: host) {
            run { try workspace.trashExercises(ids: ids) }
        }
    }
}

/// 选章节：按页码自动 / 不设 / 目录里的一节 / 自己写一个。
@MainActor
final class ExerciseChapterPicker: UITableViewController {
    enum Choice {
        /// 每道题按自己的页码从目录里定。
        case auto
        case path([String])
    }

    private let toc: [[String]]
    private let current: [String]?
    private let done: (Choice) -> Void

    init(toc: [ExerciseChapterNode], current: [String]?, done: @escaping (Choice) -> Void) {
        self.toc = ExerciseChapter.flatten(toc)
        self.current = current
        self.done = done
        super.init(style: .insetGrouped)
        title = L("Set Chapter")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    func present(from vc: UIViewController) {
        let nav = UINavigationController(rootViewController: self)
        nav.sheetPresentationController?.detents = [.medium(), .large()]
        nav.sheetPresentationController?.prefersGrabberVisible = true
        vc.present(nav, animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "row")
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
    }

    private func finish(_ c: Choice) {
        let done = done
        dismiss(animated: true) { done(c) }
    }

    override func numberOfSections(in t: UITableView) -> Int { toc.isEmpty ? 1 : 2 }
    override func tableView(_ t: UITableView, numberOfRowsInSection s: Int) -> Int { s == 0 ? 3 : toc.count }

    override func tableView(_ t: UITableView, cellForRowAt ip: IndexPath) -> UITableViewCell {
        let cell = t.dequeueReusableCell(withIdentifier: "row", for: ip)
        var c = UIListContentConfiguration.cell(), on = false
        if ip.section == 0 {
            c.text = [toc.isEmpty ? L("Automatic (this PDF has no table of contents)") : L("Automatic, by page"), L("No Chapter"), L("Type a Name…")][ip.row]
            if ip.row == 0, toc.isEmpty { c.textProperties.color = .tertiaryLabel }
            on = ip.row == 1 && current?.isEmpty == true
        } else {
            c.text = toc[ip.row].last
            on = toc[ip.row] == current
        }
        cell.contentConfiguration = c
        cell.indentationLevel = ip.section == 0 ? 0 : max(0, toc[ip.row].count - 1)
        cell.indentationWidth = 20
        cell.accessoryType = on ? .checkmark : .none
        return cell
    }

    override func tableView(_ t: UITableView, didSelectRowAt ip: IndexPath) {
        t.deselectRow(at: ip, animated: true)
        if ip.section == 1 { return finish(.path(toc[ip.row])) }
        switch ip.row {
        case 0: if !toc.isEmpty { finish(.auto) }
        case 1: finish(.path([]))
        default:
            Alerts.ask(L("Set Chapter"), text: current.map(ExerciseChapter.display) ?? "", placeholder: L("e.g. Chapter 2 › 2.3"), ok: L("OK"), in: self) { [weak self] text in
                self?.finish(.path(ExerciseChapter.clean(text.components(separatedBy: CharacterSet(charactersIn: "›>")))))
            }
        }
    }
}
