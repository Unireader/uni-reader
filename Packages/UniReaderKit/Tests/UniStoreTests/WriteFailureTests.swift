import Foundation
import Testing
@testable import UniStore

/// 写库失败要让调用方知道是哪几条、为什么（清理方案 P0-3）：
/// 关了的连接抛 `.closed`（与真失败分开）；一批写里被拒的那几条单独报回来，别的照常写进去。
@Suite struct WriteFailureTests {
    private func makeStore() throws -> (LibraryStore, URL, String) {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("write_fail_\(UInt64.random(in: 0..<1_000_000_000))")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = try LibraryStore(workspaceFolder: root)
        let docId = try store.findOrCreate(hash: "h", title: "写失败测试", pageCount: 3, path: "a.pdf").0.id
        return (store, root, docId)
    }

    private func note(_ id: String, _ docId: String) -> LibNote {
        LibNote(id: id, documentId: docId, kind: 0, page: 0, anchor: .zero,
                payload: Data("{}".utf8), createdAt: .now, updatedAt: .now)
    }

    /// 让库拒收某个 id 的插入（同自测 `persistRetry` 的做法）。
    private func refuse(_ id: String, in store: LibraryStore) throws {
        try store.withMirrorDB { try $0.run("""
        CREATE TEMP TRIGGER refuse BEFORE INSERT ON note WHEN NEW.id = '\(id)'
        BEGIN SELECT RAISE(ABORT, 'refused'); END
        """) }
    }

    @Test func writesAfterCloseThrowClosed() throws {
        let (store, root, docId) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        store.close()
        do {
            try store.upsertNote(note("N1", docId))
            Issue.record("关了的库写进去了")
        } catch SQLiteError.closed {
        } catch {
            Issue.record("应抛 .closed，实际 \(error)")
        }
        #expect(throws: SQLiteError.self) { _ = try store.writeNotesBatch(upserts: [note("N2", docId)], deleteIds: []) }
    }

    @Test func aRefusedRowIsAnOrdinaryErrorNotClosed() throws {
        let (store, root, docId) = try makeStore()
        defer { store.close(); try? FileManager.default.removeItem(at: root) }
        try refuse("BAD", in: store)
        do {
            try store.upsertNote(note("BAD", docId))
            Issue.record("被拒的行写进去了")
        } catch SQLiteError.closed {
            Issue.record("库拒收不该报成「已关」")
        } catch {}
    }

    @Test func batchReportsOnlyTheRefusedRows() throws {
        let (store, root, docId) = try makeStore()
        defer { store.close(); try? FileManager.default.removeItem(at: root) }
        try store.upsertNote(note("OLD", docId))
        try refuse("BAD", in: store)
        let failed = try store.writeNotesBatch(upserts: [note("A", docId), note("BAD", docId), note("B", docId)],
                                               deleteIds: ["OLD"])
        #expect(Set(failed.keys) == ["BAD"], "只报被拒的那一条")
        let ids = Set(try store.notes(documentId: docId).map(\.id))
        #expect(ids == ["A", "B"], "别的照常写进去、该删的删了")
    }
}
