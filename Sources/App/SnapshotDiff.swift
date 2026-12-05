import Foundation

/// 「内存为准、增量落库」的对账：当前列表和上次落库时的快照比，得出要写的（新加的 / 变了的）和要删的（快照里有、现在没了）。
/// 比的是整个值（笔迹改了一个点也算变了）。笔迹、草稿纸笔迹、画板笔迹共用（`DocTabModel.persistInk` 等）。
struct SnapshotDiff<Item: Identifiable & Equatable> {
    /// 新加的或变了的，按当前列表的顺序。
    let changed: [Item]
    /// 快照里有、当前列表里没了的 id。
    let gone: [Item.ID]

    init(current: [Item], persisted: [Item.ID: Item]) {
        changed = current.filter { persisted[$0.id] != $0 }
        let ids = Set(current.map(\.id))
        gone = persisted.keys.filter { !ids.contains($0) }
    }

    var isEmpty: Bool { changed.isEmpty && gone.isEmpty }
    /// 要写 + 要删一共几条。
    var count: Int { changed.count + gone.count }

    /// 写完之后的新快照（id 重复 = 上游的错，照旧当场崩，别悄悄吞掉）。
    static func snapshot(_ current: [Item]) -> [Item.ID: Item] {
        Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
    }
}
