import Foundation
import Testing
@testable import UniCore
import UniStore
import UniSync

/// 同步拉下来的行 → 一篇开着的文档要重读哪几类（`RemoteNoteChanges.classify`，清理方案 64.2 / `app-session.md` F15）。
/// 盯的事：别的文档的行不算；删除行按 id 归到对的一类；默认图层的行 id = 文档 id 的映射；笔迹按页；笔记类型的 meta 行。
@Suite struct RemoteNoteChangesTests {
    let doc = "D-OPEN", other = "D-OTHER"

    private func note(_ id: UUID, doc: String, kind: Int, page: Int = 0) -> SyncWire.PulledRow {
        SyncWire.PulledRow(table: "note", rowId: id.uuidString, rev: 1, deleted: false,
                           row: ["id": .text(id.uuidString), "document_id": .text(doc), "kind": .int(Int64(kind)), "page": .int(Int64(page))])
    }
    private func deleted(_ table: String, _ id: String) -> SyncWire.PulledRow {
        SyncWire.PulledRow(table: table, rowId: id, rev: 2, deleted: true)
    }

    @Test func upsertsAreSortedByKindAndOnlyForThisDocument() {
        let rows = [
            note(UUID(), doc: doc, kind: NoteKind.text),
            note(UUID(), doc: doc, kind: NoteKind.highlight),
            note(UUID(), doc: doc, kind: NoteKind.image),
            note(UUID(), doc: doc, kind: NoteKind.bookmark),
            note(UUID(), doc: doc, kind: NoteKind.tocEntry),
            note(UUID(), doc: doc, kind: NoteKind.reviewMark),
            note(UUID(), doc: doc, kind: NoteKind.ink, page: 4),
            note(UUID(), doc: doc, kind: NoteKind.ink, page: 7),
            note(UUID(), doc: doc, kind: NoteKind.scratchInk),       // 草稿纸笔迹：这一轮不管
            note(UUID(), doc: other, kind: NoteKind.text),           // 别的文档
            note(UUID(), doc: other, kind: NoteKind.ink, page: 1),
        ]
        let c = RemoteNoteChanges.classify(rows, documentId: doc, known: .init())
        #expect(c.kinds == [.text, .highlight, .image, .bookmark, .customTOC, .review])
        #expect(c.inkPages == [4, 7], "笔迹按页，别的文档的那页不算")
        #expect(c.inkDeletes.isEmpty)
    }

    @Test func deletesAreSortedByWhatIsLoadedInMemory() {
        let t = UUID(), h = UUID(), i = UUID(), b = UUID(), s = UUID(), toc = UUID(), r = UUID(), stranger = UUID()
        var known = RemoteNoteChanges.Known()
        known.text = [t]; known.highlight = [h]; known.image = [i]; known.bookmark = [b]
        known.strokes = [s]; known.customTOC = [toc]; known.review = [r]
        let rows = [t, h, i, b, s, toc, r, stranger].map { deleted("note", $0.uuidString) } + [deleted("note", "不是 UUID")]
        let c = RemoteNoteChanges.classify(rows, documentId: doc, known: known)
        #expect(c.kinds == [.text, .highlight, .image, .bookmark, .customTOC, .review])
        #expect(c.inkDeletes == [s], "删掉的笔迹单独列出来")
        let none = RemoteNoteChanges.classify([deleted("note", stranger.uuidString)], documentId: doc, known: known)
        #expect(none.isEmpty, "删的是别的文档的（内存里没有）：什么都不做")
    }

    @Test func layersIncludingTheDefaultLayerRowId() {
        let layer = UUID()
        var known = RemoteNoteChanges.Known()
        known.layers = [layer, InkLayer.defaultID]   // 默认图层的模型 id 00…01
        let upsertMine = SyncWire.PulledRow(table: "ink_layer", rowId: layer.uuidString, rev: 1, deleted: false,
                                            row: ["document_id": .text(doc)])
        let upsertOther = SyncWire.PulledRow(table: "ink_layer", rowId: UUID().uuidString, rev: 1, deleted: false,
                                             row: ["document_id": .text(other)])
        #expect(RemoteNoteChanges.classify([upsertMine], documentId: doc, known: known).kinds == [.layers])
        #expect(RemoteNoteChanges.classify([upsertOther], documentId: doc, known: known).isEmpty, "别的文档的图层")
        // 默认图层在库里的行 id 是文档 id（v29）：删除行按它换回 00…01 再对
        #expect(RemoteNoteChanges.classify([deleted("ink_layer", doc)], documentId: doc, known: known).kinds == [.layers])
        #expect(RemoteNoteChanges.classify([deleted("ink_layer", layer.uuidString)], documentId: doc, known: known).kinds == [.layers])
        #expect(RemoteNoteChanges.classify([deleted("ink_layer", other)], documentId: doc, known: known).isEmpty,
                "别的文档的默认图层行")
    }

    @Test func noteTypesMetaRowAndOtherTables() {
        let types = SyncWire.PulledRow(table: "meta", rowId: "note_types", rev: 1, deleted: false, row: ["value": .text("[]")])
        let name = SyncWire.PulledRow(table: "meta", rowId: "workspace_name", rev: 1, deleted: false, row: ["value": .text("x")])
        let ex = SyncWire.PulledRow(table: "exercise", rowId: UUID().uuidString, rev: 1, deleted: false, row: ["document_id": .text(doc)])
        #expect(RemoteNoteChanges.classify([types, name, ex], documentId: doc, known: .init()).kinds == [.noteTypes])
    }
}
