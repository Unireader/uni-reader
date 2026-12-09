import Foundation

/// 平板的一次擦除手势（清理方案 66.9；原来是 `AppModel` 上四个散变量加两处定时器）。管三件事：
///
/// 1. **攒点**：平板每 8ms 发一批擦除点，每擦一遍都要把整块画板过好几遍；点先攒着，主线程这一轮排着的消息都收齐了再一起擦一遍
///    （慢了只是一遍的点多些，遍数不会越积越多。2026-10-07 近万笔的画板一擦 Mac 就卡死，修法见 PITFALLS「平板上行」）。
///    凡是要看到「擦过以后」的地方先 `flush()`：别的上行消息、发全量。
/// 2. **全量先欠着**：手势进行中平板一律信本地、不收全量（安卓 `PadScratch.applyStrokes` 的 `erasing` 闸），这期间发的全是白发；
///    `deferFull()` 记一笔，抬笔时 `settle` 补一份。
/// 3. **当它抬笔了**：`end` 万一没到，擦除点停了 [idleTimeout] 也结束手势，别让平板一直等不到结果。
@MainActor
public final class PadEraseGesture<Target: AnyObject> {
    public private(set) var isActive = false
    private var owesFull = false
    private var pending: (target: Target, points: [InkPoint])?
    private var idle: DispatchWorkItem?
    private let idleTimeout: TimeInterval
    private let erase: (Target, [InkPoint]) -> Void
    private let settle: () -> Void

    /// [erase] 真擦一遍；[settle] 手势结束时补发欠着的全量。
    public init(idleTimeout: TimeInterval = 0.5,
                erase: @escaping (Target, [InkPoint]) -> Void,
                settle: @escaping () -> Void) {
        self.idleTimeout = idleTimeout
        self.erase = erase
        self.settle = settle
    }

    /// 收到一批擦除点（`erase move`）：手势开始 / 继续，点攒到这一轮末尾一起擦。
    public func move(_ points: [InkPoint], on target: Target) {
        isActive = true
        armIdle()
        guard !points.isEmpty else { return }
        if let p = pending, p.target !== target { flush() }
        if pending == nil {
            pending = (target, points)
            DispatchQueue.main.async { [weak self] in self?.flush() }
        } else {
            pending?.points.append(contentsOf: points)
        }
    }

    /// 把攒着的点擦掉。
    public func flush() {
        guard let p = pending else { return }
        pending = nil
        erase(p.target, p.points)
    }

    /// 要发全量了：手势进行中就先欠着（返回 true，调用方别发），否则返回 false 照常发。
    public func deferFull() -> Bool {
        guard isActive else { return false }
        owesFull = true
        return true
    }

    /// 平板抬笔（`erase end`）或停了一会儿：先擦掉攒着的，欠着全量就补一份。
    /// 订阅是异步的，最后一批的改动若在这之后才到，那时手势已经结束，照常发。
    public func end() {
        flush()
        idle?.cancel()
        idle = nil
        guard isActive else { return }
        isActive = false
        if owesFull {
            owesFull = false
            settle()
        }
    }

    private func armIdle() {
        idle?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.end() }
        idle = work
        DispatchQueue.main.asyncAfter(deadline: .now() + idleTimeout, execute: work)
    }
}
