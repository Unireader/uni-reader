import Combine
import UIKit
import UniCore
import UniStore

/// 一扇窗口里显示什么：工作区列表，或某个工作区（书库 + 阅读）。
@MainActor
final class AppRouter {
    private let window: UIWindow
    private(set) var current: WorkspaceSplitController?

    init(window: UIWindow) { self.window = window }

#if DEBUG
    var rootForTest: UIViewController { window.rootViewController! }
#endif

    /// 上次打开的工作区（记工作区 id，不记路径：更新 App 后容器路径会变）。
    private static let lastKey = "iosLastWorkspaceId"

    func start() {
        let last = UserDefaults.standard.string(forKey: Self.lastKey)
        let starter = Self.isSelfTest ? nil : WorkspaceRegistry.shared.installStarterOnFirstLaunch()
        showLauncher()
        if let starter {
            Task { await open(starter: starter) }
        } else if let r = WorkspaceRegistry.shared.recents.first(where: { $0.id == last }) {
            Task { await open(URL(fileURLWithPath: r.sourcePath)) }
        }
    }

    /// 自测每次都是全新的家目录，要的是空首页；「第一次打开」由用例自己走一遍（`SelfTest+Starter`）。
    private static var isSelfTest: Bool { ProcessInfo.processInfo.environment["UNIREADER_SELFTEST"] != nil }

    /// 头一回打开：iPad 上书库和书并排，直接把使用指南打开；手机上停在书库，书和笔记都列在那里。
    func open(starter: StarterWorkspace.Installed) async {
        await open(starter.folder)
        if UIDevice.current.userInterfaceIdiom != .phone { current?.open(documentId: starter.documentId) }
    }

    /// 退到后台：没落库的、没存盘的先写下去，随后才看有没有要推给服务器的。
    func settle() { current?.settle() }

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
    private var pageWatch: AnyCancellable?

    init(workspace: WorkspaceManager, router: AppRouter) {
        self.workspace = workspace
        self.router = router
        library = LibraryViewController(workspace: workspace)
        super.init(style: .doubleColumn)
        library.onOpen = { [weak self] id in self?.open(documentId: id) }
        library.onOpenNote = { [weak self] ref in self?.open(note: ref, push: false) }
        library.onLeave = { [weak router] in router?.showLauncher() }
        library.onOpenBoard = { [weak self] id in self?.open(board: id) }
        library.onOpenWeb = { [weak self] id in self?.open(web: id) }
        library.onOpenSchedule = { [weak self] in self?.openSchedule() }
        library.onOpenExercises = { [weak self] scope in self?.open(exercises: scope, push: false) }
        library.onRestore = { [weak self] i in self?.restore(i) }
        library.onOpenHit = { [weak self] t in self?.open(hit: t) }
        // 手机上返回书库 = 合上这本书 / 这篇画板（平板上书库和书并排，不合）
        library.onAppear = { [weak self] in if let self, self.isCollapsed, self.screens.contains(where: \.hasAppeared) { self.showPlaceholder() } }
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

    private static func isPlaceholder(_ v: UIViewController) -> Bool { type(of: v) == UIViewController.self }

    /// 右边这一列眼下的内容（自测也看它）。
    var detailTop: UIViewController? { detail.topViewController }
    var detailStack: [UIViewController] { detail.viewControllers }

    private var screens: [any DocScreen] { detail.viewControllers.compactMap { $0 as? any DocScreen } }
    var board: BoardViewController? { detail.viewControllers.compactMap { $0 as? BoardViewController }.first }
    /// 换内容 / 离开前：开着的先结清落库。
    private func closeScreens() { for s in screens { s.close() } }

    var reader: ReaderViewController? { detail.viewControllers.compactMap { $0 as? ReaderViewController }.first }

    /// - fromLink: 从笔记 / 日程里的链接、习题的「打开所在页」来：底下的留着，返回还能回去。
    func open(documentId: String, page: Int? = nil, frac: Double = 0, note: UUID? = nil, fromLink: Bool = false) {
        let r: ReaderViewController
        if let now = reader, now.isShowing(documentId: documentId), !now.docTab.closed {
            r = now
            detail.popToViewController(now, animated: false)
        } else {
            closeScreens()   // 换书：上一本先结清落库，再装下一本（`setViewControllers` 随后把它换掉）
            r = ReaderViewController(workspace: workspace, documentId: documentId)
            // 平板上书库和书并排：翻页后书库里那一行的页码跟着变
            pageWatch = r.session.$currentPageIndex.removeDuplicates().debounce(for: .seconds(0.2), scheduler: DispatchQueue.main)
                .sink { [weak self] _ in self?.library.refreshRow(documentId) }
            detail.setViewControllers((fromLink ? detail.viewControllers.filter { !($0 is any DocScreen) && !Self.isPlaceholder($0) } : []) + [r], animated: false)
        }
        if page != nil || note != nil { r.reveal(page: page, note: note, frac: frac) }
        showDetail()
    }

    /// 搜索结果里的一处：到那一页 / 那一行，把搜的词也标出来（同 Mac 快速打开）。
    func open(hit: QuickOpenItem.Target) {
        switch hit {
        case .document(let id): open(documentId: id)
        case .markdown(let ref): open(note: ref, push: false)
        case .board(let id): open(board: id)
        case .web(let id): open(web: id)
        case .exercises(let scope): open(exercises: scope, push: false)
        case .exercise(let id, let scope): open(exercises: scope, at: id, push: false)
        case .toc(let id, let page, let frac, _): open(documentId: id, page: page, frac: frac)
        case .annotation(let id, let page, let note): open(documentId: id, page: page, note: UUID(uuidString: note))
        case .page(let id, let page, let term):
            open(documentId: id, page: page)
            reader?.find(term, startingAt: page)
        case .notePlace(let ref, let line, let term):
            open(note: ref, push: false)
            (detail.topViewController as? MarkdownNoteViewController)?.reveal(line: line, term: term)
        }
    }

    /// - push: 从链接打开：叠在眼下这一页上面，返回还能回去；从书库打开则换掉。
    func open(note ref: NoteRef, push: Bool) {
        if let now = detail.topViewController as? MarkdownNoteViewController, now.ref != ref || !push { now.flush() }
        if (detail.topViewController as? MarkdownNoteViewController)?.ref != ref {
            let vc = MarkdownNoteViewController(workspace: workspace, ref: ref)
            if push {
                detail.pushViewController(vc, animated: true)
            } else {
                closeScreens()
                detail.setViewControllers([vc], animated: false)
            }
        }
        showDetail()
    }

    func open(board id: UUID) {
        if board?.padID != id || board?.docTab.closed == true {
            closeScreens()
            detail.setViewControllers([BoardViewController(workspace: workspace, id: id)], animated: false)
        }
        showDetail()
    }

    func open(web id: String) {
        if (detail.topViewController as? WebDocViewController)?.webId != id {
            (detail.topViewController as? MarkdownNoteViewController)?.flush()
            closeScreens()
            detail.setViewControllers([WebDocViewController(workspace: workspace, webId: id)], animated: false)
        }
        showDetail()
    }

    /// 一组题。`id` = 停在哪一道（从链接来）；错题从链接打开时重新来做（`Exercise.opensForRedo`，同 Mac）。
    func open(exercises scope: ExerciseScope, at id: String? = nil, push: Bool) {
        let deck = ExerciseDeck.shared(scope: scope, workspace: workspace, entering: true)
        if let id, let e = workspace.exercise(id: id) {
            deck.present(exerciseId: id, mode: .practice, filter: nil, tag: nil)
            if e.opensForRedo(workspace.exerciseAttemptStats(ids: [id])[id], asked: nil) { deck.redo([id]) }
        }
        if (detail.topViewController as? ExerciseViewController)?.deck !== deck {
            (detail.topViewController as? MarkdownNoteViewController)?.flush()
            let vc = ExerciseViewController(deck: deck, workspace: workspace)
            if push {
                detail.pushViewController(vc, animated: true)
            } else {
                closeScreens()
                detail.setViewControllers([vc], animated: false)
            }
        }
        showDetail()
    }

    func openSchedule() {
        if !(detail.viewControllers.first is ScheduleViewController) {
            (detail.topViewController as? MarkdownNoteViewController)?.flush()
            closeScreens()
            detail.setViewControllers([ScheduleViewController(workspace: workspace)], animated: false)
        } else {
            detail.popToRootViewController(animated: false)   // 从日程点链接打开的书 / 笔记退掉（书自己会先结清）
        }
        showDetail()
    }

    func settle() {
        MarkdownDocView.flushAll(in: workspace)
        settleExercises()
        for s in screens { s.settle() }
    }

    /// 没交的作答、题目草稿纸：写下去。
    private func settleExercises() {
        ExerciseDraftStore.flushAll()
        for h in ExerciseScratchHost.open(in: workspace) { h.flush() }
    }

    /// 还原到一份备份：先结清、关掉开着的东西，换了库再把工作区重新打开（Mac 上是退出 App，iOS 的 App 不能自己退）。
    /// 换之前就失败的，原库没动、连接还开着，留在原地；换的那一下失败的，原库也没动，但连接已经关了，一样要重开。
    func restore(_ item: BackupService.Item) {
        guard let folder = workspace.folder, let router else { return }
        settle()
        closeScreens()
        detail.setViewControllers([Self.placeholder()], animated: false)
        var failed: Error?
        do { try BackupService.shared.restore(item, into: workspace) } catch { failed = error }
        if let failed, workspace.store != nil { return Alerts.report(failed, in: self) }
        Task {
            router.showLauncher()
            await router.open(folder)
            guard let failed, let vc = router.current else { return }
            if case BackupService.RestoreError.swapFailed(_, let reason) = failed {
                Alerts.tell(String(format: L("The restore didn’t finish (%@). Your library was not changed."), reason), in: vc)
            } else { Alerts.report(failed, in: vc) }
        }
    }

    /// 开着的画板被删了。
    func boardGone(_ vc: BoardViewController) {
        guard detail.viewControllers.contains(vc) else { return }
        // 🔴 手机上（分栏收起）书库和内容共用一条导航栈：别在同一拍里既换掉正显示的内容、又退回书库——
        // 导航栏对不上，系统直接抛异常（2026-12-24 真机自测抓到，Catalyst 跑不出来）。先退回，书库露面时 `onAppear` 会收掉它。
        if isCollapsed { show(.primary) } else { showPlaceholder() }
    }

    /// 点了笔记 / 批注里的链接。
    func open(_ t: LinkTarget) {
        switch t {
        case .note(let ref): open(note: ref, push: true)
        case .document(let id, let page): open(documentId: id, page: page, fromLink: true)
        case .annotation(let doc, let id, let page): open(documentId: doc, page: page, note: UUID(uuidString: id), fromLink: true)
        case .exercise(let id):
            guard let e = workspace.exercise(id: id) else {
                Alerts.tell(String(format: L("Question not found in this workspace: %@"), id), in: self)
                return
            }
            open(exercises: e.homeScope, at: id, push: true)
        }
    }

    private func showDetail() {
        show(.secondary)
        if traitCollection.horizontalSizeClass == .regular, view.bounds.width < view.bounds.height { hide(.primary) }
    }

    private func showPlaceholder() {
        guard !screens.isEmpty else { return }
        closeScreens()
        detail.setViewControllers([Self.placeholder()], animated: false)
    }

    /// 手机上刚打开工作区时停在书库，不是空的阅读界面。
    func splitViewController(_ svc: UISplitViewController,
                             topColumnForCollapsingToProposedTopColumn proposed: UISplitViewController.Column) -> UISplitViewController.Column {
        detail.viewControllers.contains { !Self.isPlaceholder($0) } ? proposed : .primary
    }

    /// 离开工作区：先关书、再放手（最后一个使用者放手时关库；服务器工作区随后再同步一轮）。
    func closeWorkspace() {
        guard !closed else { return }
        closed = true
        MarkdownDocView.flushAll(in: workspace)
        settleExercises()
        closeScreens()
        ExerciseDeck.forget(workspace: workspace)
        WorkspaceRegistry.shared.release(workspace)
    }
}
