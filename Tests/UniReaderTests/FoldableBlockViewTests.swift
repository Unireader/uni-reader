import AppKit
import XCTest
@testable import UniReader
import UniCore
import MarkdownEngineNative

/// 笔记里 ```grapher / ```anim 块的标题栏（`FoldableBlockView`，`GRAPHER-BLOCK-PLAN.md §8`）：点标题栏收起 / 展开，
/// 收起时内容只藏不拆；点内容区不算点标题栏；标题取 anim 的 `title`。
final class FoldableBlockViewTests: XCTestCase {
    private final class Content: NSView {
        var clicks = 0
        override func mouseDown(with event: NSEvent) { clicks += 1 }
    }

    @MainActor private func host(_ view: NSView, size: NSSize) -> NSWindow {
        let win = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        let root = FlippedRoot(frame: NSRect(origin: .zero, size: size))
        win.contentView = root
        view.frame = root.bounds
        root.addSubview(view)
        root.layoutSubtreeIfNeeded()
        return win
    }

    private final class FlippedRoot: NSView { override var isFlipped: Bool { true } }

    /// 在视图坐标 `p`（翻转，左上为原点）按下再松开。
    @MainActor private func click(_ view: NSView, at p: NSPoint, in win: NSWindow) {
        let w = view.convert(p, to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let e = NSEvent.mouseEvent(with: type, location: w, modifierFlags: [], timestamp: 0, windowNumber: win.windowNumber,
                                       context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            let target = win.contentView!.hitTest(w)   // hitTest 要父视图坐标：contentView 的父视图坐标就是窗口坐标
            if type == .leftMouseDown { target?.mouseDown(with: e) } else { target?.mouseUp(with: e) }
        }
    }

    @MainActor func testHeaderTogglesAndContentStays() {
        let content = Content()
        let view = FoldableBlockView(title: "函数图形", content: content, collapsed: false)
        var reported: [Bool] = []
        view.onToggle = { reported.append($0) }
        let win = host(view, size: NSSize(width: 400, height: 300))
        defer { win.close() }

        XCTAssertFalse(content.isHidden, "默认展开")
        XCTAssertEqual(content.frame, NSRect(x: 0, y: FoldableBlockView.headerHeight, width: 400, height: 300 - FoldableBlockView.headerHeight),
                       "内容接在标题栏下面、铺满")

        click(view, at: NSPoint(x: 200, y: 12), in: win)    // 标题栏右边空白处
        XCTAssertEqual(reported, [true], "点标题栏任何地方都收起")
        XCTAssertTrue(view.collapsed && content.isHidden)
        XCTAssertTrue(content.superview === view, "收起只藏不拆（视角 / 播放进度在视图上）")
        XCTAssertEqual(content.clicks, 0, "标题栏的点击不交给内容")

        click(view, at: NSPoint(x: 60, y: 12), in: win)     // 标题文字上
        XCTAssertEqual(reported, [true, false], "再点展开")
        XCTAssertFalse(content.isHidden)

        click(view, at: NSPoint(x: 200, y: 150), in: win)   // 内容区
        XCTAssertEqual(reported, [true, false], "点内容区不算点标题栏")
        XCTAssertEqual(content.clicks, 1, "内容区的点击照常给内容")
    }

    @MainActor func testBuiltCollapsedHidesContent() {
        let content = Content()
        let view = FoldableBlockView(title: "x", content: content, collapsed: true)
        XCTAssertTrue(view.collapsed && content.isHidden, "按记下的状态建：收起")
    }

    /// 真编辑区（引擎 v0.37.0 的 `remeasure`）：点 grapher 块的标题栏 → 块缩成标题栏高、下面的 anim 块跟着上移、视图还是原来那个、
    /// 状态记下；再点恢复原样；重开一个编辑区，收起的块一开始就是收起的。
    @MainActor func testEditorFoldMovesContentBelowAndRemembers() throws {
        let key = FencedBlockFold.storageKey
        let saved = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.removeObject(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }

        let grapher = "plane\npolar C: 1 - cos(theta); color=red"
        let note = "```grapher\n\(grapher)\n```\n\n```anim\ntitle 冒泡\narray A = 3 1 2\n```\n"
        let header = FoldableBlockView.headerHeight

        func open() -> (NSWindow, MarkdownEditorView) {
            let engine = MDEngine(dark: false, baseSize: 15)
            let editor = MarkdownEditorView(engine: engine)
            editor.customBlocks = NoteCustomBlocks.make(engine: engine, live: true, host: editor)
            let scroll = editor.makeScrollView()
            let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 1000), styleMask: [.titled], backing: .buffered, defer: false)
            win.isReleasedWhenClosed = false
            win.contentView = scroll
            editor.setText(note)
            return (win, editor)
        }
        func blocks(_ e: MarkdownEditorView) -> [FoldableBlockView] {
            e.subviews.compactMap { $0 as? FoldableBlockView }.sorted { $0.frame.minY < $1.frame.minY }
        }
        func spin(until done: () -> Bool) {
            for _ in 0..<200 where !done() { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01)) }
        }

        let (win, editor) = open()
        defer { win.close() }
        spin { blocks(editor).count == 2 && blocks(editor)[0].frame.height > header + 50 }
        var views = blocks(editor)
        XCTAssertEqual(views.count, 2, "两块都套了标题栏")
        let (g, a) = (views[0], views[1])
        let fullHeight = g.frame.height, animTop = a.frame.minY
        XCTAssertFalse(g.collapsed, "默认展开")

        click(g, at: NSPoint(x: 300, y: header / 2), in: win)
        spin { g.frame.height == header }
        XCTAssertEqual(g.frame.height, header, accuracy: 0.5, "收起后只剩标题栏")
        XCTAssertEqual(a.frame.minY, animTop - (fullHeight - header), accuracy: 1, "下面的块跟着上移")
        views = blocks(editor)
        XCTAssertTrue(views.first === g && views.last === a, "视图保留，没有重建")
        XCTAssertTrue(FencedBlockFold().isCollapsed(language: "grapher", source: grapher), "状态记下了")

        click(g, at: NSPoint(x: 300, y: header / 2), in: win)
        spin { g.frame.height == fullHeight }
        XCTAssertEqual(g.frame.height, fullHeight, accuracy: 0.5, "再点恢复原高")
        XCTAssertEqual(a.frame.minY, animTop, accuracy: 1)
        XCTAssertFalse(FencedBlockFold().isCollapsed(language: "grapher", source: grapher))

        // 收起后重开
        click(g, at: NSPoint(x: 300, y: header / 2), in: win)
        spin { g.frame.height == header }
        let (win2, editor2) = open()
        defer { win2.close() }
        spin { blocks(editor2).count == 2 }
        let reopened = blocks(editor2)
        XCTAssertTrue(reopened.first?.collapsed == true, "重开后还是收起的")
        XCTAssertEqual(reopened.first?.frame.height ?? 0, header, accuracy: 0.5)
        XCTAssertFalse(reopened.last?.collapsed ?? true, "别的块不受影响")
    }

    /// ```anim 块放进笔记（`ANIM-BLOCK-PLAN.md §7` A1-1、A1-3，原写「待用户实测」）：实时视图正好摆在引擎给块排的位置上（不错位），
    /// 滚动之后、上面加了几行字之后还对得上；光标进到块的源码范围里再出来，块照引擎现行的规矩不露源码、视图不重建、位置不动。
    @MainActor func testAnimBlockSitsWhereTheEngineLaysItOut() throws {
        let note = String(repeating: "上面一段字。\n\n", count: 30) + "```anim\ntitle 冒泡\narray A = 3 1 2\n```\n\n" + String(repeating: "下面一段字。\n\n", count: 30)
        let engine = MDEngine(dark: false, baseSize: 15)
        let editor = MarkdownEditorView(engine: engine)
        editor.customBlocks = NoteCustomBlocks.make(engine: engine, live: true, host: editor)
        let scroll = editor.makeScrollView()
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        defer { win.close() }
        win.contentView = scroll
        editor.setText(note)
        func spin(until done: () -> Bool) {
            for _ in 0..<300 where !done() { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01)) }
        }
        func view() -> FoldableBlockView? { editor.subviews.compactMap { $0 as? FoldableBlockView }.first }
        func aligned() -> Bool {
            guard let v = view(), let f = engine.customFrames().first else { return false }
            return abs(v.frame.minX - f.rect.minX) < 0.5 && abs(v.frame.minY - f.rect.minY) < 0.5
                && abs(v.frame.width - f.rect.width) < 0.5 && abs(v.frame.height - f.rect.height) < 0.5
        }
        spin { view() != nil && (view()?.frame.height ?? 0) > FoldableBlockView.headerHeight + 30 && aligned() }
        XCTAssertNotNil(view(), "块上摆了实时视图")
        XCTAssertTrue(aligned(), "实时视图正好在引擎给块排的位置（视图 \(view()?.frame ?? .zero)，引擎 \(engine.customFrames().first?.rect ?? .zero)）")

        scroll.contentView.scroll(to: NSPoint(x: 0, y: (view()?.frame.minY ?? 0) - 100))
        scroll.reflectScrolledClipView(scroll.contentView)
        spin { aligned() }
        XCTAssertTrue(aligned(), "滚到块那儿之后：还对得上")

        let top0 = view()?.frame.minY ?? 0
        editor.select(NSRange(location: 0, length: 0))
        editor.insertText("新加的一行字。\n\n新加的第二行。\n\n", replacementRange: NSRange(location: 0, length: 0))
        spin { (view()?.frame.minY ?? 0) > top0 + 10 && aligned() }
        XCTAssertGreaterThan(view()?.frame.minY ?? 0, top0 + 10, "上面加了两段：块往下挪")
        XCTAssertTrue(aligned(), "上面加字之后：视图跟着引擎的新位置")

        // A1-3：光标进到块的源码范围里 / 再出来。引擎现行的规矩：自定义块不因光标露出源码（改源码走块自己的编辑入口），
        // 进去时块照样是那个视图、位置不动；出来也一样
        let src = (editor.text as NSString).range(of: "array A")   // 引擎的选区按 UTF-16 算
        XCTAssertNotEqual(src.location, NSNotFound)
        let before = view()
        editor.select(NSRange(location: src.location + 2, length: 0))
        spin { aligned() }
        XCTAssertTrue(view() === before && aligned(), "光标进到块里：还是那个视图、位置对（引擎块数 \(engine.customFrames().count)）")
        editor.select(NSRange(location: 0, length: 0))
        spin { aligned() }
        XCTAssertTrue(view() === before && aligned(), "光标出来：还是那个视图、位置对，没有重建")

        // A1-5：同一篇里再放一块 grapher（加了 anim 之后的回归）——两块各有视图、各在引擎给的位置上
        editor.setText("```grapher\nplane\npolar C: 1 - cos(theta); color=red\n```\n\n" + note)
        func all() -> [FoldableBlockView] { editor.subviews.compactMap { $0 as? FoldableBlockView }.sorted { $0.frame.minY < $1.frame.minY } }
        func allAligned() -> Bool {
            let fs = engine.customFrames().sorted { $0.rect.minY < $1.rect.minY }, vs = all()
            return fs.count == 2 && vs.count == 2 && zip(fs, vs).allSatisfy { abs($0.rect.minY - $1.frame.minY) < 0.5 && abs($0.rect.height - $1.frame.height) < 0.5 }
        }
        spin { allAligned() && (all().first?.frame.height ?? 0) > FoldableBlockView.headerHeight + 50 }
        XCTAssertTrue(allAligned(), "grapher + anim 两块：各有视图、各在引擎给的位置上（\(all().map(\.frame))）")
    }

    func testTitles() {
        XCTAssertEqual(NoteBlockTitle.title(language: "anim", source: "title 冒泡排序一趟\narray A = 3 1 2"), "冒泡排序一趟")
        XCTAssertEqual(NoteBlockTitle.title(language: "anim", source: "array A = 3 1 2"), L("Step-by-step animation"))
        XCTAssertEqual(NoteBlockTitle.title(language: "grapher", source: "polar: 1 - cos(theta)"), L("Function graph"))
        XCTAssertNotEqual(L("Function graph"), "", "有翻译")
    }
}
