import Foundation
import Testing
@testable import UniCore

/// 「跟随 Agent」在 `MCPCatalog.call` 统一拦（清理方案 T8 / MS D1）。
@Suite struct MCPCatalogFollowTests {
    final class Hits: @unchecked Sendable { var names: [String] = [] }

    func catalog(_ hits: Hits) -> MCPCatalog {
        let c = MCPCatalog()
        c.followEnabled = { false }
        for (name, tier, own) in [("nav", MCPToolTier.navigate, false), ("own", .navigate, true), ("w", .write, false)] {
            c.register(MCPTool(name: name, title: name, description: "", inputSchema: MCPSchema.object([:]), tier: tier,
                               handlesFollow: own) { _, _ in hits.names.append(name); return MCPToolResult(text: "done") })
        }
        return c
    }

    func text(_ r: MCPObject) -> String? { (r["content"] as? [MCPObject])?.first?["text"] as? String }

    @Test func navigationIsDeclinedOnlyForTheInAppAgent() async throws {
        let hits = Hits()
        let c = catalog(hits)
        let agent = MCPCallContext(clientName: "kimi", clientVersion: "", writesEnabled: true, fromInAppAgent: true)
        let outside = MCPCallContext(clientName: "claude", clientVersion: "", writesEnabled: true)
        let r = try await c.call(name: "nav", arguments: [:], context: agent)
        #expect(text(r) == AgentFollow.declined && hits.names.isEmpty, "内置 Agent 的导航：不调处理函数，回话说明没动")
        #expect((r["structuredContent"] as? MCPObject)?[MCPToolResult.messageKey] as? String == AgentFollow.declined, "结构化里也有这句（Claude Code 只看结构化）")
        _ = try await c.call(name: "own", arguments: [:], context: agent)
        _ = try await c.call(name: "w", arguments: [:], context: agent)
        _ = try await c.call(name: "nav", arguments: [:], context: outside)
        #expect(hits.names == ["own", "w", "nav"], "自己判断的、写入的、外部客户端的都照常调")
        c.followEnabled = { true }
        _ = try await c.call(name: "nav", arguments: [:], context: agent)
        #expect(hits.names.last == "nav" && hits.names.count == 4, "开关开着照常调")
    }

    @Test func numbersAreClampedToTheSchemaRange() {
        let schema = MCPSchema.object(["limit": MCPSchema.integer("n", min: 1, max: 100), "frac": MCPSchema.number("0…1"),
                                       "w": MCPSchema.integer("px", min: 200), "name": MCPSchema.string("s")])
        let c = MCPCatalog.clamped(schema, ["limit": 500, "w": "50", "frac": 3, "name": "x", "extra": 9])
        #expect(c["limit"] as? Int == 100 && c["w"] as? Int == 200, "超出的夹到边上（字符串数字也认）")
        #expect(c["frac"] as? Int == 3 && c["name"] as? String == "x" && c["extra"] as? Int == 9, "没声明范围的、不是数的不动")
        let ok = MCPCatalog.clamped(schema, ["limit": 20, "w": true])
        #expect(ok["limit"] as? Int == 20 && ok["w"] as? Bool == true, "范围内的、布尔不动（布尔留给处理函数报错）")
    }
}
