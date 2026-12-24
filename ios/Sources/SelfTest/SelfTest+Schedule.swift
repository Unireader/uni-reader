#if DEBUG
import UIKit
import UniCore
import UniStore

/// 日程：列表与月历标记、打勾、加一件、改、说明里的链接、挪日子、删除进回收站。
extension SelfTest {
    func schedule(_ split: WorkspaceSplitController) async throws {
        let ws = split.workspace, today = ScheduleDay.today()
        guard let yesterday = ScheduleDay.adding(-1, to: today), let tomorrow = ScheduleDay.adding(1, to: today) else { return }
        let plan = try ws.addSchedulePlan(title: "极限复习", goal: "一周过一遍", agent: "Kimi")
        try ws.addScheduleItems([
            .init(title: "看第一章", day: today, startMin: 9 * 60, durationMin: 50, detail: "重点看 [[样书#page=5]]，再做 $\\varepsilon$-$\\delta$ 的题"),
            .init(title: "昨天没做的", day: yesterday), .init(title: "明天的", day: tomorrow),
        ], planId: plan.id, agent: "Kimi")
        try ws.addScheduleItems([.init(title: "有空再说")], planId: "", agent: "")
        split.openSchedule()
        guard await wait(5, { (split.detailTop as? ScheduleViewController)?.view.window != nil }), let vc = split.detailTop as? ScheduleViewController else {
            throw Stop(description: "日程没打开")
        }
        func row(_ title: String) -> UICollectionViewListCell? {
            vc.collectionView.visibleCells.compactMap { $0 as? UICollectionViewListCell }.first {
                let c = $0.contentConfiguration as? UIListContentConfiguration
                return c?.text == title || c?.attributedText?.string == title
            }
        }
        func text(_ title: String) -> String? { (row(title)?.contentConfiguration as? UIListContentConfiguration)?.secondaryText }
        vc.collectionView.layoutIfNeeded()
        check(vc.selectedDay == today && vc.dayItems(tomorrow).count == 1 && vc.calendarView(vc.calendarView, decorationFor: ScheduleDay.calendar.dateComponents([.year, .month, .day], from: ScheduleDay.date(yesterday)!)) != nil,
              "停在今天，月历上标出有安排的日子")
        await pause(0.5)
        shot("13a-日程")
        vc.collectionView.scrollToItem(at: IndexPath(item: 0, section: vc.collectionView.numberOfSections - 1), at: .bottom, animated: false)
        await pause(0.3)
        check(vc.collectionView.numberOfSections == 4 && row("有空再说") != nil, "今天的、过期没做完的、没排日期的各一段", "\(vc.collectionView.numberOfSections) 段")
        check(text("昨天没做的")?.contains("极限复习") != false, "小字写着哪天、哪份计划", text("昨天没做的") ?? "")

        // 打勾
        let first = ws.scheduleItems(from: today, to: today)[0]
        vc.setDone(first.id, true)
        check(ws.scheduleItem(id: first.id)?.isDone == true, "打勾落库")
        vc.setDone(first.id, false)

        // 一件事：改时间 / 时长不动、写做得怎样、点说明里的链接
        vc.open(ws.scheduleItem(id: first.id)!)
        func editor() -> ScheduleItemViewController? { split.detailTop as? ScheduleItemViewController }
        guard await wait(5, { editor()?.view.window != nil }), let ed = editor() else { check(false, "打开一件事"); return }
        await pause(0.4)
        check(ed.titleField.text == "看第一章" && ed.timeSwitch.isOn && !ed.datePicker.isHidden, "一件事的内容都在")
        shot("13b-一件事")
        ed.titleField.text = "看第一章（改）"
        ed.timePicker.date = ScheduleDay.calendar.startOfDay(for: .now).addingTimeInterval(20.5 * 3600)
        ed.controlChanged()
        let saved = ws.scheduleItem(id: first.id)
        check(saved?.title == "看第一章（改）" && saved?.startMin == 20 * 60 + 30 && saved?.durationMin == 50 && saved?.planId == plan.id, "改完就存，别的不动", "\(saved?.startMin ?? -1)")
        ed.resultView.text = "做了一半"
        ed.textViewDidChange(ed.resultView)
        check(await wait(3) { ws.scheduleItem(id: first.id)?.result == "做了一半" }, "做得怎样：停手就存")
        ed.dateSwitch.isOn = false
        ed.controlChanged()
        check(ws.scheduleItem(id: first.id)?.day == "" && ed.datePicker.isHidden, "不排日期")
        split.open(LinkTarget.document(id: ws.documents.first!.id, page: 4))
        check(await wait(8) { split.reader?.reader != nil } && split.detailStack.first === vc, "从说明里的链接打开书：日程留在底下")
        await pause(0.6)
        split.openSchedule()
        check(await wait { split.detailTop === vc && ws.readers.tabs.isEmpty }, "再点日程：回到日程，书合上了")
        await pause(0.4)

        // 新的一件
        let new = ScheduleItemViewController(workspace: ws, newOn: tomorrow)
        new.loadViewIfNeeded()
        new.titleField.text = "手机上加的"
        new.add()
        check(ws.scheduleItems(from: tomorrow, to: tomorrow).map(\.title) == ["明天的", "手机上加的"], "加一件：排在那天最后")
        vc.select(tomorrow)
        check(await wait { row("手机上加的") != nil || vc.collectionView.numberOfItems(inSection: 1) == 2 }, "列表跟着换到那天")
        // 删除：整份计划进回收站
        let trash = ws.folder.map { Trash.scan(in: $0).count } ?? -1
        try ws.trashSchedule(planIds: [plan.id], itemIds: [])
        check(ws.scheduleItem(id: first.id) == nil && (ws.folder.map { Trash.scan(in: $0).count } ?? -1) == trash + 1, "删掉计划：名下的事一起进回收站")
        check(await wait { vc.collectionView.numberOfItems(inSection: 1) == 1 }, "列表跟着少")
        await pause(0.3)
    }
}
#endif
