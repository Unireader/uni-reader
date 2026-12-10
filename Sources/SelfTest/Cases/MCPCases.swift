#if DEBUG
import AppKit
import UniCore
import UniStore

/// MCP 工具经工具表真调一遍（清理方案 T8）：入参读取器与 id 前缀解析在真工具里生效（模块测试只测得到函数本身）。
@MainActor
enum MCPCases {
    static func args(_ x: SelfTestContext) async throws {
        let catalog = x.app.mcp.catalog
        let ctx = MCPCallContext(clientName: "selftest", clientVersion: "", writesEnabled: true)
        let wsPath = x.ws.folder?.path ?? ""
        func call(_ name: String, _ a: MCPObject) async throws -> MCPObject {
            try await catalog.call(name: name, arguments: a.merging(["workspace": wsPath]) { l, _ in l }, context: ctx)
        }
        func invalid(_ name: String, _ a: MCPObject) async -> String? {
            do { _ = try await call(name, a); return nil } catch let e as MCPInvalidParams { return e.message } catch { return "\(error)" }
        }
        func failed(_ r: MCPObject) -> String? {
            guard r["isError"] as? Bool == true else { return nil }
            return ((r["content"] as? [MCPObject])?.first?["text"] as? String) ?? "?"
        }

        // 小数参数收字符串（原来 "0.5" 静默变 0，P0-24）
        let before = Set(x.s.bookmarks.map(\.id))
        let r = try await call("add_bookmark", ["document_id": x.docId, "page": 2, "frac": "0.5", "title": "自测-MCP-书签"])
        let made = (r["structuredContent"] as? MCPObject).flatMap { $0["id"] as? String }
        x.check(failed(r) == nil && made != nil, "add_bookmark 成功" + (failed(r).map { "：\($0)" } ?? ""))
        let b = x.s.bookmarks.first { !before.contains($0.id) }
        x.check(b?.frac == 0.5, "frac 传字符串 \"0.5\" 当 0.5（得到 \(b?.frac ?? -1)）")
        x.check(await invalid("add_bookmark", ["document_id": x.docId, "page": 2, "frac": true, "title": "x"]) == "argument 'frac' must be a number",
                "frac 传 true 报参数错误，不当 1")

        // id 前 8 位删得掉；写错的整批不删
        if let made {
            let bad = try await call("delete_annotations", ["document_id": x.docId, "ids": [String(made.prefix(8)), "nope1234"]])
            x.check(failed(bad)?.contains("nope1234") == true && x.s.bookmarks.contains { $0.id.uuidString == made },
                    "一个找不到：报出来、整批不删")
            let del = try await call("delete_annotations", ["document_id": x.docId, "ids": [String(made.prefix(8)).lowercased()]])
            x.check(failed(del) == nil && !x.s.bookmarks.contains { $0.id.uuidString == made }, "小写的 8 位前缀删得掉" + (failed(del).map { "：\($0)" } ?? ""))
        }

        // 数组里混了别的类型：报错带下标（原来悄悄丢掉）
        x.check(await invalid("delete_annotations", ["document_id": x.docId, "ids": ["abc", 3]]) == "argument 'ids[1]' must be a string",
                "ids 里混数字：报 ids[1]")
        x.check(await invalid("search", ["query": "矛盾", "kinds": ["pdf", 7]]) == "argument 'kinds[1]' must be a string",
                "search 的 kinds 混数字：报 kinds[1]")
        x.check(await invalid("goto", ["document_id": x.docId, "page": 1, "frac": "half"]) == "argument 'frac' must be a number",
                "goto 的 frac 不是数：报参数错误")
    }
}
#endif
