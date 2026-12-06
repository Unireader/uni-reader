import AppKit
import MarkdownEngineNative
import XCTest
@testable import UniReader
import UniCore

/// 样张（给人看观感用；断言只管「画得出来、尺寸对」——画不出来或崩溃也算回归）：
///  · ```anim：写法说明里的示例与 `spike/anim-compare.anim` 逐个画成图（缩略图拼板 深 / 浅、第 1 步、最后一步、补间中途），示例本身不许有错；
///  · Markdown 引擎在三种用法下的样子：Agent 回复（只读、系统颜色、小尺度）、批注气泡（只读、纸白钉死）、整页笔记编辑区（页边 24、最宽 760），
///    带标题 / 列表 / [[链接]] / callout / 表格 / 公式 / 代码 / ```grapher / ```anim（编辑区里 grapher 是 Metal 视图，离屏截不到，那块是空的）；
///  · 启动页「工作区」：假数据，亮 / 暗各一张（侧栏材质的模糊离屏画不出来，只看版式与文字）。
/// 图写进 `Samples.dir`：平时在这次运行的临时目录，`bash scripts/uitest.sh --samples <目录>` 时写到那个目录。
/// （由 `spike/anim-look.swift`、`markdown-engine-look.swift`、`workspaces-welcome-look.swift` 三个出图脚本合来，2026-12-05，清理方案第 51 项。）
final class SampleSheetsTests: XCTestCase {
    @MainActor func testAnimExamples() throws {
        let dir = Samples.dir("anim")
        func save(_ image: CGImage?, _ name: String) throws {
            let image = try XCTUnwrap(image, "\(name) 没画出来")
            XCTAssertTrue(image.width > 0 && image.height > 0, "\(name) 有尺寸")
            let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
        // 写法说明里的示例，加上用户实测认可的对比样例 `spike/anim-compare.anim`（停等 / 回退 N 步 / 选择重传）
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let compare = try String(contentsOf: repo.appendingPathComponent("spike/anim-compare.anim"), encoding: .utf8)
        for (i, text) in (AnimText.examples + [compare]).enumerated() {
            let run = AnimEngine.run(text)
            XCTAssertTrue(run.errors.isEmpty, "示例 \(i + 1) 有错：\(run.errors)")
            for dark in [false, true] {
                try save(AnimSnapshot.contactSheet(run: run, width: 640, dark: dark, scale: 1.5), "ex\(i + 1)-sheet-\(dark ? "dark" : "light")")
            }
            try save(AnimSnapshot.image(run: run, width: 640, step: 0, dark: false, scale: 2, controls: true), "ex\(i + 1)-static")
            try save(AnimSnapshot.image(run: run, width: 720, step: run.stepCount - 1, dark: false, scale: 1.5, controls: false), "ex\(i + 1)-last")
            guard run.stepCount > 2 else { continue }
            let metrics = AnimBlockMetrics(run: run, width: 640)
            let palette = AnimPalette(dark: false)
            // 补间中途：第 1 → 2 步、最后一步（旋转、改指向这类最后才发生的动作），t = 0.5
            for (from, to, name) in [(1, 2, "mid"), (run.stepCount - 2, run.stepCount - 1, "midlast")] {
                let img = AnimSnapshot.render(size: CGSize(width: 640, height: metrics.canvasHeight), scale: 2, background: palette.color(.background)) {
                    AnimPainter.draw(metrics.layout.frame(step: from), metrics.layout.frame(step: to), t: 0.5, palette: palette)
                }
                try save(img, "ex\(i + 1)-\(name)")
            }
        }
    }

    @MainActor func testMarkdownEngineLooks() throws {
        let out = Samples.dir("markdown-engine")
        func save(_ view: NSView, _ name: String, appearance: NSAppearance) throws {
            view.appearance = appearance
            view.layoutSubtreeIfNeeded()
            XCTAssertTrue(view.bounds.width > 0 && view.bounds.height > 0, "\(name) 有尺寸（\(view.bounds.size)）")
            let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds), "\(name) 画得出来")
            appearance.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: rep) }
            let img = NSImage(size: view.bounds.size)
            img.addRepresentation(rep)
            // 底：模拟面板 / 窗口底色
            let canvas = NSImage(size: view.bounds.size, flipped: false) { r in
                (appearance.name == .darkAqua ? NSColor(white: 0.12, alpha: 1) : NSColor(white: 0.97, alpha: 1)).setFill()
                r.fill()
                img.draw(in: r)
                return true
            }
            let png = try XCTUnwrap(canvas.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
        }

        // ① Agent 回复（宽 420）
        for (name, a) in [("agent-light", NSAppearance(named: .aqua)!), ("agent-dark", NSAppearance(named: .darkAqua)!)] {
            let v = MarkdownStaticView(dark: a.name == .darkAqua, baseSize: 13)
            compact(v.engine)
            system(v.engine, a, 13)
            v.customBlocks = NoteCustomBlocks.make(engine: v.engine, live: false, host: v)
            v.markdown = mdSample
            let h = v.height(forWidth: 420)
            v.frame = NSRect(x: 0, y: 0, width: 420, height: h)
            try save(v, name, appearance: a)
        }

        // ② 批注气泡（宽 240，纸白钉死；系统深色下也是浅色）
        do {
            let a = NSAppearance(named: .darkAqua)!
            let v = MarkdownStaticView(dark: false, baseSize: 12)
            compact(v.engine)
            v.engine.setTheme(dark: false, baseSize: 12)
            v.engine.setThemeColor(.text, rgba: 0x1F1F_21FF)
            v.engine.setThemeColor(.muted, rgba: 0x6B6B_6BFF)
            v.engine.setThemeColor(.marker, rgba: 0x8C8C_8CFF)
            v.customBlocks = NoteCustomBlocks.make(engine: v.engine, live: false, host: v)
            v.resolveWiki = wiki
            v.markdown = mdSample
            let h = v.height(forWidth: 240)
            let card = NSView(frame: NSRect(x: 0, y: 0, width: 264, height: h + 24))
            card.wantsLayer = true
            card.layer?.backgroundColor = NSColor(red: 1, green: 0.99, blue: 0.94, alpha: 1).cgColor
            v.frame = NSRect(x: 12, y: 12, width: 240, height: h)
            card.addSubview(v)
            try save(card, "bubble", appearance: a)
        }

        // ③ 整页笔记编辑区（宽 900、高 1500；页边 24、最宽 760）
        do {
            let a = NSAppearance(named: .aqua)!
            let e = MDEngine(dark: false, baseSize: 15)
            e.setPage(top: 24, left: 24, bottom: 24, right: 24, maxWidth: 760)
            system(e, a, 15)
            a.performAsCurrentDrawingAppearance { e.setThemeColor(.background, .textBackgroundColor) }
            let editor = MarkdownEditorView(engine: e)
            editor.resolveWiki = wiki
            editor.customBlocks = NoteCustomBlocks.make(engine: e, live: true, host: editor)
            let scroll = editor.makeScrollView()
            scroll.frame = NSRect(x: 0, y: 0, width: 900, height: 1500)
            editor.setText(mdSample)
            scroll.contentView.setFrameSize(NSSize(width: 900, height: 1500))
            editor.refresh()
            try save(scroll, "editor", appearance: a)
        }

    }

    @MainActor func testWorkspacesWelcome() throws {
        let out = URL(fileURLWithPath: Samples.dir("workspaces-welcome"))
        let appIcon = NSWorkspace.shared.icon(forFile: "/System/Applications/Preview.app")
        let folder = NSWorkspace.shared.icon(forFile: NSHomeDirectory())
        func sym(_ n: String) throws -> NSImage {
            let i = try XCTUnwrap(NSImage(systemSymbolName: n, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 22, weight: .regular)))
            i.isTemplate = true
            return i
        }
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let v = WorkspacesWelcomeView(appName: "UniReader", version: "版本 0.3.13（54）", icon: appIcon)
            v.items = [
                .header("本机"),
                .entry(id: "sample1", icon: folder, title: "101学习区", detail: "服务器工作区 · /Volumes/SSD/2027考研/101/101学习区.unrd"),
                .entry(id: "sample2", icon: folder, title: "英语", detail: "~/Documents/英语.unrd"),
                .entry(id: "sample3", icon: try sym("externaldrive.badge.xmark"), title: "政治", detail: "现在打不开（它所在的盘没有接上）"),
                .header("xvan 的 MacBook Pro · 127.0.0.1:8790"),
                .entry(id: "sample4", icon: try sym("server.rack"), title: "101学习区", detail: "本机已有 · /Volumes/SSD/2027考研/101/101学习区.unrd"),
                .entry(id: "sample5", icon: try sym("server.rack"), title: "政治资料", detail: "还没有下载；打开时会先下载资料库"),
                .entry(id: "sample6", icon: try sym("server.rack"), title: "2027 数学全程（名字很长很长很长很长很长很长很长很长）",
                       detail: "正在下载 PDF（第 3 本，共 12 本）…", progress: .init(fraction: 0.42)),
                .entry(id: "sample7", icon: try sym("server.rack"), title: "英语真题", detail: "正在准备本机副本…", progress: .init(fraction: nil)),
                .header("书房的 Mac · 192.168.1.5:8790"),
                .message("连不上这台服务器：未能连接到服务器。"),
            ]
            let win = NSWindow(contentRect: NSRect(origin: .zero, size: WorkspacesWelcomeView.size),
                               styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            win.isReleasedWhenClosed = false
            win.titlebarAppearsTransparent = true
            win.titleVisibility = .hidden
            win.appearance = NSAppearance(named: appearance)
            win.contentView = v
            v.layoutSubtreeIfNeeded()
            // 画整个窗口框（含窗口背景与红绿灯）：只画内容视图的话左栏没有背景，暗色下白字落在白底上
            let frameView = try XCTUnwrap(win.contentView?.superview)
            frameView.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds))
            frameView.cacheDisplay(in: frameView.bounds, to: rep)
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try png.write(to: out.appendingPathComponent("workspaces-welcome-\(name).png"))
            XCTAssertGreaterThanOrEqual(frameView.bounds.width, WorkspacesWelcomeView.size.width, "\(name)：整窗画出来了")
        }
    }
}

private let mdSample = #"""
# 极限与连续
正文段落，含 **加粗**、*斜体*、`行内代码`、==高亮== 和行内公式 $\lim_{n\to\infty} a_n = A$，中英文 mixed 排版。

## 二级标题
- 列表项一，链到 [[极限]]
- 列表项二，链到书页 [[高等数学#page=12]]
  1. 有序子项
  2. [x] 任务项
- 普通网址 https://example.com

> [!note] 提示
> callout 里的文字，含公式 $x^2$。

| 列 A | 列 B |
|:--|--:|
| 一 | $\frac{1}{2}$ |
| 二 | **粗** |

$$\int_0^1 f(x)\,dx = F(1) - F(0)$$

```swift
let x = 1 // 注释
print("hello")
```

```grapher
space
param s = 0.8 [-2, 2]
view: azimuth=30 elevation=30
surface S: (x^2 + y^2)/4; opacity=0.6
```

```anim
title Bubble sort
array A = [5, 1, 4, 2]
step Compare A[0] and A[1]
  mark A[0..1] active
  swap A[0] A[1]
```
"""#

private func compact(_ e: MDEngine) {
    e.setHeadingScales([1.4, 1.25, 1.12, 1.05, 1.0, 1.0])
    e.setHeadingGaps([0.3, 0.25, 0.2, 0.15, 0.1, 0.1])
    e.setThemeValue(.listIndent, 16)
}

private func system(_ e: MDEngine, _ a: NSAppearance, _ size: CGFloat) {
    e.setTheme(dark: a.name == .darkAqua, baseSize: Float(size))
    a.performAsCurrentDrawingAppearance {
        e.setThemeColor(.text, .labelColor)
        e.setThemeColor(.link, .linkColor)
        e.setThemeColor(.accent, .controlAccentColor)
    }
}

private let wiki: (String) -> MDWikiInfo = { t in
    t.hasPrefix("高等数学#page=") ? MDWikiInfo(exists: true, display: "p.12", tooltip: "高等数学 · 第 12 页")
        : MDWikiInfo(exists: t == "极限")
}
