import AppKit
import XCTest
@testable import UniReader

/// 弹窗工具（清理方案 T14 / WC B1）：有窗口就挂成 sheet；`askText` 去掉首尾空白、空的不算；`confirm` 只在按确认时回调。
final class AlertsTests: XCTestCase {
    @MainActor private func window() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false   // 代码里建的窗口 close() 默认会多释放一次
        AppFront.orderFront(w)
        return w
    }

    @MainActor private func sheetAlert(_ w: NSWindow) -> (NSWindow, [NSButton])? {
        let deadline = Date().addingTimeInterval(2)
        while w.attachedSheet == nil, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        guard let s = w.attachedSheet else { return nil }
        func buttons(_ v: NSView) -> [NSButton] { ((v as? NSButton).map { [$0] } ?? []) + v.subviews.flatMap(buttons) }
        return (s, buttons(s.contentView!).filter { $0.bezelStyle == .push || $0.keyEquivalent == "\r" })
    }

    @MainActor func testAskTextTrimsAndIgnoresEmpty() throws {
        let w = window()
        defer { w.close() }
        var got: [String] = []
        Alerts.askText("改名", initial: "旧名", confirm: "确定", in: w) { got.append($0) }
        let (sheet, _) = try XCTUnwrap(sheetAlert(w), "挂成了 sheet")
        func field(_ v: NSView) -> NSTextField? { (v as? NSTextField).flatMap { $0.isEditable ? $0 : nil } ?? v.subviews.lazy.compactMap(field).first }
        let f = try XCTUnwrap(field(sheet.contentView!))
        XCTAssertEqual(f.stringValue, "旧名")
        XCTAssertTrue(f.target is NSButton && f.action == #selector(NSButton.performClick(_:)), "回车 = 按确认")
        f.stringValue = "  新名  "
        w.endSheet(sheet, returnCode: .alertFirstButtonReturn)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(got, ["新名"])
        XCTAssertNil(w.attachedSheet)

        Alerts.askText("改名", initial: "x", confirm: "确定", in: w) { got.append($0) }
        let (s2, _) = try XCTUnwrap(sheetAlert(w))
        let f2 = try XCTUnwrap(field(s2.contentView!))
        f2.stringValue = "   "
        w.endSheet(s2, returnCode: .alertFirstButtonReturn)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(got, ["新名"], "空的不回调")
    }

    @MainActor func testConfirmOnlyOnFirstButton() throws {
        let w = window()
        defer { w.close() }
        var n = 0
        Alerts.confirm("删掉？", confirm: "删除", destructive: true, in: w) { n += 1 }
        let (s, _) = try XCTUnwrap(sheetAlert(w))
        w.endSheet(s, returnCode: .alertSecondButtonReturn)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(n, 0, "取消不回调")
        Alerts.confirm("删掉？", confirm: "删除", in: w) { n += 1 }
        let (s2, _) = try XCTUnwrap(sheetAlert(w))
        w.endSheet(s2, returnCode: .alertFirstButtonReturn)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(n, 1)
    }
}
