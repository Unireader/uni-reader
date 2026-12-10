import Foundation
import Testing
@testable import UniCore

/// Markdown 的 frontmatter / 围栏代码块只有一份规则（`MarkdownScan`，清理方案 T11 / AL B10、AM B.4 / F.3）：
/// 原来 6 套规则各不相同，这里把差异处钉住——合并后链接扫描、目录、MCP 大纲、气泡、日程、复制代码都按这一份。
@Suite struct MarkdownScanTests {
    func kinds(_ text: String) -> [MarkdownScan.Kind] { MarkdownScan.scan(text).kinds }

    @Test func closingFenceMustMatchCharAndLength() {
        // 四个反引号开的块，里面的三个反引号不算收尾（原来「遇到 ``` 就翻转」的几处会在这里关掉）
        let t = "a\n````md\n```\ncode\n````\nb"
        #expect(kinds(t) == [.text, .fenceMarker, .fenceBody, .fenceBody, .fenceMarker, .text])
        let f = MarkdownScan.fences(t)
        #expect(f.count == 1 && f[0].language == "md" && f[0].closed && f[0].openLine == 1 && f[0].closeLine == 4)
        #expect((t as NSString).substring(with: f[0].content) == "```\ncode\n", "两道栏之间")
        #expect((t as NSString).substring(with: f[0].range) == "````md\n```\ncode\n````\n", "整块含收尾那行的换行")
        // ~~~ 只认 ~~~ 收尾；收尾栏带信息串不算收尾
        #expect(kinds("~~~\n```\n~~~ x\n~~~~") == [.fenceMarker, .fenceBody, .fenceBody, .fenceMarker])
    }

    @Test func unclosedFenceRunsToTheEnd() {
        let t = "```Swift\nlet a = 1\n# 不是标题"
        #expect(kinds(t) == [.fenceMarker, .fenceBody, .fenceBody])
        let f = MarkdownScan.fences(t)
        #expect(f.count == 1 && !f[0].closed && f[0].language == "swift" && NSMaxRange(f[0].range) == (t as NSString).length)
        #expect(MarkdownOutline.headings(in: t).isEmpty)
    }

    @Test func fenceRulesFromCommonMark() {
        #expect(kinds("    ```\nx") == [.text, .text], "缩进 4 格不是栏")
        #expect(kinds("   ```\nx\n```") == [.fenceMarker, .fenceBody, .fenceMarker], "最多 3 格")
        #expect(kinds("``` a`b\nx") == [.text, .text], "反引号栏的信息串里不能有反引号")
        #expect(kinds("``\nx") == [.text, .text], "两个不够")
    }

    @Test func frontmatterOnlyWhenClosed() {
        #expect(kinds("---\ntitle: x\n---\n# 标题") == [.frontmatter, .frontmatter, .frontmatter, .text])
        #expect(kinds("---\ntitle: x\n...\n") == [.frontmatter, .frontmatter, .frontmatter, .text], "... 也能收尾")
        #expect(kinds("---\n# 标题\n正文") == [.text, .text, .text], "没收尾不算 frontmatter（原来目录、MCP 大纲把后面全吞了）")
        #expect(kinds("\n---\nx\n---") == [.text, .text, .text, .text], "必须从第一行开始")
        #expect(MarkdownScan.frontmatter("---\na: 1\n---\nb") == NSRange(location: 0, length: 13))
    }

    @Test func crlfAndOffsets() {
        let t = "a\r\n```\r\nx\r\n```\r\nb"
        #expect(kinds(t) == [.text, .fenceMarker, .fenceBody, .fenceMarker, .text])
        let ls = MarkdownScan.lines(t)
        #expect(ls[1].text == "```" && ls[1].range == NSRange(location: 3, length: 3) && ls[1].enclosing == NSRange(location: 3, length: 5))
    }

    /// MCP `read_markdown` 的大纲与 Inspector 目录给出同样的标题（AL F2；原来两份规则）。
    @Test func mcpOutlineMatchesTheInspector() {
        let t = "---\ntags: [a]\n---\n# 一\n````\n## 代码里\n```\n````\n## 二 ##\n#标签\n    # 缩进代码\n### 三"
        let inspector = MarkdownOutline.headings(in: t).map { "\($0.line + 1):\($0.level):\($0.title)" }
        let mcp = MCPMarkdownText.outline(t).map { "\($0.line):\($0.level):\($0.title)" }
        #expect(inspector == ["4:1:一", "9:2:二", "12:3:三"])
        #expect(mcp == inspector)
    }

    /// 链接扫描的保护区跟着同一份：四个反引号的块里的 `[[x]]` 不算链接（原来 `MarkdownLink` 就这么认，现在别处也一样）。
    @Test func protectedRangesUseTheSameFences() {
        let t = "[[外面]]\n````\n```\n[[里面]]\n````\n[[又外面]]"
        #expect(MarkdownLink.wikiReferences(t) == ["外面", "又外面"])
        let shown = ScheduleText.displayMarkdown(t, scheme: "s", pageLabel: { n, p in "\(n) \(p)" })
        #expect(shown.contains("[[里面]]") && !shown.contains("[[外面]]"), "日程说明：代码块里的原样、外面的换成链接")
    }

    /// `[[…]]` 只有一份扫描（`MarkdownLink.wikiMatches`，AL B8）：位置、行号、嵌入标记都在它上面。
    @Test func wikiMatchesCarryLineAndEmbedKind() {
        let t = "第一行 [[甲#page=3|别名]]\n`[[行内代码]]`\n![[图.png]] ![[笔记]]\n```\n[[代码块]]\n```"
        let m = MarkdownLink.wikiMatches(in: t)
        #expect(m.map(\.inner) == ["甲#page=3|别名", "图.png", "笔记"], "行内代码、代码块里的不算")
        #expect(m.map(\.line) == [1, 3, 3])
        #expect(m.map(\.isEmbed) == [false, true, true] && m.map(\.isImageEmbed) == [false, true, false])
        #expect(m[0].parts.target == "甲" && (t as NSString).substring(with: m[1].range) == "![[图.png]]")
        #expect(MarkdownLink.wikiReferences(t) == ["甲", "笔记"], "图片嵌入归附件，笔记嵌入算引用")
        #expect(KnowledgeLinks.occurrences(in: t).map(\.line) == [1, 3])
    }

    /// 日程说明的书页标签走 `NoteIndex.pdfAnchor`（AL B9），图片嵌入原样，行内代码里的不动。
    @Test func scheduleLinksUseThePDFAnchorParser() {
        let label: (String, Int) -> String = { "\($0) · 第 \($1) 页" }
        #expect(ScheduleText.linkLabel("高数#page=12", pageLabel: label) == "高数 · 第 12 页")
        #expect(ScheduleText.linkLabel("高数#P=5", pageLabel: label) == "高数 · 第 5 页", "大小写都认")
        #expect(ScheduleText.linkLabel("高数#page=0", pageLabel: label) == "高数", "0 页不算页码")
        #expect(ScheduleText.linkLabel("高数#第一章", pageLabel: label) == "高数")
        #expect(ScheduleText.linkLabel("高数#page=3|看这里", pageLabel: label) == "看这里", "有别名用别名")
        let shown = ScheduleText.displayMarkdown("看 [[高数#page=12]]、`[[不动]]`、![[图.png]]", scheme: "x", pageLabel: label)
        #expect(shown == "看 [高数 · 第 12 页](x:%E9%AB%98%E6%95%B0%23page%3D12)、`[[不动]]`、![[图.png]]")
    }

    /// 不扫的目录名一条规则（AL B11）：点开头、`trash` 不分大小写（Mac 的盘本来就不分大小写，`Trash` 和 `trash` 是同一个目录）。
    @Test func hiddenFolderNames() {
        #expect(MarkdownImport.isHiddenName(".obsidian") && MarkdownImport.isHiddenName("trash") && MarkdownImport.isHiddenName("Trash"))
        #expect(MarkdownImport.isHiddenName("..") && !MarkdownImport.isHiddenName("笔记") && !MarkdownImport.isHiddenName("trash2"))
    }
}
