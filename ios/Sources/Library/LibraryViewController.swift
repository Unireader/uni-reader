import Combine
import UIKit
import UniCore
import UniStore
import UniformTypeIdentifiers

/// 工作区里的书（按分组分段）和 Markdown 笔记（按目录展开），侧栏那一列。
/// 行的标识：书 = 文档 id，笔记 = `note:<NoteRef.key>`，笔记目录 = `dir:<源>:<路径>`；笔记段 = `notes:<源>`。
@MainActor
final class LibraryViewController: UICollectionViewController, UIDocumentPickerDelegate, UISearchResultsUpdating {
    private let workspace: WorkspaceManager
    var onOpen: (String) -> Void = { _ in }
    var onOpenNote: (NoteRef) -> Void = { _ in }
    var onLeave: () -> Void = {}
    var onAppear: () -> Void = {}

    private var data: UICollectionViewDiffableDataSource<String, String>!
    private var bag = Set<AnyCancellable>()
    private var query = ""
    /// 展开着的笔记目录。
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
            if g.hasPrefix(Self.notesPrefix) {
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

        let search = UISearchController(searchResultsController: nil)
        search.searchResultsUpdater = self
        search.obscuresBackgroundDuringPresentation = false
        navigationItem.searchController = search
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: L("Workspaces"), image: UIImage(systemName: "chevron.backward"), primaryAction: UIAction { [weak self] _ in self?.onLeave() })
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: L("Import PDF"), image: UIImage(systemName: "plus"), primaryAction: UIAction { [weak self] _ in self?.importPDF() })

        workspace.$documents.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.reload() }.store(in: &bag)
        workspace.$noteTrees.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.reload() }.store(in: &bag)
        workspace.$name.receive(on: DispatchQueue.main).sink { [weak self] in self?.title = $0 }.store(in: &bag)
        workspace.$localFileFlags.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refreshRows() }.store(in: &bag)
        ServerSyncCoordinator.shared.$downloads.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refreshRows() }.store(in: &bag)
        ServerSyncCoordinator.shared.$status.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.showStatus() }.store(in: &bag)
        workspace.events.receive(on: DispatchQueue.main).sink { [weak self] e in if case .documentMarksChanged = e { self?.refreshRows() } }.store(in: &bag)
        showStatus()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        onAppear()
    }

    // MARK: 内容

    func updateSearchResults(for c: UISearchController) {
        query = c.searchBar.text?.trimmingCharacters(in: .whitespaces) ?? ""
        reload()
    }

    private static let notesPrefix = "notes:", notePrefix = "note:", dirPrefix = "dir:"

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

    private func reload(animated: Bool = true) {
        let docs = query.isEmpty ? workspace.documents : workspace.documents.filter { $0.title.localizedCaseInsensitiveContains(query) }
        var snap = NSDiffableDataSourceSnapshot<String, String>()
        // 分组顺序同 Mac：未分组在前，其余按名字
        for g in [""] + workspace.groups {
            let ids = docs.filter { $0.group == g }.map(\.id)
            guard !ids.isEmpty else { continue }
            snap.appendSections([g])
            snap.appendItems(ids, toSection: g)
        }
        let old = Set(data.snapshot().itemIdentifiers)
        snap.reconfigureItems(snap.itemIdentifiers.filter(old.contains))
        // 笔记段是带层级的，不能混在上面那种平铺的快照里：先留空段，再各段单独给
        let notes = workspace.noteTrees.map { (id: Self.notesPrefix + $0.source.id, rows: noteSection($0)) }.filter { !$0.rows.items.isEmpty }
        snap.appendSections(notes.map(\.id))
        data.apply(snap, animatingDifferences: animated && !old.isEmpty && notes.isEmpty)
        for n in notes { data.apply(n.rows, to: n.id, animatingDifferences: false) }
        var empty: UIContentUnavailableConfiguration?
        if docs.isEmpty, notes.isEmpty {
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

    private func fill(_ cell: UICollectionViewListCell, _ id: String) {
        if let ref = noteRef(id) {
            var c = UIListContentConfiguration.cell()
            c.text = workspace.note(ref: ref)?.title ?? ref.title
            c.textProperties.numberOfLines = 2
            c.image = UIImage(systemName: "note.text")
            cell.contentConfiguration = c
            cell.accessories = []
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
        c.secondaryText = d.pageCount > 0 ? "\(min(d.readPage + 1, d.pageCount)) / \(d.pageCount)" : nil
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
        if let ref = noteRef(id) { onOpenNote(ref) } else if !id.hasPrefix(Self.dirPrefix) { onOpen(id) }
    }

    override func collectionView(_ cv: UICollectionView, contextMenuConfigurationForItemsAt ips: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let ip = ips.first, let id = data.itemIdentifier(for: ip), workspace.document(id: id) != nil else { return nil }
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in self.map { UIMenu(children: $0.actions(for: id)) } })
    }

    private func actions(for id: String) -> [UIMenuElement] {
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
        out.append(UIAction(title: L("Delete"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in self?.askDelete(d) })
        return out
    }

    private func swipeActions(at ip: IndexPath) -> UISwipeActionsConfiguration? {
        guard let id = data.itemIdentifier(for: ip), let d = workspace.document(id: id) else { return nil }
        let del = UIContextualAction(style: .destructive, title: L("Delete")) { [weak self] _, _, done in
            self?.askDelete(d)
            done(false)
        }
        let c = UISwipeActionsConfiguration(actions: [del])
        c.performsFirstActionWithFullSwipe = false
        return c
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

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        Task {
            for u in urls {
                do { _ = try await workspace.importPDF(at: u) } catch { Alerts.report(error, in: self) }
                try? FileManager.default.removeItem(at: u)   // 选取器拷出来的临时文件，已经进工作区了
            }
        }
    }
}
