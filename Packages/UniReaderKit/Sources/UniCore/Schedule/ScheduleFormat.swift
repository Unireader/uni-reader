import Foundation
import UniStore

/// 日程界面共用的日期文字（随系统语言）。2026-12-06 从 `ScheduleMonthView.swift` 拆出来进 `UniCore`（清理方案 §2.3 第 6 条：
/// Inspector「今天」页也用它），模块测试 `ScheduleFormatTests`。
public enum ScheduleFormat {
    /// 星期的短名，按一周从哪天起排好（「一 二 三 …」/「Mon Tue …」）。
    public static func weekdaySymbols(firstWeekday: Int) -> [String] {
        let cal = Calendar.current
        let s = cal.locale?.language.languageCode?.identifier == "zh"
            ? cal.veryShortStandaloneWeekdaySymbols : cal.shortStandaloneWeekdaySymbols
        guard s.count == 7 else { return s }
        let k = (firstWeekday - 1 + 7) % 7
        return Array(s[k...] + s[..<k])
    }

    private static func formatter(_ template: String) -> DateFormatter {
        let f = DateFormatter()
        f.calendar = ScheduleDay.calendar
        f.timeZone = .current
        f.setLocalizedDateFormatFromTemplate(template)
        return f
    }
    private static let monthF = formatter("yyyyMMMM")
    private static let dayF = formatter("MMMdEEEE")
    private static let dayYearF = formatter("yyyyMMMdEEEE")
    private static let shortF = formatter("MMMd")
    private static let timeF: DateFormatter = {
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = .none
        return f
    }()

    /// 「2026年11月」
    public static func month(_ m: String) -> String {
        ScheduleDay.date(m + "-01").map { monthF.string(from: $0) } ?? m
    }

    /// 「11月14日 星期五」（不是今年的带上年份）。
    public static func day(_ d: String, today: String = ScheduleDay.today()) -> String {
        guard let date = ScheduleDay.date(d) else { return d }
        return (d.prefix(4) == today.prefix(4) ? dayF : dayYearF).string(from: date)
    }

    /// 「今天」「明天」「昨天」，其余「11月14日」。
    static func relativeDay(_ d: String, today: String = ScheduleDay.today()) -> String {
        if d.isEmpty { return L("No Date") }
        switch ScheduleDay.days(from: today, to: d) {
        case 0?: return L("Today")
        case 1?: return L("Tomorrow")
        case .some(-1): return L("Yesterday")
        default: return ScheduleDay.date(d).map { shortF.string(from: $0) } ?? d
        }
    }

    /// 时长：「30 分钟」「1 小时 30 分钟」。
    public static func duration(_ minutes: Int) -> String {
        guard minutes > 0 else { return "" }
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return String(format: L("%d min"), m) }
        return m == 0 ? String(format: L("%d hr"), h) : String(format: L("%d hr %d min"), h, m)
    }

    /// 「挪到」菜单里的几个日子：今天、明天、后天、下周一（今天就是周一时 = 七天后）。
    public static func moveTargets(today: String) -> [(title: String, day: String)] {
        var out: [(title: String, day: String)] = []
        for (n, title) in [(0, L("Today")), (1, L("Tomorrow")), (2, L("The Day After Tomorrow"))] {
            if let d = ScheduleDay.adding(n, to: today) { out.append((title, d)) }
        }
        if let wd = ScheduleDay.weekday(today) {
            let n = (2 - wd + 7) % 7
            if let d = ScheduleDay.adding(n == 0 ? 7 : n, to: today) { out.append((L("Next Monday"), d)) }
        }
        return out
    }

    /// 做完的时间：「11月14日 11:20」。
    public static func doneAt(_ date: Date) -> String {
        shortF.string(from: date) + " " + timeF.string(from: date)
    }

    /// 一件事下面那行小字：时间 · 时长 · 计划名（有哪样写哪样）。
    public static func subtitle(_ m: LibScheduleItem, planTitle: String?, showDay: Bool, today: String) -> String {
        var parts: [String] = []
        if showDay { parts.append(relativeDay(m.day, today: today)) }
        if let t = ScheduleTime.string(m.startMin) { parts.append(t) }
        if m.durationMin > 0 { parts.append(duration(m.durationMin)) }
        if let p = planTitle, !p.isEmpty { parts.append(p) }
        return parts.joined(separator: " · ")
    }
}
