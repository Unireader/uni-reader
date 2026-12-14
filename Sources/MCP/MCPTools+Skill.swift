import Foundation
import UniCore

/// MCP `get_skill`（2026-12-12 用户要）：外部 Agent 按主题查 UniReader 能做什么、东西该怎么写才认得。内容在 `MCPSkills`。
extension MCPTools {
    static func getSkill() -> MCPTool {
        MCPTool(
            name: "get_skill",
            title: "UniReader features and how to write for them",
            description: "What UniReader supports and how to write content it understands. Without topic: an overview and the list of topics. With topic: that topic in full, e.g. markdown (Obsidian extensions, tables with merged cells, pictures, HTML and custom blocks the notes support) or links (linking notes, PDF pages and exercises). Read the topic before writing that kind of content.",
            inputSchema: MCPSchema.object([
                "topic": MCPSchema.enumeration(MCPSkills.topics.map(\.id), "Which topic; omit for the overview"),
            ]),
            outputSchema: MCPSchema.object([
                "topic": MCPSchema.string("the topic returned, or overview"),
                "text": MCPSchema.string("the guide, plain text"),
                "topics": MCPSchema.array(of: MCPSchema.object([
                    "id": MCPSchema.string("topic id"), "summary": MCPSchema.string("one line"),
                ]), "every topic"),
            ]),
            tier: .read
        ) { _, args in
            let list: [MCPObject] = MCPSkills.topics.map { ["id": $0.id, "summary": $0.summary] }
            guard let id = try args.string("topic"), !id.isEmpty else {
                return MCPToolResult(text: MCPSkills.overview, structured: ["topic": "overview", "text": MCPSkills.overview, "topics": list])
            }
            guard let t = MCPSkills.topic(id) else {
                throw MCPInvalidParams("unknown topic '\(id)'; topics: \(MCPSkills.topics.map(\.id).joined(separator: ", "))")
            }
            return MCPToolResult(text: t.body, structured: ["topic": t.id, "text": t.body, "topics": list])
        }
    }
}
