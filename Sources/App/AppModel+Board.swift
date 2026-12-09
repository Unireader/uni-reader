import Foundation
import UniCore
import UniStore

/// 画板笔记的平板同步（`BOARD-NOTE-PLAN.md §4`）。笔迹那部分走草稿纸的 `scratchpads` / `scratchStrokes`
/// （画板会话里那张纸永远开着），这里只多两条下行（`boards` / `boardImages`）与两条上行（`boardOpen` / `boardAdd`），
/// 外加分页画板那几条（§9.5）与双向的视口 `boardViewport`（§10.1）。
extension AppModel {

    /// 被跟随会话是什么（`boards.kind`）：0 = PDF（或空标签）、1 = Markdown 笔记、2 = 画板笔记、3 = 习题。
    private func followKind(_ s: DocSession) -> Int {
        s.isBoard ? 2 : (s.showsMarkdown ? 1 : (s.exerciseScopeKey.isEmpty ? 0 : 3))
    }

    /// 画板列表 + 被跟随会话的类型。客户端接入、跟随的会话变化、画板增删改名时发。
    /// `current`：画板 = 那一篇的 id；习题 = 那一组的范围键（`PROTOCOL.md §4.9`）。
    func broadcastBoards() {
        guard server.hasClients, let s = padSession else { return }
        let list: [[String: Any]] = s.workspaceBoards.map { ["id": $0.id.uuidString, "title": $0.displayName] }
        let kind = followKind(s)
        server.broadcast(["type": "boards", "kind": kind,
                          "current": kind == 3 ? s.exerciseScopeKey : (s.board?.id.uuidString ?? ""), "list": list])
        broadcastBoardPages()   // 跟随的会话一变，页也跟着换（不是分页画板 = 空表）
        broadcastBoardViewport(s)
        broadcastBoardScroll(s)   // 分页画板：平板接入 / 切到这篇时对齐到 Mac 此刻的位置
        if kind == 1 { broadcastMarkdownNote(force: true) }   // Markdown 标签：紧跟一份正文（`PROTOCOL.md §4.10`）
        // 习题分组跟着「被跟随会话所在的工作区」走：凡是会发 `boards` 的时机（接入 / 换会话 / 换工作区）都补一份
        broadcastExerciseGroups()
    }

    /// 分页画板 Mac 这边滚到的位置（`BOARD-NOTE-PLAN.md §12`）：画板视图本机滚动 / 打开摆好时调，
    /// 平板跟随过去。跟随平板的过程中视图不调（防回环）。还没有位置（见 `boardSyncAnchor`）不发。
    func broadcastBoardScroll(_ s: DocSession) {
        guard server.hasClients, s.id == padSession?.id, s.isPagedBoard,
              let id = s.board?.id, let a = boardSyncAnchor(s) else { return }
        server.broadcast(["type": "boardScroll", "id": id.uuidString, "page": a.page, "frac": a.frac,
                          "t": ProcessInfo.processInfo.systemUptime * 1000])
    }

    /// 分页画板的同步位置：会话上记着的那份；还没有、也没有画板视图（标签自启动以来没在 Mac 上显示过，平板也没滚过）
    /// 就按库里存的视口折算一份记上（锚线同 `scheduleDetachedBoardSave` 取 `boardAnchorLine`）。
    /// 2026-10-10 用户报：平板在标签栏点一个 Mac 上没激活的分页画板，总是回到第一页——那时没人报过位置，
    /// 平板收不到 `boardScroll` 只能停在首页顶，一滚还会把这个位置写回库、盖掉原来的。
    /// 有视图就等它摆好自己报；库里没存过就没有位置（首页顶，与平板默认一致）。
    func boardSyncAnchor(_ s: DocSession) -> (page: Int, frac: Double)? {
        if let a = s.boardScrollAnchor { return a }
        let l = s.boardLayout
        guard s.isPagedBoard, s.boardView == nil, l.count > 0, let id = s.board?.id, let store = s.store,
              let row = (try? store.board(id: id.uuidString)) ?? nil, row.viewportZoom > 0 else { return nil }
        let p = (row.viewportY + Double(boardAnchorLine) / row.viewportZoom) / l.stride
        let page = min(max(Int(floor(p)), 0), l.count - 1)
        let a = (page: page, frac: p - Double(page))
        s.boardScrollAnchor = a
        return a
    }

    /// 平板 `boardScroll`：平板在分页画板上滚到的位置，交给开着这篇的画板视图平滑跟过去。不是这篇就丢。
    func applyBoardScroll(_ obj: [String: Any], to s: DocSession) {
        guard s.isPagedBoard, let id = obj["id"] as? String, id == s.board?.id.uuidString else { return }
        let page = (obj["page"] as? NSNumber)?.intValue ?? 0
        let frac = (obj["frac"] as? NSNumber)?.doubleValue ?? 0
        let t = (obj["t"] as? NSNumber)?.doubleValue ?? 0
        guard frac.isFinite else { return }
        // 先记在会话上：标签没激活时没有画板视图接这条，切回来按它摆、补发也发它（不然会把平板拽回旧位置）
        s.boardScrollAnchor = (page, frac)
        boardAnchorMoved(s)   // 平板滚出它那份笔迹的几页了就换一份（`AppModel+Scratch.boardWindow`）
        s.boardScrollFromPad.send((page, frac, t))
        if s.boardView == nil { scheduleDetachedBoardSave(s) }
    }

    /// 画板标签没激活时平板在滚：停手 0.6s 把位置写进库，免得没切回这个标签就退出 / 关标签、进度丢了。
    /// 库里存的是 Mac 视图的视口（原点 + 缩放），这里沿用库里那份的缩放与横向，竖向按同步锚线反推
    /// （锚线取画板视图上次用的，`boardAnchorLine`）。库里从没存过（缩放 ≤ 0）就不写，切回标签时按会话上的位置摆。
    func scheduleDetachedBoardSave(_ s: DocSession) {
        detachedBoardSave?.cancel()
        let work = DispatchWorkItem { [weak self, weak s] in
            guard let self, let s, s.boardView == nil, s.isPagedBoard, let id = s.board?.id,
                  let a = s.boardScrollAnchor, let store = s.store,
                  let row = (try? store.board(id: id.uuidString)) ?? nil, row.viewportZoom > 0 else { return }
            let z = row.viewportZoom
            let y = (Double(a.page) + a.frac) * s.boardLayout.stride - Double(self.boardAnchorLine) / z
            try? store.saveBoardViewport(id: id.uuidString, x: row.viewportX, y: y, zoom: z)
        }
        detachedBoardSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    /// 被跟随画板在库里存的视口（`BOARD-NOTE-PLAN.md §10.1`），紧跟 `boards` / `boardPages` 发；客户端只在刚打开
    /// 这一篇、用户还没动过视口时复位一次。读库而不读 `s.board?.viewport`：那是装载时的快照，之后 Mac 本机与
    /// 平板写回的都不在里面。没存过发 `zoom = 0`。
    private func broadcastBoardViewport(_ s: DocSession) {
        guard let id = s.board?.id else { return }
        let row = (try? s.store?.board(id: id.uuidString)) ?? nil
        server.broadcast(["type": "boardViewport", "id": id.uuidString,
                          "x": row?.viewportX ?? 0, "y": row?.viewportY ?? 0, "zoom": row?.viewportZoom ?? 0])
    }

    /// 平板 `boardViewport`：平板上动过视口后回传。按 id 只写库里那三列（不动 `updated_at`、不广播，Mac 这边
    /// 开着的同一篇也不跟着挪——视口各端各自的）。不要求这篇此刻还开着：平板切走那一刻补发的那份到达时，
    /// Mac 多半已经换到下一篇了。
    func applyBoardViewport(_ obj: [String: Any], to s: DocSession) {
        guard let id = UUID(uuidString: obj["id"] as? String ?? ""),
              let x = (obj["x"] as? NSNumber)?.doubleValue, let y = (obj["y"] as? NSNumber)?.doubleValue,
              let z = (obj["zoom"] as? NSNumber)?.doubleValue,
              x.isFinite, y.isFinite, z.isFinite, z > 0 else { return }
        try? s.store?.saveBoardViewport(id: id.uuidString, x: x, y: y, zoom: z)
    }

    /// 当前画板上的图（不是画板会话时发空表）。图片本体客户端按 `GET /image?h=<sha>` 自取。
    func broadcastBoardImages() {
        guard server.hasClients else { return }
        guard let s = padScratchSession else { server.broadcast(["type": "boardImages", "list": [[String: Any]]()]); return }
        // 先把这几张图登记给 `/image`（只认登记过的 sha，不拿请求里的字符串拼路径）
        var files: [String: URL] = [:]
        if let folder = s.workspaceFolder {
            for im in s.boardImages where files[im.image] == nil {
                for ext in ImageAssets.passthroughExts.sorted() {
                    let u = ImageAssets.url(in: folder, sha256: im.image, ext: ext)
                    if FileManager.default.fileExists(atPath: u.path) { files[im.image] = u; break }
                }
            }
        }
        padRender.setBoardImageFiles(files)
        let list: [[String: Any]] = s.boardImages.map { im in
            ["id": im.id.uuidString, "sha": im.image,
             "x": Double(im.rect.minX), "y": Double(im.rect.minY),
             "w": Double(im.rect.width), "h": Double(im.rect.height)]
        }
        server.broadcast(["type": "boardImages", "list": list])
    }

    /// 平板 `boardOpen`：在它跟随的那扇窗口里打开这篇画板（已开着就切过去）。
    func applyBoardOpen(_ obj: [String: Any]) {
        guard let cur = padSession, let id = UUID(uuidString: obj["id"] as? String ?? ""),
              let c = Self.controller(forSession: cur.id) else { return }
        padFollowBoardTab(c.tabs.openBoard(id).session)
    }

    /// 平板 `boardAdd`：新建一篇并打开。带可选尾部（`mode = 1`）= 分页画板（`BOARD-NOTE-PLAN.md §9.5`）。
    func applyBoardAdd(_ obj: [String: Any] = [:]) {
        guard let cur = padSession, let c = Self.controller(forSession: cur.id) else { return }
        var spec = WorkspaceManager.BoardSpec(paged: nil)
        if (obj["mode"] as? NSNumber)?.intValue == 1 {
            let w = (obj["w"] as? NSNumber)?.doubleValue ?? 595, h = (obj["h"] as? NSNumber)?.doubleValue ?? 842
            spec = WorkspaceManager.BoardSpec(paged: (CGSize(width: w > 1 ? w : 595, height: h > 1 ? h : 842),
                                                      BoardTemplate(code: (obj["template"] as? NSNumber)?.intValue ?? 0),
                                                      max(1, min((obj["count"] as? NSNumber)?.intValue ?? 1, 100))))
        }
        do {
            if let tab = try c.tabs.newBoard(spec: spec) { padFollowBoardTab(tab.session) }
        } catch {
            Alerts.report(error, in: c.window)
        }
    }

    /// 分页画板的页（不是分页画板时发 `n = 0`）。客户端按布局契约（`§9.2`）自己排页、画背景。
    func broadcastBoardPages() {
        guard server.hasClients else { return }
        let s = padScratchSession   // 平板在习题页上 = 题目草稿纸（永远是无限画布）
        let pages = s?.isPagedBoard == true ? s?.boardPages ?? [] : []
        let l = BoardLayout(pages: pages)
        server.broadcast(["type": "boardPages", "w": l.width, "h": l.height,
                          "list": pages.map { ["id": $0.id.uuidString, "template": Int($0.template.code)] }])
    }

    /// 平板 `boardPageAdd`：在末尾加页（到底上拉）。
    func applyBoardPageAdd(_ obj: [String: Any], to s: DocSession) {
        guard s.isPagedBoard else { return }
        s.appendBoardPages((obj["count"] as? NSNumber)?.intValue ?? 1)
    }

    /// 平板 `boardPageTemplate`：改某一页的背景（index 越界整帧丢弃）。
    func applyBoardPageTemplate(_ obj: [String: Any], to s: DocSession) {
        guard s.isPagedBoard, let i = (obj["index"] as? NSNumber)?.intValue, s.boardPages.indices.contains(i) else { return }
        s.setBoardTemplate(BoardTemplate(code: (obj["template"] as? NSNumber)?.intValue ?? 0), pages: [i])
    }

    /// 窗口替平板开好了画板标签之后调：平板若锁定在某个会话上（没在「跟随 Mac」），就把它锁到新标签。
    /// 跟随模式下新标签成为活动标签时 `setActive` 已经带过去了，不用管。
    func padFollowBoardTab(_ s: DocSession) {
        guard padSelectedSessionID != nil, padSelectedSessionID != s.id else { return }
        selectPadDoc(s.id.uuidString)
    }
}
