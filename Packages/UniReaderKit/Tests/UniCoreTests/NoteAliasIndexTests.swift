import Foundation
import Testing
@testable import UniCore

/// 笔记 frontmatter 的 `aliases:`（清理方案第 59 项，决策 7）：只读开头那段、改名时 `[[别名]]` 不被联动改。
/// 登记与解析的规则在 `MarkdownLinkTests` 的「frontmatter 别名」一段；App 接上它在界面测试 `NoteAliasTests`。
@Suite struct NoteAliasIndexTests {
    private func file(_ text: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fm-\(UUID().uuidString).md")
        try Data(text.utf8).write(to: url)
        return url
    }

    @Test func readsOnlyTheFrontmatter() throws {
        let body = String(repeating: "正文很长。\n", count: 20_000)
        let url = try file("---\naliases: [甲]\ntags: x\n---\n" + body)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(MarkdownImport.readFrontmatter(url) == "---\naliases: [甲]\ntags: x\n---\n", "只到结束行，正文不读进来")

        let crlf = try file("---\r\naliases: [乙]\r\n...\r\n正文")
        defer { try? FileManager.default.removeItem(at: crlf) }
        #expect(MarkdownImport.readFrontmatter(crlf).map(MarkdownLink.frontmatterAliases) == ["乙"], "CRLF、以 ... 结束")

        let none = try file("# 标题\naliases: [丙]\n")
        defer { try? FileManager.default.removeItem(at: none) }
        #expect(MarkdownImport.readFrontmatter(none) == nil, "没有 frontmatter")

        let open = try file("---\naliases: [丁]\n正文，没有结束行")
        defer { try? FileManager.default.removeItem(at: open) }
        #expect(MarkdownImport.readFrontmatter(open) == nil, "开了头没结束：不算 frontmatter")
        #expect(MarkdownImport.readFrontmatter(URL(fileURLWithPath: "/没有这个文件.md")) == nil)
    }

    /// 改名联动（`NoteIndex.relinked`）只改「改名后按原写法指不到它了」的链接：`[[别名]]` 改名后还指着它，不动。
    @Test func renamingKeepsAliasLinks() {
        let old = NoteRef(sourceID: "ws", relPath: "极限.md"), new = NoteRef(sourceID: "ws", relPath: "函数极限.md")
        let fm = "---\naliases: [那个定义]\n---\n"
        var before = NoteIndex(), after = NoteIndex()
        before.add(note: NoteItem(ref: old)); before.addFrontmatterAliases(fm, of: old)
        after.add(note: NoteItem(ref: new)); after.addFrontmatterAliases(fm, of: new)
        let out = NoteIndex.relinked("见 [[那个定义]] 与 [[极限#左极限|左边]]", before: before, after: after, moved: [old: new])
        #expect(out?.text == "见 [[那个定义]] 与 [[函数极限#左极限|左边]]", "别名不改；真名那条只换名字段，锚点和显示文字不动")
        #expect(out?.changes.count == 1)
    }
}
