import Combine
import UIKit
import UniCore
import UniStore
import UniformTypeIdentifiers

/// 工作区里的书（按分组分段）和 Markdown 笔记（按目录展开），侧栏那一列。
/// 行的标识：书 = 文档 id，笔记 = `note:<NoteRef.key>`，笔记目录 = `dir:<源>:<路径>`，一组题 = `ExerciseScope.rowID`；笔记段 = `notes:<源>`。
@MainActor
final class LibraryViewController: UICollectionViewController, UIDocumentPickerDelegate, UISearchResultsUpdating {
    private let workspace: WorkspaceManager
    var onOpen: (String) -> Void = { _ in }
    var onOpenNote: (NoteRef) -> Void = { _ in }
    var onOpenBoard: (UUID) -> Void = { _ in }
    var onOpenWeb: (String) -> Void = { _ in }
    var onOpenSchedule: () -> Void = {}
    var onOpenExercises: (ExerciseScope) -> Void = { _ in }
    /// 点了搜索结果里的一处（单道题 / 目录项 / 正文）。
    var onOpenHit: (QuickOpenItem.Target) -> Void = { _ in }
    var onLeave: () -> Void = {}
    var onRestore: (BackupService.Item) -> Void = { _ in }
    var onAppear: () -> Void = {}

    private var data: UICollectionViewDiffableDataSource<String, String>!
    private var bag = Set<AnyCancellable>()
    private var query = ""
    /// 搜索时名字以外的几段（题、目录、正文）。
    private(set) lazy var search = LibrarySearch(workspace: workspace)
    /// 眼下列着的搜索结果（行标识 → 结果）。
    private var hitRows: [String: QuickOpenItem] = [:]
    /// 眼下列着的各组题（行标识 → 名字与题数）。
    private var exerciseRows: [String: ExerciseGroupNode] = [:]
    /// 展开着的笔记目录、习题的书和章节。
    private var expanded = Set<String>()

    init(workspace: WorkspaceManager) {
        self.workspace = workspace
        super.init(collectionViewLayout: UICollectionViewLayout())
        title = workspace.name
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func viewDidLoad() {
        super.viewDidLoad()
        var list = UICollectionLayoutListConfiguration(appearance: .sidebar)
        list.headerMode = .supplementary
        list.trailingSwipeActionsConfigurationProvider = { [weak self] ip in self?.swipeActions(at: ip) }
        collectionView.collectionViewLayout = UICollectionViewCompositionalLayout.list(using: list)

        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, String> { [weak self] c, _, id in self?.fill(c, id) }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] c, _, ip in
            var h = UIListContentConfiguration.header()
            let g = self?.data.sectionIdentifier(for: ip.section) ?? ""
            if g == Self.schedule {
                h.text = nil
            } else if g == Self.boardsSection {
                h.text = L("Boards")
            } else if g == Self.webSection {
                h.text = L("Web Pages")
            } else if g == Self.exercisesSection {
                h.text = L("Exercises")
            } else if g.hasPrefix(Self.hitPrefix) {
                h.text = self?.search.groups.first { $0.id == g }?.title
            } else if g.hasPrefix(Self.notesPrefix) {
                let root = self?.workspace.noteTrees.first { Self.notesPrefix + $0.source.id == g }?.source
                h.text = root?.kind == .reference ? root?.name : L("Notes")
            } else {
                h.text = g.isEmpty ? L("Library") : g
            }
            c.contentConfiguration = h
        }
        data = .init(collectionView: collectionView) { cv, ip, id in cv.dequeueConfiguredReusableCell(using: cell, for: ip, item: id) }
        data.sectionSnapshotHandlers.willExpandItem = { [weak self] in self?.expanded.insert($0) }
        data.sectionSnapshotHandlers.willCollapseItem = { [weak self] in self?.expanded.remove($0) }
        data.supplementaryViewProvider = { cv, _, ip in cv.dequeueConfiguredReusableSupplementary(using: header, for: ip) }

        let bar = UISearchController(searchResultsController: nil)
        bar.searchResultsUpdater = self
        bar.obscuresBackgroundDuringPresentation = false
        navigationItem.searchController = bar
        search.onChange = { [weak self] in self?.reload(animated: false) }
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: L("Workspaces"), image: UIImage(systemName: "chevron.backward"), primaryAction: UIAction { [weak self] _ in self?.onLeave() })
        let add = UIBarButtonItem(title: L("Add"), image: UIImage(systemName: "plus"), menu: UIMenu(children: [
            UIAction(title: L("Import PDF"), image: UIImage(systemName: "doc.badge.plus")) { [weak self] _ in self?.importPDF() },
            UIAction(title: L("New Note"), image: UIImage(systemName: "square.and.pencil")) { [weak self] _ in self?.newNote(in: "") },
            UIMenu(title: L("New Board"), image: UIImage(systemName: "scribble.variable"), children: [
                UIAction(title: L("Infinite Canvas")) { [weak self] _ in self?.newBoard(.infinite) },
                UIMenu(title: L("Paged"), children: BoardTemplate.allCases.map { t in
                    UIAction(title: t.label) { [weak self] _ in self?.newBoard(.init(paged: (BoardPageSize.a4.portrait(screen: .zero), t, 1))) }
                }),
            ]),
            UIAction(title: L("Import Web Page Folder…"), image: UIImage(systemName: "globe")) { [weak self] _ in self?.importWeb() },
        ]))
        let backups = UIAction(title: L("Backups"), image: UIImage(systemName: "clock.arrow.circlepath")) { [weak self] _ in
            guard let self else { return }
            let vc = BackupsViewController(workspace: self.workspace) { [weak self] in self?.onRestore($0) }
            self.present(UINavigationController(rootViewController: vc), animated: true)
        }
        let trash = UIAction(title: L("Recently Deleted"), image: UIImage(systemName: "trash")) { [weak self] _ in
            guard let self else { return }
            self.present(UINavigationController(rootViewController: TrashViewController(workspace: self.workspace)), animated: true)
        }
        navigationItem.rightBarButtonItems = [add, UIBarButtonItem(title: L("More"), image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: [trash, backups]))]

        workspace.$documents.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.reload() }.store(in: &bag)
        workspace.$boards.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.reload() }.store(in: &bag)
        workspace.$webDocs.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.reload() }.store(in: &bag)
        workspace.$noteTrees.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.reload() }.store(in: &bag)
        workspace.$name.receive(on: DispatchQueue.main).sink { [weak self] in self?.title = $0 }.store(in: &bag)
        workspace.$localFileFlags.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refreshRows() }.store(in: &bag)
        ServerSyncCoordinator.shared.$downloads.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refreshRows() }.store(in: &bag)
        ServerSyncCoordinator.shared.$status.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.showStatus() }.store(in: &bag)
        workspace.events.receive(on: DispatchQueue.main).sink { [weak self] e in
            switch e {
            case .documentMarksChanged, .exercisesChanged, .exerciseDoneChanged, .scheduleChanged: self?.refreshRows()
            default: break
            }
        }.store(in: &bag)
        showStatus()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        onAppear()
    }

    // MARK: 内容

    func updateSearchResults(for c: UISearchController) {
        query = c.searchBar.text?.trimmingCharacters(in: .whitespaces) ?? ""
        if c.isActive || !query.isEmpty { search.begin() } else { search.end() }
        search.search(query)
        reload()
    }

    private static let notesPrefix = "notes:", notePrefix = "note:", dirPrefix = "dir:"
    private static let boardsSection = "boards:", boardPrefix = "board:"
    private static let exercisesSection = "exercises:", webSection = "webs:", hitPrefix = "hits:"
    /// 日程：最上面单独一行（段与行用同一个标识）。
    private static let schedule = "schedule:"

    private func board(_ id: String) -> BoardNote? {
        guard id.hasPrefix(Self.boardPrefix) else { return nil }
        return workspace.boards.first { $0.id.uuidString == id.dropFirst(Self.boardPrefix.count) }
    }

    private func webDoc(_ id: String) -> LibWebDoc? {
        guard id.hasPrefix(LibWebDoc.rowPrefix) else { return nil }
        return workspace.webDocs.first { $0.id == id.dropFirst(LibWebDoc.rowPrefix.count) }
    }

    /// `folder`：放在内建笔记目录的哪一层（空 = 最外层）。
    private func newNote(in folder: String) {
        Alerts.ask(L("New Note"), placeholder: L("Untitled Note"), ok: L("Create"), in: self) { [weak self] name in
            guard let self else { return }
            do { self.onOpenNote(try self.workspace.createNote(title: name, folder: folder)) } catch { Alerts.report(error, in: self) }
        }
    }

    private func newBoard(_ spec: WorkspaceManager.BoardSpec) {
        do { onOpenBoard(try workspace.createBoard(spec: spec).id) } catch { Alerts.report(error, in: self) }
    }

    private func noteRef(_ id: String) -> NoteRef? { id.hasPrefix(Self.notePrefix) ? NoteRef(key: String(id.dropFirst(Self.notePrefix.count))) : nil }

    /// 目录行显示的名字：`dir:<源>:<路径>` 里路径的最后一段（源的标识里没有冒号，目录名里可能有）。
    static func dirName(_ id: String) -> String {
        let path = id.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false).last.map(String.init) ?? id
        return (path as NSString).lastPathComponent
    }

    /// 一个笔记源的目录树。搜索时不分目录，直接列出名字对得上的。
    private func noteSection(_ t: NoteTreeSection) -> NSDiffableDataSourceSectionSnapshot<String> {
        var out = NSDiffableDataSourceSectionSnapshot<String>()
        func rows(_ n: [NoteItem]) -> [String] { n.map { Self.notePrefix + $0.ref.key } }
        guard query.isEmpty else {
            out.append(rows(t.root.allNotes.filter { $0.title.localizedCaseInsensitiveContains(query) }))
            return out
        }
        func add(_ f: NoteFolder, to parent: String?) {
            for d in f.folders where d.noteCount > 0 {
                let id = Self.dirPrefix + t.source.id + ":" + d.path
                out.append([id], to: parent)
                add(d, to: id)
                if expanded.contains(id) { out.expand([id]) }
            }
            out.append(rows(f.notes), to: parent)
        }
        add(t.root, to: nil)
        return out
    }

    /// 习题：全部 / 错题本 / 收藏 / 每本书 → 章节 / 每个分组（哪几行、什么顺序同 Mac 侧栏）。搜索时只列名字对得上的。
    private func exerciseSection() -> NSDiffableDataSourceSectionSnapshot<String> {
        var out = NSDiffableDataSourceSectionSnapshot<String>()
        exerciseRows = [:]
        let groups = workspace.exerciseGroups().map { $0.withDone(workspace.exerciseDone) }
        func add(_ nodes: [ExerciseGroupNode], to parent: String?) {
            for n in nodes {
                let id = n.scope.rowID
                exerciseRows[id] = n
                if query.isEmpty { out.append([id], to: parent) } else if n.title.localizedCaseInsensitiveContains(query) { out.append([id]) }
                add(n.children, to: id)
                if query.isEmpty, expanded.contains(id) { out.expand([id]) }
            }
        }
        add(groups, to: nil)
        return out
    }

    private func reload(animated: Bool = true) {
        let docs = query.isEmpty ? workspace.documents : workspace.documents.filter { $0.title.localizedCaseInsensitiveContains(query) }
        var snap = NSDiffableDataSourceSnapshot<String, String>()
        if query.isEmpty, !(workspace.documents.isEmpty && workspace.boards.isEmpty && workspace.webDocs.isEmpty && workspace.allNotes.isEmpty) {
            snap.appendSections([Self.schedule])
            snap.appendItems([Self.schedule])
        }
        // 分组顺序同 Mac：未分组在前，其余按名字
        for g in [""] + workspace.groups {
            let ids = docs.filter { $0.group == g }.map(\.id)
            guard !ids.isEmpty else { continue }
            snap.appendSections([g])
            snap.appendItems(ids, toSection: g)
        }
        let boards = workspace.boards.filter { query.isEmpty || $0.displayName.localizedCaseInsensitiveContains(query) }
        if !boards.isEmpty {
            snap.appendSections([Self.boardsSection])
            snap.appendItems(boards.map { Self.boardPrefix + $0.id.uuidString }, toSection: Self.boardsSection)
        }
        let webs = workspace.webDocs.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
        if !webs.isEmpty {
            snap.appendSections([Self.webSection])
            snap.appendItems(webs.map { LibWebDoc.rowPrefix + $0.id }, toSection: Self.webSection)
        }
        let old = Set(data.snapshot().itemIdentifiers)
        snap.reconfigureItems(snap.itemIdentifiers.filter(old.contains))
        // 笔记段、习题段是带层级的，不能混在上面那种平铺的快照里：先留空段，再各段单独给
        let trees = (workspace.noteTrees.map { (id: Self.notesPrefix + $0.source.id, rows: noteSection($0)) }
            + [(id: Self.exercisesSection, rows: exerciseSection())]).filter { !$0.rows.items.isEmpty }
        snap.appendSections(trees.map(\.id))
        // 搜索时：题、目录、正文放在名字对得上的后面
        hitRows = [:]
        for g in query.isEmpty ? [] : search.groups {
            snap.appendSections([g.id])
            for (i, x) in g.items.enumerated() { hitRows["\(g.id)#\(i)"] = x }
            let ids = g.items.indices.map { "\(g.id)#\($0)" }
            snap.appendItems(ids, toSection: g.id)
            snap.reconfigureItems(ids.filter(old.contains))
        }
        data.apply(snap, animatingDifferences: animated && !old.isEmpty && trees.isEmpty)
        for n in trees { data.apply(n.rows, to: n.id, animatingDifferences: false) }
        var empty: UIContentUnavailableConfiguration?
        if docs.isEmpty, trees.isEmpty, boards.isEmpty, webs.isEmpty, hitRows.isEmpty {
            if query.isEmpty {
                empty = .empty()
                empty?.image = UIImage(systemName: "books.vertical")
                empty?.text = L("No documents in this workspace.")
            } else {
                empty = .search()
            }
        }
        contentUnavailableConfiguration = empty
    }

    private func refreshRows() { reload(animated: false) }

    /// 只重填看得见的那一行（不重给快照：带层级的段会跟着收起来）。
    /// 窄屏上直接打开一本书时书库还没露过面（`data` 要到 `viewDidLoad` 才有）：不用管，露面时现填。
    func refreshRow(_ id: String) {
        guard isViewLoaded, let ip = data.indexPath(for: id), let cell = collectionView.cellForItem(at: ip) as? UICollectionViewListCell else { return }
        fill(cell, id)
    }

#if DEBUG
    /// 自测：某本书那一行的小字。
    func selfTestDetail(_ id: String) -> String? {
        guard isViewLoaded else { return nil }
        return data.indexPath(for: id).flatMap { collectionView.cellForItem(at: $0) as? UICollectionViewListCell }
            .flatMap { ($0.contentConfiguration as? UIListContentConfiguration)?.secondaryText }
    }
#endif

    private func fill(_ cell: UICollectionViewListCell, _ id: String) {
        if let x = hitRows[id] {
            var c = UIListContentConfiguration.subtitleCell()
            c.text = x.title
            c.textProperties.numberOfLines = 2
            c.secondaryAttributedText = LibrarySearch.detail(x)
            c.secondaryTextProperties.numberOfLines = 3
            c.image = UIImage(systemName: x.symbol)
            cell.contentConfiguration = c
            cell.accessories = []
            return
        }
        if let ref = noteRef(id) {
            var c = UIListContentConfiguration.cell()
            c.text = workspace.note(ref: ref)?.title ?? ref.title
            c.textProperties.numberOfLines = 2
            c.image = UIImage(systemName: "note.text")
            cell.contentConfiguration = c
            cell.accessories = []
            return
        }
        if let b = board(id) {
            var c = UIListContentConfiguration.cell()
            c.text = b.displayName
            c.textProperties.numberOfLines = 2
            c.image = UIImage(systemName: "scribble.variable")
            cell.contentConfiguration = c
            cell.accessories = []
            return
        }
        if let w = webDoc(id) {
            var c = UIListContentConfiguration.cell()
            c.text = w.title
            c.textProperties.numberOfLines = 2
            c.image = UIImage(systemName: "globe")
            cell.contentConfiguration = c
            cell.accessories = []
            return
        }
        if id == Self.schedule {
            var c = UIListContentConfiguration.cell()
            c.text = L("Schedule")
            c.image = UIImage(systemName: "calendar")
            cell.contentConfiguration = c
            let today = ScheduleDay.today(), items = workspace.scheduleItems(from: today, to: today)
            cell.accessories = items.isEmpty ? [] : [.label(text: "\(items.filter(\.isDone).count) / \(items.count)", options: .init(tintColor: .label))]
            return
        }
        if let n = exerciseRows[id] {
            var c = UIListContentConfiguration.cell()
            c.text = n.title
            c.textProperties.numberOfLines = 2
            c.image = UIImage(systemName: n.scope.symbolName)
            cell.contentConfiguration = c
            // 行本身点了是打开这一组，展开只归右边的箭头
            cell.accessories = [.label(text: n.done.map { "\($0) / \(n.count)" } ?? "\(n.count)", options: .init(tintColor: .label))]
                + (n.children.isEmpty || !query.isEmpty ? [] : [.outlineDisclosure(options: .init(style: .cell))])
            return
        }
        if id.hasPrefix(Self.dirPrefix) {
            var c = UIListContentConfiguration.cell()
            c.text = Self.dirName(id)
            c.image = UIImage(systemName: "folder")
            cell.contentConfiguration = c
            cell.accessories = [.outlineDisclosure(options: .init(style: .header))]   // 点整行就展开 / 收起
            return
        }
        guard let d = workspace.document(id: id) else { return }
        var c = UIListContentConfiguration.subtitleCell()
        c.text = d.title
        c.textProperties.numberOfLines = 2
        c.image = UIImage(systemName: "doc.text")
        // 开着的那本看眼下在哪页：库里的进度存了也不重发文档列表
        let page = workspace.readers.tabs.first { $0.docID == id && !$0.closed && $0.session.hasPages }?.session.currentPageIndex ?? d.readPage
        c.secondaryText = d.pageCount > 0 ? "\(min(page + 1, d.pageCount)) / \(d.pageCount)" : nil
        c.secondaryTextProperties.color = .label
        cell.contentConfiguration = c
        var acc: [UICellAccessory] = []
        if let f = ServerSyncCoordinator.shared.downloadProgress(workspace, documentId: id) {
            let v = UILabel()
            v.font = .monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .footnote).pointSize, weight: .regular)
            v.text = "\(Int(f * 100))%"
            acc.append(.customView(configuration: .init(customView: v, placement: .trailing())))
        } else if !workspace.hasLocalFileCached(id) {
            let v = UIImageView(image: UIImage(systemName: "icloud.and.arrow.down"))
            v.accessibilityLabel = L("Not Downloaded Yet")
            acc.append(.customView(configuration: .init(customView: v, placement: .trailing())))
        } else if ServerSyncCoordinator.shared.isKeptOffline(workspace, documentId: id) {
            let v = UIImageView(image: UIImage(systemName: "pin"))
            v.accessibilityLabel = L("Keep Offline")
            acc.append(.customView(configuration: .init(customView: v, placement: .trailing())))
        }
        cell.accessories = acc
    }

    /// 同步状态放在标题下面一行（只有服务器工作区有）。
    private func showStatus() {
        guard workspace.isServerWorkspace else { navigationItem.subtitle = nil; return }
        let sync = ServerSyncCoordinator.shared
        switch sync.status(of: workspace.folder) {
        case .synced(let at)?: navigationItem.subtitle = String(format: L("Synced %@"), at.formatted(date: .omitted, time: .shortened))
        case .syncing?: navigationItem.subtitle = L("Syncing…")
        case .offline?: navigationItem.subtitle = L("Offline, using the local copy")
        case .noAccount?: navigationItem.subtitle = L("Not connected to its server")
        case .failed(let why)?: navigationItem.subtitle = String(format: L("Sync failed: %@"), why)
        case .needsConfirm?: navigationItem.subtitle = L("Sync paused: deletions need your OK")
        case nil: navigationItem.subtitle = nil
        }
        // 这次要从服务器删的行太多：先停下来问（同一批只弹一次）
        guard let x = sync.claimDeletePrompt(of: workspace.folder) else { return }
        Alerts.confirm(L("Delete These from the Server Too?"), message: String(format: L("%d items were deleted on this device."), x.total),
                       ok: L("Delete"), in: self) { [workspace] in sync.confirmDeletes(workspace) }
    }

    // MARK: 动作

    override func collectionView(_ cv: UICollectionView, didSelectItemAt ip: IndexPath) {
        guard let id = data.itemIdentifier(for: ip) else { return }
        if traitCollection.horizontalSizeClass == .compact { cv.deselectItem(at: ip, animated: true) }
        if let x = hitRows[id] { onOpenHit(x.target) } else if id == Self.schedule { onOpenSchedule() } else if let ref = noteRef(id) { onOpenNote(ref) } else if let b = board(id) { onOpenBoard(b.id) } else if let w = webDoc(id) { onOpenWeb(w.id) } else if let n = exerciseRows[id] { onOpenExercises(n.scope) } else if !id.hasPrefix(Self.dirPrefix) { onOpen(id) }
    }

    override func collectionView(_ cv: UICollectionView, contextMenuConfigurationForItemsAt ips: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let ip = ips.first, let id = data.itemIdentifier(for: ip), !actions(for: id).isEmpty else { return nil }
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in self.map { UIMenu(children: $0.actions(for: id)) } })
    }

    private func actions(for id: String) -> [UIMenuElement] {
        if let ref = noteRef(id) {
            guard !workspace.isMirrorSource(ref.sourceID) else { return [] }
            return [
                UIAction(title: L("Rename"), image: UIImage(systemName: "pencil")) { [weak self] _ in
                    Alerts.ask(L("Rename Note"), text: ref.title, ok: L("Rename"), in: self) { name in
                        if let self, !name.isEmpty { MarkdownDocView.rename(ref, to: name, in: self.workspace, from: self) }
                    }
                },
                UIAction(title: L("Move to Folder…"), image: UIImage(systemName: "folder")) { [weak self] _ in
                    guard let self else { return }
                    NoteFolderPicker(workspace: self.workspace, source: ref.sourceID, current: ref.folder) { [weak self] to in
                        if let self { MarkdownDocView.move(ref, to: to, in: self.workspace, from: self) }
                    }.present(from: self)
                },
                UIAction(title: L("Delete"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in self?.askDelete(ref) },
            ]
        }
        if id.hasPrefix(Self.dirPrefix + NoteRoot.workspaceID + ":") {
            let folder = String(id.dropFirst((Self.dirPrefix + NoteRoot.workspaceID + ":").count))
            let name = (folder as NSString).lastPathComponent, up = (folder as NSString).deletingLastPathComponent
            return [
                UIAction(title: L("New Note Here"), image: UIImage(systemName: "square.and.pencil")) { [weak self] _ in self?.newNote(in: folder) },
                UIAction(title: L("Rename Folder…"), image: UIImage(systemName: "pencil")) { [weak self] _ in
                    Alerts.ask(L("Rename Folder"), text: name, ok: L("Rename"), in: self) { new in
                        if let self, !new.isEmpty { MarkdownDocView.moveFolder(folder, source: NoteRoot.workspaceID, name: new, in: self.workspace, from: self) }
                    }
                },
                UIAction(title: L("Move to Folder…"), image: UIImage(systemName: "folder")) { [weak self] _ in
                    guard let self else { return }
                    NoteFolderPicker(workspace: self.workspace, source: NoteRoot.workspaceID, current: up, moving: folder) { [weak self] to in
                        if let self { MarkdownDocView.moveFolder(folder, source: NoteRoot.workspaceID, parent: to, in: self.workspace, from: self) }
                    }.present(from: self)
                },
            ]
        }
        if let b = board(id) {
            return [
                UIAction(title: L("Rename"), image: UIImage(systemName: "pencil")) { [weak self] _ in
                    Alerts.ask(L("Rename"), text: b.title, placeholder: L("Untitled Board"), ok: L("Rename"), in: self) { self?.rename(b, to: $0) }
                },
                UIAction(title: L("Delete"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in self?.askDelete(b) },
            ]
        }
        if let w = webDoc(id) {
            return [
                UIAction(title: L("Rename"), image: UIImage(systemName: "pencil")) { [weak self] _ in
                    Alerts.ask(L("Rename"), text: w.title, ok: L("Rename"), in: self) { self?.workspace.renameWebDoc(id: w.id, title: $0) }
                },
                UIAction(title: L("Delete"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in self?.askDelete(w) },
            ]
        }
        guard let d = workspace.document(id: id) else { return [] }
        var out: [UIMenuElement] = [
            UIAction(title: L("Rename"), image: UIImage(systemName: "pencil")) { [weak self] _ in
                Alerts.ask(L("Rename"), text: d.title, ok: L("Rename"), in: self) { name in
                    if !name.isEmpty { self?.workspace.rename(documentId: id, title: name) }
                }
            },
        ]
        if workspace.isServerWorkspace {
            let sync = ServerSyncCoordinator.shared, kept = sync.isKeptOffline(workspace, documentId: id)
            out.append(UIAction(title: L("Keep Offline"), image: UIImage(systemName: "pin"), state: kept ? .on : .off) { [weak self] _ in
                guard let self else { return }
                for x in sync.setKeepOffline(self.workspace, ids: [id], on: !kept) { self.download(x) }
            })
            if workspace.hasLocalFileCached(id) {
                out.append(UIAction(title: L("Remove Local File…"), image: UIImage(systemName: "xmark.icloud")) { [weak self] _ in self?.removeLocal(d) })
            } else {
                out.append(UIAction(title: L("Download from Server"), image: UIImage(systemName: "icloud.and.arrow.down")) { [weak self] _ in self?.download(id) })
            }
        }
        if workspace.hasLocalFileCached(id) { out += OCRMenu.actions(documentId: id, in: workspace, from: self) }
        out.append(UIAction(title: L("Delete"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in self?.askDelete(d) })
        return out
    }

    private func swipeActions(at ip: IndexPath) -> UISwipeActionsConfiguration? {
        guard let id = data.itemIdentifier(for: ip) else { return nil }
        let ask: () -> Void
        if let d = workspace.document(id: id) { ask = { [weak self] in self?.askDelete(d) } }
        else if let ref = noteRef(id), !workspace.isMirrorSource(ref.sourceID) { ask = { [weak self] in self?.askDelete(ref) } }
        else if let b = board(id) { ask = { [weak self] in self?.askDelete(b) } }
        else if let w = webDoc(id) { ask = { [weak self] in self?.askDelete(w) } }
        else { return nil }
        let del = UIContextualAction(style: .destructive, title: L("Delete")) { _, _, done in
            ask()
            done(false)
        }
        let c = UISwipeActionsConfiguration(actions: [del])
        c.performsFirstActionWithFullSwipe = false
        return c
    }

    /// 正开着的那篇改会话里的名字（它自己会落库）；直接改库的话，下次落库又被会话里的旧名字盖掉。
    private func rename(_ b: BoardNote, to title: String) {
        let open = workspace.readers.tabs.first { $0.session.board?.id == b.id }?.session
        if let open, let i = open.scratchPads.firstIndex(where: { $0.id == b.id }) {
            open.scratchPads[i].title = title
            open.scratchPads[i].updatedAt = .now
        } else {
            workspace.renameBoard(id: b.id, title: title)
        }
    }

    private func askDelete(_ ref: NoteRef) {
        Alerts.confirm(String(format: L("Delete “%@”?"), ref.title), message: L("It moves to the .trash folder inside Notes."), ok: L("Delete"), in: self) { [weak self] in
            guard let self else { return }
            MarkdownDocView.flushEditors(showing: ref, in: self.workspace)
            do { try self.workspace.deleteNote(ref) } catch { Alerts.report(error, in: self) }
        }
    }

    private func askDelete(_ b: BoardNote) {
        Alerts.confirm(String(format: L("Delete “%@”?"), b.displayName), message: L("It moves to the trash of this workspace."), ok: L("Delete"), in: self) { [weak self] in
            guard let self else { return }
            // 开着的先把还没落库的写完，回收站里那份才是全的
            for t in self.workspace.readers.tabs where t.session.board?.id == b.id { t.session.flushBoard(self.workspace) }
            do { try self.workspace.trashBoard(id: b.id) } catch { Alerts.report(error, in: self) }
        }
    }

    private func askDelete(_ w: LibWebDoc) {
        Alerts.confirm(String(format: L("Delete “%@”?"), w.title), message: L("It moves to the trash of this workspace."), ok: L("Delete"), in: self) { [weak self] in
            guard let self else { return }
            do { try self.workspace.trashWebDoc(id: w.id) } catch { Alerts.report(error, in: self) }
        }
    }

    private func askDelete(_ d: LibDocument) {
        // 正开着的书先请用户关掉：删了库里的行，开着的界面还会往里写
        guard !ServerSyncCoordinator.isShowing(workspace, d.id) else {
            Alerts.report(ServerSyncError.documentOpen, in: self)
            return
        }
        let detail = workspace.deletionSummary(documentId: d.id)
        Alerts.confirm(String(format: L("Delete “%@”?"), d.title), message: detail.isEmpty ? L("It moves to the trash of this workspace.") : detail,
                       ok: L("Delete"), in: self) { [weak self] in
            guard let self else { return }
            do { try self.workspace.trashDocument(id: d.id) } catch { Alerts.report(error, in: self) }
        }
    }

    private func download(_ id: String) {
        Task {
            do { try await ServerSyncCoordinator.shared.downloadPDF(workspace, documentId: id) } catch { Alerts.report(error, in: self) }
        }
    }

    private func removeLocal(_ d: LibDocument) {
        Alerts.confirm(String(format: L("Remove the file of “%@” from this device?"), d.title), message: L("Notes stay. You can download it again."),
                       ok: L("Remove"), in: self) { [weak self] in
            guard let self else { return }
            Task {
                do { try await ServerSyncCoordinator.shared.removeLocalFile(self.workspace, documentId: d.id) } catch { Alerts.report(error, in: self) }
            }
        }
    }

    // MARK: 导入

    private func importPDF() {
        let p = UIDocumentPickerViewController(forOpeningContentTypes: [.pdf], asCopy: true)
        p.allowsMultipleSelection = true
        p.delegate = self
        present(p, animated: true)
    }

    /// 选一个文件夹（html + 图片 / css / js …）整个拷进工作区。
    private func importWeb() {
        let p = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        p.delegate = self
        present(p, animated: true)
    }

    private func importWeb(from folder: URL) async {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        navigationItem.subtitle = L("Importing…")
        defer { showStatus() }
        do { onOpenWeb(try await workspace.importWebFolder(folder).id) } catch { Alerts.report(error, in: self) }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        if let f = urls.first, f.hasDirectoryPath {
            Task { await importWeb(from: f) }
            return
        }
        Task {
            for u in urls {
                do { _ = try await workspace.importPDF(at: u) } catch { Alerts.report(error, in: self) }
                try? FileManager.default.removeItem(at: u)   // 选取器拷出来的临时文件，已经进工作区了
            }
        }
    }
}
