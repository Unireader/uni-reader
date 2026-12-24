import Foundation
import PDFKit
import Combine
import UniCore

/// 推给平板的：当前页元信息、文档布局与视口（清理方案 T18 / AS C 从 AppModel 拆出）。
extension AppModel {
    // MARK: - 推当前页元信息给平板

    /// 推平板当前会话的页元信息（页号/总页数/页尺寸）。**只发标量，不在这里渲染页图**。
    /// ⚠️ 性能红线（2026-07-27 实测定位）：本方法由 `sessionChanged` 驱动，即**每翻过一页边界就跑一次，
    /// 且在主线程**。旧实现在这里同步跑 `PageRenderer.png(maxWidth: 1600)` = PDFKit 渲染整页 →
    /// NSImage → TIFF（~13MB 未压缩）→ 重解码 → PNG deflate，大扫描件单次上百毫秒，还要和
    /// `PageRenderEngine` 的后台队列抢 PDFDocument 锁 → 连续翻页每跨一页卡顿一下（关掉平板服务即消失）。
    /// 而那张图只存进 `LANServer.pagePNG` 给「无 `?i=` 的旧采集页」兜底，当时的平板端
    /// 一律走 `/page.png?i=N` → `pageProvider` → `renderPage`（服务 queue + NSCache）。
    /// 即：纯浪费。故整段删除；采集页 2026-10-30 删掉后，缺参数的请求直接回 400（见 `LANServer.route`），
    /// 现在的平板端只有安卓（`PageFetcher.kt`）。
    func push() {
        guard server.hasClients, let s = padSession, let pdf = s.pdf,
              let b = s.pageSize(s.currentPageIndex) else { return }
        padRender.setPad(pdf: pdf, key: s.displayKey, align: s.scanAlign)   // 方案 B：更新按页渲染源
        server.setPage(index: s.currentPageIndex,
                       count: pdf.pageCount,
                       width: Double(b.width),
                       height: Double(b.height))
        pushLayout()
        pushStrokesIfDocChanged(s)
    }

    /// 平板看到的文档变了（pad 下拉切档 / Mac 切激活窗口 / 重载文档）→ 立即补发该文档全部笔迹与文字笔记。
    /// 平板收到新 docId 的 layout 会清空本地笔迹，不补发就得等下一次书写/擦除才恢复。
    /// 必须在 pushLayout 之后调用：平板上 layout 清空在前、strokes 恢复在后。
    func pushStrokesIfDocChanged(_ s: DocSession) {
        // 带上显示身份：扫描页对齐一切换 `layout.v` 就变，平板据此清空本地笔迹——这里不跟着补发就一直空着
        let key = (s.documentId ?? s.contentHash) + "|" + s.displayKey
        guard !key.isEmpty, key != pushedStrokesKey else { return }
        pushedStrokesKey = key
        broadcastStrokes()
        broadcastNotes()
        broadcastLayers()
        broadcastCanvas()   // 画板模式逐文档记，换文档必须跟着换（否则平板还按上一本的页边布局画）
    }

    /// 把画板模式（开关 + 每侧页边宽度）推给平板。**Mac 是唯一真源**（同 radial/pressRing 的惯例）：
    /// 页边宽度由阅读区按笔迹越界量档位化（`CanvasMargin`），跳档时经 `session.canvasMarginLive` 落到
    /// 这里再广播。页边笔迹本身仍走既有的 `strokes`/`ink`（只是 x 越出 0…1），故不需要别的协议改动。
    func broadcastCanvas() {
        guard server.hasClients, let s = padSession else { return }
        server.broadcast(["type": "canvas", "on": s.canvasMode,
                          "margin": s.canvasMode ? s.canvasMarginLive : 0])
    }

    // MARK: - 方案 B：布局与视口

    /// 推平板当前会话的文档布局（每页原始宽高）。仅文档变化时推；`force` 用于新平板连接时补发。
    /// 避免每次滚动/翻页重广播 layout，减少平板端无谓 relayout 与回环噪声。
    func pushLayout(force: Bool = false) {
        guard server.hasClients, let s = padSession else { return }
        // 当前不是 PDF（习题 / 画板 / Markdown 标签）：这一次什么都没发，记下的「推过」作废。
        // 否则平板在习题页上（重）连进来时补发落空，切回原来那篇又被当成「推过了」跳掉 → 平板一直没有页、白屏。
        // 笔迹那条去重同理：layout 重发会让平板清空笔迹，不跟着作废就补不回来。
        guard let pdf = s.pdf else { pushedLayoutKey = ""; pushedStrokesKey = ""; return }
        let key = s.displayKey
        if !force && key == pushedLayoutKey { return }
        pushedLayoutKey = key
        // 每页显示尺寸（含旋转换边、扫描页对齐，`DocSession.pageSize`）
        let pages: [[Double]] = (0..<pdf.pageCount).map { i in
            let b = s.pageSize(i) ?? .zero
            return [Double(b.width), Double(b.height)]
        }
        // docId / v = 显示身份（`SCAN-ALIGN-PLAN.md §4`）：没开对齐就是内容哈希，与从前逐字节相同；
        // 开着时带戳，平板页图缓存按 `v` 换键，目录 / 书签的核对也用同一个值。
        server.broadcast([
            "type": "layout",
            "docId": key,
            "v": key,
            "count": pdf.pageCount,
            "pages": pages
        ])
        // 平板收到 layout 会把滚动位置重置到第一页。平板钉到一个还没装载的后台标签时，装载里恢复进度发的
        // viewport 比这条 layout 先到、被它冲掉，平板就停在第一页、直到 Mac 上激活那个标签才跳过去。
        // 所以每发一次 layout 都紧跟着补一次当前进度（新平板连接那条路径本来就这么做，重复一次无害）。
        pushCurrentViewport()
    }

    /// Mac 侧导航 → 广播视口锚点给平板。origin=pad 不回发（避免与平板回传成环）；
    /// 其余来源（mac 滚动 / toc 跳转 / search 命中 / restore 进度恢复 / sim）都是 Mac 侧位置变化，统一下发。
    func macScrolled(_ s: DocSession) {
        guard server.hasClients, s.id == padSession?.id,
              let a = s.scrollAnchor, a.origin != "pad" else { return }
        server.broadcast(["type": "viewport", "page": a.page, "frac": a.frac, "seq": a.seq])
    }

    /// 把平板当前会话的阅读位置补发给平板（force 绕过平板端 seq 去重，seq 可能早已应用过）。
    /// 用于新平板连接、平板切换文档后，让平板立即落到 Mac 当前进度，而不是停在第 1 页。
    func pushCurrentViewport() {
        guard server.hasClients, let s = padSession else { return }
        let page = s.scrollAnchor?.page ?? s.currentPageIndex
        let frac = s.scrollAnchor?.frac ?? 0
        // 在第 1 页顶部也照发（2026-12-24）：平板换文档时会先摆回这篇上次在它那儿的位置（`ANDROID-MODE2-PLAN.md §11`），
        // 不发的话 Mac 上这篇后来滚回了顶部，平板却停在它记的旧位置。原先这种情况不发，是因为平板收到 layout 一律归零。
        server.broadcast(["type": "viewport", "page": page, "frac": frac, "force": true])
    }
}
