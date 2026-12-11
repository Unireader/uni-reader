import Foundation
import Testing
@testable import UniCore

/// 给模型看的说明每个主题一份（`MCPGuidance`，清理方案 §2.3 第 7 条）：MCP `initialize` 下发的整段说明要带上各个主题，
/// 写笔记工具的字段说明与 App 内 Agent 面板的上下文引用的是同一份。
@Suite struct MCPGuidanceTests {
    @Test func serverInstructionsCarryEveryTopic() {
        let topics = [MCPGuidance.math, MCPGuidance.graphs, MCPGuidance.animations, MCPGuidance.exercises, AgentMemoryText.instructions]
        #expect(topics.allSatisfy { !$0.isEmpty }, "每个主题都有内容")
        #expect(Set(topics).count == topics.count, "主题互不相同")
        for t in topics { #expect(MCPGuidance.server.contains(t), "整段说明带上了：\(t.prefix(40))…") }
        #expect(MCPGuidance.server.contains("Pages are 1-based"), "页码 1 起这条在")
        #expect(MCPGuidance.math.contains("only < joins the cell to its left") && MCPGuidance.math.contains("only ^ joins the cell above"),
                "表格合并单元格的写法（`<` / `^`）在")
        for name in ["\\(math)", "\\(graphs)", "\\(animations)", "\\(exercises)", "MCPTools."] {
            #expect(!MCPGuidance.server.contains(name), "插值都展开了，没有漏成字面量 \(name)")
        }
    }
}
