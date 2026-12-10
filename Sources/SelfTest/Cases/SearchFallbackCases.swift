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
}
#endif
