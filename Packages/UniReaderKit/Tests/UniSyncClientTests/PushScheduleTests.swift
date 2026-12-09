import Foundation
import Testing
@testable import UniSyncClient

/// 工作区开着时「什么时候推」（`PushSchedule`，清理方案 63.8 / `data-sync-server.md` F.5）。
/// 盯的事：停手 2 秒才推、两次推送至少隔 5 秒、60 秒兜底、库没改过时兜底只推笔记不比对库、同步自己写的不算本机改动。
@Suite struct PushScheduleTests {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }
    // `#expect` 里不能直接调 mutating 方法，经这两个转一下
    private func tick(_ p: inout PushSchedule, _ changes: Int, _ s: TimeInterval) -> Bool { p.tick(changes: changes, now: at(s)) }
    private func begin(_ p: inout PushSchedule, _ changes: Int, _ s: TimeInterval, onlyIfPending: Bool) -> Bool {
        p.beginPush(changes: changes, now: at(s), onlyIfPending: onlyIfPending)
    }

    @Test func pushesOnTheFirstTickAfterOpening() {
        var p = PushSchedule(changes: 10, now: t0)
        #expect(tick(&p, 10, 1), "刚开工作区：上次推送算作很久以前，第一次 tick 就推（把上次没推出去的送上去）")
        #expect(begin(&p, 10, 1, onlyIfPending: true), "刚开工作区：库要比对一次")
        p.finishedDatabasePush()
        #expect(!tick(&p, 10, 2), "推过之后：没改动就不再推")
    }

    @Test func waitsForTheUserToStopTyping() {
        var p = PushSchedule(changes: 0, now: t0)
        _ = begin(&p, 0, 0, onlyIfPending: false)
        p.finishedDatabasePush()
        #expect(!tick(&p, 0, 10), "没改过：不推")
        #expect(!tick(&p, 1, 11), "刚改")
        #expect(!tick(&p, 2, 12), "接着改：停手时间从头算")
        #expect(!tick(&p, 2, 13), "停了 1 秒")
        #expect(tick(&p, 2, 14), "停满 2 秒 → 推")
    }

    @Test func keepsAtLeastFiveSecondsBetweenPushes() {
        var p = PushSchedule(changes: 0, now: t0)
        _ = begin(&p, 0, 0, onlyIfPending: false)
        p.finishedDatabasePush()
        #expect(!tick(&p, 1, 1))
        #expect(!tick(&p, 1, 3), "停满 2 秒了，但离上次推送才 3 秒")
        #expect(!tick(&p, 1, 4.9))
        #expect(tick(&p, 1, 5), "满 5 秒")
    }

    @Test func heartbeatEveryMinuteOnlyComparesTheDatabaseIfItChanged() {
        var p = PushSchedule(changes: 0, now: t0)
        _ = begin(&p, 0, 0, onlyIfPending: false)
        p.finishedDatabasePush()
        #expect(!tick(&p, 0, 59))
        #expect(tick(&p, 0, 60), "满 60 秒兜底（为笔记文件）")
        #expect(!begin(&p, 0, 60, onlyIfPending: true), "库没改过：兜底不比对库")
        #expect(begin(&p, 0, 61, onlyIfPending: false), "用户手点 / 关工作区：照旧比对")
    }

    @Test func aChangeAfterTheLastTickStillCounts() {
        var p = PushSchedule(changes: 0, now: t0)
        _ = begin(&p, 0, 0, onlyIfPending: false)
        p.finishedDatabasePush()
        #expect(begin(&p, 3, 1, onlyIfPending: true), "推之前刚改的（tick 还没看到）：要比对")
        #expect(p.dirtyAt == nil && p.lastPush == at(1))
    }

    @Test func syncsOwnWritesAreNotLocalChanges() {
        var p = PushSchedule(changes: 100, now: t0)
        _ = begin(&p, 100, 0, onlyIfPending: false)
        p.finishedDatabasePush()
        p.absorbOwnWrites(25)       // 拉下来 25 行写进库
        #expect(!tick(&p, 125, 10), "同步自己写的不算本机改动：不标脏")
        #expect(!p.dbPending)
        #expect(!tick(&p, 126, 11) && p.dbPending, "用户再改一行：标脏")
    }

    @Test func savingANoteFileMarksDirtyWithoutTheDatabase() {
        var p = PushSchedule(changes: 0, now: t0)
        _ = begin(&p, 0, 0, onlyIfPending: false)
        p.finishedDatabasePush()
        p.noteSaved(at: at(10))
        #expect(tick(&p, 0, 12), "笔记存盘后停满 2 秒 → 推")
        #expect(!begin(&p, 0, 12, onlyIfPending: true), "库没改：只推笔记文件")
    }
}
