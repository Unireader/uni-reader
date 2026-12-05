import Foundation
import Testing
@testable import UniCore
import UniStore

/// 日程页右边那张表的行（清理方案 P0-12）：「小字写不写日子」建行时一次定好，行高和格子都看它；过期规则只有一份。
@Suite struct ScheduleRowsTests {
    private let today = "2026-12-06"

    private func item(_ title: String, day: String, done: Bool = false, id: String = UUID().uuidString) -> LibScheduleItem {
        LibScheduleItem(id: id, planId: "", title: title, detail: "", day: day, startMin: -1, durationMin: 0,
                        doneAt: done ? Date(timeIntervalSince1970: 1_700_000_000) : nil, result: "", seq: 1, agent: "",
                        createdAt: Date(timeIntervalSince1970: 1_700_000_000), updatedAt: Date(timeIntervalSince1970: 1_700_000_000))
    }

    private func showDay(_ rows: [ScheduleRow], _ title: String) -> Bool? {
        for r in rows { if case .item(let m, let s) = r, m.title == title { return s } }
        return nil
    }

    @Test func aPastDaysUnfinishedItemsShowTheirDay() {
        let rows = ScheduleRows.build(day: "2026-12-05", today: today,
                                      dayItems: [item("没做完", day: "2026-12-05"), item("做完了", day: "2026-12-05", done: true)],
                                      overdue: [item("更早没做完", day: "2026-12-01")], undated: [])
        #expect(showDay(rows, "没做完") == true, "过去某天没做完的：写上是哪天（这一条原来行高没算上）")
        #expect(showDay(rows, "做完了") == false)
        #expect(showDay(rows, "更早没做完") == nil, "不是今天：不列过期那一段")
    }

    @Test func todayListsOverdueAndUndatedSections() {
        let rows = ScheduleRows.build(day: today, today: today, dayItems: [],
                                      overdue: [item("更早没做完", day: "2026-12-01")], undated: [item("没排日期", day: "")])
        #expect(rows.count == 5)
        #expect(rows.first == .empty(L("Nothing planned for this day.")))
        #expect(rows[1] == .header(String(format: L("Overdue (%d)"), 1)))
        #expect(showDay(rows, "更早没做完") == true)
        #expect(rows[3] == .header(String(format: L("No Date (%d)"), 1)))
        #expect(showDay(rows, "没排日期") == false)
    }

    @Test func isOverdueMatchesTheLibraryQuery() throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sched-rows-\(UInt64.random(in: 0..<1_000_000_000))")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let store = try LibraryStore(workspaceFolder: tmp)
        defer { store.close() }
        let items = [
            item("昨天没做", day: "2026-12-05"), item("昨天做了", day: "2026-12-05", done: true), item("今天没做", day: today),
            item("明天", day: "2026-12-07"), item("没排日期", day: ""), item("上个月没做", day: "2026-11-30"),
            item("去年做了", day: "2025-12-06", done: true),
        ]
        try store.upsertScheduleItems(items)
        let fromSQL = Set(try store.overdueScheduleItems(before: today).map(\.title))
        let fromRule = Set(items.filter { $0.isOverdue(today: today) }.map(\.title))
        #expect(fromSQL == fromRule, "库里的查询与 isOverdue 同一条规矩")
        #expect(fromRule == ["昨天没做", "上个月没做"])
    }
}
