import Foundation

/// 「内存为准、增量落库」里**确认写进库的样子**（清理方案 P0-3 / T2）。
///
/// 用法：内存列表一变 → `diff(current)` 得出要写 / 要删的 → 交给库 → `commit(diff, failed:)` 只把**写成功的**记进来。
/// 没写成的留在差异里，下一次 `diff` 还会出现、再写一次。原来写完无条件把快照换成内存列表，
/// 写失败（盘满、卷被拔、库拒收）的那条从此比不出差异、永远不补写，下次打开就没了。
///
/// 🔴 从库里装载时**先 `load`、再给内存列表赋值**：列表一赋值就会触发对账，快照若还是上一篇的，
/// 会把上一篇的行当成「没了」去删库。
public struct PersistedList<Item: Identifiable & Equatable> {
    /// id → 库里的样子
    public private(set) var saved: [Item.ID: Item] = [:]

    public init() {}

    /// 换成刚从库里读出来的样子。同一个 id 出现多次时以后出现的为准（库里的坏数据不该让 App 崩）。
    public mutating func load(_ items: [Item]) {
        saved = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
    }

    public mutating func clear() { saved = [:] }

    /// 单条：查库里的样子；赋值 = 记成「库里就是这样」（后台读进来的行），赋 nil = 不再管它（按页淘汰出内存的笔迹）。
    public subscript(id: Item.ID) -> Item? {
        get { saved[id] }
        set { saved[id] = newValue }
    }

    /// 把快照里的每一条换个样子（返回 nil 的不动）：分页画板插 / 删页时整体平移，快照跟着平移，免得被当成「变了」重写一遍。
    public mutating func transform(_ f: (Item) -> Item?) {
        for (id, item) in saved { if let moved = f(item) { saved[id] = moved } }
    }

    public func diff(_ current: [Item]) -> SnapshotDiff<Item> { SnapshotDiff(current: current, saved: saved) }

    /// 库里被别处改过（别的设备同步过来、回收站放回）时：库里的新样子 [loaded] 和快照不一样，**且**内存列表 [current]
    /// 没有还没落库的改动 → 换上快照、返回 true（调用方随后把内存列表也换成 [loaded]）；否则不动、返回 false。
    /// 本机正在改、还没对账完的优先：这一轮不换，免得把用户刚写的冲掉（清理方案 64.1，原来六类各写一遍这个判断）。
    public mutating func reloadIfClean(_ loaded: [Item], current: [Item]) -> Bool {
        guard !isClean(loaded), isClean(current) else { return false }
        load(loaded)
        return true
    }

    /// 内存列表和库里的样子一致（没有要写的）。
    public func isClean(_ current: [Item]) -> Bool { diff(current).isEmpty }

    /// 写完之后：[diff] 里除了 [failed] 的都记成已写；[failed] 里的保持原来的样子，下次 `diff` 还在。
    public mutating func commit(_ diff: SnapshotDiff<Item>, failed: Set<Item.ID> = []) {
        for item in diff.changed where !failed.contains(item.id) { saved[item.id] = item }
        for g in diff.gone where !failed.contains(g.id) { saved[g.id] = nil }
    }

    /// 没写成的条数和第一个错误（调用方记日志、报给用户）。
    public struct Failure: Error {
        public let count: Int
        public let first: Error
    }

    /// 逐条写：变了的交给 [upsert]，没了的交给 [delete]（带快照里的旧值）；抛错的那条不记进来、下次再写。
    /// 全部写成返回 nil。
    @discardableResult
    public mutating func write(_ current: [Item], upsert: (Item) throws -> Void,
                               delete: (Item.ID, Item) throws -> Void) -> Failure? {
        let d = diff(current)
        guard !d.isEmpty else { return nil }
        var failed = Set<Item.ID>(), first: Error?
        for item in d.changed {
            do { try upsert(item) } catch { failed.insert(item.id); first = first ?? error }
        }
        for g in d.gone {
            do { try delete(g.id, g.old) } catch { failed.insert(g.id); first = first ?? error }
        }
        commit(d, failed: failed)
        return first.map { Failure(count: failed.count, first: $0) }
    }
}
