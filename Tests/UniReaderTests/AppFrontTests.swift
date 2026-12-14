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

    /// 界面测试里窗口上屏都在最后面那层（2026-12-13 用户报：挂提示框、框选原题的表时窗口跑到所有 App 前面，干扰正在用的电脑）：
    /// 用例自己 `orderFront` 的、`makeKeyAndOrderFront` 的都算，挂上 sheet 也一样。
    @MainActor func testEveryWindowGoesToTheBackLevel() {
        let b = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        b.isReleasedWhenClosed = false
        defer { b.close() }
        b.orderFront(nil)   // 没走 AppFront（用例自己建的窗口常这样）
        XCTAssertTrue(b.isVisible)
        XCTAssertEqual(b.level, AppFront.backLevel, "自己 orderFront 的：也在最后面那层")
        let c = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        c.isReleasedWhenClosed = false
        defer { c.close() }
        c.makeKeyAndOrderFront(nil)
        XCTAssertEqual(c.level, AppFront.backLevel, "makeKeyAndOrderFront 的：也在最后面那层")
        let alert = NSAlert()
        alert.messageText = "测试"
        alert.beginSheetModal(for: b)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let sheet = b.attachedSheet
        XCTAssertNotNil(sheet, "sheet 照常挂上")
        XCTAssertEqual(b.level, AppFront.backLevel, "挂了 sheet 父窗口还在最后面那层")
        XCTAssertLessThanOrEqual(sheet?.level.rawValue ?? 0, AppFront.backLevel.rawValue, "sheet 也不比它高（\(sheet?.level.rawValue ?? -99)）")
        if let sheet { b.endSheet(sheet) }
    }

    @MainActor func testNeverActivated() {
        AppFront.activate()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(TestHost.activations, 0, "宿主从启动起被激活了 \(TestHost.activations) 次（应为 0）")
    }
}
