import AppKit
import XCTest
@testable import UniReader

/// 自测模式（`Sources/SelfTest/`）里不靠真窗口的几样：带种子的随机数、按种子算出的写法、收笔交接的逐拍判定、
/// runloop 观察者的收尾、埋点计数（清理方案第 54 项，§2.6）。自测本身只能在真窗口里跑，这几样的对错在这里先定死。
final class SelfTestPartsTests: XCTestCase {

    // MARK: - 带种子的随机数（AM D.7）

    func testSplitMix64MatchesReferenceValues() {
        // 种子 0 的前三个数是 SplitMix64 公开的参考值；另一个种子防止「只对 0 写死」
        var a = SplitMix64(seed: 0)
        XCTAssertEqual([a.next(), a.next(), a.next()], [0xE220_A839_7B1D_CDAF, 0x6E78_9E6A_A1B9_65F4, 0x06C4_5D18_8009_454F])
        var b = SplitMix64(seed: 20_261_206)
        XCTAssertEqual([b.next(), b.next(), b.next()], [0x39DF_C30B_D5F1_FFEF, 0xDC13_C1B0_9864_A6E6, 0xD734_8AD3_F944_6DA7])
    }

    func testHandoffPlanIsTheSameForTheSameSeed() {
        let p1 = Fixtures.handoffPlan(seed: 42, count: 40), p2 = Fixtures.handoffPlan(seed: 42, count: 40)
        XCTAssertEqual(p1, p2, "同一个种子算出同一份写法")
        XCTAssertEqual(Fixtures.fingerprint(p1), Fixtures.fingerprint(p2))
        XCTAssertNotEqual(Fixtures.fingerprint(p1), Fixtures.fingerprint(Fixtures.handoffPlan(seed: 43, count: 40)), "换个种子写法就不同")
        for s in p1 {
            XCTAssertTrue((12...45).contains(s.points), "笔点数 \(s.points) 在 12~45")
            XCTAssertEqual(s.batches.reduce(0, +), s.points - 1, "落笔之后的笔点全部分批到齐")
            XCTAssertTrue(s.batches.allSatisfy { (1...3).contains($0) }, "每批 1~3 个")
            XCTAssertEqual(s.delays.count, s.batches.count)
            XCTAssertTrue(s.delays.allSatisfy { (0.008...0.016).contains($0) })
            XCTAssertTrue([0, 0.004, 0.03, 0.08, 0.15].contains(s.gap))
        }
    }

    // MARK: - 收笔交接的逐拍判定（AM G.2 / F.8）

    private let a = UUID(), b = UUID(), w = UUID()

    func testEachFindingIsCountedOncePerTurn() {
        var t = HandoffTally()
        // 同一拍里：已收笔的 b 哪层都没有，整页层又有笔没内容——两种情况各记一次，不混成「少了笔」两次
        let found = t.record(.init(done: [a, b], ink: [a], inkHasContent: false, inkRendering: false,
                                   live: [], liveHasContent: false, writing: nil))
        XCTAssertEqual(found, [.strokeMissing, .inkBlank])
        XCTAssertEqual(t.count(.strokeMissing), 1)
        XCTAssertEqual(t.count(.inkBlank), 1)
        XCTAssertEqual(t.turns, 1)
    }

    func testStrokeStillOnTheLiveLayerIsNotMissing() {
        var t = HandoffTally()
        // 收笔那一拍整页层还没轮到更新：a 还在有内容的「正在写」层上——屏幕上有它
        t.record(.init(done: [a], ink: [], inkHasContent: false, inkRendering: false, live: [a], liveHasContent: true, writing: nil))
        XCTAssertEqual(t.count(.strokeMissing), 0)
        // 「正在写」层没内容就不算在屏幕上
        t.record(.init(done: [a], ink: [], inkHasContent: false, inkRendering: false, live: [a], liveHasContent: false, writing: nil))
        XCTAssertEqual(t.count(.strokeMissing), 1)
    }

    func testLiveStrokeLateFirstFrameIsNotABlank() {
        var t = HandoffTally()
        func turn(_ content: Bool) -> Set<HandoffTally.Finding> {
            t.record(.init(done: [], ink: [], inkHasContent: true, inkRendering: false, live: [w], liveHasContent: content, writing: w))
        }
        XCTAssertEqual(turn(false), [.liveFirstFrameLate], "刚换上、还没画过：头一帧晚到，不是闪")
        XCTAssertEqual(turn(true), [], "画上了")
        XCTAssertEqual(turn(false), [.liveBlank], "画出来过又没了：这才是闪")
        XCTAssertEqual(t.count(.liveFirstFrameLate), 1)
        XCTAssertEqual(t.count(.liveBlank), 1)
    }

    func testInkRenderingInBackgroundIsCounted() {
        var t = HandoffTally()
        t.record(.init(done: [a], ink: [a], inkHasContent: true, inkRendering: true, live: [], liveHasContent: false, writing: nil))
        XCTAssertEqual(t.count(.inkPending), 1)
        XCTAssertEqual(t.count(.strokeMissing), 0)
    }

    // MARK: - runloop 观察者（AM G.3）

    @MainActor func testObserverIsRemovedWhenTheMeterIsReleasedWithoutStop() throws {
        var meter: MainBusyMeter? = MainBusyMeter()
        meter?.start()
        let o = try XCTUnwrap(meter?.runLoopObserver)
        defer { CFRunLoopObserverInvalidate(o) }   // 万一没摘掉，别留在主 runloop 上把宿主带崩
        XCTAssertTrue(CFRunLoopObserverIsValid(o))
        meter = nil
        XCTAssertFalse(CFRunLoopObserverIsValid(o), "量表释放时把观察者从主 runloop 上摘掉")
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))   // 转几拍：摘掉了就不会调进已释放的对象
    }

    @MainActor func testMeterCountsTurnsUntilStopped() throws {
        let meter = MainBusyMeter()
        meter.start()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        meter.stop()
        let turns = meter.turns
        XCTAssertGreaterThan(turns, 0, "转了主 runloop 就有拍数")
        XCTAssertNil(meter.runLoopObserver)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(meter.turns, turns, "停了就不再数")
    }

    // MARK: - 埋点计数

    func testProbeCountsAndMicros() {
        Probe.enabled = false
        _ = Probe.take()
        Probe.hit(.paneRefresh)
        XCTAssertEqual(Probe.take()[.paneRefresh], 0, "关着时不记")

        Probe.enabled = true
        defer { Probe.enabled = false; _ = Probe.take() }
        Probe.hit(.paneRefresh)
        Probe.hit(.persistInkRows, 5)
        Probe.time(.inkRefresh) { usleep(2000) }
        Probe.elapsed(.persistInk, since: CFAbsoluteTimeGetCurrent() - 0.003)
        let c = Probe.take()
        XCTAssertEqual(c[.paneRefresh], 1)
        XCTAssertEqual(c[.persistInkRows], 5)
        XCTAssertEqual(c[.inkRefresh], 1, "计时也记一次")
        XCTAssertGreaterThanOrEqual(c.micros(.inkRefresh), 2000)
        XCTAssertEqual(c[.persistInk], 1)
        XCTAssertGreaterThanOrEqual(c.micros(.persistInk), 3000)
        XCTAssertEqual(c[.windowTitle], 0, "没记过的键是 0")
        XCTAssertEqual(Probe.take()[.paneRefresh], 0, "取走就清零")
    }
}
