import UIKit
import UniCore
import UniStore

/// 一扇窗口里显示什么：工作区列表，或某个工作区（书库 + 阅读）。
@MainActor
final class AppRouter {
    private let window: UIWindow
    private(set) var current: WorkspaceSplitController?

    init(window: UIWindow) { self.window = window }

    /// 上次打开的工作区（记工作区 id，不记路径：更新 App 后容器路径会变）。
    private static let lastKey = "iosLastWorkspaceId"

    func start() {
        let last = UserDefaults.standard.string(forKey: Self.lastKey)
        if let r = WorkspaceRegistry.shared.recents.first(where: { $0.id == last }) {
            showLauncher()
            Task { await open(URL(fileURLWithPath: r.sourcePath)) }
        } else {
            showLauncher()
        }
    }

    func showLauncher() {
        UserDefaults.standard.removeObject(forKey: Self.lastKey)
        let old = current
        current = nil
        window.rootViewController = UINavigationController(rootViewController: LauncherViewController(router: self))
        old?.closeWorkspace()
        WorkspaceRegistry.shared.reload()
    }

    /// 打开一个工作区。服务器工作区先停掉还在跑的上一轮同步再开（两条连接不能同时写）。
    func open(_ folder: URL) async {
        do {
            if ServerSyncCoordinator.serverURL(of: folder) != nil { await ServerSyncCoordinator.shared.readyToOpen(folder) }
            let ws = try WorkspaceRegistry.shared.acquire(folder: folder)
            let split = WorkspaceSplitController(workspace: ws, router: self)
            current = split
            window.rootViewController = split
            UserDefaults.standard.set(ws.workspaceId ?? "", forKey: Self.lastKey)
        } catch {
            Alerts.report(error, title: L("Workspace Error"), in: window.rootViewController)
        }
    }
}

/// 一个打开着的工作区：左边书库、右边阅读；手机上自动变成一层层推入。
@MainActor
final class WorkspaceSplitController: UISplitViewController, UISplitViewControllerDelegate {
    let workspace: WorkspaceManager
    private weak var router: AppRouter?
    private let library: LibraryViewController
    private let detail = UINavigationController()
    private var closed = false

    init(workspace: WorkspaceManager, router: AppRouter) {
        self.workspace = workspace
        self.router = router
        library = LibraryViewController(workspace: workspace)
        super.init(style: .doubleColumn)
        library.onOpen = { [weak self] id in self?.open(documentId: id) }
        library.onLeave = { [weak router] in router?.showLauncher() }
        // 手机上返回书库 = 合上这本书（平板上书库和书并排，不合）
        library.onAppear = { [weak self] in if let self, self.isCollapsed, self.reader?.hasAppeared == true { self.closeReader() } }
        delegate = self
        preferredDisplayMode = .oneBesideSecondary
        setViewController(UINavigationController(rootViewController: library), for: .primary)
        setViewController(detail, for: .secondary)
        detail.viewControllers = [Self.placeholder()]
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    private static func placeholder() -> UIViewController {
        let v = UIViewController()
        var c = UIContentUnavailableConfiguration.empty()
        c.image = UIImage(systemName: "book")
        c.text = L("No Document")
        v.contentUnavailableConfiguration = c
        return v
    }

    var reader: ReaderViewController? { detail.viewControllers.compactMap { $0 as? ReaderViewController }.first }

    func open(documentId: String) {
        if let r = reader, r.isShowing(documentId: documentId), !r.docTab.closed {
            show(.secondary)
            return
        }
        reader?.close()   // 换书：上一本先结清落库，再装下一本（`setViewControllers` 随后把它换掉）
        detail.setViewControllers([ReaderViewController(workspace: workspace, documentId: documentId)], animated: false)
        show(.secondary)
        if traitCollection.horizontalSizeClass == .regular, view.bounds.width < view.bounds.height { hide(.primary) }
    }

    private func closeReader() {
        guard let r = reader else { return }
        r.close()
        detail.setViewControllers([Self.placeholder()], animated: false)
    }

    /// 手机上刚打开工作区时停在书库，不是空的阅读界面。
    func splitViewController(_ svc: UISplitViewController,
                             topColumnForCollapsingToProposedTopColumn proposed: UISplitViewController.Column) -> UISplitViewController.Column {
        reader == nil ? .primary : proposed
    }

    /// 离开工作区：先关书、再放手（最后一个使用者放手时关库；服务器工作区随后再同步一轮）。
    func closeWorkspace() {
        guard !closed else { return }
        closed = true
        reader?.close()
        WorkspaceRegistry.shared.release(workspace)
    }
}
