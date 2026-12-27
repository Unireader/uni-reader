import UIKit
import UniCore
import UniStore

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    /// 共用的同步代码在关工作区时会问「是不是正在退出」；iOS 上 App 是退到后台、不走退出流程，恒为假。
    static let isTerminating = false

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        MirrorStore.deviceName = UIDevice.current.name
        // 页图缓存上限：按机器内存给（手机 4GB 左右的给 192MB），系统报内存压力时引擎自己会收
        let gb = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        PageRenderEngine.shared.setCacheLimitMB(gb < 5 ? 192 : gb < 9 ? 320 : 512)
        Self.prepareFolders()
        // 习题没交的作答存在本机（位置同 Mac，`EXERCISE-PLAN.md §35`）
        ExerciseDraftStore.directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("UniReader/ExerciseDrafts", isDirectory: true)
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let c = UISceneConfiguration(name: nil, sessionRole: session.role)
        c.delegateClass = SceneDelegate.self
        return c
    }

    /// 服务器工作区的缓存可以重新下载：不进 iCloud 备份（几个 GB 的 PDF 会把用户的备份空间占满）。
    /// 🔴 本机工作区（`Documents/`）照常备份——那是唯一的一份。
    private static func prepareFolders() {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("UniReader", isDirectory: true)
        for name in ["Servers", "SearchIndex"] {   // 搜索索引也能重建
            var url = root.appendingPathComponent(name, isDirectory: true), v = URLResourceValues()
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            v.isExcludedFromBackup = true
            try? url.setResourceValues(v)
        }
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var router: AppRouter?
    private var background = UIBackgroundTaskIdentifier.invalid

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let w = UIWindow(windowScene: scene)
        window = w
        let r = AppRouter(window: w)
        router = r
        r.start()
        w.makeKeyAndVisible()
#if DEBUG
        if let out = ProcessInfo.processInfo.environment["UNIREADER_SELFTEST"] { 
            // 真机上不知道容器路径：给的不是绝对路径就放进自己的临时目录（跑的人再拷出来）
            let own = FileManager.default.temporaryDirectory.appendingPathComponent("selftest")
            let dir = out.hasPrefix("/") ? URL(fileURLWithPath: out) : own
            if dir == own { try? FileManager.default.removeItem(at: own) }   // 上一次的报告 / 异常 / 截图还在手机上，混在一起会看错
            SelfTest(router: r, window: w, out: dir).start()
        }
#endif
    }

    func sceneWillEnterForeground(_ scene: UIScene) { NightMode.followSystemIfAsked() }

    /// 退到后台：向系统要一点时间，把没推出去的改动送上服务器（没送完也不丢，下次打开接着送），再给开着的工作区做一份备份
    /// （30 分钟内做过就跳过）——手机上 App 常在后台被系统收掉，等不到 Mac 那样的定时和退出。
    func sceneDidEnterBackground(_ scene: UIScene) {
        router?.settle()
        let sync = ServerSyncCoordinator.shared.hasPendingWork, open = WorkspaceRegistry.shared.openManagers
        guard sync || !open.isEmpty, background == .invalid else { return }
        let app = UIApplication.shared
        background = app.beginBackgroundTask { [weak self] in self?.endBackground() }
        Task {
            if sync { await ServerSyncCoordinator.shared.waitForQuit(timeout: 20) }
            for m in open {
                await withCheckedContinuation { done in BackupService.shared.runInBackground(m, force: false) { _ in done.resume() } }
            }
            endBackground()
        }
    }

    private func endBackground() {
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }
}
