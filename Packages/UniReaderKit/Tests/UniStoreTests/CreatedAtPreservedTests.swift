import Foundation
import Testing
@testable import UniStore

/// 库里 `created_at` 读不出来时，行映射兜底成「现在」（清理方案 P0-18 / T10 G.11 记的问题）。这里核对它**不会经改写落回库里**：
/// 各表的 upsert 冲突时都不更新 `created_at`，读出来（变成了「现在」）再原样写回，库里那一格还是原来的。
/// 显示成「现在」本身随 T10 的行映射（按列名取值、坏行跳过）一起改。
@Suite struct CreatedAtPreservedTests {
    private func raw(_ store: LibraryStore, _ table: String, _ id: String) throws -> String? {
        try store.withMirrorDB { try $0.query("SELECT created_at FROM \(table) WHERE id=?", [.text(id)]).first?["created_at"] as? String }
    }
    private func corrupt(_ store: LibraryStore, _ table: String, _ id: String) throws {
        try store.withMirrorDB { try $0.run("UPDATE \(table) SET created_at='坏的时间' WHERE id=?", [.text(id)]) }
    }

    @Test func writingBackARowWhoseCreatedAtIsUnreadableKeepsTheStoredValue() throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("created-at-\(UInt64.random(in: 0..<1_000_000_000))")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let store = try LibraryStore(workspaceFolder: tmp)
        defer { store.close() }
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let doc = try store.findOrCreate(hash: "h-ca", title: "书", pageCount: 3, path: "a.pdf").document

        let pad = UUID().uuidString, board = UUID().uuidString, layer = UUID().uuidString, mem = UUID().uuidString, item = UUID().uuidString
        try store.upsertScratchPad(LibScratchPad(id: pad, documentId: doc.id, title: "纸", anchorPage: 0, anchorX: 0, anchorY: 0,
                                                bg: "", pattern: "dots", showPage: true, createdAt: t0, updatedAt: t0))
        try store.upsertBoard(LibBoard(id: board, title: "画板", bg: "", pattern: "dots", groupName: "", createdAt: t0, updatedAt: t0))
        try store.upsertInkLayer(LibInkLayer(id: layer, documentId: doc.id, name: "层", colorKey: "blue", sortOrder: 0, visible: true, createdAt: t0))
        try store.upsertAgentMemory(LibAgentMemory(id: mem, content: "记一条", agent: "", createdAt: t0, updatedAt: t0))
        try store.upsertScheduleItems([LibScheduleItem(id: item, planId: "", title: "事", detail: "", day: "2026-12-06", startMin: -1,
                                                       durationMin: 0, result: "", seq: 1, agent: "", createdAt: t0, updatedAt: t0)])
        for (t, id) in [("scratch_pad", pad), ("board_note", board), ("ink_layer", layer), ("agent_memory", mem), ("schedule_item", item)] {
            try corrupt(store, t, id)
        }

        // 读出来（created_at 兜底成「现在」）再原样写回
        for p in try store.scratchPads(documentId: doc.id) { try store.upsertScratchPad(p) }
        if let b = try store.board(id: board) { try store.upsertBoard(b) }
        for l in try store.inkLayers(documentId: doc.id) { try store.upsertInkLayer(l) }
        if let m = try store.agentMemory(id: mem) { var m2 = m; m2.content = "改过"; try store.upsertAgentMemory(m2) }
        try store.upsertScheduleItems(try store.scheduleItems(from: "2026-12-06", to: "2026-12-06"))

        for (t, id) in [("scratch_pad", pad), ("board_note", board), ("ink_layer", layer), ("agent_memory", mem), ("schedule_item", item)] {
            #expect(try raw(store, t, id) == "坏的时间", "\(t)：改写没把 created_at 覆盖成「现在」")
        }
    }
}
