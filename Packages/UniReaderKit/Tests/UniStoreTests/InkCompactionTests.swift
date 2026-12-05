import Foundation
import Testing
@testable import UniStore

/// 打开工作区时的笔迹整理（`InkCompaction`，`BINARY-INK-PLAN.md §5`）跑在自己的连接上（清理方案 P0-1）：
/// 整理的同时界面那条连接照常写、一条不丢；关工作区时能在下一批之前停下。
/// 整理规则本身（二进制有效 / 过期 / 兼容模式三种行）见 `Packages/UniReaderKit/Tests/UniCoreTests/InkBlobTests.swift`（随 `UniCore` 迁入）。
@Suite struct InkCompactionTests {
    private static let jsonPayload = Data(#"{"points":[[0.25,0.5,1],[0.75,0.125,0.5]],"w":1}"#.utf8)
    private static let stamp = "2026-01-01T00:00:00.000Z"

    private struct Fixture {
        let store: LibraryStore
        let root: URL
        let docId: String

        init(legacyRows: Int) throws {
            root = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("ink_compact_\(UInt64.random(in: 0..<1_000_000_000))")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            store = try LibraryStore(workspaceFolder: root)
            let docId = try store.findOrCreate(hash: "h", title: "整理测试", pageCount: 3, path: "a.pdf").0.id
            self.docId = docId
            // 旧版 App 写的行：没有二进制、payload 里带 JSON 点
            try store.withMirrorDB { db in
                try db.transaction {
                    for i in 0..<legacyRows {
                        try db.run("""
                        INSERT INTO note(id,document_id,kind,page,anchor_x,anchor_y,anchor_w,anchor_h,payload,created_at,updated_at)
                        VALUES(?,?,2,0,0,0,0,0,?,?,?)
                        """, [.text(String(format: "legacy-%05d", i)), .text(docId), .blob(InkCompactionTests.jsonPayload),
                              .text(InkCompactionTests.stamp), .text(InkCompactionTests.stamp)])
                    }
                }
            }
        }

        func note(_ id: String) -> LibNote {
            LibNote(id: id, documentId: docId, kind: 2, page: 1, anchor: .zero,
                    payload: Data("{\"w\":2}".utf8), createdAt: .now, updatedAt: .now)
        }

        /// 还没整理的旧行数
        func legacyLeft() throws -> Int {
            try store.withMirrorDB { db in
                try db.query("SELECT COUNT(*) FROM note WHERE id LIKE 'legacy-%' AND points IS NULL") { Int($0.int64(0)) }[0]
            }
        }

        func cleanUp() {
            store.close()
            try? FileManager.default.removeItem(at: root)
        }
    }

    @Test func compactsOnItsOwnConnectionWhileTheMainConnectionKeepsWriting() throws {
        let fx = try Fixture(legacyRows: 2000)
        defer { fx.cleanUp() }
        let background = try fx.store.openBackgroundConnection()

        let done = DispatchGroup()
        var compacted = 0
        DispatchQueue.global().async(group: done) {
            compacted = InkCompaction.run(background, batch: 100)
            background.close()
        }
        // 整理的同时界面那条连接一直在写：单条写和一批写都有
        var writeErrors: [String] = []
        for i in 0..<100 {
            do {
                try fx.store.upsertNote(fx.note("main-\(i)"))
                if i % 10 == 0 {
                    let failed = try fx.store.writeNotesBatch(upserts: (0..<5).map { fx.note("main-\(i)-\($0)") }, deleteIds: [])
                    if !failed.isEmpty { writeErrors.append("批量写有 \(failed.count) 条没写进去：\(failed)") }
                }
            } catch { writeErrors.append("\(error)") }
        }
        #expect(done.wait(timeout: .now() + 60) == .success, "整理 60 秒内做完")

        #expect(writeErrors.isEmpty, "界面那条连接的写一次都没失败：\(writeErrors.prefix(3))")
        #expect(compacted == 2000, "旧行全部整理了，实际 \(compacted)")
        #expect(try fx.legacyLeft() == 0)
        let mainIds = try fx.store.notes(documentId: fx.docId).map(\.id).filter { $0.hasPrefix("main-") }
        #expect(mainIds.count == 150, "界面写的 150 行都在，实际 \(mainIds.count)")

        // 整理结果：二进制 = 原来的 JSON 点，payload 摘掉了点，updated_at 不动
        let row = try fx.store.withMirrorDB { db in
            try db.query("SELECT points, payload, updated_at, points_at FROM note WHERE id='legacy-00000'") {
                ($0.blob(0), $0.blob(1), $0.text(2), $0.text(3))
            }[0]
        }
        #expect(InkPointsBlob.decode(row.0) == [SIMD3<Float>(0.25, 0.5, 1), SIMD3<Float>(0.75, 0.125, 0.5)])
        #expect(String(decoding: row.1, as: UTF8.self) == #"{"points":[],"w":1}"#, "JSON 点摘掉了，其余字段原样")
        #expect(row.2 == Self.stamp && row.3 == Self.stamp)

        let again = try fx.store.openBackgroundConnection()
        defer { again.close() }
        #expect(InkCompaction.run(again) == 0, "再跑一次整理 0 行（可重入）")
    }

    @Test func stopsBeforeTheNextBatchWhenCancelled() throws {
        let fx = try Fixture(legacyRows: 1000)
        defer { fx.cleanUp() }
        let background = try fx.store.openBackgroundConnection()
        defer { background.close() }
        var asked = 0
        let n = InkCompaction.run(background, batch: 400, isCancelled: { asked += 1; return asked > 1 })
        #expect(n == 400, "只做了取消之前的那一批")
        #expect(try fx.legacyLeft() == 600, "剩下的留到下次打开")
    }
}
