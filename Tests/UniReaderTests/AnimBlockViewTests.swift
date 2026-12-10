import AppKit
import XCTest
@testable import UniReader
import UniAnim

/// ```anim 块的播放控制（`ANIM-BLOCK-PLAN.md §7` A1-2，原写「待用户实测」）：上一步 / 下一步 / 拖进度 / 点画布（⌥ 点退一步）/ ← → 空格，
/// 以及自动播放每步停 1.4 秒、播到最后一步自己停（逐帧那一拍用假时钟驱动 `advance(now:)`）。按钮按动作找（不靠位置），鼠标与按键用合成事件直接交给视图。
@MainActor
final class AnimBlockViewTests: XCTestCase {
    private func button(_ v: NSView, _ action: String) -> NSButton? {
        for s in v.subviews {
            if let b = s as? NSButton, b.action == NSSelectorFromString(action) { return b }
            if let b = button(s, action) { return b }
        }
        return nil
    }

    private func slider(_ v: NSView) -> NSSlider? {
        for s in v.subviews { if let x = s as? NSSlider { return x }; if let x = slider(s) { return x } }
        return nil
    }

    private func key(_ v: NSView, _ code: UInt16, _ ch: String, in win: NSWindow) {
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: win.windowNumber,
                                 context: nil, characters: ch, charactersIgnoringModifiers: ch, isARepeat: false, keyCode: code)!
        v.keyDown(with: e)
    }

    private func click(_ v: NSView, at p: NSPoint, option: Bool = false, in win: NSWindow) {
        let e = NSEvent.mouseEvent(with: .leftMouseDown, location: v.convert(p, to: nil), modifierFlags: option ? [.option] : [],
                                   timestamp: 0, windowNumber: win.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        v.mouseDown(with: e)
    }

    func testControlsKeysAndPlayback() throws {
        let source = AnimText.examples[0]
        let steps = AnimEngine.run(source).stepCount
        XCTAssertGreaterThanOrEqual(steps, 3, "前提：参考第一个例子至少 3 步")
        let view = AnimBlockView(source: source)
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        defer { win.close() }
        view.frame = NSRect(x: 0, y: 0, width: 640, height: 420)
        win.contentView?.addSubview(view)
        win.orderBack(nil)
        view.layoutSubtreeIfNeeded()

        let next = try XCTUnwrap(button(view, "nextTapped")), prev = try XCTUnwrap(button(view, "prevTapped"))
        let play = try XCTUnwrap(button(view, "playTapped")), bar = try XCTUnwrap(slider(view))
        XCTAssertEqual(view.step, 0)
        next.performClick(nil); next.performClick(nil)
        XCTAssertEqual(view.step, 2, "下一步两次")
        prev.performClick(nil)
        XCTAssertEqual(view.step, 1, "上一步")
        prev.performClick(nil); prev.performClick(nil)
        XCTAssertEqual(view.step, 0, "退到第 0 步就不再退")

        bar.doubleValue = Double(steps - 1)
        _ = bar.target?.perform(bar.action, with: bar)
        XCTAssertEqual(view.step, steps - 1, "拖进度到最后")
        next.performClick(nil)
        XCTAssertEqual(view.step, steps - 1, "最后一步再点下一步不越界")

        key(view, 123, "\u{F702}", in: win)
        XCTAssertEqual(view.step, steps - 2, "← 退一步")
        key(view, 124, "\u{F703}", in: win)
        XCTAssertEqual(view.step, steps - 1, "→ 进一步")

        bar.doubleValue = 0
        _ = bar.target?.perform(bar.action, with: bar)
        let middle = NSPoint(x: 320, y: 120)   // 画布在上、控制条在下
        click(view, at: middle, in: win)
        XCTAssertEqual(view.step, 1, "点画布进一步")
        click(view, at: middle, option: true, in: win)
        XCTAssertEqual(view.step, 0, "⌥ 点画布退一步")

        // 自动播放（逐帧那一拍用假时钟驱动）：空格开播 → 0.25 秒起步 → 补间 0.45 秒 → 每步停 1.4 秒；播到最后一步自己停
        view.advance(now: CACurrentMediaTime() + 1)   // 先把上面 ⌥ 点那一步的补间走完
        let t0 = CACurrentMediaTime()
        key(view, 49, " ", in: win)
        view.advance(now: t0 + 0.1)
        XCTAssertEqual(view.step, 0, "开播 0.1 秒：还没起步")
        view.advance(now: t0 + 0.3)
        XCTAssertEqual(view.step, 1, "起步：走到第 1 步")
        view.advance(now: t0 + 0.3 + AnimPainter.transition + 0.01)   // 补间走完，开始停
        let held = t0 + 0.3 + AnimPainter.transition + 0.01
        view.advance(now: held + 1.3)
        XCTAssertEqual(view.step, 1, "停 1.3 秒：还在第 1 步")
        view.advance(now: held + AnimBlockView.hold + 0.01)
        XCTAssertEqual(view.step, 2, "停够 1.4 秒：走到第 2 步")
        play.performClick(nil)   // 暂停
        var t = held + AnimBlockView.hold + 0.01
        for _ in 0..<10 { t += 2; view.advance(now: t) }
        XCTAssertEqual(view.step, 2, "暂停后不再走")
        play.performClick(nil)   // 接着播：一路走到最后一步、停下
        for _ in 0..<(steps * 4) { t += 1; view.advance(now: t) }
        XCTAssertEqual(view.step, steps - 1, "播到最后一步")
        t += 5; view.advance(now: t)
        XCTAssertEqual(view.step, steps - 1, "最后一步之后自己停")
    }
}
