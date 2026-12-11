import AppKit
import XCTest
import MarkdownEngineNative
@testable import UniCore
@testable import UniReader

/// 离屏验证练习页 `ExercisePracticeView` 的作答区（`ExerciseFreeAnswerView`）跟着题型显隐（`EXERCISE-PLAN.md §29`）：
/// 填空 / 主观题有作答区；选择题没有输入控件，作答区整个藏起来，不占排版（清理方案第 56 项：
/// 2026-11-14 拿掉手写后，选择题还挂着空的作答区、白占一截间距）。
final class ExercisePracticeTests: XCTestCase {
    @MainActor func testAnswerAreaFollowsKind() throws {
        let spaces = TestWorkspaces()
        defer { spaces.cleanUp() }
        let ws = try spaces.make()
        let choice = ExercisePayload(stem: "选哪个", options: [.init(key: "A", text: "甲"), .init(key: "B", text: "乙")], answer: ["A"])
        let fill = ExercisePayload(stem: "填 ___", options: [], answer: ["1"], blanks: 1)
        _ = try ws.importExercises(documentId: nil, [
            ExerciseDraft(seq: 0, kind: .single, number: "1", section: "", payload: choice),
            ExerciseDraft(seq: 1, kind: .fill, number: "2", section: "", payload: fill),
        ], source: "test")
        let deck = ExerciseDeck.shared(scope: .all, workspace: ws)
        defer { ExerciseDeck.forget(workspace: ws) }
        XCTAssertEqual(deck.items.map(\.kind), [.single, .fill])

        let v = ExercisePracticeView(deck: deck, workspace: ws)
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 600), styleMask: [.borderless],
                           backing: .buffered, defer: false)
        win.contentView = v
        defer { win.contentView = nil }

        func answerArea() -> ExerciseFreeAnswerView? {
            func find(_ n: NSView) -> ExerciseFreeAnswerView? {
                (n as? ExerciseFreeAnswerView) ?? n.subviews.lazy.compactMap(find).first
            }
            return find(v)
        }
        // 换题走用户点「上一题 / 下一题」的同一条路（`go` → 题组发 `changes` → 练习页订着、`show`）
        v.show()
        XCTAssertEqual(deck.index, 0)
        XCTAssertEqual(answerArea()?.isHidden, true, "选择题：作答区藏起来")
        v.next()
        XCTAssertEqual(deck.index, 1)
        XCTAssertEqual(answerArea()?.isHidden, false, "填空题：作答区显示")
        v.prev()
        XCTAssertEqual(answerArea()?.isHidden, true, "从填空题翻回选择题：作答区又藏起来")
    }

    /// 正文按栏宽当场量高、一遍排定（清理方案 T13 / WF 二·D.6）：排一遍之后再排，题干、选项、解析一块都不挪；
    /// 原来先按旧宽量、等引擎回调再整列重排，第一遍的位置是错的。
    @MainActor func testOneLayoutPassSettles() throws {
        let spaces = TestWorkspaces()
        defer { spaces.cleanUp() }
        let ws = try spaces.make()
        let long = String(repeating: "这是一道很长的题干，要折好几行才放得下。", count: 12)
        let p = ExercisePayload(stem: long, options: [.init(key: "A", text: String(repeating: "选项甲很长 ", count: 30)),
                                                      .init(key: "B", text: "乙")],
                                answer: ["A"], answerSource: "book", explanation: String(repeating: "解析 ", count: 80))
        _ = try ws.importExercises(documentId: nil, [ExerciseDraft(seq: 0, kind: .single, number: "1", section: "", payload: p)],
                                   source: "test")
        let deck = ExerciseDeck.shared(scope: .all, workspace: ws)
        defer { ExerciseDeck.forget(workspace: ws) }
        let v = ExercisePracticeView(deck: deck, workspace: ws)
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 700), styleMask: [.borderless],
                           backing: .buffered, defer: false)
        win.contentView = v
        defer { win.contentView = nil }
        v.show()
        _ = try deck.submit(["B"], elapsedMs: 10)   // 答错：结果、解析都露出来
        v.layoutSubtreeIfNeeded()
        func frames() -> [NSRect] { v.stemView.superview?.subviews.filter { !$0.isHidden }.map(\.frame) ?? [] }
        let first = frames()
        XCTAssertGreaterThan(v.stemView.frame.height, 40, "长题干折成了几行")
        v.needsLayout = true
        v.layoutSubtreeIfNeeded()
        XCTAssertEqual(frames(), first, "第二遍排版什么都没挪")
        let narrowStem = v.stemView.frame.height
        // 换个宽度：一遍就按新宽排好
        win.setContentSize(NSSize(width: 900, height: 700))
        v.layoutSubtreeIfNeeded()
        let wide = frames()
        v.needsLayout = true
        v.layoutSubtreeIfNeeded()
        XCTAssertEqual(frames(), wide, "改了宽度后第二遍也不挪")
        XCTAssertLessThan(v.stemView.frame.height, narrowStem, "栏宽了，题干折的行少了")
    }

    /// 「答对自动下一题」（`EXERCISE-PLAN.md §17.1` 清单 74、76，原写「待用户实测」）：答对约 0.8 秒后翻到下一题；答错停住；
    /// 0.8 秒内手动翻过就不再被翻走；最后一题不翻；关掉开关不翻。点选项走用户点的同一个回调（`ExerciseOptionRow.onToggle`）。
    /// 答对自动翻题的另外三种（`EXERCISE-PLAN.md` 清单 75，原写「待用户实测」）：多选点「提交」答对、填空全对、主观题点「我答对了」
    /// 都在约 0.8 秒后翻到下一题；最后一题答对不翻。填空 / 主观题的作答经草稿带进作答区（同翻走再回来那条路）。
    @MainActor func testAutoNextForMultipleFillAndSubjective() throws {
        let spaces = TestWorkspaces()
        defer { spaces.cleanUp() }
        let ws = try spaces.make()
        let multi = ExercisePayload(stem: "选 AB", options: [.init(key: "A", text: "甲"), .init(key: "B", text: "乙"), .init(key: "C", text: "丙")],
                                    answer: ["A", "B"], answerSource: "book")
        let fill = ExercisePayload(stem: "1 + 1 = ＿", options: [], answer: ["2"], answerSource: "book", blanks: 1)
        let subj = ExercisePayload(stem: "说说看", options: [], answer: ["参考答案"], answerSource: "book")
        _ = try ws.importExercises(documentId: nil, [
            ExerciseDraft(seq: 0, kind: .multiple, number: "1", section: "", payload: multi),
            ExerciseDraft(seq: 1, kind: .fill, number: "2", section: "", payload: fill),
            ExerciseDraft(seq: 2, kind: .subjective, number: "3", section: "", payload: subj),
            ExerciseDraft(seq: 3, kind: .fill, number: "4", section: "", payload: fill),
        ], source: "test")
        let deck = ExerciseDeck.shared(scope: .all, workspace: ws)
        defer { ExerciseDeck.forget(workspace: ws) }
        let before = ExercisePracticeView.autoNext
        defer { ExercisePracticeView.autoNext = before }
        ExercisePracticeView.autoNext = true
        // 填空 / 主观题的作答先放进草稿：翻到那一题时作答区带上它（同翻走再回来那条路）
        let responses = [1: ExerciseResponse(blanks: ["2"]), 2: ExerciseResponse(text: "我的回答"), 3: ExerciseResponse(blanks: ["2"])]
        for (i, r) in responses { deck.drafts[deck.items[i].id] = r }
        let v = ExercisePracticeView(deck: deck, workspace: ws)
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView = v
        defer { win.contentView = nil }
        v.show()
        func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        func pick(_ key: String) {
            func rows(_ n: NSView) -> [ExerciseOptionRow] { ((n as? ExerciseOptionRow).map { [$0] } ?? []) + n.subviews.flatMap(rows) }
            rows(v).first { $0.key == key && !$0.isHidden }?.onToggle()
        }

        pick("A"); pick("B")
        XCTAssertEqual(deck.index, 0, "多选：点选项不判")
        v.submitButton.performClick(nil)
        wait(1.1)
        XCTAssertEqual(deck.index, 1, "多选点「提交」答对：翻到下一题")

        v.submitButton.performClick(nil)
        wait(1.1)
        XCTAssertEqual(deck.index, 2, "填空全对：翻到下一题")

        v.answerCard.submitButton.performClick(nil)   // 主观题的「提交」在浮动作答框里（§36）
        wait(0.2)
        XCTAssertEqual(deck.index, 2, "主观题交了：等自己判，不翻")
        XCTAssertFalse(v.rightButton.isHidden, "主观题交了：出现「我答对了」")
        v.rightButton.performClick(nil)
        wait(1.1)
        XCTAssertEqual(deck.index, 3, "主观题点「我答对了」：翻到下一题")

        v.submitButton.performClick(nil)
        wait(1.1)
        XCTAssertEqual(deck.index, 3, "最后一题答对：不翻")
    }

    /// 练习页的键盘（`EXERCISE-PLAN.md` §9.2 第 3 条，原写「待用户实测」）：单选按字母键当场判；多选按字母只选不判、Return 提交；
    /// 判完 Return 下一题；← → 上一题 / 下一题。按键用合成事件直接交给练习页。
    @MainActor func testKeyboardPicksSubmitsAndMoves() throws {
        let spaces = TestWorkspaces()
        defer { spaces.cleanUp() }
        let ws = try spaces.make()
        let single = ExercisePayload(stem: "选 B", options: [.init(key: "A", text: "甲"), .init(key: "B", text: "乙")], answer: ["B"], answerSource: "book")
        let multi = ExercisePayload(stem: "选 AC", options: [.init(key: "A", text: "甲"), .init(key: "B", text: "乙"), .init(key: "C", text: "丙")],
                                    answer: ["A", "C"], answerSource: "book")
        _ = try ws.importExercises(documentId: nil, [
            ExerciseDraft(seq: 0, kind: .single, number: "1", section: "", payload: single),
            ExerciseDraft(seq: 1, kind: .multiple, number: "2", section: "", payload: multi),
            ExerciseDraft(seq: 2, kind: .single, number: "3", section: "", payload: single),
        ], source: "test")
        let deck = ExerciseDeck.shared(scope: .all, workspace: ws)
        defer { ExerciseDeck.forget(workspace: ws) }
        let before = ExercisePracticeView.autoNext
        defer { ExercisePracticeView.autoNext = before }
        ExercisePracticeView.autoNext = false
        let v = ExercisePracticeView(deck: deck, workspace: ws)
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView = v
        defer { win.contentView = nil }
        v.show()
        func key(_ code: UInt16, _ ch: String) {
            v.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: win.windowNumber,
                                             context: nil, characters: ch, charactersIgnoringModifiers: ch, isARepeat: false, keyCode: code)!)
        }

        key(11, "b")
        XCTAssertEqual(deck.answer(for: deck.items[0])?.correct, true, "单选按 B：当场判、判对")
        key(36, "\r")
        XCTAssertEqual(deck.index, 1, "判完按 Return：下一题")
        key(0, "a"); key(8, "c")
        XCTAssertNil(deck.answer(for: deck.items[1]), "多选按字母：只选不判")
        key(36, "\r")
        XCTAssertEqual(deck.answer(for: deck.items[1])?.correct, true, "多选按 Return：提交、判对")
        key(124, "\u{F703}")
        XCTAssertEqual(deck.index, 2, "→ 下一题")
        key(123, "\u{F702}"); key(123, "\u{F702}")
        XCTAssertEqual(deck.index, 0, "← ← 回到第一题")
    }

    /// 题目笔记只在判过的题上显示（`EXERCISE-PLAN.md` 清单 39，原写「待用户实测」）：没作答的看不到；作答判完出现；点「再做一次」又看不到。
    @MainActor func testNoteShowsOnlyOnJudgedQuestions() throws {
        let spaces = TestWorkspaces()
        defer { spaces.cleanUp() }
        let ws = try spaces.make()
        let p = ExercisePayload(stem: "选 A", options: [.init(key: "A", text: "甲"), .init(key: "B", text: "乙")], answer: ["A"], answerSource: "book")
        _ = try ws.importExercises(documentId: nil, (0..<2).map { ExerciseDraft(seq: $0, kind: .single, number: "\($0 + 1)", section: "", payload: p) },
                                   source: "test")
        let deck = ExerciseDeck.shared(scope: .all, workspace: ws)
        defer { ExerciseDeck.forget(workspace: ws) }
        let before = ExercisePracticeView.autoNext
        defer { ExercisePracticeView.autoNext = before }
        ExercisePracticeView.autoNext = false
        let v = ExercisePracticeView(deck: deck, workspace: ws)
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView = v
        defer { win.contentView = nil }
        v.show()
        func pick(_ key: String) {
            func rows(_ n: NSView) -> [ExerciseOptionRow] { ((n as? ExerciseOptionRow).map { [$0] } ?? []) + n.subviews.flatMap(rows) }
            rows(v).first { $0.key == key && !$0.isHidden }?.onToggle()
        }

        XCTAssertTrue(v.noteView.isHidden, "没作答：看不到笔记")
        pick("A")
        XCTAssertFalse(v.noteView.isHidden, "判完：笔记出现")
        v.next()
        XCTAssertTrue(v.noteView.isHidden, "翻到没作答的那道：看不到笔记")
        v.go(0)
        XCTAssertFalse(v.noteView.isHidden, "翻回判过的那道：笔记还在")
        v.retryButton.performClick(nil)
        XCTAssertTrue(v.noteView.isHidden, "点「再做一次」：看不到笔记")
    }

    /// 习题列表页的右键菜单（`EXERCISE-PLAN.md` §9.2 第 5 条，原写「待用户实测」）：选一行时有「从这里练」「收藏」「删除」等项，
    /// 「从这里练」交出那一行（双击走同一个回调）；「收藏」当场收藏；选两行时删除项写「删除 2 道题」、作用在两行上。
    @MainActor func testListContextMenu() throws {
        let spaces = TestWorkspaces()
        defer { spaces.cleanUp() }
        let ws = try spaces.make()
        let p = ExercisePayload(stem: "选 A", options: [.init(key: "A", text: "甲"), .init(key: "B", text: "乙")], answer: ["A"], answerSource: "book")
        _ = try ws.importExercises(documentId: nil, (0..<3).map { ExerciseDraft(seq: $0, kind: .single, number: "\($0 + 1)", section: "", payload: p) },
                                   source: "test")
        let deck = ExerciseDeck.shared(scope: .all, workspace: ws)
        defer { ExerciseDeck.forget(workspace: ws) }
        let list = ExerciseListView(deck: deck, workspace: ws)
        var practiced: Int?
        list.onPractice = { practiced = $0 }
        func item(_ m: NSMenu, _ title: String) -> NSMenuItem? { m.items.first { $0.title == title } }
        func fire(_ it: NSMenuItem?) { if let it, let a = it.action { NSApp.sendAction(a, to: it.target, from: it) } }

        var m = list.selfTestMenu(selecting: [1])
        let titles = m.items.filter { !$0.isSeparatorItem }.map(\.title)
        for want in [L("Practice from Here"), L("Star"), L("Edit Tags…"), L("Delete Exercise…")] {
            XCTAssertTrue(titles.contains(want), "选一行：菜单里有「\(want)」（\(titles)）")
        }
        fire(item(m, L("Practice from Here")))
        XCTAssertEqual(practiced, 1, "「从这里练」：交出那一行")
        fire(item(m, L("Star")))
        XCTAssertEqual(ws.exercise(id: deck.items[1].id)?.starred, true, "「收藏」：当场收藏")
        for _ in 0..<50 where deck.items.indices.contains(1) && !deck.items[1].starred { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }   // 题组下一拍才刷新
        m = list.selfTestMenu(selecting: [1])
        XCTAssertNotNil(item(m, L("Unstar")), "收藏过的：菜单项变成「取消收藏」")
        m = list.selfTestMenu(selecting: [0, 2])
        XCTAssertNotNil(item(m, String(format: L("Delete %d Exercises…"), 2)), "选两行：删除项写「删除 2 道题」")
        XCTAssertNil(item(m, L("Practice from Here")), "选两行：没有「从这里练」")
    }

    /// 阅读理解的排法（`EXERCISE-PLAN.md` §32.6 第 1、2 条，原写「待用户实测」）：宽时文章在左、题目在右，拖窄变上下排；
    /// 同一篇换题文章滚动位置不动，换到另一篇滚回顶。
    @MainActor func testPassageLayoutAndScroll() throws {
        let spaces = TestWorkspaces()
        defer { spaces.cleanUp() }
        let ws = try spaces.make()
        func passage(_ id: String) throws -> ExercisePassage {
            let body = String(repeating: "这是文章里的一段话，要写得很长很长才能滚动。", count: 80)
            return try JSONDecoder().decode(ExercisePassage.self, from: Data(#"{"id":"\#(id)","type":"reading","text":"\#(body)"}"#.utf8))
        }
        func q(_ n: Int, _ p: ExercisePassage) -> ExerciseDraft {
            var pl = ExercisePayload(stem: "第 \(n) 题", options: [.init(key: "A", text: "甲"), .init(key: "B", text: "乙")], answer: ["A"], answerSource: "book")
            pl.passage = p
            return ExerciseDraft(seq: n, kind: .single, number: "\(n)", section: "", payload: pl)
        }
        let p1 = try passage("t1"), p2 = try passage("t2")
        _ = try ws.importExercises(documentId: nil, [q(1, p1), q(2, p1), q(3, p2)], source: "test")
        let deck = ExerciseDeck.shared(scope: .all, workspace: ws)
        defer { ExerciseDeck.forget(workspace: ws) }
        let v = ExercisePracticeView(deck: deck, workspace: ws)
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView = v
        defer { win.contentView = nil }
        v.show()
        v.layoutSubtreeIfNeeded()
        XCTAssertFalse(v.passageScroll.isHidden, "带文章的题：显示文章")
        XCTAssertEqual(v.passageScroll.frame.minX, 0, accuracy: 0.5)
        XCTAssertLessThanOrEqual(v.passageScroll.frame.maxX, v.bounds.width / 2 + 1, "宽：文章在左半边")
        XCTAssertEqual(v.passageScroll.frame.height, v.bounds.height, accuracy: 1, "宽：文章占满高度")

        win.setContentSize(NSSize(width: 700, height: 700))
        v.layoutSubtreeIfNeeded()
        XCTAssertEqual(v.passageScroll.frame.width, v.bounds.width, accuracy: 1, "拖窄：文章占满宽度（在上面）")
        XCTAssertLessThan(v.passageScroll.frame.height, v.bounds.height * 0.5, "拖窄：文章只占上面一截")

        func scrollY() -> CGFloat { v.passageScroll.contentView.bounds.origin.y }
        v.passageScroll.contentView.scroll(to: NSPoint(x: 0, y: 200))
        v.passageScroll.reflectScrolledClipView(v.passageScroll.contentView)
        XCTAssertEqual(scrollY(), 200, accuracy: 1, "前提：文章滚下去了")
        v.next()
        v.layoutSubtreeIfNeeded()
        XCTAssertEqual(scrollY(), 200, accuracy: 1, "同一篇换题：文章不动")
        v.next()
        v.layoutSubtreeIfNeeded()
        XCTAssertEqual(scrollY(), 0, accuracy: 1, "换到另一篇：滚回顶")
    }

    /// 完形填空（`EXERCISE-PLAN.md` §32.6 第 3 条，原写「待用户实测」）：当前那一空在文章里标着底色；做完一空，文章里那个空号后面出现选的词；
    /// 点文章里的空号跳到那一题。
    @MainActor func testClozeBlankHighlightFilledWordAndJump() throws {
        let spaces = TestWorkspaces()
        defer { spaces.cleanUp() }
        let ws = try spaces.make()
        let p = try JSONDecoder().decode(ExercisePassage.self,
                                         from: Data(#"{"id":"c1","type":"cloze","text":"Tom {{1}} to school and {{2}} a book."}"#.utf8))
        func q(_ n: Int, _ blank: String, _ words: [String], answer: String) -> ExerciseDraft {
            var pl = ExercisePayload(stem: "", options: zip(["A", "B"], words).map { ExerciseOption(key: $0, text: $1) }, answer: [answer], answerSource: "book")
            pl.passage = p
            pl.blank = blank
            return ExerciseDraft(seq: n, kind: .single, number: blank, section: "", payload: pl)
        }
        _ = try ws.importExercises(documentId: nil, [q(0, "1", ["went", "goes"], answer: "A"), q(1, "2", ["read", "reads"], answer: "A")], source: "test")
        let deck = ExerciseDeck.shared(scope: .all, workspace: ws)
        defer { ExerciseDeck.forget(workspace: ws) }
        let before = ExercisePracticeView.autoNext
        defer { ExercisePracticeView.autoNext = before }
        ExercisePracticeView.autoNext = false
        let v = ExercisePracticeView(deck: deck, workspace: ws)
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView = v
        defer { win.contentView = nil }
        v.show()
        func pick(_ key: String) {
            func rows(_ n: NSView) -> [ExerciseOptionRow] { ((n as? ExerciseOptionRow).map { [$0] } ?? []) + n.subviews.flatMap(rows) }
            rows(v).first { $0.key == key && !$0.isHidden }?.onToggle()
        }

        func settle() { for _ in 0..<30 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } }   // 只读视图换文字在下一拍
        settle()
        XCTAssertTrue(v.passageView.highlights.contains { $0.text == ExercisePassage.blankLabel("1") }, "当前那一空（1）标着底色")
        XCTAssertTrue(v.passageView.plainText.contains(ExercisePassage.blankLabel("1")) && !v.passageView.plainText.contains("went"),
                      "还没做：有空号、后面没有词（\(v.passageView.plainText)）")
        pick("A")
        settle()
        XCTAssertTrue(v.passageView.plainText.contains(ExercisePassage.blankLabel("1") + " went"), "做完第 1 空：文章里空号后面出现选的词（\(v.passageView.plainText)）")
        XCTAssertEqual(v.passageView.openLink?(URL(string: ExercisePassage.blankScheme + ":2")!), true, "点空号 2：认得出")
        XCTAssertEqual(deck.index, 1, "点空号 2：跳到第 2 题")
        XCTAssertTrue(v.passageView.highlights.contains { $0.text == ExercisePassage.blankLabel("2") }, "当前那一空换成 2")
    }

    /// 题目上的高亮（`EXERCISE-PLAN.md` §32.6 第 4、5 条，原写「待用户实测」）：没判的题右键没有「高亮」；判完选中一段右键「高亮」→ 存下、显示；
    /// 点在高亮上能「去掉高亮」；「再做一次」时高亮看不见，答完又回来。
    @MainActor func testHighlightsOnlyAfterJudging() throws {
        let spaces = TestWorkspaces()
        defer { spaces.cleanUp() }
        let ws = try spaces.make()
        let p = ExercisePayload(stem: "苹果是一种红色的水果。", options: [.init(key: "A", text: "对"), .init(key: "B", text: "错")], answer: ["A"], answerSource: "book")
        _ = try ws.importExercises(documentId: nil, [ExerciseDraft(seq: 0, kind: .single, number: "1", section: "", payload: p)], source: "test")
        let deck = ExerciseDeck.shared(scope: .all, workspace: ws)
        defer { ExerciseDeck.forget(workspace: ws) }
        let before = ExercisePracticeView.autoNext
        defer { ExercisePracticeView.autoNext = before }
        ExercisePracticeView.autoNext = false
        let v = ExercisePracticeView(deck: deck, workspace: ws)
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView = v
        defer { win.contentView = nil }
        v.show()
        func settle() { for _ in 0..<30 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } }
        func pick(_ key: String) {
            func rows(_ n: NSView) -> [ExerciseOptionRow] { ((n as? ExerciseOptionRow).map { [$0] } ?? []) + n.subviews.flatMap(rows) }
            rows(v).first { $0.key == key && !$0.isHidden }?.onToggle()
        }
        settle()
        let red = (v.stemView.plainText as NSString).range(of: "红色")
        XCTAssertNotEqual(red.location, NSNotFound, "前提：题干里有「红色」（\(v.stemView.plainText)）")
        XCTAssertFalse(v.selfTestStemMenu(selecting: red).contains { $0.title == L("Highlight") }, "没判的题：右键没有「高亮」")

        pick("A")
        settle()
        let hl = v.selfTestStemMenu(selecting: red).first { $0.title == L("Highlight") }
        XCTAssertNotNil(hl, "判完：右键有「高亮」")
        if let hl, let a = hl.action { NSApp.sendAction(a, to: hl.target, from: hl) }
        settle()
        XCTAssertEqual(ws.exercise(id: deck.items[0].id)?.marks.map(\.text), ["红色"], "点「高亮」：存下这一段")
        XCTAssertTrue(v.stemView.highlights.contains { $0.text == "红色" }, "高亮显示出来")
        XCTAssertTrue(v.selfTestStemMenu(selecting: red).contains { $0.title == L("Remove Highlight") }, "选在高亮上：有「去掉高亮」")

        v.retryButton.performClick(nil)
        settle()
        XCTAssertTrue(v.stemView.highlights.isEmpty, "「再做一次」：高亮看不见")
        pick("A")
        settle()
        XCTAssertTrue(v.stemView.highlights.contains { $0.text == "红色" }, "答完：高亮回来")
    }

    /// 题干 / 选项 / 解析里的公式（`ACP-AGENT-PLAN.md §19` 第 156 条，原写「待用户实测」）：行内公式和同一行的字对齐（竖向中线差不多齐），
    /// 块公式在版面里居中。量的是练习页上那几块只读视图里的引擎排出来的矩形。
    @MainActor func testFormulasAlignInlineAndCenterAsBlocks() throws {
        let spaces = TestWorkspaces()
        defer { spaces.cleanUp() }
        let ws = try spaces.make()
        let p = ExercisePayload(stem: "已知函数 $f(x)=x^2+1$ 的图像，求面积：\n\n$$\\int_0^1 f(x)\\,dx$$",
                                options: [.init(key: "A", text: "面积是 $\\frac{4}{3}$ 平方单位"), .init(key: "B", text: "乙")],
                                answer: ["A"], answerSource: "book", explanation: "因为 $\\int_0^1 x^2\\,dx=\\frac{1}{3}$，再加 1。")
        _ = try ws.importExercises(documentId: nil, [ExerciseDraft(seq: 0, kind: .single, number: "1", section: "", payload: p)], source: "test")
        let deck = ExerciseDeck.shared(scope: .all, workspace: ws)
        defer { ExerciseDeck.forget(workspace: ws) }
        let before = ExercisePracticeView.autoNext
        defer { ExercisePracticeView.autoNext = before }
        ExercisePracticeView.autoNext = false
        let v = ExercisePracticeView(deck: deck, workspace: ws)
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 900), styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView = v
        defer { win.contentView = nil }
        v.show()
        func rows(_ n: NSView) -> [ExerciseOptionRow] { ((n as? ExerciseOptionRow).map { [$0] } ?? []) + n.subviews.flatMap(rows) }
        rows(v).first { $0.key == "A" }?.onToggle()   // 判完解析才出来
        for _ in 0..<40 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        v.layoutSubtreeIfNeeded()
        func engine(_ m: StaticMarkdownView) throws -> MDEngine { try XCTUnwrap(m.subviews.first as? MarkdownStaticView).engine }
        func inlineAligned(_ m: StaticMarkdownView, formula: String, word: String, _ what: String) throws {
            let e = try engine(m), src = e.source as NSString
            let fr = try XCTUnwrap(e.rangeRects(src.range(of: formula)).first, "\(what)：排出了公式")
            let wr = try XCTUnwrap(e.rangeRects(src.range(of: word)).first, "\(what)：排出了字")
            XCTAssertEqual(fr.midY, wr.midY, accuracy: max(4, wr.height * 0.35), "\(what)：行内公式与同一行的字对齐（公式 \(fr)，字 \(wr)）")
        }
        try inlineAligned(v.stemView, formula: "$f(x)=x^2+1$", word: "已知函数", "题干")
        if let a = rows(v).first(where: { $0.key == "A" }) {
            try inlineAligned(a.body, formula: "$\\frac{4}{3}$", word: "面积是", "选项")
        } else { XCTFail("选项 A 不在") }
        try inlineAligned(v.explanationView, formula: "$\\int_0^1 x^2\\,dx=\\frac{1}{3}$", word: "因为", "解析")
        let se = try engine(v.stemView), blk = (se.source as NSString).range(of: "$$\\int_0^1 f(x)\\,dx$$")
        // 引擎对块公式只给一条贴左边、高度对的竖条（整块的上下范围）；左右在哪按出图像素找：这条高度里有墨的最左 / 最右列
        let band = try XCTUnwrap(se.rangeRects(blk).first, "题干里的块公式排出来了")
        let canvas = try XCTUnwrap(v.stemView.subviews.first)
        let rep = try XCTUnwrap(canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds))
        canvas.cacheDisplay(in: canvas.bounds, to: rep)
        let k = CGFloat(rep.pixelsWide) / canvas.bounds.width
        var lo = Int.max, hi = Int.min
        for y in Int(band.minY * k)..<min(rep.pixelsHigh, Int(band.maxY * k)) {
            for x in 0..<rep.pixelsWide {
                guard let c = rep.colorAt(x: x, y: y), c.alphaComponent > 0.5 else { continue }
                lo = min(lo, x); hi = max(hi, x)
            }
        }
        XCTAssertLessThan(lo, hi, "块公式那一段画出了东西")
        let mid = CGFloat(lo + hi) / 2 / k, column = canvas.bounds.width
        XCTAssertEqual(mid, column / 2, accuracy: max(6, column * 0.03), "块公式在版面里居中（墨的中线 \(Int(mid))，版面宽 \(Int(column))）")
    }

    @MainActor func testAutoNextWhenRight() throws {
        let spaces = TestWorkspaces()
        defer { spaces.cleanUp() }
        let ws = try spaces.make()
        let p = ExercisePayload(stem: "选 A", options: [.init(key: "A", text: "甲"), .init(key: "B", text: "乙")], answer: ["A"])
        _ = try ws.importExercises(documentId: nil, (0..<4).map { ExerciseDraft(seq: $0, kind: .single, number: "\($0 + 1)", section: "", payload: p) },
                                   source: "test")
        let deck = ExerciseDeck.shared(scope: .all, workspace: ws)
        defer { ExerciseDeck.forget(workspace: ws) }
        let before = ExercisePracticeView.autoNext
        defer { ExercisePracticeView.autoNext = before }
        ExercisePracticeView.autoNext = true

        let v = ExercisePracticeView(deck: deck, workspace: ws)
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView = v
        defer { win.contentView = nil }
        v.show()
        func pick(_ key: String) {
            func rows(_ n: NSView) -> [ExerciseOptionRow] { ((n as? ExerciseOptionRow).map { [$0] } ?? []) + n.subviews.flatMap(rows) }
            rows(v).first { $0.key == key && !$0.isHidden }?.onToggle()
        }
        func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

        pick("A")
        wait(0.3)
        XCTAssertEqual(deck.index, 0, "答对：先停一会儿（看得清绿勾）")
        wait(0.8)
        XCTAssertEqual(deck.index, 1, "答对约 0.8 秒后翻到下一题")

        pick("B")
        wait(1.1)
        XCTAssertEqual(deck.index, 1, "答错：停住看解析")

        v.next()
        pick("A")
        wait(0.2)
        v.next()                                   // 0.8 秒内手动翻到第 4 题
        wait(1.0)
        XCTAssertEqual(deck.index, 3, "0.8 秒内手动翻过：不再被翻走")

        pick("A")
        wait(1.1)
        XCTAssertEqual(deck.index, 3, "最后一题答对：不翻")

        v.go(0)
        deck.retry()
        ExercisePracticeView.autoNext = false
        v.show()
        pick("A")
        wait(1.1)
        XCTAssertEqual(deck.index, 0, "关掉开关：答对也不翻")
    }
}
