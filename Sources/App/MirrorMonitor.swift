import AppKit
import Combine
import UniCore
import UniStore

/// 离线副本在**工作区这一级**的提示与自动推送（清理方案 P0-2，`OFFLINE-MIRROR-PLAN.md`）：一个工作区一个，不论开着几个标签。
///
/// 原来挂在每个标签窗口的侧栏上：开着 N 个标签、切走 App 时 N 个后台任务同时往同一份副本里推。
/// 现在切到后台 / 插拔盘 / 加删书时喊一声 `refresh()`，`CoalescingRunner` 保证同一时刻只跑一趟、跑着时来的合成一趟；
/// 结果放进 `notice`，各侧栏只订阅它。读写库都在后台、各开自己的连接（`MirrorSync`）。
@MainActor
final class MirrorMonitor {
    enum Notice: Equatable {
        /// 我是副本、源盘接上了；第二个值 = 要同步几处（nil = 还在算）
        case sourceBack(URL, Int?)
        /// 我是源、本机副本里有离线写下、还没同步回来的
        case unsynced(URL, Int)

        var target: URL {
            switch self {
            case .sourceBack(let u, _), .unsynced(let u, _): return u
            }
        }
    }

    @Published private(set) var notice: Notice?
    private weak var workspace: WorkspaceManager?
    private let runner = CoalescingRunner()
    /// 卷变了就加一：在那之前起跑的那趟的结果作废（盘都拔了，别再把「源盘接上了」摆出来）
    private var epoch = 0
    private var stopped = false
    private var observers: [NSObjectProtocol] = []
    private var bag = Set<AnyCancellable>()

    init(workspace: WorkspaceManager) {
        self.workspace = workspace
        let nc = NotificationCenter.default
        func on(_ name: Notification.Name, _ f: @escaping (MirrorMonitor, Notification) -> Void) {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                MainActor.assumeIsolated { if let self { f(self, n) } }
            })
        }
        on(NSApplication.willResignActiveNotification) { m, _ in m.refresh() }   // 切走 = 天然的收尾时机
        on(.volumeDidMount) { m, _ in m.refresh() }
        on(.volumeWillUnmount) { m, n in m.volumeWentAway(n.object as? URL, settled: false) }
        on(.volumeDidUnmount) { m, n in m.volumeWentAway(n.object as? URL, settled: true) }
        workspace.$documents
            .map(\.count)
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in self?.refresh() }   // 加书 / 删书当场推过去
            .store(in: &bag)
        refresh()
    }

    /// 关工作区：停掉正在跑的、不再听通知。
    func stop() {
        stopped = true
        runner.cancel()
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
        bag = []
        notice = nil
    }

    /// 喊一声：看看源盘在不在 / 把源这边的改动推给副本。正在跑就合成一趟、跑完再来。
    func refresh() {
        guard !stopped else { return }
        runner.request { [weak self] in await self?.check() }
    }

    /// 本机副本被删掉了（侧栏「移除离线副本」）：提示当场收起。
    func mirrorDropped() {
        epoch += 1
        notice = nil
    }

    /// 等手上这趟（连同合成的那趟）跑完。自测用。
    func idle() async { await runner.idle() }

    private func check() async {
        guard let ws = workspace, let folder = ws.folder, ws.store != nil else { show(nil, epoch); return }
        let epoch = self.epoch
        if ws.isMirror {
            guard let id = ws.mirrorSourceId else { show(nil, epoch); return }
            let src = await WorkspaceManager.findMirrorSource(id: id)
            show(src.map { .sourceBack($0, nil) }, epoch)
            guard let src else { return }
            let n = await Task.detached(priority: .utility) {
                (try? MirrorSync.dryRun(mirror: folder, source: src))?.plan.changes.count ?? 0
            }.value
            show(.sourceBack(src, n), epoch)
        } else if let p = WorkspaceRegistry.shared.mirrorPath(forSource: folder, id: ws.workspaceId) {
            let mirror = URL(fileURLWithPath: p)
            Probe.hit("mirror.autoPush")
            let outcome = await Task.detached(priority: .utility) {
                Result { try MirrorSync.autoPush(source: folder, mirror: mirror) }
            }.value
            switch outcome {
            case .success(let r):
                if let plan = r.applied { ws.afterMirrorMerge(with: mirror, plan: plan) }
                show(r.pendingToSource > 0 ? .unsynced(mirror, r.pendingToSource) : nil, epoch)
            case .failure(let error):
                // 静默：不打扰用户，下次再跑一遍（合并本身可重入）；真有东西没过去，副本那侧打开时的提示会兜住
                DiagLog.ws("[MIRROR] 自动推给副本没做成，下次再来：\(error)")
            }
        } else {
            show(nil, epoch)
        }
    }

    private func show(_ n: Notice?, _ startedAt: Int) {
        guard startedAt == epoch, !stopped, n != notice else { return }
        notice = n
    }

    private func volumeWentAway(_ vol: URL?, settled: Bool) {
        epoch += 1
        // 不知道是哪块盘 → 当它就是提示指着的那块（宁可先收起、跑完再摆出来）
        if let n = notice, vol.map({ VolumeScope.contains(n.target.path, volume: $0.path) }) ?? true { notice = nil }
        if settled { refresh() }
    }
}
