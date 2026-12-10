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
}
#endif
