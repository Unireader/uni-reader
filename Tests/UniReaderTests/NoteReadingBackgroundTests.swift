import AppKit
import MarkdownEngineNative
import XCTest
@testable import UniReader

/// 笔记阅读背景（`MarkdownLook` 的纸色 + 底纹，`MARKDOWN-NOTES-PLAN.md §27`）离屏测试：真的 `MarkdownEditorView` + 引擎的
/// `onDrawBackground`，浅色 / 深色 × 纸色开关 × 底纹三种，画成图逐像素查：空白处底色、小格线 / 点阵在不在格点上、代码块盖住底纹。
/// （由 `spike/note-reading-background-test.swift` 迁来，2026-12-05，清理方案第 51 项。）
final class NoteReadingBackgroundTests: XCTestCase {
    @MainActor func testNoteReadingBackground() throws {
        var pass = 0, fail = 0
        func check(_ c: Bool, _ m: String, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertTrue(c, m, file: file, line: line)
            if c { pass += 1 } else { fail += 1; print("  ❌ \(m)") } }

        let out = Samples.dir("note-reading-background")

        let d = UserDefaults.standard
        let sample = """
        # 洛必达法则

        对于 $\\lim\\limits_{x\\to a}\\frac{f(x)}{F(x)}$，若满足条件则可以继续使用。

        ```swift
        a
        ```

        > 引用一段话

        | 列 1 | 列 2 |
        |---|---|
        | a | b |
        """

        let s = MarkdownLook.readingGridSpacing
        let W: CGFloat = 600, H: CGFloat = 700

        /// 某种外观下把动态色解析成 sRGB 分量（0–255）。
        func rgb(_ c: NSColor, _ ap: NSAppearance) -> [Int] {
            var v = [0, 0, 0]
            ap.performAsCurrentDrawingAppearance {
                let x = c.usingColorSpace(.sRGB)!
                v = [Int((x.redComponent * 255).rounded()), Int((x.greenComponent * 255).rounded()), Int((x.blueComponent * 255).rounded())]
            }
            return v
        }
        func near(_ a: [Int], _ b: [Int], _ tol: Int = 3) -> Bool { zip(a, b).allSatisfy { abs($0 - $1) <= tol } }
        func dist(_ a: [Int], _ b: [Int]) -> Int { zip(a, b).map { abs($0 - $1) }.max() ?? 0 }

        @MainActor func run() {
        for (apName, apKind) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let ap = NSAppearance(named: apKind)!
            for tint in [false, true] {
                for pattern in MarkdownLook.ReadingPattern.allCases {
                    d.set(tint, forKey: MarkdownLook.readingTintKey)
                    d.set(pattern.rawValue, forKey: MarkdownLook.readingPatternKey)
                    let tag = "\(apName)-\(tint ? "paper" : "plain")-\(pattern.rawValue)"

                    let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: W, height: H), styleMask: [.borderless], backing: .buffered, defer: false)
                    win.isReleasedWhenClosed = false   // 关窗时别让 AppKit 再释放一次（ARC 管着它；不设的话测试结束时宿主崩溃）
                    win.appearance = ap
                    win.colorSpace = .sRGB   // 同阅读窗口（红线⑤）
                    let engine = MDEngine(dark: apName == "dark", baseSize: 15)
                    // 同 `MarkdownDocView`：底色 = noteBackground，登记阅读背景
                    MarkdownLook.applySystem(engine, appearance: ap, fontSize: 15, background: MarkdownLook.noteBackground)
                    let editor = MarkdownEditorView(engine: engine)
                    MarkdownLook.trackReading(editor)
                    let scroll = editor.makeScrollView()
                    scroll.frame = NSRect(x: 0, y: 0, width: W, height: H)
                    win.contentView = scroll
                    editor.setText(sample)
                    scroll.setFrameSize(NSSize(width: W - 1, height: H))   // 改一下宽度：编辑区收到尺寸变化自己重排（relayout 不公开）
                    scroll.setFrameSize(NSSize(width: W, height: H))
                    RunLoop.main.run(until: Date().addingTimeInterval(0.05))   // 让 UserDefaults 变化的通知送到

                    let rect = editor.visibleRect
                    guard let rep = editor.bitmapImageRepForCachingDisplay(in: rect) else { check(false, "\(tag) 出图"); continue }
                    editor.cacheDisplay(in: rect, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/\(tag).png"))
                    let k = CGFloat(rep.pixelsWide) / rect.width
                    // 读原始像素值（窗口是 sRGB，画进去的就是 sRGB 数值）。别用 colorAt + 换色：缓存图标的是 calibratedRGB（gamma 1.8），
                    // 再换成 sRGB 会整体偏亮（30 → 40），是读数的错、不是画错
                    if fail == 0, tag.hasPrefix("light-plain-none") { print("  缓存图的颜色空间：\(rep.colorSpaceName.rawValue)") }
                    func px(_ x: CGFloat, _ y: CGFloat) -> [Int] {
                        var p = [Int](repeating: 0, count: 5)
                        rep.getPixel(&p, atX: Int((x * k).rounded(.down)), y: Int((y * k).rounded(.down)))
                        return Array(p.prefix(3))
                    }

                    // 1) 底色：页面下半截没有字的地方，取格子中间（避开线和点）
                    let bgWant = rgb(tint ? MarkdownLook.paperTint : .textBackgroundColor, ap)
                    let yBlank = ((H - 3 * s) / s).rounded(.down) * s + s / 2
                    let xBlank = s * 10 + s / 2
                    let bg = px(xBlank, yBlank)
                    check(near(bg, bgWant), "\(tag) 空白处底色 \(bg) 应为 \(bgWant)")

                    // 2) 底纹：竖线上（x = 24 的整数倍）、格点上、格子中间
                    let onLine = px(s * 10, yBlank)
                    let onDot = px(s * 10, yBlank - s / 2)
                    let mid = px(xBlank, yBlank)
                    switch pattern {
                    case .none:
                        check(near(onLine, bg) && near(onDot, bg), "\(tag) 纯色：线上 \(onLine) / 格点 \(onDot) 应同底色 \(bg)")
                    case .grid:
                        check(dist(onLine, bg) >= 8, "\(tag) 小格：竖线处 \(onLine) 应和底色 \(bg) 分得出")
                        check(near(mid, bg), "\(tag) 小格：格子中间 \(mid) 应是底色")
                    case .dots:
                        check(dist(onDot, bg) >= 20, "\(tag) 点阵：格点处 \(onDot) 应和底色 \(bg) 分得出")
                        check(near(onLine, bg), "\(tag) 点阵：两点之间 \(onLine) 应是底色（不是线）")
                    }

                    // 3) 代码块盖住底纹：从上往下找一段「和页面底色不同、自己很均匀」的横带（代码块底），在带里比较竖线处和格子中间
                    if pattern != .none {
                        let xr = s * 18 + s / 2   // 靠右，代码只有一个字母，碰不到字
                        var y: CGFloat = 0, band: (CGFloat, CGFloat)? = nil, start: CGFloat? = nil
                        while y < H / 2 {
                            let c = px(xr, y)
                            let isBlock = dist(c, bg) >= 6 && near(c, px(xr, y + 1), 1)
                            if isBlock, start == nil { start = y }
                            if !isBlock, let st = start { if y - st >= 20 { band = (st, y); break }; start = nil }
                            y += 1
                        }
                        if let (y0, y1) = band {
                            let yy = ((y0 + y1) / 2).rounded(.down)
                            let inBlockLine = px(s * 18, yy), inBlockMid = px(xr, yy)
                            check(near(inBlockLine, inBlockMid, 2), "\(tag) 代码块里看不到底纹：竖线处 \(inBlockLine) / 旁边 \(inBlockMid)")
                        } else {
                            check(false, "\(tag) 没找到代码块的底色带")
                        }
                    }
                    win.close()
                }
            }
        }
        }
        MainActor.assumeIsolated { run() }
        print("\(pass) 通过，\(fail) 失败（样张在 \(out)）")
    }
}
