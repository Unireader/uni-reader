#if DEBUG
import AppKit
import UniCore
import UniAnim

/// 出图工具真调一次、解开返回的图看内容（`BOARD-NOTE-PLAN.md §13-b`、`ANIM-BLOCK-PLAN.md §7` A1-6，原写「待用户实测」；
/// 分拣见 `records/MANUAL-CHECKS-TRIAGE.md`）：`render_board` 出的图方向对（L 形笔迹不倒不翻）；`render_anim` 用参考里的第一个例子出得了图。
@MainActor
enum MCPRenderCases {
    static func renders(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared else { throw SelfTestFailure("没有 AppDelegate") }
        let ctx = MCPCallContext(clientName: "selftest", clientVersion: "", writesEnabled: true)
        func call(_ name: String, _ a: MCPObject) async throws -> MCPObject {
            try await x.app.mcp.catalog.call(name: name, arguments: a.merging(["workspace": x.ws.folder?.path ?? ""]) { l, _ in l }, context: ctx)
        }
        func image(_ r: MCPObject) -> NSBitmapImageRep? {
            guard let item = (r["content"] as? [MCPObject])?.first(where: { $0["type"] as? String == "image" }),
                  let b64 = item["data"] as? String, let data = Data(base64Encoded: b64) else { return nil }
            return NSBitmapImageRep(data: data)
        }
        func dark(_ rep: NSBitmapImageRep, _ fx: Double, _ fy: Double) -> Bool {   // 按图宽高的比例取点，左上原点
            let px = Int(fx * Double(rep.pixelsWide)), py = Int(fy * Double(rep.pixelsHigh))
            var darkest: CGFloat = 1
            for dx in -3...3 { for dy in -3...3 {
                if let c = rep.colorAt(x: px + dx, y: py + dy)?.usingColorSpace(.deviceGray) { darkest = min(darkest, c.whiteComponent) }
            } }
            return darkest < 0.5
        }

        // §13-b：分页画板第 1 页写一个「L」：左边一竖从上到下，底下一横往右
        let board = try x.ws.createBoard(title: "自测-出图方向",
                                         spec: .init(paged: (size: CGSize(width: 400, height: 500), template: .blank, count: 1)))
        guard let c = delegate.spawnTab(after: x.c.tabs, select: false) else { throw SelfTestFailure("开不了标签") }
        defer { x.dismiss(c); x.c.tabs.focusWindow() }
        let tab = c.tabs.tab, s = tab.session
        tab.openBoard(board.id)
        _ = await x.wait(3) { s.isPagedBoard }
        let o = s.boardLayout.origin(0)
        func line(_ a: CGPoint, _ b: CGPoint) -> InkStroke {
            InkStroke(page: 0, color: InkColor(r: 0, g: 0, b: 0, a: 1), width: 10, type: .ballpoint,
                      points: (0...20).map { k in let t = Double(k) / 20
                          return InkPoint(o.x + a.x + (b.x - a.x) * t, o.y + a.y + (b.y - a.y) * t, 0.6) }, padId: board.id)
        }
        s.scratchStrokes = [line(CGPoint(x: 60, y: 60), CGPoint(x: 60, y: 440)), line(CGPoint(x: 60, y: 440), CGPoint(x: 340, y: 440))]
        tab.flushPersist()
        _ = await x.wait(3) { s.persistedScratchStrokes.isClean(s.scratchStrokes) }
        let rb = try await call("render_board", ["board_id": board.id.uuidString, "page": 1, "width": 400])
        guard let rep = image(rb) else { throw SelfTestFailure("render_board 没回图") }
        x.check(dark(rep, 0.15, 0.3) && dark(rep, 0.15, 0.8), "render_board：左边那一竖在左边、从上到下")
        x.check(dark(rep, 0.7, 0.88) && !dark(rep, 0.7, 0.2), "render_board：那一横在底下（不是上下颠倒到顶上）")
        x.check(!dark(rep, 0.85, 0.5), "render_board：右边是空的（不是左右翻过来）")

        // ANIM A1-6：render_anim 用参考里的第一个例子
        let ra = try await call("render_anim", ["text": AnimText.examples[0]])
        let sc = (ra["structuredContent"] as? MCPObject) ?? [:]
        let pic = image(ra)
        x.check(ra["isError"] as? Bool != true && pic != nil && (pic?.pixelsWide ?? 0) > 100 && (sc["steps"] as? Int ?? 0) > 0,
                "render_anim：参考第一个例子出得了图（\(pic?.pixelsWide ?? 0)×\(pic?.pixelsHigh ?? 0)，\(sc["steps"] ?? "-") 步）")
    }
}
#endif

#if DEBUG
/// MCP 资源（`MCP-PLAN.md §16.2` 第 ⑥ 条，原写「待用户实测」）：真提供者按 URI 读开着的那本书——
/// 列表里有它；`…/page/1` 回那一页的文字；`…/page/1/image` 回能解开的 JPEG；认不出的 URI 抛「找不到」。客户端怎么当附件附是另一回事。
@MainActor
enum MCPResourceCases {
    static func resources(_ x: SelfTestContext) async throws {
        let p = MCPResources.provider(catalog: x.app.mcp.catalog)
        let listed = await p.list()
        let base = "unireader://doc/\(x.docId)"
        x.check(listed.contains { ($0["uri"] as? String) == base }, "resources/list：列出了开着的这本书")
        let text = try await p.read(base + "/page/1")
        x.check(text.mimeType == "text/plain" && text.text != nil, "读 …/page/1：回那一页的文字（\(text.mimeType)）")
        let img = try await p.read(base + "/page/1/image")
        let rep = img.blob.flatMap { NSBitmapImageRep(data: $0) }
        x.check(img.mimeType == "image/jpeg" && rep != nil && (rep?.pixelsWide ?? 0) >= 1000, "读 …/page/1/image：回能解开的 JPEG（宽 \(rep?.pixelsWide ?? 0)）")
        var notFound = false
        do { _ = try await p.read("unireader://nope") } catch is MCPResourceNotFound { notFound = true }
        x.check(notFound, "认不出的 URI：报「找不到」")
    }
}
#endif
