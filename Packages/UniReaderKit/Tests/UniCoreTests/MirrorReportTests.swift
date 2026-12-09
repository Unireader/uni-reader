import Foundation
import Testing
@testable import UniCore
@testable import UniStore
import UniSync

/// 离线副本报告的文字在 App 一侧拼（清理方案 P0-23）：Store 层的 `MirrorDiff.Conflict` 只给结构化结果（哪类、保留了哪边、凭哪个时间戳），
/// 这里把它说成人话。包测试里 `L()` 返回英文原文；中文在 App 的 `zh-Hans.lproj`。报告其余部分的回归测试在 `UniStoreTests/MirrorDiffTests`。
@Suite struct MirrorReportTests {
    private func conflict(_ kind: MirrorDiff.ConflictKind, kept: MirrorDiff.Side, stamp: String? = nil) -> MirrorDiff.Conflict {
        MirrorDiff.Conflict(table: "note", rowId: "N1", kind: kind, kept: kept, keptStamp: stamp)
    }

    @Test func eachConflictSaysWhichCopyWasKept() {
        #expect(MirrorReport.conflictNote(conflict(.deleteVsEdit, kept: .source)) == "Deleted on this Mac and changed on the drive; kept the drive’s copy")
        #expect(MirrorReport.conflictNote(conflict(.deleteVsEdit, kept: .mirror)) == "Deleted on the drive and changed on this Mac; kept this Mac’s copy")
        #expect(MirrorReport.conflictNote(conflict(.bothModified, kept: .mirror, stamp: "2026-09-01T08:00:00.000Z"))
                == "Changed on both sides; kept the newer copy (2026-09-01T08:00:00.000Z)", "按时间戳决出来的：点名保留的那份")
        #expect(MirrorReport.conflictNote(conflict(.bothModified, kept: .source))
                == "Changed on both sides and this table has no timestamp to compare; kept the drive’s copy")
    }

    @Test func conflictLinesNameTheBookAndPageWithoutFragments() {
        var plan = MirrorDiff.Plan()
        plan.conflicts = [conflict(.bothModified, kept: .mirror, stamp: "t"),
                          MirrorDiff.Conflict(table: "meta", rowId: "workspace_name", kind: .bothModified, kept: .source)]
        let lines = MirrorReport.conflictLines(plan, titles: [:])
        #expect(lines.allSatisfy { !$0.hasPrefix(":") && !$0.hasPrefix(" ") }, "查不到书名 / 页码时不拼出断头句：\(lines)")
        #expect(lines.contains { $0.hasPrefix("Workspace Settings: ") }, "按表名说：\(lines)")
    }

    /// 每张同步的表都有人话（清理方案 63.7）：表名原样显示给用户的事出过（`MirrorReport.tableName` 的注释）；
    /// 服务器同步原来另有一份说法，缺 Agent / 日程 / 网页这几张。加了同步的表忘了起名，这里就不过。
    @Test func everySyncedTableHasAnEverydayName() {
        let tables = MirrorFp.specs.map(\.table) + SyncRows.channelTables.sorted()
        for t in tables {
            #expect(MirrorReport.tableName(t) != t, "\(t) 没有人话")
        }
        #expect(MirrorReport.tableName("no_such_table") == "no_such_table", "不认识的表照原样（至少不是空的）")
    }
}
