#if DEBUG
import AppKit
import UniCore
import UniStore

/// 日程页的几条接线（`SCHEDULE-PLAN.md §10` 173~176，原写「待用户实测」；分拣见 `records/MANUAL-CHECKS-TRIAGE.md`）：
/// 打开停在今天、‹ › 换月、「今天」回来、标签名是「日程」；「添加」框回车加到选中那天、光标留在框里；双击格子选中那天并把光标放进添加框；
/// 打勾落库；拖到别的格子挪到那天。月历 / 列表的鼠标操作经各视图的回调进来（拖放手势本身另有系统负责）。
@MainActor
enum ScheduleCases {
    static func scheduleTab(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared else { throw SelfTestFailure("没有 AppDelegate") }
        let ws = x.ws, today = ScheduleDay.today()
        let (c, tab) = try delegate.showSchedule(focus: ScheduleFocus(day: today, itemId: nil), in: ws, activate: false)
        defer { if c !== x.c { x.dismiss(c) } else { tab.select(x.docId) }; x.c.tabs.focusWindow() }
        var v: ScheduleTabView?
        _ = await x.wait(3) { v = c.selfTestPage as? ScheduleTabView; return v != nil }
        guard let v else { throw SelfTestFailure("日程页没出来") }
        var made: [String] = []
        defer { if !made.isEmpty { try? ws.trashSchedule(planIds: [], itemIds: made) } }

        // 173
        x.check(v.selfTestMonth == ScheduleDay.month(of: today) && v.selfTestSelectedDay == today, "打开停在今天（\(v.selfTestMonth) / \(v.selfTestSelectedDay)）")
        x.check(tab.tabTitle == L("Schedule"), "标签名是「日程」（\(tab.tabTitle)）")
        v.selfTestNavigate(1)
        let next = ScheduleDay.addingMonths(1, to: ScheduleDay.month(of: today))
        x.check(v.selfTestMonth == next && v.selfTestSelectedDay.hasPrefix(next ?? "∅"), "› 换到下个月，选中的那天跟着挪过去")
        v.selfTestNavigate(0); v.selfTestNavigate(0)
        x.check(v.selfTestMonth == ScheduleDay.addingMonths(-1, to: ScheduleDay.month(of: today)), "‹ 两次：上个月")
        v.selfTestGoToday()
        x.check(v.selfTestMonth == ScheduleDay.month(of: today) && v.selfTestSelectedDay == today, "「今天」：回到今天")

        // 174：回车加到选中那天、光标留在框里；双击格子
        let day2 = ScheduleDay.month(of: today) + "-15" == today ? ScheduleDay.month(of: today) + "-16" : ScheduleDay.month(of: today) + "-15"
        v.selfTestDoubleClick(day: day2)
        await x.sleep(0.1)
        x.check(v.selfTestSelectedDay == day2 && v.selfTestAddFieldFocused, "双击格子：选中那天、光标放进添加框")
        let title = "自测日程" + String(UUID().uuidString.prefix(4))
        v.selfTestAdd(title)
        await x.sleep(0.2)
        let added = ws.scheduleItems(from: day2, to: day2).first { $0.title == title }
        if let a = added { made.append(a.id) }
        x.check(added != nil, "添加框回车：加到选中的那天（\(day2)）")
        x.check(v.selfTestAddFieldFocused, "加完光标还在添加框里（连着加几件）")

        // 175：打勾落库
        guard let item = added else { return }
        v.selfTestToggle(item.id, done: true)
        x.check(ws.scheduleItem(id: item.id)?.doneAt != nil, "打勾：库里成了完成")
        v.selfTestToggle(item.id, done: false)
        x.check(ws.scheduleItem(id: item.id)?.doneAt == nil, "取消勾：库里回到没完成")

        // 176：拖到别的格子挪到那天
        let day3 = day2 == ScheduleDay.month(of: today) + "-15" ? ScheduleDay.month(of: today) + "-20" : ScheduleDay.month(of: today) + "-21"
        v.selfTestDrop([item.id], on: day3)
        x.check(ws.scheduleItem(id: item.id)?.day == day3, "拖到别的格子：挪到那天（\(ws.scheduleItem(id: item.id)?.day ?? "-")）")
    }

    /// 175 的侧栏那一半：今天的一件打勾 → 侧栏「日程」行尾「已完成/共」当场跟着变（读屏幕上那个格子，不新建）。
    static func scheduleSidebar(_ x: SelfTestContext) async throws {
        guard let sb = x.c.selfTestSidebar else { throw SelfTestFailure("侧栏不在") }
        let ws = x.ws, today = ScheduleDay.today()
        let added = try ws.addScheduleItems([.init(title: "自测侧栏计数", day: today)], planId: "", agent: "")
        defer { try? ws.trashSchedule(planIds: [], itemIds: added.map(\.id)) }
        sb.selfTestScroll(toY: -10_000)   // 前面的用例可能把侧栏滚走了：「日程」那一行要在可见区里才有屏幕上的格子
        func todayCounts() -> (Int, Int) { let it = ws.scheduleItems(from: today, to: today); return (it.filter(\.isDone).count, it.count) }
        await x.sleep(0.4)
        var (done, total) = todayCounts()
        x.check(sb.selfTestScheduleRowCount == "\(done)/\(total)", "侧栏「日程」行尾：今天的已完成 / 共（\(sb.selfTestScheduleRowCount ?? "-")）")
        try ws.setScheduleDone(ids: added.map(\.id), done: true)
        (done, total) = todayCounts()
        _ = await x.wait(2) { sb.selfTestScheduleRowCount == "\(done)/\(total)" }
        x.check(sb.selfTestScheduleRowCount == "\(done)/\(total)", "打勾后侧栏那一行当场跟着变（\(sb.selfTestScheduleRowCount ?? "-")，应为 \(done)/\(total)）")
    }

    /// 178：删一件 / 删整份计划，确认框写清删什么、几件；点「删除」进最近删除、能放回。
    static func scheduleDelete(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared else { throw SelfTestFailure("没有 AppDelegate") }
        let ws = x.ws, today = ScheduleDay.today()
        let plan = try ws.addSchedulePlan(title: "自测删整份计划", goal: "", agent: "")
        let items = try ws.addScheduleItems((1...3).map { .init(title: "计划里第 \($0) 件", day: today) }, planId: plan.id, agent: "")
        let lone = try ws.addScheduleItems([.init(title: "自测单件", day: today)], planId: "", agent: "")
        let (c, _) = try delegate.showSchedule(focus: ScheduleFocus(day: today, itemId: nil), in: ws, activate: false)
        defer {
            try? ws.trashSchedule(planIds: [plan.id], itemIds: (items + lone).map(\.id))
            if c !== x.c { x.dismiss(c) }
            x.c.tabs.focusWindow()
        }
        var v: ScheduleTabView?
        _ = await x.wait(3) { v = c.selfTestPage as? ScheduleTabView; return v != nil }
        guard let v, let win = c.window else { throw SelfTestFailure("日程页没出来") }
        func sheetText() async -> String? {
            _ = await x.wait(2) { win.attachedSheet != nil }
            return (win.attachedSheet.flatMap { s in s.contentView?.subviews.compactMap { $0 as? NSTextField }.map(\.stringValue) })?.joined(separator: "｜")
        }
        func answer(_ code: NSApplication.ModalResponse) async {
            if let s = win.attachedSheet { win.endSheet(s, returnCode: code) }
            await x.sleep(0.3)
        }

        v.selfTestConfirmDelete(itemIds: [], planIds: [plan.id])
        let t1 = await sheetText() ?? ""
        x.check(t1.contains(String(format: L("Delete the plan “%@” and its %d items?"), plan.title, 3)), "删整份计划：确认框写清计划名和 3 件（\(t1.prefix(60))）")
        await answer(.alertSecondButtonReturn)
        x.check(ws.schedulePlan(id: plan.id) != nil, "点取消：什么都没删")

        v.selfTestConfirmDelete(itemIds: [lone[0].id, items[0].id], planIds: [])
        let t2 = await sheetText() ?? ""
        x.check(t2.contains(String(format: L("Delete %d items?"), 2)), "删两件：确认框写「删除 2 件」（\(t2.prefix(60))）")
        await answer(.alertSecondButtonReturn)

        let trash0 = Set(ws.trashEntries.map(\.id))
        v.selfTestConfirmDelete(itemIds: [lone[0].id], planIds: [])
        let t3 = await sheetText() ?? ""
        x.check(t3.contains(String(format: L("Delete “%@”?"), lone[0].title)), "删一件：确认框写这一件的名字")
        await answer(.alertFirstButtonReturn)
        x.check(ws.scheduleItem(id: lone[0].id) == nil, "点删除：那一件没了")
        if let e = ws.trashEntries.first(where: { !trash0.contains($0.id) }) {
            try ws.restoreFromTrash(e)
            x.check(ws.scheduleItem(id: lone[0].id) != nil, "从最近删除放回：回来了")
        } else { x.check(false, "最近删除里没有它") }
    }

    /// 177：详情编辑器里改标题 / 时间 / 时长 / 结果 / 说明 → 落库；切到别的一件再切回来，编辑器里还是改过的；说明编辑中按 Esc 收起、字存下。
    static func scheduleEditor(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared else { throw SelfTestFailure("没有 AppDelegate") }
        let ws = x.ws, today = ScheduleDay.today()
        let items = try ws.addScheduleItems([.init(title: "自测编辑甲", day: today), .init(title: "自测编辑乙", day: today)], planId: "", agent: "")
        defer { try? ws.trashSchedule(planIds: [], itemIds: items.map(\.id)) }
        let (c, _) = try delegate.showSchedule(focus: ScheduleFocus(day: today, itemId: items[0].id), in: ws, activate: false)
        defer { if c !== x.c { x.dismiss(c) }; x.c.tabs.focusWindow() }
        var v: ScheduleTabView?
        _ = await x.wait(3) { v = c.selfTestPage as? ScheduleTabView; return v?.selfTestEditor.item?.id == items[0].id }
        guard let v else { throw SelfTestFailure("日程页没出来") }
        let ed = v.selfTestEditor, id = items[0].id
        ed.selfTestSetTitle("自测编辑甲改")
        ed.selfTestSetTime(minute: 9 * 60 + 30)
        ed.selfTestSetDuration(45)
        ed.selfTestSetResult("做完了一半")
        ed.selfTestEditDetail("看 [[书]] 第 3 页")
        let m = ws.scheduleItem(id: id)
        x.check(m?.title == "自测编辑甲改" && m?.startMin == 570 && m?.durationMin == 45 && m?.result == "做完了一半" && m?.detail == "看 [[书]] 第 3 页",
                "改标题 / 时间 / 时长 / 结果 / 说明：都落了库（\(m?.title ?? "-") \(m?.startMin ?? -1) \(m?.durationMin ?? -1)）")
        x.check(!ed.selfTestEditingDetail, "说明编辑中按 Esc：收起")
        v.selfTestSelect(day: today, item: items[1].id)
        await x.sleep(0.2)
        v.selfTestSelect(day: today, item: id)
        await x.sleep(0.2)
        x.check(ed.item?.id == id && ed.selfTestTitle == "自测编辑甲改" && ed.item?.durationMin == 45, "切到别的一件再切回来：编辑器里还是改过的")
    }

    /// 180：读 PDF 时 Inspector「今天」页：打勾落库、加一件、「全部挪到今天」、点卡片跳到日程里那一件。
    static func inspectorToday(_ x: SelfTestContext) async throws {
        let ws = x.ws, ins = x.c.selfTestInspector, today = ScheduleDay.today()
        guard let yesterday = ScheduleDay.adding(-1, to: today) else { throw SelfTestFailure("算不出昨天") }
        let tag = String(UUID().uuidString.prefix(4))
        let mine = try ws.addScheduleItems([.init(title: "自测今天\(tag)", day: today)], planId: "", agent: "")
        let late = try ws.addScheduleItems([.init(title: "自测过期\(tag)", day: yesterday)], planId: "", agent: "")
        var made = (mine + late).map(\.id)
        let initial = Set((AppDelegate.shared?.readerWindowControllers ?? []).map(ObjectIdentifier.init))
        defer {
            try? ws.trashSchedule(planIds: [], itemIds: made)
            for c in AppDelegate.shared?.readerWindowControllers ?? [] where !initial.contains(ObjectIdentifier(c)) { x.dismiss(c) }
            if x.c.tabs.tab.docID != x.docId { x.c.tabs.tab.select(x.docId) }
            Task { @MainActor in await x.resetInspector() }
        }
        x.c.setInspector(open: true)
        ins.show(tab: .today)
        func card(_ title: String) -> InspectorCard? { ins.selfTestTodayCards.first { $0.title.contains(title) }?.card }
        _ = await x.wait(3) { card("自测今天\(tag)") != nil && card("自测过期\(tag)") != nil }
        guard let c1 = card("自测今天\(tag)") else { throw SelfTestFailure("「今天」页上没有今天那一件") }

        ins.selfTestToggleToday(c1)
        x.check(ws.scheduleItem(id: mine[0].id)?.isDone == true, "「今天」页打勾：库里成了完成")
        ins.selfTestAddToday("自测新加\(tag)")
        let added = ws.scheduleItems(from: today, to: today).first { $0.title == "自测新加\(tag)" }
        if let a = added { made.append(a.id) }
        x.check(added != nil, "「今天」页加一件：加到今天")
        _ = await x.wait(3) { card("自测新加\(tag)") != nil }
        x.check(card("自测新加\(tag)") != nil, "加的那一件当场出现在「今天」页上")
        ins.selfTestMoveAllToToday()
        x.check(ws.scheduleItem(id: late[0].id)?.day == today, "「全部挪到今天」：过期那件挪到今天")

        _ = await x.wait(3) { card("自测过期\(tag)") != nil }
        card("自测过期\(tag)")?.onTap?()
        var shown: ScheduleTabView?
        _ = await x.wait(3) {
            shown = ws.readers.all.compactMap { $0.selfTestPage as? ScheduleTabView }.first { $0.selfTestSelectedItem == late[0].id }
            return shown != nil
        }
        x.check(shown != nil, "点卡片：日程标签开出来、选中那一件")
    }

    /// 175 剩下那一半：列表里打勾 → 那一行标题当场带删除线、月历格子里那一件跟着成了完成（画删除线）；取消打勾都回来。
    static func scheduleStrike(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared else { throw SelfTestFailure("没有 AppDelegate") }
        let ws = x.ws, today = ScheduleDay.today()
        let items = try ws.addScheduleItems([.init(title: "自测划掉", day: today)], planId: "", agent: "")
        defer { try? ws.trashSchedule(planIds: [], itemIds: items.map(\.id)) }
        let (c, _) = try delegate.showSchedule(focus: ScheduleFocus(day: today, itemId: nil), in: ws, activate: false)
        defer { if c !== x.c { x.dismiss(c) }; x.c.tabs.focusWindow() }
        var v: ScheduleTabView?
        _ = await x.wait(3) { v = c.selfTestPage as? ScheduleTabView; return v?.selfTestList.selfTestTitle(of: items[0].id) != nil }
        guard let v else { throw SelfTestFailure("日程页没出来") }
        let id = items[0].id
        func struck() -> Bool {
            guard let t = v.selfTestList.selfTestTitle(of: id), t.length > 0 else { return false }
            return (t.attribute(.strikethroughStyle, at: 0, effectiveRange: nil) as? Int ?? 0) != 0
        }
        func monthDone() -> Bool? { v.selfTestMonthView.selfTestItems(day: today).first { $0.id == id }?.isDone }
        x.check(!struck() && monthDone() == false, "没做：列表标题没划掉、月历里也没完成")
        v.selfTestToggle(id, done: true)
        _ = await x.wait(2) { struck() && monthDone() == true }
        x.check(struck(), "打勾：列表那一行标题当场划掉")
        x.check(monthDone() == true, "打勾：月历格子里那一件跟着成了完成（画删除线）")
        v.selfTestToggle(id, done: false)
        _ = await x.wait(2) { !struck() && monthDone() == false }
        x.check(!struck() && monthDone() == false, "取消打勾：列表与月历都回来")
    }

    /// 184 的「⌘[ 能从别的标签回到日程」：日程标签和 PDF 标签之间切过去再按返回，回到日程那个标签。
    /// 切标签按 `WorkspaceWindows.cameToFront` 注释里实测的顺序替系统发：先成为 key（`windowDidBecomeKey`，这一路记返回历史），
    /// 再是组里的选中变化（`tabWillShow`）。自测副本不在前台、系统不发 key，用完收回。
    static func scheduleBack(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared, let win = x.c.window, let group = win.tabGroup else { throw SelfTestFailure("没有标签组") }
        guard let c2 = delegate.spawnTab(after: x.c.tabs, select: false) else { throw SelfTestFailure("开不了标签") }
        defer {
            for c in [x.c, c2] { c.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: c.window)) }
            group.selectedWindow = win
            x.dismiss(c2)
            x.c.tabs.focusWindow()
        }
        c2.tabs.tab.openSchedule()
        func userSwitch(to c: ReaderWindowController) async {
            for o in [x.c, c2] where o !== c { o.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: o.window)) }
            c.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: c.window))
            group.selectedWindow = c.window
            await x.sleep(0.3)
        }
        await userSwitch(to: x.c)
        await userSwitch(to: c2)
        x.check(group.selectedWindow === c2.window && c2.tabs.tab.content == .schedule, "前提：切到日程标签")
        await userSwitch(to: x.c)
        x.check(x.c.tabs.canGoBack, "切回 PDF 标签：返回历史里记着日程")
        x.c.tabs.goBack()
        _ = await x.wait(2) { group.selectedWindow === c2.window }
        x.check(group.selectedWindow === c2.window && x.ws.readers.front === c2, "⌘[（返回）：回到日程那个标签")

        // 反过来的顺序——先发选中变化、再成为 key——返回历史照样记上（日程清单 184，2026-12-10 改成两种顺序都记）
        func reversedSwitch(to c: ReaderWindowController) async {
            for o in [x.c, c2] { o.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: o.window)) }
            group.selectedWindow = c.window
            c.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: c.window))
            await x.sleep(0.3)
        }
        await userSwitch(to: x.c)
        x.c.tabs.navHistory.remove { _ in true }   // 从空历史开始，免得前面记的那笔混进来
        await reversedSwitch(to: c2)
        await reversedSwitch(to: x.c)
        x.check(x.c.tabs.canGoBack, "先选中、后成为 key：返回历史里也记着日程")
        x.c.tabs.goBack()
        _ = await x.wait(2) { group.selectedWindow === c2.window }
        x.check(group.selectedWindow === c2.window, "先选中、后成为 key：⌘[ 回到日程那个标签")

        // App 不在前台切标签（只有选中变化、根本没有 didBecomeKey）：也记
        x.c.tabs.navHistory.remove { _ in true }
        group.selectedWindow = win
        await x.sleep(0.3)
        x.check(x.ws.readers.front === x.c && x.c.tabs.canGoBack, "只有选中变化（App 不在前台）：照样成为在用的标签、返回历史记着日程")

        // 关掉选中的标签：系统把选中换到相邻的那个（选中变化在被关那扇的 windowWillClose 之前），被关的那个不进返回历史
        guard let c3 = delegate.spawnTab(after: x.c.tabs, select: false) else { throw SelfTestFailure("开不了第三个标签") }
        c3.tabs.tab.openExercises(.all)   // 有内容的标签（空标签本来就不记）
        group.selectedWindow = c3.window
        await x.sleep(0.3)
        x.c.tabs.navHistory.remove { _ in true }   // 只看关掉这一下
        c3.window?.close()
        await x.sleep(0.3)
        x.check(group.selectedWindow !== c3.window && !x.c.tabs.canGoBack, "关掉选中的标签：被关的那个不进返回历史")
    }
}
#endif
