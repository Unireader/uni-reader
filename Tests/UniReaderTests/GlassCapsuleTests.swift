import AppKit
import XCTest
@testable import UniReader

/// 胶囊玻璃（`GlassShell(capsule:)`）不管怎么摆都是胶囊：圆角 = 高度的一半。窗格直接设 `frame`，不保证会再走一遍 `layout()`。
/// （原来测的是查找条；2026-12-13 查找条换成 `FindBar`，胶囊只剩角标在用。）
final class GlassCapsuleTests: XCTestCase {
    @MainActor func testBadgeStaysACapsule() throws {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        AppFront.orderFront(win)
        defer { win.close() }
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        win.contentView = host
        let badge = StatusBadgeView()
        badge.isHidden = true
        host.addSubview(badge)
        func spin() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)); host.layoutSubtreeIfNeeded() }
        spin()
        for text in ["Indexing…", "Aligning scanned pages… 3/120", "x"] {
            badge.set(symbol: "clock", text: text)
            badge.isHidden = false
            let s = badge.fittingSize
            badge.frame = NSRect(x: 400 - s.width / 2, y: 8, width: s.width, height: s.height)
            spin()
            XCTAssertEqual(badge.cornerRadius, badge.bounds.height / 2, "\(text)：胶囊（高 \(badge.bounds.height)，圆角 \(badge.cornerRadius)）")
        }
    }
}
