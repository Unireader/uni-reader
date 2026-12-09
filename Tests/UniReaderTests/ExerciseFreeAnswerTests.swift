import AppKit
import MarkdownEngineNative
import XCTest
@testable import UniCore
import UniStore
@testable import UniReader

private final class FlippedRoot: NSView { override var isFlipped: Bool { true } }

/// 离屏验证习题的作答区 `ExerciseFreeAnswerView`（`EXERCISE-PLAN.md §11`）与老手写的出图 `ExerciseInkRender`。
///
/// 盯的事：
/// 1. 老手写出图：白底、尺寸按比例、笔画处有墨；没笔画 → nil；
/// 2. 填空：空数 = 输入框数、草稿回填、输入 → `response`、回车跳下一空 / 最后一空 = 提交、交卷后锁住 + 对得上的标绿勾、
/// 最终判错时对不上的标红叉；
/// 3. 主观题：Markdown 引擎编辑区（所见即所得）→ `response.text`、打字报 `onEdit`、⌘Return 提交 / Esc 交还焦点（组字时不拦）、
/// 草稿填回；交卷后编辑区换成「你的作答」、参考答案出现；没有「手写」开关；
/// 4. 排版：看得见的子视图从上到下不重叠；
/// 5. 选择题：作答区什么都不显示（高 0）——演算在这道题的草稿纸上。
/// 另出样张：`look-fill-light.png`、`look-fill-answered-dark.png`、`look-subjective-light.png`、`look-subjective-answered-dark.png`（见 `Samples`）
/// （由 `spike/exercise-free-answer-test.swift` 迁来，2026-12-05，清理方案第 51 项。）
final class ExerciseFreeAnswerTests: XCTestCase {
    @MainActor func testExerciseFreeAnswer() throws {





        // MARK: - 断言

        let outDir = URL(fileURLWithPath: Samples.dir("exercise-free-answer"))
        var failures = 0, checks = 0
        func check(_ ok: Bool, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertTrue(ok, what, file: file, line: line)
            checks += 1
            if ok { print("  ✅ \(what)") } else { failures += 1; print("  ❌ \(what)") }
        }

        @MainActor
        func pump(_ seconds: TimeInterval = 0.5) {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        }

        func exercise(_ kind: ExerciseKind, answer: [String] = [], blanks: Int? = nil, accept: [[String]]? = nil) throws -> Exercise {
            let p = ExercisePayload(stem: "题干", options: [], answer: answer, answerSource: answer.isEmpty ? nil : "book",
                                    blanks: blanks, accept: accept)
            let row = LibExercise(id: UUID().uuidString, documentId: nil, page: 0, seq: 0, kind: kind.rawValue, number: "5",
                                  section: "", payload: try p.data(), starred: false, wrong: false, source: "t",
                                  createdAt: .now, updatedAt: .now)
            return Exercise(row: row)!
        }

        /// 在一个离屏窗口里放视图（事件要窗口坐标）。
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
        func allSubviews(_ v: NSView) -> [NSView] { v.subviews + v.subviews.flatMap(allSubviews) }

        /// 出样张：先铺一层窗口底色（按视图的外观），不然深色下的白字落在透明底上看不见。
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

        /// 看得见的直接子视图从上到下不重叠（同一行的按钮允许并排）。
        @MainActor
        func noOverlap(_ v: NSView, _ what: String) {
            let vis = v.subviews.filter { !$0.isHidden && $0.frame.height > 0 }
            var bad: [String] = []
            for (i, a) in vis.enumerated() {
                for b in vis[(i + 1)...] where a.frame.insetBy(dx: 1, dy: 1).intersects(b.frame.insetBy(dx: 1, dy: 1)) {
                    bad.append("\(type(of: a))\(a.frame) × \(type(of: b))\(b.frame)")
                }
            }
            check(bad.isEmpty, "\(what)：子视图不重叠" + (bad.isEmpty ? "" : "（\(bad.prefix(3).joined(separator: "; "))）"))
        }

        // MARK: 1. 老手写出图

        @MainActor
        func testRender() {
            print("1. 老手写出图")
            var ink = ExerciseInk()
            check(ExerciseInkRender.png(ink, pixelWidth: 600) == nil, "没笔画 → nil")
            ink.strokes = [ExerciseInk.Stroke(width: 2.6, points: [[100, 100, 0.5], [300, 140, 0.5], [500, 120, 0.5]])]
            guard let png = ExerciseInkRender.png(ink, pixelWidth: 1200), let rep = NSBitmapImageRep(data: png) else {
                check(false, "出得了图"); return
            }
            check(rep.pixelsWide == 1200 && rep.pixelsHigh == 560, "尺寸按比例：\(rep.pixelsWide)×\(rep.pixelsHigh)")
            let corner = rep.colorAt(x: 5, y: 5)?.usingColorSpace(.sRGB)
            check((corner?.brightnessComponent ?? 0) > 0.98, "白底")
            let ink1 = rep.colorAt(x: 200, y: 200)?.usingColorSpace(.sRGB)   // 第一个点 (100,100) × 2
            check((ink1?.brightnessComponent ?? 1) < 0.4, "笔画处有墨（亮度 \(ink1?.brightnessComponent ?? -1)）")
            try? png.write(to: outDir.appendingPathComponent("look-ink.png"))
        }

        // MARK: 2. 填空

        @MainActor
        func testFill() throws {
            print("2. 填空")
            let e = try exercise(.fill, answer: ["2", "\\frac{1}{2}"], blanks: 2, accept: [[], ["0.5"]])
            let v = ExerciseFreeAnswerView()
            v.frame = NSRect(x: 0, y: 0, width: 560, height: 10)
            let win = host(v, width: 600, height: 700)
            _ = win
            var edits = 0, submits = 0
            v.onEdit = { edits += 1 }
            v.onSubmit = { submits += 1 }
            v.begin(e, draft: ExerciseResponse(blanks: ["2", ""]))
            v.frame.size.height = v.height(forWidth: 560)
            v.layoutSubtreeIfNeeded()
            let fields = v.subviews.compactMap { $0 as? NSTextField }.filter { $0.isEditable }
            check(fields.count == 2, "两空 → 两个输入框")
            check(fields.map(\.stringValue) == ["2", ""], "草稿回填")
            check(fields.allSatisfy { $0.frame.width > 300 }, "输入框够宽")
            fields[1].stringValue = " 0.5 "
            v.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: fields[1]))
            check(edits == 1, "输入变了 → onEdit")
            check(v.response.blanks == ["2", "0.5"] && v.response.ink == nil, "response = 每空去首尾空白，不带笔迹")
            let tv = NSTextView()
            _ = v.control(fields[0], textView: tv, doCommandBy: #selector(NSResponder.insertNewline(_:)))
            check(submits == 0, "第一空回车不提交（跳下一空）")
            _ = v.control(fields[1], textView: tv, doCommandBy: #selector(NSResponder.insertNewline(_:)))
            check(submits == 1, "最后一空回车 = 提交")
            check(!v.isLocked, "没交 = 不锁")
            noOverlap(v, "填空作答中")
            snapshot(v, "look-fill-light.png")

            // 交卷：第一空对、第二空写成另一种认可写法（也对）→ 两个绿勾
            v.showAnswered(e, answer: ExerciseDeck.Answer(response: ExerciseResponse(blanks: ["2", "0.5"]), correct: true))
            v.frame.size.height = v.height(forWidth: 560)
            v.layoutSubtreeIfNeeded()
            let locked = v.subviews.compactMap { $0 as? NSTextField }.filter { $0.isBezeled }
            check(v.isLocked && locked.allSatisfy { !$0.isEditable }, "交卷后输入框锁住")
            let marks = v.subviews.compactMap { $0 as? NSImageView }.filter { $0.image != nil && !$0.isHidden }
            check(marks.count == 2 && marks.allSatisfy { $0.contentTintColor == .systemGreen }, "两空都对得上 → 两个绿勾")
            // 判错：对不上的标红叉
            v.showAnswered(e, answer: ExerciseDeck.Answer(response: ExerciseResponse(blanks: ["2", "1/3"]), correct: false))
            let marks2 = v.subviews.compactMap { $0 as? NSImageView }.filter { $0.image != nil }
            check(marks2.map { $0.contentTintColor == .systemGreen } == [true, false], "判错：对上的绿勾、对不上的红叉")
            // 还没判（对不上、等自己判）：对不上的不标
            v.showAnswered(e, answer: ExerciseDeck.Answer(response: ExerciseResponse(blanks: ["2", "1/3"]), correct: nil))
            check(v.subviews.compactMap { $0 as? NSImageView }.filter { $0.image != nil }.count == 1, "还没判：只标对上的那空")
            let ref = ExerciseFreeAnswerView.referenceMarkdown(e) ?? ""
            check(ref.contains("\\frac{1}{2}") && ref.contains("0.5") && ref.components(separatedBy: "\n").count == 2,
                  "参考答案一空一行、带另外认可的写法：\(ref.debugDescription)")
            check(ExerciseFreeAnswerView.referenceMarkdown(try exercise(.fill, blanks: 2)) == nil, "没答案 → 不显示参考答案")
            pump()
            v.frame.size.height = v.height(forWidth: 560)
            noOverlap(v, "填空交卷后")
            v.appearance = NSAppearance(named: .darkAqua)
            snapshot(v, "look-fill-answered-dark.png")
        }

        // MARK: 3. 主观题

        @MainActor
        func testSubjective() throws {
            print("3. 主观题")
            let e = try exercise(.subjective, answer: ["反证法：设 $\\sqrt2=\\frac{p}{q}$，$p,q$ 互质……"])
            let v = ExerciseFreeAnswerView()
            v.frame = NSRect(x: 0, y: 0, width: 560, height: 10)
            let win = host(v, width: 600, height: 900)
            _ = win
            v.begin(e, draft: nil)
            v.frame.size.height = v.height(forWidth: 560)
            v.layoutSubtreeIfNeeded()
            check(allSubviews(v).compactMap({ $0 as? NSTextView }).isEmpty, "不再是纯文字框")
            check(v.editor.engine.isEditable && v.editor.enclosingScrollView?.isHidden == false,
                  "Markdown 引擎编辑区（所见即所得）看得见、可以写")
            var edits = 0
            v.onEdit = { edits += 1 }
            v.editor.replace(NSRange(location: 0, length: 0), with: "设 $\\sqrt2$ 是有理数")
            check(edits == 1, "打字报 onEdit（练习页据它存草稿）：\(edits) 次")
            check(v.response.text == "设 $\\sqrt2$ 是有理数" && v.response.ink == nil, "response.text")
            // 按键：⌘Return 提交、Esc 交还焦点；输入法组字时都不拦
            var submits = 0, ends = 0
            v.onSubmit = { submits += 1 }
            v.onEndEditing = { ends += 1 }
            func key(_ code: UInt16, _ mods: NSEvent.ModifierFlags) -> NSEvent {
                NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: 0,
                                 context: nil, characters: code == 53 ? "\u{1b}" : "\r", charactersIgnoringModifiers: code == 53 ? "\u{1b}" : "\r",
                                 isARepeat: false, keyCode: code)!
            }
            check(v.intercept(key(36, .command)) && submits == 1, "⌘Return = 提交")
            check(!v.intercept(key(36, [])) && submits == 1, "Return 不拦（编辑区里换行）")
            check(v.intercept(key(53, [])) && ends == 1, "Esc = 把焦点还给练习页")
            v.editor.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            check(!v.intercept(key(53, [])) && !v.intercept(key(36, .command)) && ends == 1 && submits == 1, "组字时 Esc / ⌘Return 归输入法")
            v.editor.unmarkText()
            // 草稿回填：换到别的题再回来（`begin` 带草稿），编辑区里就是草稿；同一段字再 begin 不重设
            let draft = ExerciseResponse(text: "**草稿**：$a^2+b^2=c^2$")
            v.begin(e, draft: draft)
            check(v.editor.text == draft.text, "草稿填回编辑区")
            edits = 0
            v.begin(e, draft: draft)
            check(edits == 0, "换上草稿不算编辑（不回写草稿）")
            v.begin(e, draft: nil)
            check(v.editor.text.isEmpty, "没草稿的题：空编辑区")
            v.editor.replace(NSRange(location: 0, length: 0), with: "设 $\\sqrt2$ 是有理数")
            check(!v.subviews.compactMap { $0 as? NSButton }.contains { ["Handwriting", "手写"].contains($0.title) }, "没有「手写」开关（演算在这道题的草稿纸上）")
            noOverlap(v, "主观题作答中")
            snapshot(v, "look-subjective-light.png")

            // 交卷后
            v.showAnswered(e, answer: ExerciseDeck.Answer(response: ExerciseResponse(text: "设 $\\sqrt2$ 是有理数"), correct: nil))
            pump()
            v.frame.size.height = v.height(forWidth: 560)
            v.layoutSubtreeIfNeeded()
            let scroll = v.subviews.compactMap { $0 as? NSScrollView }.first
            check(scroll?.isHidden == true, "交卷后多行输入框收起")
            let titles = v.subviews.compactMap { $0 as? NSTextField }.filter { !$0.isHidden }.map(\.stringValue)
            check(titles.contains(L("Your Answer")) && titles.contains(L("Reference Answer")), "显示「你的作答」与「参考答案」：\(titles)")
            noOverlap(v, "主观题交卷后")
            v.appearance = NSAppearance(named: .darkAqua)
            snapshot(v, "look-subjective-answered-dark.png")

            // 以前只写在小画板上（没打字）的作答：交卷后不显示「你的作答」那一块
            var old = ExerciseResponse()
            old.ink = ExerciseInk(strokes: [ExerciseInk.Stroke(width: 2.6, points: [[10, 10, 0.5], [40, 20, 0.5]])])
            v.showAnswered(e, answer: ExerciseDeck.Answer(response: old, correct: true))
            let titles2 = v.subviews.compactMap { $0 as? NSTextField }.filter { !$0.isHidden }.map(\.stringValue)
            check(!titles2.contains(L("Your Answer")), "只有老手写：不出空的「你的作答」")
            // 没有参考答案
            let bare = try exercise(.subjective)
            v.showAnswered(bare, answer: ExerciseDeck.Answer(response: ExerciseResponse(text: "x"), correct: nil))
            let titles3 = v.subviews.compactMap { $0 as? NSTextField }.filter { !$0.isHidden }.map(\.stringValue)
            check(!titles3.contains(L("Reference Answer")), "没有参考答案：不出那一块")
        }

        /// 4. 选择题：作答区什么都不显示（演算在这道题的草稿纸上，`EXERCISE-PLAN.md §29`）。
        @MainActor
        func testChoice() throws {
            print("4. 选择题")
            let e = try exercise(.single, answer: ["B"])
            let v = ExerciseFreeAnswerView()
            v.frame = NSRect(x: 0, y: 0, width: 560, height: 10)
            let win = host(v, width: 600, height: 900)
            _ = win
            v.begin(e, draft: nil)
            check(v.height(forWidth: 560) < 1, "等着作答：不占地方（高 \(v.height(forWidth: 560))）")
            check(v.subviews.filter { !$0.isHidden }.isEmpty, "没有看得见的子视图")
            let r = v.response
            check(r.ink == nil && r.keys.isEmpty && r.text.isEmpty && r.blanks.isEmpty, "response 是空的")
            v.showAnswered(e, answer: ExerciseDeck.Answer(response: ExerciseResponse(keys: ["B"]), correct: true))
            check(v.height(forWidth: 560) < 1, "交卷后也不占地方")
        }

        try MainActor.assumeIsolated {

            try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
            testRender()
            try testFill()
            try testSubjective()
            try testChoice()
        }
        print("\n\(checks - failures) 通过，\(failures) 失败（样张在 \(outDir.path)）")
    }
}
