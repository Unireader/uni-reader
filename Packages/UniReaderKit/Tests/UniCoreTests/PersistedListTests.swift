import Foundation
import Testing
@testable import UniCore

/// 「内存为准、增量落库」的快照（清理方案 P0-3）：只有写成功的才记成已存，没写成的下次还在差异里。
@Suite struct PersistedListTests {
    struct Item: Identifiable, Equatable {
        let id: Int
        var text: String
    }
    struct Refused: Error {}

    @Test func diffFindsNewChangedAndGone() {
        var list = PersistedList<Item>()
        list.load([Item(id: 1, text: "a"), Item(id: 2, text: "b")])
        let d = list.diff([Item(id: 1, text: "a"), Item(id: 2, text: "B"), Item(id: 3, text: "c")])
        #expect(d.changed.map(\.id) == [2, 3], "改了的与新加的，按当前列表的顺序")
        #expect(d.gone.isEmpty)
        let d2 = list.diff([Item(id: 2, text: "b")])
        #expect(d2.changed.isEmpty && d2.goneIDs == [1])
        #expect(d2.gone.first?.old == Item(id: 1, text: "a"), "要删的带着库里的旧值")
        #expect(list.isClean([Item(id: 2, text: "b"), Item(id: 1, text: "a")]), "顺序不同不算变")
    }

    @Test func failedItemsStayInTheNextDiff() {
        var list = PersistedList<Item>()
        list.load([Item(id: 9, text: "old")])
        let current = [Item(id: 1, text: "a"), Item(id: 2, text: "b"), Item(id: 3, text: "c")]
        // 第 2 条写失败，id 9 删失败
        let failure = list.write(current, upsert: { if $0.id == 2 { throw Refused() } },
                                 delete: { id, _ in if id == 9 { throw Refused() } })
        #expect(failure?.count == 2 && failure?.first is Refused)
        #expect(list[1] != nil && list[3] != nil, "写成的记成已存")
        #expect(list[2] == nil, "没写成的不算已存")
        #expect(list[9] == Item(id: 9, text: "old"), "没删成的还当它在库里")
        let next = list.diff(current)
        #expect(next.changed.map(\.id) == [2] && next.goneIDs == [9], "下一次对账还会再写它们")

        // 这次都写成了
        #expect(list.write(current, upsert: { _ in }, delete: { _, _ in }) == nil)
        #expect(list.isClean(current))
    }

    @Test func commitWithFailedIdsFromABatch() {
        var list = PersistedList<Item>()
        let current = [Item(id: 1, text: "a"), Item(id: 2, text: "b")]
        let d = list.diff(current)
        list.commit(d, failed: [1])
        #expect(list[1] == nil && list[2] == Item(id: 2, text: "b"))
        #expect(list.diff(current).changed.map(\.id) == [1])
    }

    @Test func loadKeepsTheLastOfDuplicateIdsInsteadOfCrashing() {
        var list = PersistedList<Item>()
        list.load([Item(id: 1, text: "first"), Item(id: 1, text: "second")])
        #expect(list[1]?.text == "second")
    }

    @Test func transformMovesSavedItems() {
        var list = PersistedList<Item>()
        list.load([Item(id: 1, text: "p1"), Item(id: 2, text: "p2")])
        list.transform { $0.id == 2 ? Item(id: 2, text: "p3") : nil }
        #expect(list[1]?.text == "p1" && list[2]?.text == "p3")
    }
}
