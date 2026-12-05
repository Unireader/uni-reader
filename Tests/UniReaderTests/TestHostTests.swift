import AppKit
import XCTest
@testable import UniReader
import UniCore

/// 宿主本身：测试跑在另起包名的副本里、App 没建窗口也没开服务（`TestHost`）。
final class TestHostTests: XCTestCase {
    @MainActor func testRunsInsideTheIsolatedCopy() {
        XCTAssertTrue(TestHost.isHosting, "被 XCTest 拉起")
        XCTAssertTrue(Bundle.main.bundleIdentifier?.hasSuffix(TestHost.bundleSuffix) == true,
                      "宿主是另起包名的副本（\(Bundle.main.bundleIdentifier ?? "nil")）")
        XCTAssertTrue(NSHomeDirectory().contains("unireader-uitest"), "家目录换成了临时目录（\(NSHomeDirectory())）")
    }

    @MainActor func testAppStartedNothing() {
        XCTAssertEqual(AppDelegate.shared?.readerWindowControllers.isEmpty, true, "没开阅读窗")
        XCTAssertNil(NSApp.mainMenu?.item(withTitle: "UniReader"), "没装菜单")
    }

    /// 界面测试为什么用 XCTest 而不是 Swift Testing（2026-12-05 实测）：Swift Testing 的 `@MainActor` 测试跑在主队列的一个任务里，
    /// 测试里转主循环（`RunLoop.main.run(until:)`）等界面更新时，派到主队列的活一个都执行不了（WebKit 回调、`DispatchQueue.main.async`）；
    /// XCTest 从主循环直接调起测试方法，没有这个问题。这条锁住它。
    @MainActor func testMainQueueDrainsWhileSpinningTheRunLoop() {
        var hit = false
        DispatchQueue.main.async { hit = true }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertTrue(hit)
    }
}
