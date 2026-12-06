import Testing
@testable import UniStore

/// `note.kind` / `board_item.kind` 的数是跨端契约（安卓按同样的数读写，离线副本 / 服务器同步原样搬）：钉住，谁改了这里先红
/// （清理方案 §2.3 第 11 条：原来各模型、`LibraryStore`、`TrashStore`、`StatsStore` 各写一份字面量）。
@Suite struct NoteKindTests {
    @Test func noteKindsAreFixed() {
        #expect([NoteKind.text, NoteKind.aiThread, NoteKind.ink, NoteKind.highlight, NoteKind.scratchInk,
                  NoteKind.bookmark, NoteKind.image, NoteKind.tocEntry, NoteKind.reviewMark] == Array(0...8))
        #expect(BoardItemKind.ink == 1 && BoardItemKind.image == 2)
    }
}
