import AppKit
import XCTest
@testable import UniReader

/// 测试不抢前台（用户 2026-12-10 定，`AppFront`）：宿主里 `quiet` 为真，窗口放在比普通窗口低的那层，`activate` 不激活，
/// 宿主从启动起一次都没被激活过（自测那边由「全程检查」数）。
final class AppFrontTests: XCTestCase {
    @MainActor func testQuietInTestHost() {
        XCTAssertTrue(AppFront.quiet, "界面测试宿主里应当不抢前台")
        XCTAssertLessThan(AppFront.backLevel.rawValue, NSWindow.Level.normal.rawValue)
    }

    @MainActor func testWindowsGoToTheBack() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        defer { w.close() }
        AppFront.show(w)
        XCTAssertEqual(w.level, AppFront.backLevel, "上屏前先放到最后面那层")
        XCTAssertTrue(w.isVisible, "照常上屏（离屏出图、挂 sheet 都要它在屏上）")
        let p = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 80, height: 60), styleMask: [.titled], backing: .buffered, defer: false)
        p.isReleasedWhenClosed = false
        defer { p.close() }
        AppFront.orderFront(p)
        XCTAssertEqual(p.level, AppFront.backLevel)
    }

    @MainActor func testNeverActivated() {
        AppFront.activate()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(TestHost.activations, 0, "宿主从启动起被激活了 \(TestHost.activations) 次（应为 0）")
    }
}
