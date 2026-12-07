import AppKit
import MarkdownEngineNative
import XCTest
@testable import UniReader
import UniCore

private final class FlippedRoot: NSView { override var isFlipped: Bool { true } }

/// 离屏验证习题 v22 的题目笔记那一块 `ExerciseNoteView`（`EXERCISE-PLAN.md §12.1`）。
///
/// 盯的事（2026-12-02 改成所见即所得、写入即保存之后）：
/// 1. 一种样子：「笔记」标题 + 引擎编辑区（`MarkdownEditorView`）；没有「添加笔记」/「编辑笔记」/「完成」按钮；
/// 2. 写入即保存：打字后不立刻存，停手 0.8 秒存一次；同一段话不重复存；只写了空白 = 没变，不存；
/// 3. 换题（`show` 换了 id）/ `commit()` / 离开窗口（切标签拆视图）/ Esc 都先存下，存的是**原来那道题**的 id；Esc 还通知练习页拿回焦点；
/// 4. 同一道题库里的笔记变了：本地有没存的输入就不动；没有就换上库里的（Agent 改了能看到）；自己存的回推不重设；
/// 5. 排版：标题与编辑区不重叠，编辑区随内容长高（72~360），`height(forWidth:)` 与 `layout()` 一致。
/// 另出样张：`look-note-light.png`（写过的笔记）、`look-note-dark.png`（深色、七行；见 `Samples`）。
/// ⚠️ 离屏截图画不出引擎排的公式图（位置留出来了、图是空的）；公式要在真 App 里看。
/// （由 `spike/exercise-note-test.swift` 迁来，2026-12-05，清理方案第 51 项。）
final class ExerciseNoteTests: XCTestCase {
    @MainActor func testExerciseNote() throws {




        // MARK: - 断言

        let outDir = URL(fileURLWithPath: Samples.dir("exercise-note"))
        var failures = 0, checks = 0
        func check(_ ok: Bool, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertTrue(ok, what, file: file, line: line)
            checks += 1
            if ok { print("  ✅ \(what)") } else { failures += 1; print("  ❌ \(what)") }
        }

        @MainActor
        func pump(_ seconds: TimeInterval = 0.3) {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        }


        @MainActor
        func host(_ v: NSView, width: CGFloat, height: CGFloat, dark: Bool = false) -> NSWindow {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless],
                             backing: .buffered, defer: false)
            w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let root = FlippedRoot(frame: NSRect(x: 0, y: 0, width: width, height: height))
            w.contentView = root
            root.addSubview(v)
            return w
        }

        @MainActor
        func snapshot(_ v: NSView, _ name: String) {
            v.layoutSubtreeIfNeeded()
            guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            let img = NSImage(size: v.bounds.size)
            img.lockFocus()
            (v.appearance ?? NSAppearance(named: .aqua)!).performAsCurrentDrawingAppearance {
                NSColor.windowBackgroundColor.setFill()
                NSRect(origin: .zero, size: v.bounds.size).fill()
            }
            rep.draw(in: NSRect(origin: .zero, size: v.bounds.size), from: .zero, operation: .sourceOver, fraction: 1,
                     respectFlipped: true, hints: nil)
            img.unlockFocus()
            guard let tiff = img.tiffRepresentation, let out = NSBitmapImageRep(data: tiff) else { return }
            try? out.representation(using: .png, properties: [:])?.write(to: outDir.appendingPathComponent(name))
        }

        @MainActor
        func all(_ v: NSView) -> [NSView] { v.subviews + v.subviews.flatMap(all) }
        @MainActor
        func visibleButtons(_ v: NSView) -> [NSButton] { all(v).compactMap { $0 as? NSButton }.filter { !$0.isHidden } }
        @MainActor
        func visibleTitle(_ v: NSView) -> Bool {
            v.subviews.contains { ($0 as? NSTextField)?.stringValue == "Notes" && !$0.isHidden }
        }
        /// 在编辑区末尾打字（走引擎的 `replace`，同真实输入一样会触发 `onTextChange`）。
        @MainActor
        func type(_ v: ExerciseNoteView, _ s: String) {
            let n = (v.editor.text as NSString).length
            v.editor.replace(NSRange(location: n, length: 0), with: s)
        }

        /// 把整块排一遍：宽 560，高按 `height(forWidth:)`。
        @MainActor
        func relayout(_ v: ExerciseNoteView) {
            v.frame.size = NSSize(width: 560, height: v.height(forWidth: 560))
            v.needsLayout = true
            v.layoutSubtreeIfNeeded()
        }

        /// 看得见的直接子视图从上到下不重叠。
        @MainActor
        func noOverlap(_ v: NSView) -> Bool {
            let fs = v.subviews.filter { !$0.isHidden && $0.frame.height > 0 }.map(\.frame).sorted { $0.minY < $1.minY }
            for (a, b) in zip(fs, fs.dropFirst()) where b.minY < a.maxY - 0.5 { return false }
            return true
        }
        @MainActor
        func editorBox(_ v: ExerciseNoteView) -> NSRect { v.editor.enclosingScrollView?.frame ?? .zero }

        MainActor.assumeIsolated {

            NSApp.setActivationPolicy(.accessory)
            try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

            var saves: [(String, String)] = []
            var ended = 0
            let v = ExerciseNoteView()
            v.onSave = { saves.append(($0, $1)) }
            v.onEndEditing = { ended += 1 }
            let win = host(v, width: 600, height: 700)

            print("— 一种样子")
            v.show(note: "", exerciseId: "e1")
            relayout(v)
            check(visibleTitle(v) && visibleButtons(v).isEmpty, "没写过：标题 + 编辑区，没有任何按钮")
            check(v.editor.text.isEmpty && abs(editorBox(v).height - ExerciseNoteView.minEditorHeight) < 1,
                  "没写过：空编辑区，高 \(Int(editorBox(v).height))（最矮 72）")
            v.show(note: "**易错**：$f'(x)=2x$\n\n- 链式法则", exerciseId: "e2")
            pump(1.5)   // 公式是引擎异步排的
            relayout(v)
            pump(0.3)
            check(v.editor.text == "**易错**：$f'(x)=2x$\n\n- 链式法则" && visibleButtons(v).isEmpty, "写过：编辑区里就是笔记，没有按钮")
            check(noOverlap(v), "写过：标题与编辑区不重叠")
            check(v.editor.engine.isEditable, "编辑区可以直接写（所见即所得）")
            snapshot(v, "look-note-light.png")

            print("— 写入即保存")
            win.makeFirstResponder(v.editor)
            type(v, "\n- 别漏负号")
            check(saves.isEmpty, "刚打完字不立刻存")
            pump(1.2)
            check(saves.count == 1 && saves.last?.0 == "e2" && saves.last?.1.hasSuffix("- 别漏负号") == true, "停手 0.8 秒存一次（e2）")
            pump(1.0)
            check(saves.count == 1, "没再改就不再存")
            v.show(note: saves.last?.1 ?? "", exerciseId: "e2")   // 没存下来时上一条已经记了失败，这里别让宿主崩
            check(v.editor.text.hasSuffix("- 别漏负号"), "自己存的那一版回推：编辑区不重设")
            type(v, "！")
            v.show(note: "Agent 改的", exerciseId: "e2")
            check(v.editor.text.hasSuffix("别漏负号！"), "正在写（没存）时库里变了：以本地为准")
            pump(1.2)
            check(saves.count == 2 && saves.last?.1.hasSuffix("别漏负号！") == true, "停手后照样存下本地这一版")
            v.show(note: "Agent 改的", exerciseId: "e2")
            check(v.editor.text == "Agent 改的" && v.savedText == "Agent 改的", "没有没存的输入时库里变了：换上库里的")
            type(v, "   ")
            pump(1.2)
            check(saves.count == 2, "只多了空白 = 没变，不存")

            print("— 换题 / 收起 / Esc 时存")
            type(v, "，换题前写的")
            v.show(note: "", exerciseId: "e3")
            relayout(v)
            check(saves.count == 3 && saves.last?.0 == "e2" && saves.last?.1.hasSuffix("换题前写的") == true,
                  "写着就换题：先按**原来那道题**存下")
            check(v.exerciseId == "e3" && v.editor.text.isEmpty, "换到没笔记的 e3：空编辑区")
            pump(1.2)
            check(saves.count == 3, "换题后不会迟到地再存一次")
            type(v, "e3 的笔记")
            v.commit()
            check(saves.count == 4 && saves.last! == ("e3", "e3 的笔记"), "commit()（藏起来前）→ 立刻存下")
            type(v, "，按 Esc")
            let esc = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: win.windowNumber,
                                       context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
            // 输入法正在组字（拼音字母还在候选里）：Esc 归输入法（取消这次组字），不存、不交焦点（用户 2026-12-07 报：字母留下、光标没了）
            v.editor.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0),
                                   replacementRange: NSRange(location: NSNotFound, length: 0))
            check(v.editor.hasMarkedText(), "组字中")
            check(v.editor.keyInterceptor?(esc) == false, "组字时 Esc 不拦，交给输入法")
            check(ended == 0 && saves.count == 4, "组字时 Esc：不存、不把焦点交还练习页")
            v.editor.setMarkedText("", selectedRange: NSRange(location: 0, length: 0),
                                   replacementRange: NSRange(location: NSNotFound, length: 0))   // 输入法取消组字的做法
            check(!v.editor.hasMarkedText() && v.editor.text.hasSuffix("，按 Esc"), "组字取消：拼音字母没留在正文里")
            check(v.editor.keyInterceptor?(esc) == true, "Esc 被接下")
            check(saves.count == 5 && saves.last! == ("e3", "e3 的笔记，按 Esc") && ended == 1, "Esc → 存下 + 通知练习页拿回焦点")
            type(v, "，切标签前")
            v.removeFromSuperview()
            check(saves.count == 6 && saves.last! == ("e3", "e3 的笔记，按 Esc，切标签前"), "离开窗口（切走标签拆视图）→ 先存下")

            print("— 排版 / 样张")
            let d = ExerciseNoteView()
            let dw = host(d, width: 600, height: 600, dark: true)
            d.appearance = NSAppearance(named: .darkAqua)   // 样张按视图自己的外观铺底色（窗口的外观它读不到）
            d.show(note: "第一行\n\n第二行 $\\frac{1}{2}$\n\n第三行\n\n第四行\n\n第五行\n\n第六行\n\n第七行", exerciseId: "e4")
            pump(0.5)
            relayout(d)
            pump(0.3)
            relayout(d)
            check(noOverlap(d), "深色、七行：不重叠")
            let h7 = editorBox(d).height
            check(h7 > ExerciseNoteView.minEditorHeight && h7 <= ExerciseNoteView.maxEditorHeight, "编辑区随内容长高（\(Int(h7))，72~360）")
            let bottom = d.subviews.filter { !$0.isHidden }.map(\.frame.maxY).max() ?? 0
            check(abs(bottom - d.height(forWidth: 560)) < 1, "`height(forWidth:)` = 最下面那个子视图的下沿")
            snapshot(d, "look-note-dark.png")
            var grew = false
            d.onHeightChange = { grew = true }
            type(d, String(repeating: "\n\n再一行", count: 30))
            pump(0.3)
            relayout(d)
            check(grew && abs(editorBox(d).height - ExerciseNoteView.maxEditorHeight) < 1,
                  "写很多：通知练习页重摆，编辑区停在最高 360（框内滚）")
            d.commit()
            _ = dw
        }

        print("\n\(checks - failures) 通过，\(failures) 失败（样张在 \(outDir.path)）")
    }

    /// 存下之后、练习页手里的题目快照还没重读之前，练习页又重画了一次（点收藏 / 看原题 / 判题都会走 `refreshState`）：
    /// 送进来的是**旧快照**里的笔记。不能拿它把编辑区换掉——第一次写的笔记旧值是空的，整篇就没了，
    /// 接着打字再存，库里原来的也跟着丢（用户 2026-12-07 报「编辑练习题笔记的时候 md 内容全部消失了」）。
    @MainActor func testStaleSnapshotDoesNotWipeTheNote() {
        var saves: [(String, String)] = []
        let v = ExerciseNoteView()
        v.onSave = { saves.append(($0, $1)) }
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 500), styleMask: [.borderless],
                           backing: .buffered, defer: false)
        win.contentView = v
        defer { win.contentView = nil }
        func type(_ s: String) { v.editor.replace(NSRange(location: (v.editor.text as NSString).length, length: 0), with: s) }

        v.show(note: "", exerciseId: "e1")
        type("第一次写的笔记")
        v.commit()
        XCTAssertEqual(saves.last?.1, "第一次写的笔记")
        v.show(note: "", exerciseId: "e1")   // 旧快照：存之前那一版（空）
        XCTAssertEqual(v.editor.text, "第一次写的笔记", "旧快照不把编辑区清空")
        XCTAssertEqual(saves.last?.1, "第一次写的笔记", "撞上旧快照：把这一版再交一次（库里已是它就不写；被同步盖回旧的就改回来）")

        type("，又补一句")
        v.commit()
        v.show(note: "第一次写的笔记", exerciseId: "e1")   // 更早一版的旧快照
        XCTAssertEqual(v.editor.text, "第一次写的笔记，又补一句", "更早的旧快照也不换")
        v.show(note: "第一次写的笔记，又补一句", exerciseId: "e1")   // 快照重读完：就是刚存的
        XCTAssertEqual(v.editor.text, "第一次写的笔记，又补一句")

        v.show(note: "Agent 改过的笔记", exerciseId: "e1")   // 真的有人改了（本机没有没存的输入）
        XCTAssertEqual(v.editor.text, "Agent 改过的笔记", "外部的新内容照样换上")
        v.show(note: "第一次写的笔记，又补一句", exerciseId: "e1")   // 之后再来的旧快照
        XCTAssertEqual(v.editor.text, "Agent 改过的笔记", "换上之后，再来的旧版本也不换回去")
    }

    /// 笔记删空了不自动存（用户 2026-12-07：「存空的时候需要手动点保存，这样也保险一些」）：停手、换题、Esc 都不存空的，
    /// 标题旁出一个「保存空笔记」按钮，点了才存；又写上字按钮就收起。
    @MainActor func testEmptyNoteNeedsAnExplicitSave() {
        var saves: [(String, String)] = []
        let v = ExerciseNoteView()
        v.onSave = { saves.append(($0, $1)) }
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 500), styleMask: [.borderless],
                           backing: .buffered, defer: false)
        win.contentView = v
        defer { win.contentView = nil }
        func pump(_ s: TimeInterval) {
            let end = Date().addingTimeInterval(s)
            while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        }
        func saveEmptyButton() -> NSButton? {
            v.subviews.compactMap { $0 as? NSButton }.first { $0.title == L("Save Empty Note") }
        }

        v.show(note: "原来的笔记", exerciseId: "e1")
        v.layoutSubtreeIfNeeded()
        XCTAssertEqual(saveEmptyButton()?.isHidden ?? true, true, "有字时没有这个按钮")
        v.editor.replace(NSRange(location: 0, length: (v.editor.text as NSString).length), with: "")
        pump(1.2)
        XCTAssertTrue(saves.isEmpty, "删空了停手：不自动存")
        XCTAssertEqual(saveEmptyButton()?.isHidden, false, "删空了：出「保存空笔记」")
        v.commit()
        XCTAssertTrue(saves.isEmpty, "删空了换题 / 收起：也不存，库里留着原来的")

        v.editor.replace(NSRange(location: 0, length: 0), with: "又写了")
        XCTAssertEqual(saveEmptyButton()?.isHidden ?? true, true, "又写上字：按钮收起")
        v.editor.replace(NSRange(location: 0, length: (v.editor.text as NSString).length), with: "")
        saveEmptyButton()?.performClick(nil)
        XCTAssertEqual(saves.last.map { [$0.0, $0.1] }, ["e1", ""], "点了才存成空的")
        XCTAssertEqual(saveEmptyButton()?.isHidden ?? true, true, "存了之后按钮收起")
        pump(1.2)
        XCTAssertEqual(saves.count, 1, "不会再重复存")

        v.show(note: "", exerciseId: "e2")
        v.editor.replace(NSRange(location: 0, length: 0), with: "   ")
        pump(1.2)
        XCTAssertEqual(saveEmptyButton()?.isHidden ?? true, true, "本来就没写过的：删空不出按钮（没有东西要清）")
    }
}
