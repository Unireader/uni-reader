import AppKit
import Testing
@testable import UniReader
import UniCore

/// 宿主本身：测试跑在另起包名的副本里、App 没建窗口也没开服务（`TestHost`）。
@MainActor @Suite struct TestHostTests {
    @Test func runsInsideTheIsolatedCopy() {
        #expect(TestHost.isHosting, "被 XCTest 拉起")
        #expect(Bundle.main.bundleIdentifier?.hasSuffix(TestHost.bundleSuffix) == true, "宿主是另起包名的副本（\(Bundle.main.bundleIdentifier ?? "nil")）")
        #expect(NSHomeDirectory().contains("unireader-uitest"), "家目录换成了临时目录（\(NSHomeDirectory())）")
    }

    @Test func appStartedNothing() {
        #expect(AppDelegate.shared?.readerWindowControllers.isEmpty == true, "没开阅读窗")
        #expect(L("Play") == "Play" || !L("Play").isEmpty, "能用 UniCore 的 L()")
    }
}
