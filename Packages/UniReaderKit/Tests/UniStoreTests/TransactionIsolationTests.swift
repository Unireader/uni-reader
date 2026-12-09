import Foundation
import Testing
@testable import UniStore

/// 一条连接上的事务必须排他（清理方案 P0-1）。
///
/// 原来 `SQLiteDB` 的锁只按单条语句：线程甲开着事务时，线程乙的写会直接落进甲的事务里，甲一回滚就跟着没了；
/// 线程乙自己开事务则报「已在事务中」。批量写（`writeNotesBatch`）还专门有一条「别人开着事务就并进去」的分支。
/// 现在：事务从 BEGIN 到 COMMIT 一直持着连接的锁，别的线程的语句和事务排在它后面；写事务用 `BEGIN IMMEDIATE`，
/// 两条连接（主连接 + 后台维护自己的连接）之间靠 SQLite 的写锁排队，不会出现「先读后写时对方已提交 → 直接报忙」。
@Suite struct TransactionIsolationTests {
    private struct Fixture {
        let store: LibraryStore
        let root: URL
        let docId: String

        init() throws {
            root = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("tx_iso_\(UInt64.random(in: 0..<1_000_000_000))")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            store = try LibraryStore(workspaceFolder: root)
            docId = try store.findOrCreate(hash: "h", title: "事务测试", pageCount: 3, path: "a.pdf").0.id
        }

        func note(_ id: String) -> LibNote {
            LibNote(id: id, documentId: docId, kind: 2, page: 0, anchor: .zero,
                    payload: Data("{\"w\":1}".utf8), createdAt: .now, updatedAt: .now)
        }

        func noteIds() throws -> Set<String> { Set(try store.notes(documentId: docId).map(\.id)) }

        func metaKeys() throws -> Set<String> {
            Set(try store.connection.query("SELECT key FROM meta") { $0.text(0) })
        }

        func cleanUp() {
            store.close()
            try? FileManager.default.removeItem(at: root)
        }
    }

    private struct Abort: Error {}

    /// 另一条线程开事务写一行 → 告诉这边「事务开着」→ 这边执行 [write] → 那边等这边写完（最多 0.5 秒）后抛错回滚。
    /// 修好之前，[write] 当场落进那个事务、随它回滚；修好之后，[write] 等那个事务结束（那边等不到通知、超时回滚）再自己写。
    private func write(_ fx: Fixture, whileAnotherThreadRollsBack write: () throws -> Void) throws {
        let inTransaction = DispatchSemaphore(value: 0), wrote = DispatchSemaphore(value: 0)
        let done = DispatchGroup()
        var outcome: Error?
        DispatchQueue.global().async(group: done) {
            do {
                do {
                    let db = fx.store.connection
                    try db.transaction {
                        try db.run("INSERT INTO meta(key,value) VALUES('background','1')")
                        inTransaction.signal()
                        _ = wrote.wait(timeout: .now() + 0.5)
                        throw Abort()
                    }
                }
            } catch { outcome = error }
        }
        inTransaction.wait()
        try write()
        wrote.signal()
        done.wait()
        #expect(outcome is Abort, "后台那个事务按计划回滚了")
    }

    @Test func rollbackOnAnotherThreadKeepsThisThreadsSingleWrite() throws {
        let fx = try Fixture()
        defer { fx.cleanUp() }
        try write(fx, whileAnotherThreadRollsBack: { try fx.store.upsertNote(fx.note("single")) })
        #expect(try fx.noteIds() == ["single"], "这边写的那一行还在")
        #expect(try !fx.metaKeys().contains("background"), "回滚掉的只有后台自己写的那行")
    }

    @Test func rollbackOnAnotherThreadKeepsThisThreadsBatchWrite() throws {
        let fx = try Fixture()
        defer { fx.cleanUp() }
        try write(fx, whileAnotherThreadRollsBack: {
            try fx.store.writeNotesBatch(upserts: [fx.note("b1"), fx.note("b2")], deleteIds: [])
        })
        #expect(try fx.noteIds() == ["b1", "b2"], "这边一批写的两行都在")
        #expect(try !fx.metaKeys().contains("background"))
    }

    @Test func transactionsFromTwoThreadsBothCommit() throws {
        let fx = try Fixture()
        defer { fx.cleanUp() }

        // 确定的一次撞车：甲的事务开着时乙开事务。修好之前乙的 BEGIN 当场报「已在事务中」。
        let inTransaction = DispatchSemaphore(value: 0)
        let done = DispatchGroup()
        var first: Error?
        DispatchQueue.global().async(group: done) {
            do {
                do {
                    let db = fx.store.connection
                    try db.transaction {
                        try db.run("INSERT INTO meta(key,value) VALUES('first','1')")
                        inTransaction.signal()
                        Thread.sleep(forTimeInterval: 0.2)
                    }
                }
            } catch { first = error }
        }
        inTransaction.wait()
        do {
            let db = fx.store.connection
            try db.transaction { try db.run("INSERT INTO meta(key,value) VALUES('second','1')") }
        }
        done.wait()
        #expect(first == nil)
        #expect(try fx.metaKeys().isSuperset(of: ["first", "second"]), "两个事务都提交了")

        // 再压一轮：两条线程各开 50 个事务，每个写 5 行。
        let errors = NSLock()
        var failures: [String] = []
        let stress = DispatchGroup()
        for t in 0..<2 {
            DispatchQueue.global().async(group: stress) {
                for i in 0..<50 {
                    do {
                        do {
                            let db = fx.store.connection
                            try db.transaction {
                                for j in 0..<5 { try db.run("INSERT INTO meta(key,value) VALUES(?, '1')", [.text("stress-\(t)-\(i)-\(j)")]) }
                            }
                        }
                    } catch {
                        errors.lock(); failures.append("\(error)"); errors.unlock()
                    }
                }
            }
        }
        #expect(stress.wait(timeout: .now() + 30) == .success, "30 秒内跑完（没有互相等死）")
        #expect(failures.isEmpty, "没有一个事务失败：\(failures.prefix(3))")
        #expect(try fx.metaKeys().filter { $0.hasPrefix("stress-") }.count == 500, "500 行一行不少")
    }

    @Test func writeTransactionWaitsForAnotherConnectionInsteadOfFailing() throws {
        let fx = try Fixture()
        defer { fx.cleanUp() }
        let other = try SQLiteDB(path: fx.store.fileURL.path)
        defer { other.close() }

        // 事务里先读后写，读和写之间另一条连接要写一行。
        // 原来用 BEGIN（延迟加锁）：读的时候只拿了读快照，对方趁机提交，这边再写时 SQLite 直接报忙（快照过期，不会等）。
        // 改成 BEGIN IMMEDIATE：一开始就拿写锁，对方在 busy_timeout 里排队，等这边提交后再写。
        let otherDone = DispatchGroup()
        var otherError: Error?
        do {
            let db = fx.store.connection
            try db.transaction {
                _ = try db.query("SELECT COUNT(*) FROM meta") { $0.int64(0) }
                DispatchQueue.global().async(group: otherDone) {
                    do { try other.run("INSERT INTO meta(key,value) VALUES('other','1')") } catch { otherError = error }
                }
                _ = otherDone.wait(timeout: .now() + 0.3)
                try db.run("INSERT INTO meta(key,value) VALUES('mine','1')")
            }
        }
        otherDone.wait()
        #expect(otherError == nil, "另一条连接排队后写成功")
        #expect(try fx.metaKeys().isSuperset(of: ["mine", "other"]), "两边写的都在")
    }

    /// 界面那条连接上，后台线程开的事务被记下来（自测的「全程检查」靠它，清理方案 P0-2）。
    @Test func countsTransactionsOpenedOffTheMainThread() async throws {
        let fx = try Fixture()
        defer { fx.cleanUp() }
        fx.store.expectMainThreadTransactions()
        try await MainActor.run {
            try fx.store.connection.transaction { try fx.store.connection.run("INSERT INTO meta(key,value) VALUES('main','1')") }
        }
        #expect(fx.store.offMainTransactions == 0, "主线程开的不算")
        try await Task.detached {
            try fx.store.connection.transaction { try fx.store.connection.run("INSERT INTO meta(key,value) VALUES('bg','1')") }
        }.value
        #expect(fx.store.offMainTransactions == 1, "后台线程开的记一笔（照常执行）")
        #expect(try fx.metaKeys().isSuperset(of: ["main", "bg"]))
    }
}
