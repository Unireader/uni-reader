import Foundation
import Testing
@testable import UniCore

/// MCP `get_skill` 的内容（`MCPSkills`）：主题 id 不重、总览列全每个主题、各主题有内容；`initialize` 说明里指了路。
@Suite struct MCPSkillsTests {
    @Test func topics() {
        let ids = MCPSkills.topics.map(\.id)
        #expect(Set(ids).count == ids.count, "主题 id 不重")
        for t in MCPSkills.topics {
            #expect(!t.body.isEmpty && !t.summary.isEmpty, "\(t.id) 有内容")
            #expect(MCPSkills.overview.contains("- \(t.id): "), "总览里列了 \(t.id)")
            #expect(MCPSkills.topic(t.id.uppercased()) == t, "按 id 取（不分大小写）")
        }
        #expect(MCPSkills.topic("nope") == nil)
        #expect(MCPGuidance.server.contains("get_skill"), "连上时的说明指到 get_skill")
    }

    /// 写进说明里的扩展写法都是引擎 / App 真认的（改了引擎或去掉了功能，要同步改这里的说明）。
    @Test func markdownTopicNamesTheExtensions() {
        let md = MCPSkills.topic("markdown")?.body ?? ""
        for s in ["[[wiki links]]", "![[note]]", "#tags", "%%comments%%", "> [!note]", "> [!note]- Title", "> [!note]+ Title", "==highlight==", "~~strikethrough~~",
                  "only <", "only ^", "![[file.png|300]]", "<details>", "```grapher", "```anim", "[^1]"] {
            #expect(md.contains(s), "markdown 主题写到了 \(s)")
        }
        let links = MCPSkills.topic("links")?.body ?? ""
        #expect(links.contains("&redo=1") && links.contains("wsid=") && links.contains("#page=12"))
    }

    /// 网页主题写到了按锚点打开（`open_web_page` 的 `anchor` 参数、`路径#锚点` 写法）与 `window.unireader`。
    @Test func webTopicNamesAnchorsAndBridge() {
        let web = MCPSkills.topic("web")?.body ?? ""
        for s in ["open_web_page", "anchor", "#loops", "anchor_in_source", "unireader.set", "⌘F"] {
            #expect(web.contains(s), "web 主题写到了 \(s)")
        }
    }

    /// 导入主题写到了每个批量导入的工具与开关（`MCP-PLAN.md §41`）。
    @Test func importTopicNamesTheTools() {
        let body = MCPSkills.topic("import")?.body ?? ""
        for s in ["import_markdown", "source_path", "add_note_source", "import_exercises with file", "create_web_page with folder",
                  "import_materials", "overwrite", "each_subfolder", "skipped"] {
            #expect(body.contains(s), "import 主题写到了 \(s)")
        }
    }
}
