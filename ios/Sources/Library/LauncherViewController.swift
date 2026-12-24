import Combine
import SwiftUI
import UIKit
import UniCore
import UniStore
import UniSyncClient

/// 首页：本机有哪些工作区、连着的服务器上有哪些。
@MainActor
final class LauncherViewController: UITableViewController {
    private enum Row {
        case local(RecentWorkspace)
        case remote(ServerAccount, ServerClient.WorkspaceInfo)
        case message(String)
    }
    private struct Section { var title: String; var rows: [Row] }

    private weak var router: AppRouter?
    private var sections: [Section] = []
    private var remote: [String: Result<[ServerClient.WorkspaceInfo], Error>] = [:]
    private var opening = false
    private var bag = Set<AnyCancellable>()

    init(router: AppRouter) {
        self.router = router
        super.init(style: .insetGrouped)
        title = L("Workspaces")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationController?.navigationBar.prefersLargeTitles = true
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "row")
        navigationItem.rightBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "plus"), menu: UIMenu(children: [
            UIAction(title: L("New Workspace…"), image: UIImage(systemName: "folder.badge.plus")) { [weak self] _ in self?.create() },
            UIAction(title: L("Connect to Server…"), image: UIImage(systemName: "server.rack")) { [weak self] _ in self?.showServers() },
        ]))
        navigationItem.rightBarButtonItem?.accessibilityLabel = L("Add")
        navigationItem.rightBarButtonItems?.append(UIBarButtonItem(title: L("Write on Your Mac"), image: UIImage(systemName: "macbook.and.iphone"), primaryAction: UIAction { [weak self] _ in
            let nav = UINavigationController(rootViewController: PadConnectViewController())
            nav.modalPresentationStyle = .formSheet
            self?.present(nav, animated: true)
        }))
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: L("Settings"), image: UIImage(systemName: "gearshape"),
                                                           primaryAction: UIAction { [weak self] _ in self?.showForm(SettingsView()) })
        refreshControl = UIRefreshControl(frame: .zero, primaryAction: UIAction { [weak self] _ in
            Task { await self?.loadRemote(); self?.refreshControl?.endRefreshing() }
        })
        WorkspaceRegistry.shared.$recents.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.rebuild() }.store(in: &bag)
        ServerSyncCoordinator.shared.$workspaceDownloads.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.tableView.reloadData() }.store(in: &bag)
        ServerAccounts.shared.$all.receive(on: DispatchQueue.main).sink { [weak self] _ in Task { await self?.loadRemote() } }.store(in: &bag)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        WorkspaceRegistry.shared.reload()
    }

    /// 问每台服务器上有哪些工作区（并着问，一台连不上不耽误别的）。
    private func loadRemote() async {
        await withTaskGroup(of: (String, Result<[ServerClient.WorkspaceInfo], Error>).self) { group in
            for a in ServerAccounts.shared.all {
                guard let c = ServerAccounts.shared.client(a) else { continue }
                group.addTask { do { return (a.id, .success(try await c.workspaces())) } catch { return (a.id, .failure(error)) } }
            }
            for await (id, r) in group { remote[id] = r; rebuild() }
        }
        rebuild()
    }

    private func rebuild() {
        let local = WorkspaceRegistry.shared.recents
        let have = Set(local.map(\.id))
        sections = local.isEmpty ? [] : [Section(title: L("On This Device"), rows: local.map(Row.local))]
        for a in ServerAccounts.shared.all {
            let name = a.serverName ?? a.url
            switch remote[a.id] {
            case .success(let list)?:
                let rest = list.filter { !have.contains($0.id) }
                if !rest.isEmpty { sections.append(Section(title: name, rows: rest.map { .remote(a, $0) })) }
                else if list.isEmpty { sections.append(Section(title: name, rows: [.message(L("No workspaces on this server yet."))])) }
            case .failure(let e)?: sections.append(Section(title: name, rows: [.message(e.localizedDescription)]))
            case nil: break
            }
        }
        var c: UIContentUnavailableConfiguration?
        if sections.isEmpty {
            c = .empty()
            c?.image = UIImage(systemName: "books.vertical")
            c?.text = L("No Workspace")
            c?.button = .borderedProminent()
            c?.button.title = L("Connect to a Server")
            c?.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.showServers() }
            c?.secondaryButton = .plain()
            c?.secondaryButton.title = L("New Workspace…")
            c?.secondaryButtonProperties.primaryAction = UIAction { [weak self] _ in self?.create() }
        }
        contentUnavailableConfiguration = c
        tableView.reloadData()
    }

    // MARK: 表格

    override func numberOfSections(in t: UITableView) -> Int { sections.count }
    override func tableView(_ t: UITableView, numberOfRowsInSection s: Int) -> Int { sections[s].rows.count }
    override func tableView(_ t: UITableView, titleForHeaderInSection s: Int) -> String? { sections[s].title }

    override func tableView(_ t: UITableView, cellForRowAt ip: IndexPath) -> UITableViewCell {
        let cell = t.dequeueReusableCell(withIdentifier: "row", for: ip)
        var c = UIListContentConfiguration.subtitleCell()
        c.secondaryTextProperties.color = .label
        cell.accessoryType = .disclosureIndicator
        switch sections[ip.section].rows[ip.row] {
        case .local(let r):
            c.text = r.name
            c.image = UIImage(systemName: r.sourcePath.hasPrefix(ServerSyncIO.cachesRoot.path) ? "externaldrive.connected.to.line.below" : "books.vertical")
        case .remote(_, let w):
            c.text = w.name.isEmpty ? L("Workspace") : w.name
            c.image = UIImage(systemName: "icloud.and.arrow.down")
            if let d = ServerSyncCoordinator.shared.workspaceDownloads[w.id] {
                c.secondaryText = d.fraction.map { "\(d.step) \(Int($0 * 100))%" } ?? d.step
            }
        case .message(let m):
            c.text = m
            cell.accessoryType = .none
        }
        cell.contentConfiguration = c
        return cell
    }

    override func tableView(_ t: UITableView, didSelectRowAt ip: IndexPath) {
        t.deselectRow(at: ip, animated: true)
        guard !opening else { return }
        switch sections[ip.section].rows[ip.row] {
        case .local(let r): openFolder { URL(fileURLWithPath: r.sourcePath) }
        case .remote(let a, let w): openFolder { try await ServerSyncCoordinator.shared.openFromServer(a, w) }
        case .message: break
        }
    }

    private func openFolder(_ get: @escaping () async throws -> URL) {
        opening = true
        Task {
            defer { opening = false }
            do { await router?.open(try await get()) } catch { Alerts.report(error, in: self) }
        }
    }

    // MARK: 新建 / 连服务器

    private func create() {
        Alerts.ask(L("New Workspace"), placeholder: L("Name"), ok: L("Create"), in: self) { [weak self] name in
            guard !name.isEmpty else { return }
            self?.openFolder {
                let file = WorkspaceManager.sanitizedPackageName(name, fallback: "Workspace") + "." + WorkspaceManager.packageExtension
                let url = WorkspaceRegistry.documentsRoot.appendingPathComponent(file, isDirectory: true)
                try WorkspaceManager.createWorkspace(at: url)
                return url
            }
        }
    }

    private func showServers() { showForm(ServersView()) }

    private func showForm(_ form: some View) {
        let host = UIHostingController(rootView: form)
        host.modalPresentationStyle = .formSheet
        present(host, animated: true)
    }
}
