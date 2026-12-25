import Combine
import Foundation
import UniCore
import UniStore
import UniSyncClient

/// 本机上的一个工作区（书库首页的一行）。
struct RecentWorkspace: Hashable, Identifiable {
    var id: String
    var name: String
    var sourcePath: String
    var mirrorPath: String? = nil
}

/// 工作区实例池（iOS 版）：**同一个 `.unrd` 路径，全 App 只有一个 `WorkspaceManager`**。
/// 🔴 这是数据安全规矩，不是优化：笔迹 / 批注靠「内存快照 ↔ 库」对账落库，同一个库开出两份快照会互相当成「被删了」去清库
/// （原委见 Mac 版 `Sources/App/WorkspaceRegistry.swift`）。
///
/// 与 Mac 版的差别：工作区只可能在 App 自己的目录里（`Documents/` 里的本机工作区 + 服务器工作区的缓存），
/// 列表每次现扫，不另存「最近」；**不许把绝对路径存进设置**——iOS 更新 App 后容器路径会变。
@MainActor
final class WorkspaceRegistry: ObservableObject {
    static let shared = WorkspaceRegistry()

    private struct Entry { let manager: WorkspaceManager; var retain: Int }
    private var byPath: [String: Entry] = [:]

    /// 本机的工作区（`reload()` 扫目录得到）。
    @Published private(set) var recents: [RecentWorkspace] = []

    private init() { reload() }

    static func key(_ url: URL) -> String { url.standardizedFileURL.path }

    // MARK: 实例

    func openManager(at folder: URL) -> WorkspaceManager? { byPath[Self.key(folder)]?.manager }
    var openManagers: [WorkspaceManager] { byPath.values.map(\.manager) }
    func hasWindow(forWorkspace folder: URL) -> Bool { !(openManager(at: folder)?.readers.all.isEmpty ?? true) }

    /// 取这个工作区的实例（没开就开）。每次取要配一次 `release`。
    func acquire(folder: URL) throws -> WorkspaceManager {
        let k = Self.key(folder)
        if var e = byPath[k] {
            e.retain += 1
            byPath[k] = e
            return e.manager
        }
        let m = try WorkspaceManager(folder: folder)
        byPath[m.folder.map(Self.key) ?? k] = Entry(manager: m, retain: 1)
        ServerSyncCoordinator.shared.workspaceOpened(m)
        return m
    }

    /// 不用了：最后一个使用者放手时关库（服务器工作区随后在后台再同步一轮）。
    func release(_ m: WorkspaceManager) {
        guard let k = byPath.first(where: { $0.value.manager === m })?.key, var e = byPath[k] else { return }
        e.retain -= 1
        guard e.retain <= 0 else { byPath[k] = e; return }
        byPath[k] = nil
        let folder = m.folder, wasServer = m.isServerWorkspace
        m.teardown()
        if wasServer, let folder { ServerSyncCoordinator.shared.workspaceClosed(folder) }
    }

    // MARK: 本机有哪些工作区

    /// 本机新建 / 从「文件」App 拷进来的工作区放这里（开了文件共享，「文件」App 和访达里看得到）。
    static var documentsRoot: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    func reload() {
        let fm = FileManager.default
        var out: [RecentWorkspace] = []
        func scan(_ dir: URL) {
            for u in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            where u.pathExtension == WorkspaceManager.packageExtension && WorkspaceManager.hasLibrary(u) {
                let peek = LibraryStore.peekIdentity(folder: u)
                out.append(.init(id: peek?.id ?? u.path, name: peek?.name ?? WorkspaceManager.defaultWorkspaceName(for: u),
                                 sourcePath: u.path))
            }
        }
        scan(Self.documentsRoot)
        for host in (try? fm.contentsOfDirectory(at: ServerSyncIO.cachesRoot, includingPropertiesForKeys: nil)) ?? [] { scan(host) }
        recents = out.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static let starterCheckedKey = "iosStarterChecked"

    /// 第一次打开 App：装好示例工作区（`docs/STARTER-WORKSPACE.md`）。只在头一回启动时看一次：
    /// 那时已经有工作区的（从旧版更新上来的）、以后把示例删掉的，都不再装。
    func installStarterOnFirstLaunch(defaults: UserDefaults = .standard) -> StarterWorkspace.Installed? {
        guard !defaults.bool(forKey: Self.starterCheckedKey) else { return nil }
        defaults.set(true, forKey: Self.starterCheckedKey)
        guard recents.isEmpty, let seed = StarterWorkspace.seed() else { return nil }
        let name = L("Sample Workspace")
        let dest = Self.documentsRoot.appendingPathComponent("\(name).\(WorkspaceManager.packageExtension)", isDirectory: true)
        do {
            let got = try StarterWorkspace.install(seed: seed, to: dest, name: name)
            reload()
            return got
        } catch {
            DiagLog.ws("示例工作区没装成：\(error)")
            return nil
        }
    }

    // 共用代码在改名 / 删除 / 离线副本变化时会来改「最近列表」；这里的列表是扫出来的，重扫即可。
    func replaceRecent(old: URL, new: URL) {
        if let e = byPath.removeValue(forKey: Self.key(old)) { byPath[Self.key(new)] = e }
        reload()
    }
    func renameRecent(id: String?, folder: URL?, name: String) { reload() }
    func removeRecent(_ url: URL) { reload() }
    func setMirror(_ mirrorPath: String?, forSource folder: URL, id: String?) {}
    func mirrorPath(forSource folder: URL, id: String?) -> String? { nil }
}
