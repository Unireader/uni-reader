import Foundation

/// 同一件事一次只跑一趟；跑的时候又来的请求合成一次，跑完再补一趟（清理方案 P0-2）。
///
/// 用在「好几处都可能喊一声，但同一时刻只该有一个在做」的后台活上：离线副本的自动推送
/// （切到后台、插盘、加删书都会喊），原来每个标签窗口的侧栏各跑一份，同时往同一份副本里写。
/// 补的那一趟用最后一次请求给的活。`cancel()` 之后正在跑的那趟收到取消、补的那趟作废。
@MainActor
public final class CoalescingRunner {
    private var current: (token: UUID, task: Task<Void, Never>)?
    private var next: (@MainActor () async -> Void)?

    public init() {}

    /// 正在跑吗。
    public var isRunning: Bool { current != nil }

    /// 喊一声：闲着就马上跑 [job]；正在跑就记下，跑完再用最后记下的那个补一趟。
    public func request(_ job: @escaping @MainActor () async -> Void) {
        next = job
        if current == nil { startNext() }
    }

    /// 停下：正在跑的那趟收到取消，记下的那趟作废。
    public func cancel() {
        current?.task.cancel()
        current = nil
        next = nil
    }

    /// 等到闲下来（包括补的那几趟）。
    public func idle() async {
        while let running = current { await running.task.value }
    }

    private func startNext() {
        guard let job = next else { return }
        next = nil
        let token = UUID()
        let task = Task { @MainActor [weak self] in
            await job()
            guard let self, self.current?.token == token else { return }
            self.current = nil
            self.startNext()
        }
        current = (token, task)
    }
}
