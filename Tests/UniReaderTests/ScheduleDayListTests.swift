import AppKit
import XCTest
@testable import UniReader
import UniCore
import UniStore

/// 日程页右边那张表：一行有小字（时间 · 时长 · 计划，过期的还写哪天）就得是两行的高度（清理方案 P0-12）。
/// 原来行高按「这一段要不要写日子」算，建行时又多看一条「过期没做完」：看过去某天时，没做完的事项小字写上了「昨天」，
/// 行高却按一行算，第二行被截掉。
final class ScheduleDayListTests: XCTestCase {
    private func item(_ title: String, day: String, done: Bool = false, startMin: Int = -1) -> LibScheduleItem {
        LibScheduleItem(id: UUID().uuidString, planId: "", title: title, detail: "", day: day, startMin: startMin, durationMin: 0,
                        doneAt: done ? Date() : nil, result: "", seq: 1, agent: "", createdAt: Date(), updatedAt: Date())
    }

    /// 这一行的高度、小字（cell 里除标题外的那段文字）。
    @MainActor private func rendered(_ list: ScheduleDayList, _ row: Int, title: String) -> (height: CGFloat, subtitle: String) {
        let table = NSTableView()
        let h = list.tableView(table, heightOfRow: row)
        let cell = list.tableView(table, viewFor: nil, row: row)
        let sub = cell.map(ViewTree.texts)?.filter { $0 != title }.joined() ?? ""
        return (h, sub)
    }

    @MainActor func testRowsWithASubtitleAreTwoLinesTall() {
        let today = "2026-12-06", yesterday = "2026-12-05"
        let list = ScheduleDayList(frame: NSRect(x: 0, y: 0, width: 320, height: 400))
        let rows = ScheduleRows.build(day: yesterday, today: today,
                                      dayItems: [item("没做完", day: yesterday), item("做完了", day: yesterday, done: true),
                                                 item("定了时间", day: yesterday, done: true, startMin: 9 * 60)],
                                      overdue: [], undated: [item("没排日期", day: "")])
        list.show(rows, planTitles: [:], today: today, select: nil)
        var checked = 0
        for (i, r) in rows.enumerated() {
            guard case .item(let m, _) = r else { continue }
            let (h, sub) = rendered(list, i, title: m.title)
            XCTAssertEqual(h, sub.isEmpty ? 30 : 42, "「\(m.title)」：小字「\(sub)」与行高 \(h) 对得上")
            checked += 1
        }
        XCTAssertEqual(checked, 4)
        let past = rendered(list, 0, title: "没做完")
        XCTAssertFalse(past.subtitle.isEmpty, "过去某天没做完的：小字写上是哪天（标出过期）")
        XCTAssertEqual(past.height, 42, "…行高也按两行算，第二行不被截掉")
    }
}
