#if DEBUG
import AppKit
import UniCore
import UniStore

/// 平板删改名草稿纸、加改删书签的 Mac 侧（`REQUIREMENTS.md §1.8`、`§1.9`「待真机验证」的 Mac 那一半；分拣见 `records/MANUAL-CHECKS-TRIAGE.md`）：
/// 经平板上行的同一个处理函数喂 `scratchRename` / `scratchDelete` / `bookmarkEdit`，查落库与回推给平板的全量。
@MainActor
enum PadEditCases {
    static func padEdits(_ x: SelfTestContext) async throws {
        let app = x.app, s = x.s, tab = x.pdfTab
        guard let store = x.ws.store else { throw SelfTestFailure("库没开") }
        var frames: [[String: Any]] = []
        let pinned0 = app.padSelectedSessionID
        app.server.recorder = { frames.append($0) }
        app.padSelectedSessionID = tab.id
        defer { app.server.recorder = nil; app.padSelectedSessionID = pinned0; if s.openPadID != nil { s.openPadID = nil } }
        func send(_ o: [String: Any]) { app.server.onMessage?(o) }
        func lastList(_ type: String) -> [[String: Any]]? {
            frames.last { $0["type"] as? String == type }?["list"] as? [[String: Any]]
        }
        let page = s.currentPageIndex

        // §1.8：平板新建一张纸 → 改名 → 删
        let pads0 = Set(s.scratchPads.map(\.id))
        send(["type": "scratchAdd", "page": page, "nx": 0.4, "ny": 0.4])
        guard let pad = s.scratchPads.first(where: { !pads0.contains($0.id) }), let i = s.scratchPads.firstIndex(where: { $0.id == pad.id }) else {
            throw SelfTestFailure("平板新建草稿纸没成")
        }
        frames.removeAll()
        send(["type": "scratchRename", "index": i, "title": "  自测改的名  "])
        _ = await x.wait(2) { lastList("scratchpads")?.contains { $0["id"] as? String == pad.id.uuidString && $0["title"] as? String == "自测改的名" } == true }
        x.check(lastList("scratchpads")?.contains { $0["id"] as? String == pad.id.uuidString && $0["title"] as? String == "自测改的名" } == true,
                "平板改草稿纸名：去掉首尾空白，全量回推里是新名字")
        tab.flushPersist()
        _ = await x.wait(3) { ((try? store.scratchPads(documentId: x.docId)) ?? []).contains { $0.id == pad.id.uuidString && $0.title == "自测改的名" } }
        x.check(((try? store.scratchPads(documentId: x.docId)) ?? []).contains { $0.id == pad.id.uuidString && $0.title == "自测改的名" }, "改的名落了库")
        frames.removeAll()
        send(["type": "scratchDelete", "index": i])
        _ = await x.wait(2) { lastList("scratchpads").map { !$0.contains { $0["id"] as? String == pad.id.uuidString } } == true }
        x.check(lastList("scratchpads").map { !$0.contains { $0["id"] as? String == pad.id.uuidString } } == true, "平板删草稿纸：全量回推里没了")
        tab.flushPersist()
        _ = await x.wait(3) { !((try? store.scratchPads(documentId: x.docId)) ?? []).contains { $0.id == pad.id.uuidString } }
        x.check(!((try? store.scratchPads(documentId: x.docId)) ?? []).contains { $0.id == pad.id.uuidString }, "删掉的纸库里也没了")

        // §1.9：平板加 / 改名 / 删书签
        let bid = UUID()
        func inList() -> [String: Any]? { lastList("bookmarks")?.first { $0["id"] as? String == bid.uuidString } }
        frames.removeAll()
        send(["type": "bookmarkEdit", "op": 0, "id": bid.uuidString, "title": "", "page": page, "frac": 0.3])
        x.check(!s.bookmarks.contains { $0.id == bid }, "加书签名字为空：Mac 这边也拒")
        send(["type": "bookmarkEdit", "op": 0, "id": bid.uuidString, "title": " 自测书签 ", "page": 99999, "frac": 2])
        let maxPage = (s.pdf?.pageCount ?? 1) - 1
        x.check(s.bookmarks.contains { $0.id == bid && $0.title == "自测书签" && $0.page == maxPage && $0.frac == 1 },
                "平板加书签：落进会话，页码与位置夹到合法范围")
        x.check(inList()?["title"] as? String == "自测书签", "加书签：全量回推里有它")
        send(["type": "bookmarkEdit", "op": 1, "id": bid.uuidString, "title": "自测书签改"])
        x.check(inList()?["title"] as? String == "自测书签改", "改书签名：全量回推里是新名字")
        tab.flushPersist()
        await x.sleep(0.3)
        x.check(s.persistedBookmarks.isClean(s.bookmarks), "书签落了库（对账快照与会话一致）")
        send(["type": "bookmarkEdit", "op": 2, "id": bid.uuidString])
        x.check(!s.bookmarks.contains { $0.id == bid } && inList() == nil && lastList("bookmarks") != nil, "删书签：会话与全量回推里都没了")
        tab.flushPersist()
    }
}
#endif
