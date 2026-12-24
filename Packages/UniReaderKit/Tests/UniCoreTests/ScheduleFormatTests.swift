import Foundation
import Testing
@testable import UniCore
@testable import UniStore

/// 日程界面的日期文字（`ScheduleFormat`，清理方案 §2.3 第 6 条从月历视图文件里拆出来进 `UniCore` 后补的测试）。
/// 包测试里 `L()` 返回英文原文；日期按系统区域格式化，这里只断言不随区域变的部分。
@Suite struct ScheduleFormatTests {
    private func item(day: String, start: Int, duration: Int) -> LibScheduleItem {
        LibScheduleItem(id: "i", planId: "p", title: "复习", detail: "", day: day, startMin: start, durationMin: duration,
                        result: "", seq: 0, agent: "", createdAt: .now, updatedAt: .now)
    }

    @Test func durationReadsAsHoursAndMinutes() {
        #expect(ScheduleFormat.duration(0) == "", "没时长：不写")
        #expect(ScheduleFormat.duration(30) == "30 min")
        #expect(ScheduleFormat.duration(120) == "2 hr")
        #expect(ScheduleFormat.duration(90) == "1 hr 30 min")
    }

    @Test func relativeDayNamesTheNearDays() {
        let today = "2026-12-06"
        #expect(ScheduleFormat.relativeDay("2026-12-06", today: today) == "Today")
        #expect(ScheduleFormat.relativeDay("2026-12-07", today: today) == "Tomorrow")
        #expect(ScheduleFormat.relativeDay("2026-12-05", today: today) == "Yesterday")
        #expect(ScheduleFormat.relativeDay("", today: today) == "No Date")
        let far = ScheduleFormat.relativeDay("2026-12-20", today: today)
        #expect(!["Today", "Tomorrow", "Yesterday", "2026-12-20"].contains(far), "远一点的：按区域写成短日期（\(far)）")
    }

    @Test func subtitleJoinsWhatTheItemHas() {
        let today = "2026-12-06"
        let m = item(day: "2026-12-07", start: 9 * 60 + 30, duration: 45)
        let s = ScheduleFormat.subtitle(m, planTitle: "高数", showDay: true, today: today)
        let parts = s.components(separatedBy: " · ")
        #expect(parts.count == 4 && parts[0] == "Tomorrow" && parts[2] == "45 min" && parts[3] == "高数", "日子 · 时间 · 时长 · 计划名：\(s)")
        #expect(ScheduleFormat.subtitle(item(day: today, start: -1, duration: 0), planTitle: nil, showDay: false, today: today) == "",
                "什么都没有：空串")
    }

    @Test func weekdaySymbolsStartFromTheFirstWeekday() {
        let sunday = ScheduleFormat.weekdaySymbols(firstWeekday: 1)
        let monday = ScheduleFormat.weekdaySymbols(firstWeekday: 2)
        #expect(sunday.count == 7 && monday.count == 7)
        #expect(Array(sunday[1...] + sunday[..<1]) == monday, "从周一起 = 从周日起整体左移一格")
    }

    /// 「挪到」：下周一不会落在今天；周日的下周一是明天。
    @Test func moveTargetsNextMonday() {
        func monday(_ today: String) -> String? { ScheduleFormat.moveTargets(today: today).last?.day }
        #expect(monday("2026-12-24") == "2026-12-28")   // 周四
        #expect(monday("2026-12-28") == "2027-01-04")   // 就是周一，跨年
        #expect(monday("2026-12-27") == "2026-12-28")   // 周日
        #expect(ScheduleFormat.moveTargets(today: "2026-12-31").map(\.day) == ["2026-12-31", "2027-01-01", "2027-01-02", "2027-01-04"])
    }
}
