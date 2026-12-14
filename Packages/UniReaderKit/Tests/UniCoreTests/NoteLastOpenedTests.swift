import Foundation
import Testing
@testable import UniCore

/// 打开笔记时内存里那条的「上次打开」跟着改（`NoteFolder.setLastOpened`，⌘P「最近打开」按它排；2026-12-14 之前要等重扫）。
@Suite struct NoteLastOpenedTests {
    static func all(_ f: NoteFolder) -> [NoteItem] { f.notes + f.folders.flatMap(all) }

    @Test func setsTheNoteInSubfolders() {
        let a = NoteItem(ref: NoteRef(sourceID: "ws", relPath: "一.md"))
        let b = NoteItem(ref: NoteRef(sourceID: "ws", relPath: "甲/乙/二.md"))
        let root = NoteFolder.build([a, b], rootName: "笔记")
        let t = Date(timeIntervalSince1970: 1_000)
        #expect(root.setLastOpened(relPath: "甲/乙/二.md", at: t))
        #expect(Self.all(root).first { $0.ref.relPath == "甲/乙/二.md" }?.lastOpenedAt == t)
        #expect(Self.all(root).first { $0.ref.relPath == "一.md" }?.lastOpenedAt == nil, "别的笔记不动")
        #expect(!root.setLastOpened(relPath: "不在.md", at: t))
    }
}
