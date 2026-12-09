import Combine
import Foundation

/// 偏好设置按键订阅（清理方案 66.2 / T3 ⑤）。原来十来处各自监听整个 `UserDefaults.didChangeNotification`：
/// 任何一项设置被写一次（窗口位置、侧栏开合、拖滑块的每一帧）每处都醒一遍、各自去比自己关心的值。
/// 现在全 App 只有这里听它一处，记着各订阅方关心的键的上一个值，**值真变了**才通知关心这个键的订阅方。
///
/// 不用 KVO：有的键带点（`scanEnhance.denoise`），KVO 会把点当成键路径的分隔。
@MainActor
enum Prefs {
    /// 这几个键里有一个的值变了就发（设置窗、菜单、代码里写的都算；写了同样的值不发）。在主线程发。
    static func changes(_ keys: [String]) -> AnyPublisher<Void, Never> {
        PrefsWatcher.shared.watch(keys)
        let set = Set(keys)
        return PrefsWatcher.shared.changed
            .filter { !$0.isDisjoint(with: set) }
            .map { _ in () }
            .eraseToAnyPublisher()
    }

    static func changes(_ keys: String...) -> AnyPublisher<Void, Never> { changes(keys) }
}

@MainActor
private final class PrefsWatcher {
    static let shared = PrefsWatcher()
    /// 这一次值变了的那几个键。
    let changed = PassthroughSubject<Set<String>, Never>()
    private var last: [String: NSObject] = [:]
    private var observer: NSObjectProtocol?

    func watch(_ keys: [String]) {
        for k in keys where last[k] == nil { last[k] = Self.value(k) }
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil,
                                                          queue: .main) { _ in
            MainActor.assumeIsolated { PrefsWatcher.shared.check() }
        }
    }

    private func check() {
        var hit = Set<String>()
        for (k, old) in last {
            let now = Self.value(k)
            if !now.isEqual(old) { last[k] = now; hit.insert(k) }
        }
        if !hit.isEmpty { changed.send(hit) }
    }

    /// 没设过 = `NSNull`（与「设成了某个值」区分开）。
    private static func value(_ key: String) -> NSObject {
        (UserDefaults.standard.object(forKey: key) as? NSObject) ?? NSNull()
    }
}
