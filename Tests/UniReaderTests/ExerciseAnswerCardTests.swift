import AppKit
import XCTest
import MarkdownEngineNative
@testable import UniCore
import UniStore
@testable import UniReader

/// 主观题的浮动作答框 `ExerciseAnswerCard`（`EXERCISE-PLAN.md §36`，用户 2026-12-11：边看题边做、可以收起）。
///
/// 盯的事：
/// 1. 编辑区：打字报 `onEdit`、⌘Return 提交 / Esc 交还焦点（组字时不拦）、草稿换上不算编辑；
/// 2. 收起 / 展开：卡片与圆钮二选一、记在本机（新建的也是收着的）；有没交的字时圆钮带圆点；
/// 3. 位置：卡片右下角贴浮层、整张在浮层里；圆钮在右下角；改过的尺寸 / 位置松手后记下、新建的照用；空白处鼠标透下去；
/// 4. 练习页里：只在主观题没交时露出来；交卷后藏起、作答显示在题目下面；再做一次又露出来；选择 / 填空题、列表模式不露。
/// 另出样张：`look-expanded-light.png`、`look-collapsed-dark.png`（见 `Samples`）。
final class ExerciseAnswerCardTests: XCTestCase {
    private let keys = [ExerciseAnswerCard.K.w, ExerciseAnswerCard.K.h, ExerciseAnswerCard.K.dx, ExerciseAnswerCard.K.dy,
                        ExerciseAnswerCard.K.collapsed]
    private var saved: [Any?] = []

    override func setUp() {
        saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
    }

    override func tearDown() {
        for (k, v) in zip(keys, saved) {
            if let v { UserDefaults.standard.set(v, forKey: k) } else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    @MainActor private func host(_ v: NSView, size: NSSize = NSSize(width: 900, height: 640), dark: Bool = false) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let root = FlippedView(frame: NSRect(origin: .zero, size: size))
        w.contentView = root
        v.frame = root.bounds
        root.addSubview(v)
        v.layoutSubtreeIfNeeded()
        return w
    }

    private func key(_ code: UInt16, _ mods: NSEvent.ModifierFlags) -> NSEvent {
        let ch = code == 53 ? "\u{1b}" : "\r"
        return NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: 0, context: nil,
                                characters: ch, charactersIgnoringModifiers: ch, isARepeat: false, keyCode: code)!
    }

    // MARK: 1. 编辑区

    @MainActor func testEditorTypingKeysAndDraft() {
        let c = ExerciseAnswerCard()
        let win = host(c)
        defer { win.close() }
        var edits = 0, submits = 0, ends = 0
        c.onEdit = { edits += 1 }
        c.onSubmit = { submits += 1 }
        c.onEndEditing = { ends += 1 }
        c.begin(title: "作答 · 第 5 题", draft: "")
        XCTAssertTrue(c.editor.engine.isEditable, "Markdown 引擎编辑区，可以写")
        c.editor.replace(NSRange(location: 0, length: 0), with: "设 $\\sqrt2$ 是有理数")
        XCTAssertEqual(edits, 1, "打字报 onEdit（练习页据它存草稿）")
        XCTAssertEqual(c.text, "设 $\\sqrt2$ 是有理数")
        XCTAssertTrue(c.intercept(key(36, .command)) && submits == 1, "⌘Return = 提交")
        XCTAssertFalse(c.intercept(key(36, [])), "Return 不拦（编辑区里换行）")
        XCTAssertTrue(c.intercept(key(53, [])) && ends == 1, "Esc = 把焦点还给练习页")
        c.editor.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertFalse(c.intercept(key(53, [])) || c.intercept(key(36, .command)), "组字时 Esc / ⌘Return 归输入法")
        c.editor.unmarkText()
        edits = 0
        c.begin(title: "作答 · 第 6 题", draft: "**草稿**")
        XCTAssertEqual(c.text, "**草稿**", "草稿填回编辑区")
        c.begin(title: "作答 · 第 6 题", draft: "**草稿**")
        XCTAssertEqual(edits, 0, "换上草稿不算编辑（不回写草稿）")
        c.submitButton.isEnabled = true
        var clicked = 0
        c.onSubmit = { clicked += 1 }
        c.submitButton.performClick(nil)
        XCTAssertEqual(clicked, 1, "点「提交」= onSubmit")
        XCTAssertEqual(c.submitButton.keyEquivalent, "\r")
        XCTAssertEqual(c.submitButton.keyEquivalentModifierMask, .command, "「提交」的快捷键是 ⌘Return")
    }

    // MARK: 2. 收起 / 展开

    @MainActor func testCollapseExpandRememberedWithDraftDot() {
        let c = ExerciseAnswerCard()
        let win = host(c)
        defer { win.close() }
        c.begin(title: "第 1 题", draft: "")
        XCTAssertFalse(c.collapsed, "默认展开")
        XCTAssertTrue(!c.card.isHidden && c.pill.isHidden, "展开：卡片在、圆钮不在")
        c.setCollapsed(true)
        XCTAssertTrue(c.card.isHidden && !c.pill.isHidden, "收起：只剩圆钮")
        XCTAssertTrue(c.draftDot.isHidden, "没写字：圆钮不带圆点")
        c.editor.replace(NSRange(location: 0, length: 0), with: "写了点")
        XCTAssertFalse(c.draftDot.isHidden, "有没交的字：圆钮带圆点")
        XCTAssertTrue(ExerciseAnswerCard().collapsed, "收没收记在本机：新建的也是收着的")
        c.pillButton.performClick(nil)
        XCTAssertTrue(!c.collapsed && !c.card.isHidden && c.pill.isHidden, "点圆钮展开")
        XCTAssertTrue(win.firstResponder === c.editor, "展开后键盘焦点在编辑区（展开 = 要写了）")
        XCTAssertTrue(c.draftDot.isHidden, "展开着不显示圆点")
        var ends = 0
        c.onEndEditing = { ends += 1 }
        c.setCollapsed(true)
        XCTAssertEqual(ends, 1, "焦点在编辑区时收起：焦点交还练习页")
    }

    // MARK: 3. 位置

    @MainActor func testPlacementGeometryMemoryAndPassThrough() {
        let c = ExerciseAnswerCard()
        let win = host(c)
        defer { win.close() }
        c.begin(title: "第 1 题", draft: "")
        c.layoutSubtreeIfNeeded()
        let m = FloatingCardGeometry.margin
        let f = c.card.frame
        XCTAssertEqual(f.size, ExerciseAnswerCard.defaultSize, "默认尺寸")
        XCTAssertEqual(f.maxX, c.bounds.width - m, accuracy: 0.5, "默认右下角贴浮层（右）")
        XCTAssertEqual(f.maxY, c.bounds.height - m, accuracy: 0.5, "默认右下角贴浮层（下）")
        XCTAssertTrue(c.bounds.contains(f), "整张在浮层里")
        let body = c.card.body.convert(c.card.body.bounds, to: c)
        let editorFrame = c.editor.enclosingScrollView.map { $0.convert($0.bounds, to: c) } ?? .zero
        XCTAssertTrue(body.insetBy(dx: -0.5, dy: -0.5).contains(editorFrame) && editorFrame.height > 80, "编辑区在卡片内容区里、够高：\(editorFrame)")
        let submit = c.submitButton.convert(c.submitButton.bounds, to: c)
        XCTAssertTrue(f.contains(submit) && submit.minY > editorFrame.maxY, "「提交」在卡片底部、编辑区下面")
        // 空白处透下去，卡片上吃鼠标
        let sv = c.superview!
        XCTAssertNil(c.hitTest(c.convert(NSPoint(x: 20, y: 20), to: sv)), "空白处鼠标透到下面的练习页")
        XCTAssertNotNil(c.hitTest(c.convert(NSPoint(x: f.midX, y: f.midY), to: sv)), "卡片上吃鼠标")
        // 改过的尺寸 / 位置（松手时 onCommit）记下，新建的照用
        var g = c.card.geometry
        g.size = CGSize(width: 520, height: 330)
        g.offset = CGSize(width: -120, height: -60)
        c.card.onCommit(g)
        let c2 = ExerciseAnswerCard()
        let win2 = host(c2)
        defer { win2.close() }
        XCTAssertEqual(c2.card.frame.size, CGSize(width: 520, height: 330), "尺寸记下了")
        XCTAssertEqual(c2.card.frame.maxX, c2.bounds.width - m - 120, accuracy: 0.5, "位置记下了")
        // 浮层变小：显示夹进去，不改记下的
        c2.frame.size = NSSize(width: 400, height: 260)
        c2.layoutSubtreeIfNeeded()
        XCTAssertTrue(c2.bounds.insetBy(dx: -0.5, dy: -0.5).contains(c2.card.frame), "浮层变小：卡片夹在里面 \(c2.card.frame)")
        XCTAssertEqual(c2.card.geometry.size, CGSize(width: 520, height: 330), "夹小的不写回")
        // 收起：圆钮在右下角
        c.setCollapsed(true)
        c.layoutSubtreeIfNeeded()
        let s = ExerciseAnswerCard.pillSize
        XCTAssertEqual(c.pill.frame, NSRect(x: c.bounds.width - m - s, y: c.bounds.height - m - s, width: s, height: s), "圆钮在右下角")
        XCTAssertTrue(c.pill.frame.contains(c.draftDot.convert(c.draftDot.bounds, to: c)) || c.draftDot.isHidden, "圆点在圆钮上")
    }

    // MARK: 4. 练习页里

    @MainActor func testShowsOnlyWhileASubjectiveQuestionIsOpen() throws {
        let spaces = TestWorkspaces()
        defer { spaces.cleanUp() }
        let ws = try spaces.make()
        let choice = ExercisePayload(stem: "选哪个", options: [.init(key: "A", text: "甲"), .init(key: "B", text: "乙")], answer: ["A"])
        let subj = ExercisePayload(stem: "证明 $\\sqrt2$ 是无理数", options: [], answer: ["反证法"], answerSource: "book")
        let fill = ExercisePayload(stem: "填 ___", options: [], answer: ["1"], blanks: 1)
        _ = try ws.importExercises(documentId: nil, [
            ExerciseDraft(seq: 0, kind: .subjective, number: "1", section: "", payload: subj),
            ExerciseDraft(seq: 1, kind: .single, number: "2", section: "", payload: choice),
            ExerciseDraft(seq: 2, kind: .fill, number: "3", section: "", payload: fill),
        ], source: "test")
        let deck = ExerciseDeck.shared(scope: .all, workspace: ws)
        defer { ExerciseDeck.forget(workspace: ws) }
        let v = ExercisePracticeView(deck: deck, workspace: ws)
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.borderless], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        let root = FlippedView(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
        win.contentView = root
        v.frame = root.bounds
        root.addSubview(v)
        v.answerCard.frame = NSRect(x: 0, y: 0, width: 900, height: 700 - ExercisePracticeView.navHeight)
        root.addSubview(v.answerCard)   // 同窗格：浮层是练习页的兄弟、叠在上面
        defer { win.contentView = nil; win.close() }
        v.show()
        let card = v.answerCard

        XCTAssertEqual(deck.index, 0)
        XCTAssertFalse(card.isHidden, "主观题没交：浮动作答框露出来")
        XCTAssertTrue(v.freeView.isHidden, "题目下面不再有作答区")
        XCTAssertTrue(v.submitButton.isHidden, "题目下面不再有「提交」（在浮动作答框里）")
        XCTAssertFalse(card.submitButton.isEnabled, "没写字：「提交」点不了")
        XCTAssertEqual(card.submitButton.keyEquivalent, "\r")
        XCTAssertEqual(v.submitButton.keyEquivalent, "", "⌘Return 只归浮动作答框（不让两个按钮抢）")

        card.editor.replace(NSRange(location: 0, length: 0), with: "设 $\\sqrt2=p/q$")
        XCTAssertEqual(deck.drafts[deck.items[0].id]?.text, "设 $\\sqrt2=p/q$", "打字存草稿")
        XCTAssertTrue(card.submitButton.isEnabled, "写了字：「提交」能点")

        card.submitButton.performClick(nil)
        XCTAssertNotNil(deck.answer(for: deck.items[0]), "交上去了")
        XCTAssertEqual(deck.answer(for: deck.items[0])?.response.text, "设 $\\sqrt2=p/q$", "交的就是写的")
        XCTAssertTrue(card.isHidden, "交卷后浮动作答框藏起来")
        XCTAssertFalse(v.freeView.isHidden, "交卷后题目下面显示「你的作答」和参考答案")
        XCTAssertNil(deck.drafts[deck.items[0].id], "交卷清掉草稿")

        v.retryButton.performClick(nil)
        XCTAssertFalse(card.isHidden, "再做一次：浮动作答框又露出来")
        XCTAssertTrue(card.text.isEmpty, "再做一次：编辑区是空的")
        XCTAssertTrue(v.freeView.isHidden)

        // 写一半翻走再回来：草稿还在
        card.editor.replace(NSRange(location: 0, length: 0), with: "写一半")
        v.next()
        XCTAssertTrue(card.isHidden, "选择题：不露")
        v.next()
        XCTAssertTrue(card.isHidden, "填空题：不露（填空每空的输入框留在原处）")
        XCTAssertFalse(v.freeView.isHidden, "填空题：作答区在题目下面")
        v.go(0)
        XCTAssertFalse(card.isHidden)
        XCTAssertEqual(card.text, "写一半", "翻回来：草稿填回")

        // 列表模式（练习页藏起来）：跟着藏；切回来再露
        v.isHidden = true
        XCTAssertTrue(card.isHidden, "练习页藏着：浮动作答框也藏")
        v.isHidden = false
        XCTAssertFalse(card.isHidden, "练习页露出来：浮动作答框跟着露")
    }

    // MARK: 样张

    @MainActor func testSamples() {
        let outDir = URL(fileURLWithPath: Samples.dir("exercise-answer-card"))
        func shot(_ v: NSView, _ name: String) {
            v.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: outDir.appendingPathComponent(name))
        }
        let a = ExerciseAnswerCard()
        let wa = host(a, size: NSSize(width: 700, height: 420))
        defer { wa.close() }
        a.begin(title: "作答 · 第 5 题", draft: "设 $\\sqrt2=\\frac{p}{q}$，$p,q$ 互质，则\n\n- $p^2=2q^2$\n- **所以** $p$ 是偶数")
        shot(a, "look-expanded-light.png")
        let b = ExerciseAnswerCard()
        let wb = host(b, size: NSSize(width: 300, height: 200), dark: true)
        defer { wb.close() }
        b.begin(title: "第 1 题", draft: "有字")
        b.setCollapsed(true)
        shot(b, "look-collapsed-dark.png")
    }
}
