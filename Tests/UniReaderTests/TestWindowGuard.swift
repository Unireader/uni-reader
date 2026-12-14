import AppKit
import XCTest
@testable import UniReader

/// 每个用例结束时，它开的窗口还留在屏上的 → 关掉，并打一行 `⚠️ 留下窗口` 让 `scripts/uitest.sh` 判失败。
/// 起因（2026-12-13 用户报）：挂过 sheet 的窗口会被系统拿上屏，测完没关，后面的用例一直占着主线程，鼠标移上去转彩虹圈。
/// 离屏的（摆在屏幕外面出图用的）不算。不在 tearDown 之前判：有的用例在 `tearDown()` 里才关窗（XCTest 的 teardown 块比它早跑）。
/// 另外：任何窗口上屏前先放到最后面那层（`AppFront.backLevel`）——用例自己 `NSWindow(…)` 建、没走 `AppFront` 的也算
/// （2026-12-13 用户报：挂提示框 / 框选原题的表时，普通层的窗口被系统拿到所有 App 前面，压在正在用的窗口上）。
/// 上屏的各条路（`orderFront` / `makeKeyAndOrderFront` / 挂 sheet …）最后都走 `orderWindow(_:relativeTo:)`，在它前面换掉这一层；
/// 挪到屏幕外面不行：带标题栏的窗口上屏时会被系统拉回屏内。
/// 由测试包 Info.plist 的 `NSPrincipalClass`（project.yml）在测试包载入时建一个。
@objc(TestWindowGuard)
final class TestWindowGuard: NSObject, XCTestObservation {
    static let marker = "⚠️ 留下窗口"
    private var before = Set<ObjectIdentifier>()

    override init() {
        super.init()
        XCTestObservationCenter.shared.addTestObserver(self)
        Self.lowerEveryWindow
    }

    /// 换掉 `NSWindow.orderWindow(_:relativeTo:)`：先放到最后面那层，再照常上屏。只换一次。
    private static let lowerEveryWindow: Void = {
        let cls: AnyClass = NSWindow.self
        guard let original = class_getInstanceMethod(cls, #selector(NSWindow.order(_:relativeTo:))),
              let replaced = class_getInstanceMethod(cls, #selector(NSWindow.testHost_order(_:relativeTo:))) else { return }
        method_exchangeImplementations(original, replaced)
    }()

    func testCaseWillStart(_ testCase: XCTestCase) {
        before = MainActor.assumeIsolated { Set(Self.onScreen().map(ObjectIdentifier.init)) }
    }

    func testCaseDidFinish(_ testCase: XCTestCase) {
        MainActor.assumeIsolated {
            let left = Self.onScreen().filter { !before.contains(ObjectIdentifier($0)) }
            guard !left.isEmpty else { return }
            print("\(Self.marker)：\(testCase.name) 结束时还有 \(left.count) 扇窗口在屏上（\(left.map { "“\($0.title)” \(Int($0.frame.width))×\(Int($0.frame.height))" }.joined(separator: ", "))）——测完要关掉")
            for w in left {
                if let s = w.attachedSheet { w.endSheet(s) }
                w.orderOut(nil)
            }
        }
    }

    /// 在屏上、真正看得见的窗口（离屏出图的、工具提示 / 弹出框那类不算）。
    @MainActor private static func onScreen() -> [NSWindow] {
        let screens = NSScreen.screens.map(\.frame)
        return NSApp.windows.filter { w in
            w.isVisible && w.sheetParent == nil && !(w is NSPanel) && w.className != "NSToolTipPanel"
                && screens.contains { $0.intersects(w.frame) }
        }
    }
}

extension NSWindow {
    /// 换进 `order(_:relativeTo:)` 的那份（交换之后调它自己 = 调原来的实现）。
    @objc func testHost_order(_ place: NSWindow.OrderingMode, relativeTo other: Int) {
        if place != .out, level == .normal { level = AppFront.backLevel }
        testHost_order(place, relativeTo: other)
    }
}
