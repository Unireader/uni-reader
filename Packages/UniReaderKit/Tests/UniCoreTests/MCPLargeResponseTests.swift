import Foundation
import Testing
@testable import UniCore

/// 大响应拦截（2026-12-12 用户要）：读取类工具的结果太大时先不回内容、回提示（怎么缩小 / 带 allow_large 再调）；
/// 写入类照回（事已经做了）；`allow_large: true` 放行；`tools/list` 里读取类都声明了这个参数（schema 不许多余的键）。
@Suite struct MCPLargeResponseTests {
    final class Calls: @unchecked Sendable { var n = 0 }

    func catalog(_ calls: Calls, size: Int) -> MCPCatalog {
        let c = MCPCatalog()
        c.largeResponseTokens = 1_000
        let big = String(repeating: "题", count: size)   // 一个中文字算一个 token
        let schema = MCPSchema.object(["limit": MCPSchema.integer("n", min: 1), "fields": MCPSchema.array(of: MCPSchema.string("f"), "f"),
                                       "name": MCPSchema.string("s")])
        c.register(MCPTool(name: "list_big", title: "", description: "", inputSchema: schema, tier: .read) { _, _ in
            calls.n += 1
            return MCPToolResult(text: "short", structured: ["total": 47, "items": [big]])
        })
        c.register(MCPTool(name: "write_big", title: "", description: "", inputSchema: MCPSchema.object([:]), tier: .write) { _, _ in
            MCPToolResult(text: big)
        })
        c.register(MCPTool(name: "text_big", title: "", description: "", inputSchema: MCPSchema.object([:]), tier: .read) { _, _ in
            MCPToolResult(text: big)
        })
        return c
    }

    func text(_ r: MCPObject) -> String { (r["content"] as? [MCPObject])?.first?["text"] as? String ?? "" }
    let ctx = MCPCallContext(clientName: "t", clientVersion: "", writesEnabled: true)

    @Test func bigReadIsHeldBackWithAHint() async throws {
        let c = catalog(Calls(), size: 5_000)
        let r = try await c.call(name: "list_big", arguments: [:], context: ctx)
        #expect(r["isError"] as? Bool == true && r["structuredContent"] == nil, "不回内容（出错的结果不带结构化，不撞 outputSchema）")
        let t = text(r)
        #expect(t.contains("about 50") && t.contains("limit 1000"), "说了多大、上限多少：\(t)")
        #expect(t.contains("47 item"), "有 total 就说一共多少条")
        #expect(t.contains("`fields`") && t.contains("`limit`") && !t.contains("`name`"), "只提这个工具有的、能缩小范围的参数")
        #expect(t.contains("allow_large: true"), "说怎么拿整份")
        let ok = try await c.call(name: "list_big", arguments: ["allow_large": true], context: ctx)
        #expect(ok["isError"] as? Bool == false && ok["structuredContent"] != nil, "allow_large 放行")
        let t2 = try await c.call(name: "text_big", arguments: [:], context: ctx)
        #expect(t2["isError"] as? Bool == true && text(t2).contains("Ask for less"), "只有文字的也拦；没有可缩小的参数就笼统提示")
    }

    @Test func smallReadAndWritesPassThrough() async throws {
        let c = catalog(Calls(), size: 500)
        let r = try await c.call(name: "list_big", arguments: [:], context: ctx)
        #expect(r["isError"] as? Bool == false && r["structuredContent"] != nil, "没超上限照回")
        let big = catalog(Calls(), size: 5_000)
        let w = try await big.call(name: "write_big", arguments: [:], context: ctx)
        #expect(w["isError"] as? Bool == false && text(w).count == 5_000, "写入类不拦（事已经做了）")
    }

    @Test func listingDeclaresAllowLargeOnReadToolsOnly() {
        let c = catalog(Calls(), size: 1)
        let tools = Dictionary(uniqueKeysWithValues: c.listing().map { ($0["name"] as! String, $0) })
        func props(_ n: String) -> MCPObject { ((tools[n]?["inputSchema"] as? MCPObject)?["properties"] as? MCPObject) ?? [:] }
        #expect(props("list_big")["allow_large"] != nil && props("text_big")["allow_large"] != nil)
        #expect(props("write_big")["allow_large"] == nil)
        #expect(MCPSchemaCheck.malformed(tools["list_big"]!["inputSchema"] as! MCPObject).isEmpty, "加了参数的 schema 仍合规")
    }

    @Test func tokenEstimate() {
        #expect(MCPLargeResponse.estimatedTokens("abcdefgh") == 2)
        #expect(MCPLargeResponse.estimatedTokens("中文题干") == 4)
        #expect(MCPLargeResponse.estimatedTokens("") == 0)
    }
}
