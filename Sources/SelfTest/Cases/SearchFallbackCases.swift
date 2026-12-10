#if DEBUG
import AppKit
import UniCore

/// 语义搜索用不了时退回关键词（`SEARCH-PLAN.md §8` 144-c、145-b，原写「待用户实测」；分拣见 `records/MANUAL-CHECKS-TRIAGE.md`）：
/// 开着语义搜索但本机模型不在 → 搜索照样有关键词结果、说明原因；换成 OpenAI 兼容接口但连不上（地址指向本机一个没人听的端口）
/// → 关键词结果照样有、说明语义那一路失败。只改自测副本自己的偏好设置，不碰钥匙串。
@MainActor
enum SearchFallbackCases {
    static func searchFallback(_ x: SelfTestContext) async throws {
        let d = UserDefaults.standard, ws = x.ws
        let keys = [SemanticSearchSettings.enabledKey, SemanticSearchSettings.providerKey, SemanticSearchSettings.urlKey]
        let saved = keys.map { d.object(forKey: $0) }
        defer { for (k, v) in zip(keys, saved) { if let v { d.set(v, forKey: k) } else { d.removeObject(forKey: k) } } }
        let word = "自测退回词" + String(UUID().uuidString.prefix(4))
        let note = try ws.createNote(title: "自测-搜索退回")
        try ws.saveNoteBody(note, text: "这一段里有 \(word) 这个词。")
        defer { if let u = ws.noteURL(note) { try? FileManager.default.trashItem(at: u, resultingItemURL: nil) }; ws.refreshNotes() }
        let ctx = MCPCallContext(clientName: "selftest", clientVersion: "", writesEnabled: true)
        func search() async throws -> (mode: String?, hits: Int, message: String) {
            let r = try await x.app.mcp.catalog.call(name: "search", arguments: [
                "workspace": ws.folder?.path ?? "", "query": word, "mode": "auto", "wait": 20,
            ], context: ctx)
            let sc = (r["structuredContent"] as? MCPObject) ?? [:]
            let text = ((r["content"] as? [MCPObject])?.first?["text"] as? String) ?? ""
            return (sc["mode"] as? String, (sc["hits"] as? [MCPObject])?.count ?? 0, text)
        }

        // 144-c：语义搜索开着、选本机模型，但模型不在（自测副本的家目录是临时的，从没下过）
        d.set(true, forKey: SemanticSearchSettings.enabledKey)
        d.set(SemanticSearchSettings.Provider.local.rawValue, forKey: SemanticSearchSettings.providerKey)
        let a = try await search()
        x.check(a.mode == "keyword" && a.hits >= 1, "本机模型不在：退回关键词、照样搜得到（\(a.mode ?? "-")，\(a.hits) 条）")
        x.check(a.message.contains("Semantic search is on but"), "本机模型不在：说明了原因")

        // 145-b：换成 OpenAI 兼容接口，地址连不上（本机 1 号端口没人听）
        d.set(SemanticSearchSettings.Provider.openai.rawValue, forKey: SemanticSearchSettings.providerKey)
        d.set("http://127.0.0.1:1/v1", forKey: SemanticSearchSettings.urlKey)
        let b = try await search()
        x.check(b.hits >= 1, "接口连不上：关键词结果照样有（\(b.mode ?? "-")，\(b.hits) 条）")
        // 出错原因记在索引的语义状态里（设置那一行显示的就是它）。搜索一次会重开一轮算向量、开头先清掉上次的错，
        // 所以这里直接看索引状态，不再搜
        guard let index = SearchService.index(for: ws) else { throw SelfTestFailure("没有搜索索引") }
        var err: String?
        let end = Date().addingTimeInterval(8)
        while err == nil, Date() < end { await x.sleep(0.3); err = await index.embedProgress.lastError }
        let line = await SearchService.status()
        x.check(err != nil, "接口连不上：语义那一路的出错原因记下了（\(err ?? "无")）")
        x.check(line.contains(err ?? "∅"), "设置页那一行显示这个原因")
    }

    /// `SEARCH-PLAN.md §8` 第 142 条：刚导入一批大书、索引还没建完时搜——不等（wait = 0）的搜索结果里说明「索引还在建、结果可能不全」，
    /// 带上还差几篇；隔一会儿再搜，已建的块数只涨不跌；等它建完，说明消失、能搜到新书里的词。
    static func searchBuilding(_ x: SelfTestContext) async throws {
        let ws = x.ws, tag = String(UUID().uuidString.prefix(4))
        let dir = x.out.appendingPathComponent("data/search-building-\(tag)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var docs: [String] = []
        for i in 0..<6 {
            let u = dir.appendingPathComponent("自测建索引\(tag)-\(i).pdf")
            try Fixtures.makeTextPDF(at: u, pages: 120)
            docs.append(try await ws.importPDF(at: u).document.id)
        }
        defer { for d in docs { try? ws.trashDocument(id: d) } }
        let ctx = MCPCallContext(clientName: "selftest", clientVersion: "", writesEnabled: true)
        func search(wait: Int) async throws -> (complete: Bool, pending: Int, chunks: Int, hits: Int, text: String) {
            let r = try await x.app.mcp.catalog.call(name: "search", arguments: [
                "workspace": ws.folder?.path ?? "", "query": "lazy dog", "mode": "keyword", "wait": wait,
            ], context: ctx)
            let sc = (r["structuredContent"] as? MCPObject) ?? [:], idx = (sc["index"] as? MCPObject) ?? [:]
            let text = ((r["content"] as? [MCPObject])?.first?["text"] as? String) ?? ""
            return (idx["complete"] as? Bool ?? true, idx["pending"] as? Int ?? 0, idx["chunks"] as? Int ?? 0, (sc["hits"] as? [MCPObject])?.count ?? 0, text)
        }
        let first = try await search(wait: 0)
        x.check(!first.complete && first.pending > 0, "刚导入 6 本大书就搜（不等）：索引没建完、还差 \(first.pending) 篇")
        x.check(first.text.contains("still being built"), "结果里说明「索引还在建、结果可能不全」")
        var chunks = [first.chunks], last = first
        for _ in 0..<40 where !last.complete {
            await x.sleep(0.4)
            last = try await search(wait: 0)
            chunks.append(last.chunks)
        }
        x.check(zip(chunks, chunks.dropFirst()).allSatisfy { $0 <= $1 } && (chunks.last ?? 0) > (chunks.first ?? 0),
                "隔一会儿再搜：已建的块数只涨不跌（\(chunks.first ?? 0) → \(chunks.last ?? 0)，\(chunks.count) 次）")
        let done = last.complete ? last : try await search(wait: 60)
        x.check(done.complete && !done.text.contains("still being built") && done.hits > 0, "建完：说明消失、搜得到（\(done.hits) 条）")
    }
}
#endif
