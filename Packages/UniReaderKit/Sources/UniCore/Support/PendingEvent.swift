import Combine
import Foundation

/// 一次性的请求（「展开这条笔记的气泡」「日程去这一天」）：发的时候接收方在就当场送到，
/// 不在（视图还没建）就先存着，接收方建好接上时送一次（清理方案 66.3 / `app-session.md` D11）。
///
/// 原来是「放进一个 `@Published` 可选值，等对的那个人来取、取走置空」：视图在就靠订阅当场取，不在就首帧取；
/// 已经开着时还要手动 `objectWillChange.send()` 让窗格整个刷一遍、顺带取走新的去处。
/// 只有一个接收方（一个会话一个阅读区、一个标签一个日程页）：新接上的顶替旧的。
@MainActor
public final class PendingEvent<Value> {
    private var stored: Value?
    private var handler: ((Value) -> Void)?
    private var generation = 0

    public init() {}

    /// 发一次：接收方接着就当场送到，否则存着（再发一次就换成新的）。
    public func send(_ value: Value) {
        if let handler { handler(value) } else { stored = value }
    }

    /// 存着、还没送出去的那一个，取走（接收方建的时候要按它摆初始样子用）。
    public func take() -> Value? {
        defer { stored = nil }
        return stored
    }

    /// 不要了（换内容时：上一篇的请求别带到下一篇）。
    public func clear() { stored = nil }

    /// 接上接收方：存着的先送过来，之后发的当场送到。放掉返回的令牌 = 断开，之后发的又先存着。
    public func receive(_ handler: @escaping (Value) -> Void) -> AnyCancellable {
        generation += 1
        let mine = generation
        self.handler = handler
        if let v = take() { handler(v) }
        return AnyCancellable { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == mine else { return }   // 已被新的接收方顶替：别把它断掉
                self.handler = nil
            }
        }
    }
}
