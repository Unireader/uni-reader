import Foundation

/// 节流：两次动作之间至少隔 [interval]（清理方案 66.9）。隔够了就当场做；没隔够就排一次、到点再做——
/// 期间再要求不另排，到点做的时候按那时最新的状态来（动作自己现取）。
/// 用在「改一下就要发一份大的」的地方：草稿纸全量镜像（每份可达 1MB）原来是两个散变量加一个 `DispatchWorkItem`。
@MainActor
public final class Throttle {
    private let interval: TimeInterval
    private let action: () -> Void
    private var lastRun: TimeInterval = -.infinity
    private var scheduled: DispatchWorkItem?

    /// 排着一次、还没到点。
    var isPending: Bool { scheduled != nil }

    public init(interval: TimeInterval, _ action: @escaping () -> Void) {
        self.interval = interval
        self.action = action
    }

    public func request() {
        guard scheduled == nil else { return }   // 已经排着：到点那次会带上这回的改动
        let wait = lastRun + interval - Self.now()
        if wait <= 0 { run(); return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.scheduled = nil
            self.run()
        }
        scheduled = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    private func run() {
        lastRun = Self.now()
        action()
    }

    private static func now() -> TimeInterval { ProcessInfo.processInfo.systemUptime }
}
