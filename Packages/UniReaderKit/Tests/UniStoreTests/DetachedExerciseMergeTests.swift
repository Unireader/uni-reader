import Foundation
import Testing
@testable import UniStore

/// 删 PDF 不删题（`EXERCISE-PLAN.md §33`）在合并里也要成立（清理方案 P0-35）。
///
/// 一边删了书 D（题 E 摘下来，不关联 PDF 了），另一边这期间改了 E、又做了一次。合并到删了书的那一边时，
/// E 那行还指着 D：原来被当成孤儿跳过，作答也跟着跳过——而 E 其实还在。离线副本合并完基线按副本重算，
/// 这些只在副本里有的作答下一轮就被当成「源这边删了」，静默删掉。现在：指着已删的书的题摘下来照写，作答照写。
@Suite struct DetachedExerciseMergeTests {
    private static let earlier = Date(timeIntervalSince1970: 1_800_000_000)

    private struct Fixture {
        let root: URL, source: URL, mirror: URL
        let docId: String
        let exerciseId = "E1"

        init() throws {
            root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("detach_merge_\(UInt64.random(in: 0..<1_000_000_000))")
            source = root.appendingPathComponent("源.unrd")
            mirror = root.appendingPathComponent("副本.unrd")
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            let s = try LibraryStore(workspaceFolder: source)
            docId = try s.findOrCreate(hash: "h0", title: "王道", pageCount: 100, path: "a.pdf").0.id
            try s.upsertExercise(LibExercise(id: exerciseId, documentId: docId, page: 3, seq: 0, kind: 0, number: "1", section: "",
                                             payload: Data("{}".utf8), starred: false, wrong: false, source: "",
                                             createdAt: DetachedExerciseMergeTests.earlier, updatedAt: DetachedExerciseMergeTests.earlier))
            s.close()
            _ = try MirrorSync.create(source: source, destination: mirror, documentsWithPDF: [])
        }

        func cleanUp() { try? FileManager.default.removeItem(at: root) }
    }

    /// 源那边删书：先把题摘下来（App 的 `detachExercises` 就是这么做的），再删书。
    private func deleteBookOnSource(_ fx: Fixture) throws {
        let s = try LibraryStore(workspaceFolder: fx.source)
        defer { s.close() }
        var e = try #require(try s.exercise(id: fx.exerciseId))
        e.documentId = nil
        e.page = nil
        e.updatedAt = Self.earlier.addingTimeInterval(60)
        try s.upsertExercise(e)
        try s.deleteDocument(id: fx.docId)
    }

    /// 副本这边稍后改了这道题（加标签）、又做了一次（答对，不碰错题本）。
    private func editAndAnswerOnMirror(_ fx: Fixture) throws {
        let m = try LibraryStore(workspaceFolder: fx.mirror)
        defer { m.close() }
        var e = try #require(try m.exercise(id: fx.exerciseId))
        e.tags = ["真题"]
        e.updatedAt = Self.earlier.addingTimeInterval(120)
        try m.upsertExercise(e)
        try m.recordExerciseAttempt(LibExerciseAttempt(id: "A1", exerciseId: fx.exerciseId, answer: "B", correct: true,
                                                       elapsedMs: 1000, createdAt: Self.earlier.addingTimeInterval(130)))
    }

    private func attemptIds(_ folder: URL) throws -> [String] {
        let st = try LibraryStore(workspaceFolder: folder)
        defer { st.close() }
        return try st.withMirrorDB { db in try db.query("SELECT id FROM exercise_attempt ORDER BY id") { $0.text(0) } }
    }

    @Test func mergingIntoTheSideThatDeletedTheBookKeepsTheExerciseAndItsAttempts() throws {
        let fx = try Fixture()
        defer { fx.cleanUp() }
        try deleteBookOnSource(fx)
        try editAndAnswerOnMirror(fx)

        let dry = try MirrorSync.dryRun(mirror: fx.mirror, source: fx.source)
        let r = try MirrorSync.apply(plan: dry.plan, mirror: fx.mirror, source: fx.source)
        #expect(r.orphansSkipped == 0, "题和作答都不是孤儿（跳过了 \(r.orphansSkipped) 行）")

        let s = try LibraryStore(workspaceFolder: fx.source)
        let e = try s.exercise(id: fx.exerciseId)
        s.close()
        #expect(e?.documentId == nil, "源这边那道题仍不关联 PDF")
        #expect(e?.tags == ["真题"], "副本上后改的内容合并过来了")
        #expect(try attemptIds(fx.source) == ["A1"], "副本上做的那次合并到源")

        // 下一轮：两边一致，自动推送什么都不做，副本上那次作答还在（原来会被当成「源这边删了」推掉）
        let next = try MirrorSync.autoPush(source: fx.source, mirror: fx.mirror)
        #expect(next.pendingToSource == 0)
        #expect(try attemptIds(fx.mirror) == ["A1"], "副本上的作答没被删掉")
    }

    @Test func aPulledBatchThatDeletesTheBookAndUpdatesItsExercise() throws {
        // 服务器拉取 / 服务器收推送走的也是 `MirrorApply.write`：同一批里「删书 D」和「E 的新内容（还指着 D）」「E 的作答」
        let fx = try Fixture()
        defer { fx.cleanUp() }
        let s = try LibraryStore(workspaceFolder: fx.source)
        defer { s.close() }
        var row = try #require(try s.withMirrorDB { db in try SyncRowsForTest.exerciseRow(db, id: fx.exerciseId) })
        row["tags"] = "[\"真题\"]"
        row["updated_at"] = ISO.string(Self.earlier.addingTimeInterval(120))
        let attempt: [String: Any] = ["id": "A1", "exercise_id": fx.exerciseId, "answer": "B", "correct": Int64(1),
                                      "elapsed_ms": Int64(1000), "created_at": ISO.string(Self.earlier), "source": "",
                                      "judged_by": "", "feedback": ""]
        func change(_ table: String, _ id: String, _ op: MirrorDiff.Op, _ row: [String: Any]?) -> MirrorDiff.Change {
            MirrorDiff.Change(table: table, rowId: id, op: op, side: .mirror,
                              reason: op == .delete ? .sourceDeleted : .sourceModified, row: row)
        }
        let changes = [change("document", fx.docId, .delete, nil),
                       change("exercise", fx.exerciseId, .upsert, row),
                       change("exercise_attempt", "A1", .upsert, attempt)]
        var result = MirrorApply.Result()
        try s.withMirrorDB { db in try db.transaction { try MirrorApply.write(db, changes, result: &result, side: .mirror) } }
        #expect(result.orphansSkipped == 0)
        let e = try s.exercise(id: fx.exerciseId)
        #expect(e?.documentId == nil && e?.tags == ["真题"], "题摘下来、新内容写上")
        #expect(try attemptIds(fx.source) == ["A1"], "作答写上")
    }
}

/// 读一道题的整行（列名 → 值），当作「拉下来的行」。
enum SyncRowsForTest {
    static func exerciseRow(_ db: SQLiteDB, id: String) throws -> [String: Any]? {
        try db.query("SELECT * FROM exercise WHERE id=?", [.text(id)]).first
    }
}
