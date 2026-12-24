import Foundation
import UniStore

extension LibScheduleItem {
    /// 过期没做完：排了日子、在今天之前、还没打勾。🔴 与 `LibraryStore.overdueScheduleItems` 的 SQL 同一条规矩
    /// （`ScheduleRowsTests` 拿同一批数据核对两边一致）。
    public func isOverdue(today: String) -> Bool { !isDone && !day.isEmpty && day < today }
}

/// 日程页右边那张表的一行（`SCHEDULE-PLAN.md §4.2`）。
public enum ScheduleRow: Equatable {
    case header(String)
    /// `showDay`：小字里要不要写是哪天（「昨天」「11月14日」）。**建行时一次定好**，行高和格子都只看它（清理方案 P0-12）。
    case item(LibScheduleItem, showDay: Bool)
    case empty(String)
}

public enum ScheduleRows {
    /// 选中那一天的事项（没有就一行「这天没有安排」）；看的是今天时，下面再列「过期没做完」；最后是「没排日期」。
    /// 写日子的：过期没做完的那一段，以及选中的那天本身已经过去、事项又没做完的（标出它过期了）。
    /// 原来行高只看前一条、建格子时两条都看：看过去某天时没做完的事项小字写了「昨天」，行高却按一行算，第二行被截掉。
    public static func build(day: String, today: String, dayItems: [LibScheduleItem],
                             overdue: [LibScheduleItem], undated: [LibScheduleItem]) -> [ScheduleRow] {
        var rows: [ScheduleRow] = []
        if dayItems.isEmpty {
            rows.append(.empty(L("Nothing planned for this day.")))
        } else {
            rows += dayItems.map { .item($0, showDay: $0.isOverdue(today: today)) }
        }
        if day == today, !overdue.isEmpty {
            rows.append(.header(String(format: L("Overdue (%d)"), overdue.count)))
            rows += overdue.map { .item($0, showDay: true) }
        }
        if !undated.isEmpty {
            rows.append(.header(String(format: L("No Date (%d)"), undated.count)))
            rows += undated.map { .item($0, showDay: false) }
        }
        return rows
    }
}
