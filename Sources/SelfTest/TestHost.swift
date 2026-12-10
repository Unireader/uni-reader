#if DEBUG
import AppKit

/// 界面测试（`Tests/UniReaderTests`，`scripts/uitest.sh`）把测试包注入 App 跑时的宿主模式（清理方案第 51 项，`docs/SELFTEST.md`「界面测试」）。
///
/// 被 XCTest 拉起时：不跑单实例守卫、不开服务、不恢复窗口——只当一个装着 App 代码的空进程给测试用。
/// 🔴 只认另起包名的副本（`….uitest`，脚本复制出来的）：拿正式包名跑（比如在 Xcode 里直接按 ⌘U），单实例守卫会把用户开着的
/// UniReader 关掉、测试还会读写用户的偏好设置——所以包名不对就直接退出。
enum TestHost {
    static let bundleSuffix = ".uitest"

    /// 是不是被 XCTest 注入了测试包（这几个环境变量由 xcodebuild 设给宿主进程）。
    static let isHosting: Bool = {
        let env = ProcessInfo.processInfo.environment
        return ["XCTestConfigurationFilePath", "XCTestBundlePath", "XCTestSessionIdentifier"].contains { env[$0] != nil }
    }()

    /// `applicationWillFinishLaunching` 最前面调：是测试宿主返回 true（调用方跳过单实例守卫）；包名不对直接退出。
    static func configure() -> Bool {
        guard isHosting else { return false }
        guard Bundle.main.bundleIdentifier?.hasSuffix(bundleSuffix) == true else {
            FileHandle.standardError.write(Data("界面测试只能用 scripts/uitest.sh 跑（宿主是另起包名的副本，免得关掉用户开着的 UniReader、写进用户的偏好设置）\n".utf8))
            exit(78)
        }
        // 不抢前台（`AppFront`）：从这里起数宿主被激活了几次，`AppFrontTests` 断言它是 0
        activeWatch = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                             object: nil, queue: .main) { _ in activations += 1 }
        return true
    }

    /// 宿主启动以来被激活的次数（`AppFrontTests` 读）。
    nonisolated(unsafe) static var activations = 0
    nonisolated(unsafe) private static var activeWatch: NSObjectProtocol?
}
#endif
