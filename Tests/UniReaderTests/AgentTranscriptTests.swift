import AppKit
import XCTest
@testable import UniReader

/// Agent 面板对话记录（`AgentTranscriptView`）的**增量重排**、**分段建视图**与**钉住条目**。
///
/// 测的是真视图里的算法；条目视图换成固定高度的空视图（`Factory`，条目视图本身由 `AgentUserBubbleTests` 等测），
/// 条目用真的 `AgentItem`：回复 `.agent` 按字数算分量（800 字一条 = 1000），`.notice` 一条 200（同工具调用）。盯这几件事：
///  1. **宽度约束必须等视图进了 stack 再激活**——刚建出来的视图没有父视图，当场激活
///     Auto Layout 直接抛异常、进程 abort（2026-09-21 实测：一点历史对话就崩）；每个视图只激活一次。
///  2. **同样的条目再刷一次要零操作**——每次都把整排拆下来装回去就是「回答长了变卡」的根因。
///  3. 条目只在末尾追加 vs. 换了一段对话（回放 / 新对话），这决定要不要把用户拽回底部。
///  4. **长对话只建最后一段**，往上翻再往前补（用户 2026-10-07：长对话要渲染好几秒）；补的时候插在最前面、
///     不重装已有视图；回放中一条都不建。
///  5. **没贴底时钉住视口里最上面那条**：上面补进条目、上面的正文变高，它在视口里的位置都不动。
///  6. **贴着底往下说时这排视图不许越攒越多**（2026-10-10 Agent 记笔记整窗卡住）：建了视图的那段超过 `liveBudget`
///     就从顶上摘（`trimTop`），只摘离视口顶两屏以外的、最后 `initialBudget` 那段不动；没贴底不摘；
///     摘完剩下的视图原样不动（不拆了重装）；往上翻照样补回来。
/// （由 `spike/agent-transcript-test.swift` 迁来，2026-12-05，清理方案第 51 项；原来测的是同款算法的第二份实现，现在测真视图。）
final class AgentTranscriptTests: XCTestCase {
    /// 造条目视图：空视图，给了高度的按高度钉住；数一下建了几个。
    @MainActor final class Factory {
        var made = 0
        var heights: [UUID: CGFloat] = [:]
        private var heightConstraints: [UUID: NSLayoutConstraint] = [:]

        func make(_ item: AgentItem) -> NSView {
            made += 1
            let v = NSView()
            if let h = heights[item.id] {
                let c = v.heightAnchor.constraint(equalToConstant: h)
                c.isActive = true
                heightConstraints[item.id] = c
            }
            return v
        }

        /// 同 `AgentItemViews.update`：回复 / 思考的文字变了就地换，别的变化要重建。
        func update(_ view: NSView, from old: AgentItem.Kind, to new: AgentItem.Kind) -> Bool {
            switch (old, new) {
            case (.agent, .agent), (.thought, .thought): return true
            default: return false
            }
        }

        func setHeight(_ id: UUID, _ h: CGFloat) { heightConstraints[id]?.constant = h }
    }

    @MainActor private func makeTranscript(_ f: Factory, size: NSSize = NSSize(width: 300, height: 600)) -> AgentTranscriptView {
        let t = AgentTranscriptView(makeView: { f.make($0) }, updateView: { f.update($0, from: $1, to: $2) })
        t.frame = NSRect(origin: .zero, size: size)
        return t
    }

    private func reply(_ text: String = "") -> AgentItem { AgentItem(kind: .agent(text)) }
    /// 分量 1000 的一条回复。
    private func heavy() -> AgentItem { AgentItem(kind: .agent(String(repeating: "字", count: 800))) }
    /// 分量 200、不能就地更新的一条（同工具调用）。
    private func note(_ s: String) -> AgentItem { AgentItem(kind: .notice(s, isError: false)) }

    /// 每个视图挂在 stack 上的宽度约束条数（应当正好一条）。
    @MainActor private func widthConstraints(_ v: NSView) -> Int {
        (v.superview?.constraints ?? []).filter { ($0.firstItem as? NSView) === v && $0.firstAttribute == .width && $0.isActive }.count
    }

    @MainActor private func ids(_ t: AgentTranscriptView) -> [ObjectIdentifier] { t.arrangedViews.map(ObjectIdentifier.init) }

    /// 让排队的「下一拍回底 / 对齐」跑完。
    @MainActor private func spin(_ s: TimeInterval = 0.05) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

    // MARK: 1–6. 追加 / 流式就地更新 / 重建 / 转圈 / 换一段 / 排版

    @MainActor func testIncrementalUpdates() throws {
        let f = Factory()
        let t = makeTranscript(f)
        var items = [reply("a"), reply("b"), reply("c")]
        var r = t.update(items: items, loading: false, running: false)
        XCTAssertTrue(r.moved, "第一次填充算动过")
        XCTAssertFalse(r.appended, "从空开始填算「换了一段」：要回到底部、从最后一段建起")
        XCTAssertEqual(t.arrangedViews.count, 3, "三条条目 → 三个视图")
        XCTAssertTrue(t.arrangedViews.allSatisfy { $0.superview != nil }, "每个条目视图都挂在 stack 上")
        XCTAssertTrue(t.arrangedViews.allSatisfy { widthConstraints($0) == 1 }, "每个视图只激活一次宽度约束")

        items.append(reply("d"))
        r = t.update(items: items, loading: false, running: false)
        XCTAssertTrue(r.appended, "末尾多一条算「末尾追加」")
        XCTAssertTrue(t.arrangedViews.count == 4 && t.arrangedViews[3] === t.view(for: items[3].id), "新条目排在最后")
        XCTAssertEqual(f.made, 4, "只新建了 4 个视图")

        // 2. 流式就地更新（性能修复的核心）
        let before = ids(t)
        items[3].kind = .agent("d 又长了一段")
        r = t.update(items: items, loading: false, running: false)
        XCTAssertFalse(r.moved, "🔴 只是最后一条内容变了 → 这排视图一动不动（不然回答长了必卡）")
        XCTAssertEqual(ids(t), before, "视图序列原样不动")
        XCTAssertEqual(f.made, 4, "没有重建视图")
        r = t.update(items: items, loading: false, running: false)
        XCTAssertFalse(r.moved, "🔴 内容也没变时更该零操作")

        // 3. 重建视图（工具调用状态变了这类）
        let oldTail = try XCTUnwrap(t.view(for: items[3].id))
        items[3].kind = .notice("工具调用完成", isError: false)
        r = t.update(items: items, loading: false, running: false)
        XCTAssertEqual(f.made, 5, "不能就地更新的条目会重建视图")
        XCTAssertNil(oldTail.superview, "被换掉的旧视图已从 stack 摘掉")
        XCTAssertTrue(t.arrangedViews.count == 4 && t.arrangedViews[3] === t.view(for: items[3].id), "新视图落在原来的位置")
        let kept = try XCTUnwrap(t.view(for: items[1].id))
        items[1].kind = .notice("工具调用中", isError: false)   // 中间那条重建
        r = t.update(items: items, loading: false, running: false)
        XCTAssertNil(kept.superview, "中间被换掉的旧视图也摘干净了")
        XCTAssertEqual(ids(t), items.compactMap { t.view(for: $0.id) }.map(ObjectIdentifier.init), "重建中间条目后整排顺序仍然对")
        XCTAssertTrue(t.arrangedViews.allSatisfy { widthConstraints($0) == 1 }, "重排不会给同一个视图重复加约束")

        // 4. 回答中的转圈
        r = t.update(items: items, loading: false, running: true)
        XCTAssertTrue(t.arrangedViews.last === t.spinner, "回答中转圈排在最后")
        XCTAssertEqual(t.arrangedViews.count, 5, "转圈不顶掉条目")
        r = t.update(items: items, loading: false, running: true)
        XCTAssertFalse(r.moved, "转圈还在时再刷一次仍是零操作")
        r = t.update(items: items, loading: false, running: false)
        XCTAssertNil(t.spinner.superview, "回答完转圈摘掉")
        XCTAssertEqual(t.arrangedViews.count, 4, "摘掉转圈后剩四条条目")

        // 5. 换一段对话（新对话 / 回放）
        let all = items.compactMap { t.view(for: $0.id) }
        r = t.update(items: [], loading: false, running: false)
        XCTAssertFalse(r.appended, "清空不是「末尾追加」→ 强制回到底部")
        XCTAssertTrue(t.arrangedViews.isEmpty, "清空后这排视图为空")
        XCTAssertTrue(all.allSatisfy { $0.superview == nil }, "旧对话的视图全部摘干净（不留悬空子视图）")
        let replay = (0..<5).map { reply("r\($0)") }
        r = t.update(items: replay, loading: false, running: false)
        XCTAssertEqual(t.arrangedViews.count, 5, "回放 5 条（短对话一次建完）")
        XCTAssertEqual(ids(t), replay.compactMap { t.view(for: $0.id) }.map(ObjectIdentifier.init), "回放顺序正确")
        r = t.update(items: Array(replay.prefix(3)), loading: false, running: false)
        XCTAssertFalse(r.appended, "条目变少也不是「末尾追加」")
        XCTAssertEqual(t.arrangedViews.count, 3, "少掉的条目视图摘掉了")

        // 6. 真的排一次版（约束有没有打架）
        t.layoutSubtreeIfNeeded()
        t.syncScroll()
        XCTAssertTrue(t.arrangedViews.allSatisfy { $0.frame.width > 0 }, "条目视图排出了宽度")
    }

    // MARK: 7. 长对话分段建视图

    @MainActor func testLongConversationBuildsTheLastStretchFirst() {
        XCTAssertEqual(AgentTranscript.windowStart([AgentItem(kind: .agent(String(repeating: "x", count: 99_999)))], before: 1, budget: 10), 0,
                       "一条超过预算也至少建一条")
        XCTAssertEqual(AgentTranscript.windowStart([], before: 0, budget: 10), 0, "没有条目时起点是 0")
        let f = Factory()
        let w = makeTranscript(f)
        let long = (0..<60).map { _ in heavy() }   // 60 条，每条 1000
        w.update(items: long, loading: true, running: false)
        XCTAssertTrue(w.arrangedViews.isEmpty && f.made == 0, "回放中一条视图都不建")
        var r = w.update(items: long, loading: false, running: false)
        XCTAssertFalse(r.appended, "回放完第一次刷新 = 换了一段（回底）")
        XCTAssertTrue(w.shownFrom == 56 && w.arrangedViews.count == 4, "先只建最后一段（4000 / 1000 = 4 条），实得 \(w.arrangedViews.count) 条、起点 \(w.shownFrom)")
        XCTAssertEqual(f.made, 4, "只新建了 4 个视图")
        let tailViews = ids(w)
        w.loadEarlier()
        XCTAssertEqual(w.shownFrom, 53, "往前补一段（3000 / 1000 = 3 条）")
        XCTAssertEqual(w.arrangedViews.count, 7, "这排视图变成 7 条")
        XCTAssertEqual(Array(ids(w).suffix(4)), tailViews, "🔴 原来那段视图原样留在后面（补的时候不重装）")
        XCTAssertEqual(Array(ids(w).prefix(3)), (53..<56).compactMap { w.view(for: long[$0].id) }.map(ObjectIdentifier.init), "补进来的按顺序排在最前面")
        XCTAssertTrue(w.arrangedViews.allSatisfy { widthConstraints($0) == 1 }, "补进来的视图也只激活一次宽度约束")
        r = w.update(items: long, loading: false, running: false)
        XCTAssertFalse(r.moved, "补完再刷一次是零操作（认得已经补进来的条目）")
        var longer = long
        longer.append(heavy())
        r = w.update(items: longer, loading: false, running: false)
        XCTAssertTrue(r.appended && w.shownFrom == 53, "之后新来的条目照常追加，起点不变")
        while w.shownFrom > 0 { w.loadEarlier() }
        XCTAssertEqual(w.arrangedViews.count, 61, "一路往上补到开头")
        w.update(items: longer, loading: true, running: false)
        XCTAssertTrue(w.arrangedViews.isEmpty, "再回放一段：旧视图全部摘掉")
    }

    // MARK: 8. 钉住视口里的条目

    @MainActor func testPinnedItemStaysPutWhenContentAboveChanges() throws {
        let f = Factory()
        let t = makeTranscript(f, size: NSSize(width: 300, height: 400))
        let tall = (0..<30).map { _ in heavy() }   // 30 条，每条 150 高
        for it in tall { f.heights[it.id] = 150 }
        t.update(items: tall, loading: false, running: false)
        spin()                                       // 换了一段要下一拍回底：先让它回完
        XCTAssertEqual(t.arrangedViews.count, 4, "先建最后 4 条")
        t.layoutSubtreeIfNeeded()
        t.contentView.scroll(to: NSPoint(x: 0, y: 100))   // 用户往上翻在中间（没贴底）
        let pinned = t.scrollPosition
        XCTAssertFalse(pinned.stickBottom, "翻到中间：不再贴底")
        let pinnedView = try XCTUnwrap(pinned.anchorItem.flatMap { t.view(for: $0) }, "取到了视口里最上面那条")
        XCTAssertTrue(pinnedView === t.view(for: tall[26].id), "钉住的是原来那段的第一条（tall[26]）")
        func offsetNow() -> CGFloat { pinnedView.frame.minY - t.contentView.bounds.minY }
        let before = t.arrangedViews.firstIndex { $0 === pinnedView }
        t.loadEarlier()
        XCTAssertEqual(offsetNow(), pinned.offset, accuracy: 0.5, "🔴 上面补进 3 条后，钉住的条目离视口顶的距离不变")
        XCTAssertGreaterThan(t.contentView.bounds.minY, 400, "滚动位置跟着往下挪了补进来的高度")
        XCTAssertEqual(t.arrangedViews.firstIndex { $0 === pinnedView }, before.map { $0 + 3 }, "钉住的还是同一条（往后移了 3 位）")

        f.setHeight(tall[24].id, 600)                 // 它上面那条「排完版」变高 450
        t.syncScroll()
        XCTAssertEqual(offsetNow(), pinned.offset, accuracy: 0.5, "🔴 上面那条变高 450 后，钉住的条目位置仍不动")
    }

    /// 切标签时 Agent 对话的滚动位置照上一个标签摆（`NATIVE-TABS-PLAN.md` §9.6 第 b 条 / §10.5.1 第 1 条，原写「待用户实测」）：
    /// 两个标签各一份对话视图、同一段对话。上一个翻到中间 → 下一个照它摆，视口最上面是同一条、离顶一样远（还没建视图的往前补到它）；
    /// 上一个贴着底 → 下一个也回底。
    @MainActor func testScrollPositionCarriesOverToAnotherTab() throws {
        let f = Factory()
        let items = (0..<30).map { _ in heavy() }
        for it in items { f.heights[it.id] = 150 }
        let a = makeTranscript(f, size: NSSize(width: 300, height: 400)), b = makeTranscript(f, size: NSSize(width: 300, height: 400))
        for t in [a, b] { t.update(items: items, loading: false, running: false) }
        spin()
        a.loadEarlier(); a.loadEarlier()
        a.layoutSubtreeIfNeeded()
        a.contentView.scroll(to: NSPoint(x: 0, y: 230))
        let pos = a.scrollPosition
        XCTAssertFalse(pos.stickBottom, "前提：上一个标签翻在中间")
        let topA = try XCTUnwrap(pos.anchorItem)
        XCTAssertFalse(b.view(for: topA) != nil && b.arrangedViews.contains { $0 === b.view(for: topA) }, "前提：下一个标签还没建那一条的视图")
        b.apply(pos)
        b.layoutSubtreeIfNeeded()
        let vb = try XCTUnwrap(b.view(for: topA), "照着摆：往前补到了那一条")
        XCTAssertEqual(vb.frame.minY - b.contentView.bounds.minY, pos.offset, accuracy: 0.5, "照着摆：那一条离视口顶一样远")
        XCTAssertEqual(b.scrollPosition.anchorItem, topA, "下一个标签视口最上面是同一条")

        a.apply(AgentTranscriptView.ScrollPosition(stickBottom: true, anchorItem: nil, offset: 0))
        spin()
        XCTAssertTrue(a.scrollPosition.stickBottom, "前提：上一个标签贴着底")
        b.apply(a.scrollPosition)
        spin()
        b.layoutSubtreeIfNeeded()
        XCTAssertTrue(b.scrollPosition.stickBottom, "上一个贴底：下一个也回底")
        XCTAssertGreaterThanOrEqual(b.contentView.bounds.maxY, (b.documentView?.frame.height ?? 0) - 1, "真的滚到了底")
    }

    // MARK: 9. 贴着底往下说：顶上摘视图

    @MainActor func testTrimsTheTopWhileStuckToTheBottom() {
        let f = Factory()
        let t = makeTranscript(f, size: NSSize(width: 300, height: 300))
        /// 工具调用那种条目：分量 200、高 30。
        func tool(_ i: Int) -> AgentItem {
            let it = note("工具 \(i)")
            f.heights[it.id] = 30
            return it
        }
        /// 视口高 `height`、贴到底（贴底时视口顶 = 内容高 − 视口高）。
        func stuck(height: CGFloat = 300) {
            if t.frame.height != height { t.frame.size.height = height }
            t.scrollToBottom()
        }
        func live(_ items: [AgentItem]) -> Int { items[t.shownFrom...].reduce(0) { $0 + AgentTranscript.weight($1.kind) } }

        var conv = (0..<60).map(tool)
        t.update(items: conv, loading: false, running: false)
        XCTAssertTrue(t.shownFrom == 40 && t.arrangedViews.count == 20, "打开时只建最后 20 条（4000 / 200），实得 \(t.arrangedViews.count) 条")
        var trimmedAt: [Int] = []
        var maxShown = 0
        // 真视图条目之间有 12 点间距（每条占 42 高），第一次摘得多，第二次要再往下说十几条才到——说 60 条看「反复摘」
        for k in 0..<60 {
            stuck()
            let before = t.arrangedViews
            let madeBefore = f.made
            conv.append(tool(1000 + k))
            let r = t.update(items: conv, loading: false, running: false)
            if r.trimmed {
                trimmedAt.append(k)
                let survivors = before.filter { $0.superview != nil }
                XCTAssertLessThan(survivors.count, before.count, "第 \(k + 1) 条：摘掉了顶上的视图")
                XCTAssertEqual(Array(ids(t).prefix(survivors.count)), survivors.map(ObjectIdentifier.init),
                               "🔴 第 \(k + 1) 条：摘完剩下的视图原样留着、顺序不变（没有整排拆了重装）")
                XCTAssertEqual(f.made, madeBefore + 1, "第 \(k + 1) 条：只新建了新来的那一条")
                XCTAssertTrue(t.arrangedViews.first === t.view(for: conv[t.shownFrom].id), "第 \(k + 1) 条：排在最前的就是 shownFrom 那条")
            }
            maxShown = max(maxShown, t.arrangedViews.count)
        }
        XCTAssertEqual(trimmedAt.first, 20, "第 21 条来时（41 条 × 200 > 8000）才第一次摘")
        XCTAssertGreaterThanOrEqual(trimmedAt.count, 2, "一路往下说会反复摘")
        XCTAssertLessThanOrEqual(maxShown, 41, "🔴 建了视图的条目不再越攒越多（最多 41 条）")
        XCTAssertTrue(t.arrangedViews.allSatisfy { widthConstraints($0) == 1 }, "摘过之后每个视图仍只激活一次宽度约束")
        stuck()
        var again = t.update(items: conv, loading: false, running: false)
        XCTAssertTrue(!again.moved && !again.trimmed, "摘完再刷一次是零操作")

        // 往上翻着（没贴底）：一条都不摘
        let shownBeforeScroll = t.arrangedViews.count
        t.contentView.scroll(to: .zero)
        XCTAssertFalse(t.stickBottom, "翻到顶：不再贴底")
        for k in 0..<15 {
            conv.append(tool(1100 + k))
            again = t.update(items: conv, loading: false, running: false)
            XCTAssertFalse(again.trimmed, "没贴底（往上翻着）第 \(k + 1) 条：不摘")
        }
        XCTAssertEqual(t.arrangedViews.count, shownBeforeScroll + 15, "没贴底：一条都不摘，眼前的内容不动")
        XCTAssertGreaterThan(live(conv), AgentTranscript.liveBudget, "这时建了视图的那段已经超过分量上限（等回到底再摘）")
        stuck()
        conv.append(tool(2000))
        again = t.update(items: conv, loading: false, running: false)
        XCTAssertTrue(again.trimmed, "回到底再来一条：摘")
        XCTAssertLessThanOrEqual(t.shownFrom, AgentTranscript.windowStart(conv, before: conv.count, budget: AgentTranscript.initialBudget),
                                 "最后 4000 分量那段一条不摘")

        // 视口很高：两屏以外没有东西，超了分量也不摘（不然刚摘完 `loadEarlierIfNeeded` 就会补回来）
        for k in 0..<25 {
            stuck(height: 5000)
            conv.append(tool(3000 + k))
            again = t.update(items: conv, loading: false, running: false)
            XCTAssertFalse(again.trimmed, "视口高 5000、第 \(k + 1) 条：视口顶两屏以外没有条目，不摘")
        }
        XCTAssertGreaterThan(live(conv), AgentTranscript.liveBudget, "这时同样超过分量上限，但几何上不该摘")
        // 视口高 0（极端）：分量上限之外的全摘，但最后那段一条不动
        stuck(height: 0)
        conv.append(tool(4000))
        again = t.update(items: conv, loading: false, running: false)
        XCTAssertTrue(again.trimmed && t.shownFrom == AgentTranscript.windowStart(conv, before: conv.count, budget: AgentTranscript.initialBudget),
                      "视口高 0：摘到最后 4000 分量那段为止，实得起点 \(t.shownFrom)")

        // 往上翻：摘掉的照样补回来
        let madeBeforeEarlier = f.made
        let headBefore = t.arrangedViews.first
        let from = t.shownFrom
        t.loadEarlier()
        let n = from - t.shownFrom
        XCTAssertTrue(n > 0 && f.made == madeBeforeEarlier + n, "往上翻：摘掉的条目重新建视图补回来，补了 \(n) 条")
        XCTAssertTrue(t.arrangedViews[n] === headBefore, "补进来的排在原来最前那条前面")
        XCTAssertEqual(Array(ids(t).prefix(n)), (t.shownFrom..<t.shownFrom + n).compactMap { t.view(for: conv[$0].id) }.map(ObjectIdentifier.init),
                       "补进来的按顺序排")
    }
}
