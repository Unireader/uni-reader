import Foundation
import Testing
@testable import UniCore

/// 笔记正文 / 批注气泡里点了一条链接 → 指到哪（清理方案 P0-10）。原来点击处先把目标拼成 `pdf:<id>#<页>` 这样的串，
/// 接收方再拿它去 `linkTarget` 认，而索引不认 `pdf:` 开头的串——点书 / 书页 / 批注的链接什么都不发生。
/// 现在点击处直接交出 `LinkTarget`，这里测各种写法各自解析成什么。
@Suite struct NoteLinkClickTests {
    private let note = NoteRef(sourceID: "ws", relPath: "数学/极限.md")

    private func index() -> NoteIndex {
        var idx = NoteIndex()
        idx.add(note: NoteItem(ref: note))
        idx.setDocuments([(id: "D1", title: "高等数学")])
        idx.addAlias("洛必达那条批注", target: .annotation(documentId: "D1", id: "A1", page: nil))
        return idx
    }

    private func wiki(_ s: String) -> NoteLinkClick? {
        let idx = index()
        return NoteLinkClick.resolve(kind: .wiki, target: s) { idx.target(for: $0) }
    }

    private func url(_ s: String) -> NoteLinkClick? {
        let idx = index()
        return NoteLinkClick.resolve(kind: .url, target: s) { idx.target(for: $0) }
    }

    @Test func wikiLinksResolveToNoteBookPageAndAnnotation() {
        #expect(wiki("极限") == .target(.note(note)), "[[笔记]]")
        #expect(wiki("极限|定义") == .target(.note(note)), "[[笔记|别名]]")
        #expect(wiki("高等数学") == .target(.document(id: "D1", page: nil)), "[[书名]] → 整本书")
        #expect(wiki("高等数学#page=12") == .target(.document(id: "D1", page: 11)), "[[书名#page=12]] → 第 12 页（内部 0 起）")
        #expect(wiki("洛必达那条批注") == .target(.annotation(documentId: "D1", id: "A1", page: nil)), "[[批注别名]] → 批注")
        #expect(wiki("没有这篇") == nil, "认不出：交回引擎包")
    }

    @Test func relativePathsResolveByNoteName() {
        #expect(url("极限.md") == .target(.note(note)), "[文字](某篇.md)")
        #expect(url("%E6%9E%81%E9%99%90.MD") == .target(.note(note)), "百分号编码、扩展名大写")
        #expect(url("高等数学") == .target(.document(id: "D1", page: nil)), "相对路径写书名")
        #expect(url("没有这篇.md") == nil)
    }

    @Test func addressesWithASchemeGoToTheSystem() {
        #expect(url("https://example.com/a?b=1") == .external(URL(string: "https://example.com/a?b=1")!))
        #expect(url("unireader://open?doc=D1&page=3") == .external(URL(string: "unireader://open?doc=D1&page=3")!),
                "unireader:// 交给系统，由本 App 自己接")
    }
}
