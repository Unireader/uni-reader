import Foundation
import UniCore
import UniStore

// 「内存为准、增量落库」写完之后怎么记账（清理方案 P0-3）：只有写成功的记进已落库快照（`PersistedList`），
// 没写成的留在差异里、下一次改动时再写，同时记日志。报给用户随 P0-7（统一的出错提示）。

/// 一批写（一个事务）的结果记进快照：单条被拒的（[write] 返回的 id → 原因）、整批没写成的（[write] 抛错）都留在差异里。
@MainActor
func commitBatch<Item>(_ list: inout PersistedList<Item>, _ diff: SnapshotDiff<Item>, what: String,
                       write: () throws -> [Item.ID: Error]) {
    do {
        let failed = try write()
        list.commit(diff, failed: Set(failed.keys))
        if let e = failed.values.first { logPersistFailure(what, count: failed.count, e) }
    } catch {
        logPersistFailure(what, count: diff.count, error)
    }
}

/// 逐条写的结果（`PersistedList.write` 返回的）记日志。
func logPersistFailure<Item>(_ what: String, _ failure: PersistedList<Item>.Failure?) {
    guard let failure else { return }
    logPersistFailure(what, count: failure.count, failure.first)
}

func logPersistFailure(_ what: String, count: Int, _ error: Error) {
    Probe.hit("persist.failed", count)
    var why = "\(error)"
    if case SQLiteError.closed = error { why = "库已经关了（关工作区之后还有写）" }
    DiagLog.ws("[PERSIST] \(what)：\(count) 条没写成，留到下次改动时再写：\(why)")
}
