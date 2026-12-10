import AppKit
import MarkdownEngineNative
import XCTest
@testable import UniReader

/// 批注编辑框与阅读区笔记气泡里的代码块着色（`MARKDOWN-NOTES-PLAN.md §25` 第 168 条，原写「待用户实测」）：
/// 两处的 ```swift 都按语言着了色（出图里有彩色的字）；气泡把外观钉成浅色（`NoteBubbleNSView` 里 `appearance = .aqua`），
/// 所以放在深色窗口里，气泡正文的代码块仍是浅色那套（底色是浅的），编辑框则跟着深色走。颜色好不好看归观感。
@MainActor
final class NoteCodeColorTests: XCTestCase {
    private let code = "说明一句。\n\n```swift\nlet answer = 42\nfunc greet(name: String) -> String { return \"hi \" + name }\n```\n"

    private func render(_ v: NSView) -> NSBitmapImageRep {
        v.layoutSubtreeIfNeeded()
        let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
        v.cacheDisplay(in: v.bounds, to: rep)
        return rep
    }
    /// 出图里彩色像素（饱和度高、不是灰黑白）的个数，与不透明的浅色像素个数（浅色那套的代码块是浅灰底；正文本身是透明底）。
    private func stats(_ rep: NSBitmapImageRep) -> (colored: Int, lightOpaque: Int) {
        var colored = 0, light = 0
        for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if c.saturationComponent > 0.35 && c.brightnessComponent > 0.25 && c.alphaComponent > 0.5 { colored += 1 }
                if c.alphaComponent > 0.8 && c.brightnessComponent > 0.85 && c.saturationComponent < 0.15 { light += 1 }
            }
        }
        return (colored, light)
    }
    private func window(_ v: NSView, dark: Bool) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 260), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        v.frame = w.contentView!.bounds
        w.contentView?.addSubview(v)
        return w
    }
    private func spin() { for _ in 0..<40 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } }

    func testCodeIsColoredInEditorAndBubbleAndBubbleStaysLightInDark() {
        // 批注编辑框（同 `MarkdownNoteEditor.makeCompact`）
        let (editor, scroll) = MarkdownNoteEditor.makeCompact(fontSize: 13, placeholder: "")
        let we = window(scroll, dark: false)
        defer { we.close() }
        editor.setText(code)
        spin()
        let e = stats(render(scroll))
        XCTAssertGreaterThan(e.colored, 20, "批注编辑框：代码块按语言着了色（彩色像素 \(e.colored)）")

        // 气泡正文（同 `NoteBubbleNSView`：只读视图，外观钉成浅色），放在浅色 / 深色两种窗口里
        func bubble(dark: Bool) -> (colored: Int, lightOpaque: Int) {
            let host = NoteBubbleNSView(frame: .zero)   // 真的气泡：外观在 `ReaderCardView.init` 里钉成浅色
            XCTAssertEqual(host.appearance?.name, .aqua, "气泡把外观钉成浅色")
            let body = StaticMarkdownView(text: code, fontSize: 12)
            let w = window(host, dark: dark)
            defer { w.close() }
            body.frame = host.bounds
            host.addSubview(body)
            spin()
            return stats(render(body))
        }
        let light = bubble(dark: false), dark = bubble(dark: true)
        XCTAssertGreaterThan(light.colored, 20, "笔记气泡：代码块同样着了色（彩色像素 \(light.colored)）")
        XCTAssertGreaterThan(light.lightOpaque, 200, "浅色窗口里的气泡：代码块是浅灰底（浅色像素 \(light.lightOpaque)）")
        XCTAssertEqual(Double(dark.lightOpaque), Double(light.lightOpaque), accuracy: Double(light.lightOpaque) * 0.1,
                       "深色窗口里的气泡：仍是浅色那套（浅色像素 \(dark.lightOpaque)，浅色窗口里 \(light.lightOpaque)）")

        // 对照：编辑框跟着深色走（不钉外观）
        let (editor2, scroll2) = MarkdownNoteEditor.makeCompact(fontSize: 13, placeholder: "")
        let wd = window(scroll2, dark: true)
        defer { wd.close() }
        editor2.onAppearanceChange?(editor2)
        editor2.setText(code)
        spin()
        let ed = stats(render(scroll2))
        XCTAssertLessThan(ed.lightOpaque, light.lightOpaque / 4, "对照：深色窗口里的编辑框跟着变深（浅色像素 \(ed.lightOpaque)），气泡不变")
    }
}
