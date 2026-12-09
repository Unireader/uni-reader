import Foundation

/// 工作区开着时「什么时候推」（方案 `SERVER-MODE-PLAN.md §4.3`；用户定「在线时改完停 2 秒推送」）。
/// 纯值类型：App 的同步调度 `ServerSyncCoordinator` 每秒喂一次「这条库连接累计改过多少行」和现在的时刻，它回答推不推；
/// 推的时候问它要不要比对库（清理方案 63.8 / `data-sync-server.md` F.5：原来这几个数散在调度器的会话里，没法测）。
///
/// 规矩：
/// - 本机有改动、**停手满 2 秒**、离上次推送**满 5 秒** → 推（全量比对要读全库，别太勤）；
/// - 离上次推送**满 60 秒** → 兜底推一次（主要为笔记文件：外部编辑器改的不经过库）；
/// - 库自上次推完没改过（`dbPending` 为假）时，兜底 / 切到别的 App 这种「顺手推」只推笔记文件，不比对库；
/// - 同步自己写进库的（拉下来的行、记基线）不算本机改动（`absorbOwnWrites`）。
public struct PushSchedule: Equatable, Sendable {
    static let quietBeforePush: TimeInterval = 2
    static let minPushInterval: TimeInterval = 5
    static let heartbeat: TimeInterval = 60

    /// 上次看到的「连接累计改过的行数」（`SQLiteDB.totalChanges`）：变了 = 本机改了东西。
    private(set) var seenChanges: Int
    /// 本机最后一次改动的时刻；nil = 没有待推的。
    private(set) var dirtyAt: Date?
    /// 库里可能有还没推上去的改动（库改过、或上次比对 / 推送没走完）。
    private(set) var dbPending = true
    private(set) var lastPush = Date.distantPast

    /// 刚开工作区：上次推送算作很久以前，**第一次 `tick` 就推**（每分钟兜底那一条先满足），把上次没推出去的送上去；库要比对一次。
    /// （原来的注释写「停手 2 秒后推」，实际一直是第一秒就推，2026-12-09 由 `PushScheduleTests` 测出、按实际改了说法。）
    public init(changes: Int, now: Date) {
        seenChanges = changes
        dirtyAt = now
    }

    /// 笔记正文存盘了（文件改动不经过库，单独记一笔）。
    public mutating func noteSaved(at now: Date) { dirtyAt = now }

    /// 每秒一次：要不要推。
    public mutating func tick(changes: Int, now: Date) -> Bool {
        if changes != seenChanges {
            seenChanges = changes
            dirtyAt = now
            dbPending = true
        }
        let quiet = dirtyAt.map { now.timeIntervalSince($0) >= Self.quietBeforePush } ?? false
        let sinceLast = now.timeIntervalSince(lastPush)
        return (quiet && sinceLast >= Self.minPushInterval) || sinceLast >= Self.heartbeat
    }

    /// 开始推。返回这次要不要比对库：`onlyIfPending`（兜底 / 切到别的 App）时库没改过就不比；用户手点、关工作区照旧比。
    public mutating func beginPush(changes: Int, now: Date, onlyIfPending: Bool) -> Bool {
        dirtyAt = nil
        lastPush = now
        if changes != seenChanges {   // 上一次 tick 之后才改的
            seenChanges = changes
            dbPending = true
        }
        return !onlyIfPending || dbPending
    }

    /// 库这边推完了（或比对下来没东西）。推送途中又改了的，下一次 `tick` 看到改动数变了会再标上。
    public mutating func finishedDatabasePush() { dbPending = false }

    /// 同步自己往库里写了 [rows] 行（应用拉下来的行、记基线）：不算本机改动。
    public mutating func absorbOwnWrites(_ rows: Int) { seenChanges += rows }
}
