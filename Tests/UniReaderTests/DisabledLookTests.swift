import AppKit
import XCTest
@testable import UniReader

/// 材质底上的「不可用」（清理方案 P0-17，用户 2026-12-06 看过演示定）：图标设 `isEnabled = false` 交给系统画淡，
/// 文字用系统的不可用色 `disabledControlTextColor`——文字标签设 `isEnabled = false` 画出来和可用时一模一样（实测），所以不能靠它。
/// 这里量侧栏里「本机没有文件的书」那一行：图标和文字都要画得比可用的行淡。
final class DisabledLookTests: XCTestCase {
    /// 白底上画出来有多「黑」（各像素 1 − 亮度之和；越淡越小）。
    @MainActor private func ink(_ v: NSView, size: NSSize = NSSize(width: 220, height: 24)) -> Double {
        v.frame = NSRect(origin: .zero, size: size)
        let host = NSView(frame: v.frame)
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.white.cgColor
        host.appearance = NSAppearance(named: .aqua)
        host.addSubview(v)
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return 0 }
        host.cacheDisplay(in: host.bounds, to: rep)
        var dark = 0.0
        for y in 0..<rep.pixelsHigh { for x in 0..<rep.pixelsWide {
            dark += 1 - Double(rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB)?.brightnessComponent ?? 1)
        } }
        return dark
    }

    @MainActor func testUnavailableIconsAreDrawnLighterBySystem() {
        func icon(_ enabled: Bool) -> NSImageView {
            let v = NSImageView(image: NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)!)
            v.symbolConfiguration = .init(pointSize: 18, weight: .regular)
            v.isEnabled = enabled
            return v
        }
        let on = ink(icon(true)), off = ink(icon(false))
        XCTAssertGreaterThan(on, 0)
        XCTAssertLessThan(off, on * 0.8, "isEnabled = false 的符号图标系统画得更淡（\(off) vs \(on)）")
    }

    @MainActor func testABookWithoutALocalFileLooksUnavailable() throws {
        let missing = DocRowCell(docID: "D1", symbol: "doc.text", title: "王道操作系统 2027", dim: true, tip: nil)
        let here = DocRowCell(docID: "D2", symbol: "doc.text", title: "王道操作系统 2027", dim: false, tip: nil)
        XCTAssertEqual(missing.textField?.textColor, .disabledControlTextColor, "文字用系统的不可用色")
        XCTAssertEqual(missing.imageView?.isEnabled, false, "图标交给系统画成不可用")
        XCTAssertEqual(here.textField?.textColor, .labelColor)
        XCTAssertEqual(here.imageView?.isEnabled, true)
        let a = ink(missing), b = ink(here)
        XCTAssertGreaterThan(b, 0, "可用的行画出来了")
        XCTAssertLessThan(a, b * 0.8, "本机没有文件的那一行整体画得更淡（\(a) vs \(b)）")
    }
}
