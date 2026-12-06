import Foundation
import Testing
@testable import UniCore
@testable import UniStore

/// 库里的 id 不是合法 UUID 时（坏数据 / 别的写法）：原来 `UUID(uuidString:) ?? UUID()` 随手造一个新 id 顶上，
/// 下次落库写出一行新的、坏行永远删不掉，草稿纸 / 画板悄悄变成两份（清理方案 P0-18）。现在这样的行跳过不读（调用方记日志）。
@Suite struct BadRowIdTests {
    private func tempStore() throws -> (LibraryStore, URL) {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("bad-id-\(UInt64.random(in: 0..<1_000_000_000))")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        return (try LibraryStore(workspaceFolder: tmp), tmp)
    }
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    @Test func aScratchPadWithABadIdIsSkippedAndWritingBackAddsNoRow() throws {
        let (store, tmp) = try tempStore()
        defer { store.close(); try? FileManager.default.removeItem(at: tmp) }
        let doc = try store.findOrCreate(hash: "h-bad-id", title: "书", pageCount: 3, path: "a.pdf").document
        let good = UUID()
        for id in [good.uuidString, "不是-UUID"] {
            try store.upsertScratchPad(LibScratchPad(id: id, documentId: doc.id, title: id == "不是-UUID" ? "坏的" : "好的", anchorPage: 0,
                                                    anchorX: 0, anchorY: 0, bg: "", pattern: "dots", showPage: true, createdAt: t0, updatedAt: t0))
        }
        let pads = try store.scratchPads(documentId: doc.id).compactMap(ScratchPad.init(row:))
        #expect(pads.map(\.id) == [good], "坏 id 那行跳过，不造新 id")
        for p in pads { try store.upsertScratchPad(p.toRow(documentId: doc.id)) }   // 读出来的原样写回（落库对账就是这么做的）
        #expect(try store.scratchPads(documentId: doc.id).count == 2, "写回之后库里还是那两行，没多出一行")
    }

    @Test func aBoardWithABadIdIsSkippedAndWritingBackAddsNoRow() throws {
        let (store, tmp) = try tempStore()
        defer { store.close(); try? FileManager.default.removeItem(at: tmp) }
        let good = UUID()
        for id in [good.uuidString, "坏的id"] {
            try store.upsertBoard(LibBoard(id: id, title: id, bg: "", pattern: "dots", groupName: "", createdAt: t0, updatedAt: t0))
        }
        let boards = try store.boards().compactMap(BoardNote.init(row:))
        #expect(boards.map(\.id) == [good])
        for b in boards { try store.upsertBoard(b.row) }
        #expect(try store.boards().count == 2, "写回之后没多出一行")
    }
}
