import AppKit
import XCTest
@testable import UniReader

/// 工具栏按钮工厂与「再点一次就关」的弹出框（清理方案 T14 / WC B11）。
final class ToolbarItemsTests: XCTestCase {
    @MainActor func testFactories() {
        let target = NSObject()
        let b = ToolbarItems.button(.init("b"), "标签", "gear", target: target, action: #selector(NSObject.description))
        XCTAssertNil(b.view)
        XCTAssertTrue(b.isBordered && b.label == "标签" && b.toolTip == "标签" && b.image != nil)
        let t = ToolbarItems.viewButton(.init("t"), "开关", "moon", target: target, action: #selector(NSObject.description), toggle: true)
        let tb = t.view as? NSButton
        XCTAssertNotNil(tb)
        tb?.performClick(nil)
        XCTAssertEqual(tb?.state, .on, "开关型：点一下变成按下")
        let small = ToolbarItems.viewButton(.init("s"), "小", "book", target: target, action: #selector(NSObject.description), size: .small)
        XCTAssertEqual(small.view?.frame.size, NSSize(width: 32, height: 24))
    }

    @MainActor func testPopoverToggleClosesOnSecondClick() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        AppFront.orderFront(w)
        defer { w.close() }
        let anchor = NSButton(frame: NSRect(x: 10, y: 10, width: 30, height: 20))
        w.contentView?.addSubview(anchor)
        let toggle = PopoverToggle()
        var made = 0
        func make() -> NSPopover? {
            made += 1
            let vc = NSViewController()
            vc.view = NSView(frame: NSRect(x: 0, y: 0, width: 120, height: 60))
            return PopoverToggle.popover(for: vc)
        }
        toggle.toggle(from: anchor, make: make)
        XCTAssertTrue(toggle.isShown)
        XCTAssertEqual(toggle.popover?.contentSize, NSSize(width: 120, height: 60), "尺寸显式给死")
        toggle.toggle(from: anchor, make: make)
        XCTAssertFalse(toggle.isShown, "再点一次就关")
        XCTAssertEqual(made, 1, "关的时候不新建")
    }
}
