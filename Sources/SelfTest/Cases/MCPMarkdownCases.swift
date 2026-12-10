#if DEBUG
import AppKit
import UniCore

/// Agent 改 Markdown 笔记的一组工具（`MARKDOWN-NOTES-PLAN.md` §14~§16、§22 实测清单 125、126、129、133、134、136、210，
/// 原写「待用户实测」；分拣见 `records/MANUAL-CHECKS-TRIAGE.md`）。走真工具：建、同名再建、挪进多级目录、改名联动改链接、
/// 插页面图、删除后断链、反向链接带行号。
@MainActor
enum MCPMarkdownCases {
    static func tools(_ x: SelfTestContext) async throws {
        let catalog = x.app.mcp.catalog
        let ctx = MCPCallContext(clientName: "selftest", clientVersion: "", writesEnabled: true)
        let wsPath = x.ws.folder?.path ?? ""
        func call(_ name: String, _ a: MCPObject = [:]) async throws -> MCPObject {
            try await catalog.call(name: name, arguments: a.merging(["workspace": wsPath]) { l, _ in l }, context: ctx)
        }
        func sc(_ r: MCPObject) -> MCPObject { (r["structuredContent"] as? MCPObject) ?? [:] }
        func failed(_ r: MCPObject) -> String? {
            r["isError"] as? Bool == true ? (((r["content"] as? [MCPObject])?.first?["text"] as? String) ?? "?") : nil
        }
        func text(_ ref: String) async throws -> String { sc(try await call("read_markdown", ["note_ref": ref, "limit": 200]))["text"] as? String ?? "" }
        func notes(titled t: String) async throws -> [MCPObject] {
            ((sc(try await call("list_markdown_notes"))["notes"] as? [MCPObject]) ?? []).filter { ($0["title"] as? String) == t }
        }
        let tag = String(UUID().uuidString.prefix(4))
        let ta = "自测MD甲\(tag)", tb = "自测MD乙\(tag)", gone = "自测MD丙\(tag)"

        // 125：建笔记，侧栏 / 列表里马上有
        let a = sc(try await call("create_markdown", ["title": ta, "text": "第一行\n见 [[\(tb)]]"]))
        let b = sc(try await call("create_markdown", ["title": tb, "text": "回链 [[\(ta)]]\n第二行 [[\(gone)]]"]))
        guard var refA = a["ref"] as? String, let refB = b["ref"] as? String else { throw SelfTestFailure("create_markdown 没给 ref") }
        let listedA = try await notes(titled: ta).count, textA0 = try await text(refA)
        x.check(listedA == 1 && textA0.contains("[[\(tb)]]"), "建的笔记列得出、正文对")

        // 126：同名再建 = 不写、报「已存在」并给出原来那篇的 ref，不多出「名字-2」
        let again = try await call("create_markdown", ["title": ta, "text": "不该写进去"])
        let textA1 = try await text(refA), countA = try await notes(titled: ta).count, dup = try await notes(titled: ta + "-2").count
        let msg = failed(again) ?? ""
        x.check(msg.contains("already exists") && msg.contains(refA) && textA1.contains("第一行") && countA == 1 && dup == 0,
                "同名再建：报「已存在」并给出原来那篇的 ref、正文没被盖、没有第二篇（\(msg.isEmpty ? "未报错" : "已报错")）")

        // 134：反向链接带行号；全库断链
        let links = sc(try await call("markdown_links", ["note_ref": refA]))
        let back = (links["backlinks"] as? [MCPObject]) ?? []
        x.check(back.contains { $0["note_ref"] as? String == refB && $0["line"] as? Int == 1 }, "反向链接：乙第 1 行链到甲")
        let broken = ((sc(try await call("markdown_links", ["broken_only": true]))["broken"] as? [MCPObject]) ?? [])
        x.check(broken.contains { ($0["target"] as? String) == gone && $0["note_ref"] as? String == refB && $0["line"] as? Int == 2 },
                "全库断链：乙第 2 行的 [[\(gone)]]")

        // 129：挪进不存在的多级目录，[[名字]] 照样解析
        let moved = sc(try await call("rename_markdown", ["note_ref": refA, "folder": "自测\(tag)/多级/目录"]))
        refA = moved["ref"] as? String ?? refA
        x.check((moved["relative_path"] as? String)?.hasPrefix("自测\(tag)/多级/目录/") == true, "挪进多级目录（\(moved["relative_path"] ?? "-")）")
        let backAfterMove = (sc(try await call("markdown_links", ["note_ref": refA]))["backlinks"] as? [MCPObject]) ?? []
        x.check(backAfterMove.contains { $0["note_ref"] as? String == refB }, "挪了目录：乙里的 [[\(ta)]] 照样指到甲")

        // 210：改名联动改链接（只换目标名），回话列出
        let renamed = sc(try await call("rename_markdown", ["note_ref": refA, "title": ta + "改"]))
        refA = renamed["ref"] as? String ?? refA
        let relinked = (renamed["relinked"] as? [MCPObject]) ?? []
        let textB = try await text(refB)
        x.check(!relinked.isEmpty && textB.contains("[[\(ta)改]]"), "改名：乙里的链接改成新名字、回话里列出（\(relinked.count) 处）")

        // 136：插第 1 页的图到末尾，文件在
        let img = sc(try await call("add_markdown_image", ["note_ref": refA, "document_id": x.docId, "page": 1, "width": 400]))
        let file = img["image_file"] as? String ?? ""
        let textA2 = try await text(refA).trimmingCharacters(in: .whitespacesAndNewlines)
        x.check(FileManager.default.fileExists(atPath: file) && textA2.hasSuffix((img["embed"] as? String) ?? "∅"),
                "插页面图：末尾一行是嵌入、图片文件在（\(URL(fileURLWithPath: file).lastPathComponent)）")

        // 133：删一篇进废纸篓，指向它的链接报成断链
        let del = try await call("delete_markdown", ["note_ref": refB])
        let leftB = try await notes(titled: tb).count
        x.check(failed(del) == nil && leftB == 0, "删掉乙：列表里没了" + (failed(del).map { "（\($0)）" } ?? ""))
        let broken2 = ((sc(try await call("markdown_links", ["broken_only": true]))["broken"] as? [MCPObject]) ?? [])
        x.check(broken2.contains { ($0["target"] as? String) == tb }, "删了乙：甲里的 [[\(tb)]] 成了断链")
        _ = try? await call("delete_markdown", ["note_ref": refA])
    }
}
#endif
