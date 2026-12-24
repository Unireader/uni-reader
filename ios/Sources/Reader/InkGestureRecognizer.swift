import UIKit
import UIKit.UIGestureRecognizerSubclass

/// 写字 / 擦除用的手势：一根笔（或一根手指）按下就开始，逐点报上去；第二根手指落下就作废，让给滚动和缩放。
/// 不用 `UIPanGestureRecognizer`：它要先移动一小段才开始，起笔会缺一截，点一下也写不出点。
final class InkGestureRecognizer: UIGestureRecognizer {
    /// 这一批采样（系统合并投递的高频点都在里面，按时间顺序）。
    var onBegin: ([UITouch]) -> Bool = { _ in false }
    var onMove: ([UITouch]) -> Void = { _ in }
    var onEnd: (_ cancelled: Bool) -> Void = { _ in }

    private weak var tracked: UITouch?

    private func samples(_ t: UITouch, _ event: UIEvent) -> [UITouch] { event.coalescedTouches(for: t) ?? [t] }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if let t = tracked {
            // 正用笔写着：手掌 / 手指落下不理
            if t.type != .pencil {
                if let p = touches.first(where: { $0.type == .pencil }) {
                    // 手掌先碰到、笔后落下：手掌那一笔作废，接着用笔写
                    onEnd(true)
                    tracked = onBegin(samples(p, event)) ? p : nil
                    if tracked == nil { state = .cancelled }
                    return
                }
                finish(cancelled: true)   // 第二根手指 = 要滚动或缩放
            }
            for x in touches where x !== t { ignore(x, for: event) }
            return
        }
        guard let t = touches.first(where: { $0.type == .pencil }) ?? (event.allTouches?.count == 1 ? touches.first : nil),
              onBegin(samples(t, event)) else {
            state = .failed
            return
        }
        tracked = t
        state = .began
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let t = tracked, touches.contains(t) else { return }
        onMove(samples(t, event))
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let t = tracked, touches.contains(t) else { return }
        onMove(samples(t, event))
        finish(cancelled: false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let t = tracked, touches.contains(t) else { return }
        finish(cancelled: true)
    }

    private func finish(cancelled: Bool) {
        tracked = nil
        onEnd(cancelled)
        state = cancelled ? .cancelled : .ended
    }

    override func reset() {
        super.reset()
        tracked = nil
    }
}
