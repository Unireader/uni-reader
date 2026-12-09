import Foundation
import Testing
@testable import UniCore

/// 节流（`Throttle`）与平板擦除手势（`PadEraseGesture`），清理方案 66.9。
@MainActor
@Suite struct ThrottleTests {
    private func nextTurn() async { await withCheckedContinuation { c in DispatchQueue.main.async { c.resume() } } }
    private func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }

    @Test func throttleRunsAtOnceThenAtMostOncePerInterval() async {
        var count = 0
        let t = Throttle(interval: 0.15) { count += 1 }
        t.request()
        #expect(count == 1 && !t.isPending, "隔够了（第一次）：当场做")
        t.request(); t.request(); t.request()
        #expect(count == 1 && t.isPending, "没隔够：排一次，不另排")
        await wait(0.3)
        #expect(count == 2 && !t.isPending, "到点只做一次")
        await wait(0.2)
        t.request()
        #expect(count == 3, "又隔够了：当场做")
    }

    final class Board {}

    @Test func gestureBatchesPointsInOneTurn() async {
        var erased: [Int] = []
        let g = PadEraseGesture<Board>(erase: { _, pts in erased.append(pts.count) }, settle: {})
        let b = Board()
        g.move([InkPoint(0, 0, 0.5)], on: b)
        g.move([InkPoint(1, 0, 0.5), InkPoint(2, 0, 0.5)], on: b)
        #expect(erased.isEmpty && g.isActive, "当场不擦，手势开始")
        await nextTurn()
        #expect(erased == [3], "这一轮收齐的点一起擦一遍")
        g.move([InkPoint(3, 0, 0.5)], on: b)
        g.flush()
        #expect(erased == [3, 1], "要看擦过以后的地方先 flush：当场擦")
        g.end()
    }

    @Test func gestureOwesFullUntilEnd() async {
        var settled = 0
        let g = PadEraseGesture<Board>(erase: { _, _ in }, settle: { settled += 1 })
        #expect(!g.deferFull(), "没在擦：照常发")
        g.move([InkPoint(0, 0, 0.5)], on: Board())
        #expect(g.deferFull() && g.deferFull(), "擦着：欠着")
        #expect(settled == 0)
        g.end()
        #expect(settled == 1 && !g.isActive, "抬笔：补一份，只补一份")
        g.end()
        #expect(settled == 1, "重复结束不再补")
    }

    @Test func gestureEndsAfterIdle() async {
        var settled = 0
        let g = PadEraseGesture<Board>(idleTimeout: 0.1, erase: { _, _ in }, settle: { settled += 1 })
        g.move([InkPoint(0, 0, 0.5)], on: Board())
        _ = g.deferFull()
        await wait(0.3)
        #expect(!g.isActive && settled == 1, "擦除点停了一会儿：当它抬笔了，补一份")
    }
}
