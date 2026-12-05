import Foundation

/// 当前列表和上次落库时的快照比，得出要写的（新加的 / 变了的）和要删的（快照里有、现在没了）。
/// 比的是整个值（笔迹改了一个点也算变了）。由 `PersistedList.diff` 产出，写完交回 `PersistedList.commit`。
public struct SnapshotDiff<Item: Identifiable & Equatable> {
    /// 新加的或变了的，按当前列表的顺序。
    public let changed: [Item]
    /// 快照里有、当前列表里没了的：id 与快照里的旧值（删的时候有的要用旧值，比如图片笔记要对账它指向的那张图）。
    public let gone: [(id: Item.ID, old: Item)]

    public init(current: [Item], saved: [Item.ID: Item]) {
        changed = current.filter { saved[$0.id] != $0 }
        let ids = Set(current.map(\.id))
        gone = saved.filter { !ids.contains($0.key) }.map { (id: $0.key, old: $0.value) }
    }

    public var isEmpty: Bool { changed.isEmpty && gone.isEmpty }
    /// 要写 + 要删一共几条。
    public var count: Int { changed.count + gone.count }
    /// 要删的 id。
    public var goneIDs: [Item.ID] { gone.map(\.id) }
}
