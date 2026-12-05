import Foundation
import Testing
@testable import UniStore

/// 表关系只此一份（`TableRelations`，清理方案 P0-20）：与建表语句里的外键一条不差；回收站的恢复顺序（父表在前）与它不矛盾。
@Suite struct TableRelationsTests {
    @Test func matchesTheForeignKeysInTheSchema() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relations_\(UInt64.random(in: 0..<1_000_000_000))")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try LibraryStore(workspaceFolder: root)
        defer { store.close() }
        struct FK: Hashable { let parent, child, column: String }
        let inSchema: Set<FK> = try store.withMirrorDB { db in
            var out = Set<FK>()
            let tables = try db.query("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'") { $0.text(0) }
            for t in tables {
                for r in try db.query("PRAGMA foreign_key_list(\(t))") {
                    #expect(r["on_delete"] as? String == "CASCADE", "\(t).\(r["from"] ?? "") 的外键不是 ON DELETE CASCADE")
                    out.insert(FK(parent: r["table"] as! String, child: t, column: r["from"] as! String))
                }
            }
            return out
        }
        let declared = Set(TableRelations.children.flatMap { parent, kids in kids.map { FK(parent: parent, child: $0.table, column: $0.foreignKey) } })
        #expect(declared == inSchema, "声明的表关系与建表语句里的外键一一对上（多：\(declared.subtracting(inSchema))，少：\(inSchema.subtracting(declared))）")
    }

    @Test func deletingABookDetachesItsExercises() {
        #expect(!TableRelations.deletedWith("document").map(\.table).contains("exercise"), "删书不删题")
        #expect(TableRelations.deletedWith("exercise").map(\.table) == ["exercise_attempt"], "删题才删作答")
        #expect(TableRelations.cascadingParents == ["document", "variant", "exercise", "board_note"])
    }

    @Test func trashRestoresParentsBeforeChildren() {
        for order in [TrashStore.documentTables, TrashStore.boardTables] {
            for (parent, kids) in TableRelations.children {
                guard let p = order.firstIndex(of: parent) else { continue }
                for k in kids {
                    if let c = order.firstIndex(of: k.table) { #expect(p < c, "\(parent) 要排在 \(k.table) 前面（恢复时父行先就位）") }
                }
            }
        }
    }
}
