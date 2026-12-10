import AppKit
import CryptoKit
import Foundation
import UniCore
import UniStore

/// 读取类工具的目标解析、get_current_view、goto（清理方案 T18 从 MCPFacade 拆出）。
extension MCPFacade {
    // MARK: - 读取类工具的目标解析

    /// 一次读取的目标：文件在哪、内容 hash（查 OCR 缓存用）、开着的话是哪个会话。
    struct DocTarget {
        var documentId: String?
        var title: String
        var path: String
        var contentHash: String
        var store: LibraryStore?
        /// 该会话当前页（`read_pages` 不给 `pages` 时的默认页）。
        var currentPage: Int?
        /// 扫描页对齐参数（`SCAN-ALIGN-PLAN.md`，没开 / 库外文件为 nil）：出图、首页尺寸、命中框都按对齐后的页面。
        var align: ScanAlignTable? = nil
    }

    /// `document_id` / `path` / 都不给（= key 窗口活动标签那篇）三种写法统一解析（方案 §6.1）。
    func resolveTarget(documentId: String?, path: String?, workspacePath: String?) throws -> DocTarget {
        if let path, !path.isEmpty {
            if documentId != nil { throw MCPInvalidParams("pass either document_id or path, not both") }
            let abs = (path as NSString).expandingTildeInPath
            guard FileManager.default.fileExists(atPath: abs) else { throw MCPToolError("file not found: \(path)") }
            return DocTarget(documentId: nil, title: (abs as NSString).lastPathComponent, path: abs, contentHash: "",
                             store: nil, currentPage: nil)
        }
        let ws: WorkspaceManager
        let id: String
        if let documentId, !documentId.isEmpty {
            id = documentId
            ws = try workspace(containing: [id], explicit: workspacePath)
        } else {
            guard let key = keyController else { throw MCPToolError("no reader window is open; pass document_id or path") }
            guard let d = key.tabs.tab.docID else {
                throw MCPToolError("the key window has no document open; pass document_id or path")
            }
            ws = key.workspace
            id = d
        }
        guard let doc = ws.document(id: id) else {
            throw MCPToolError("document '\(id)' not found in workspace '\(ws.name)'")
        }
        let f = ws.fileInfo(documentId: id)
        guard let p = f.path, f.exists else {
            throw MCPToolError("document '\(doc.title)' has no readable file (\(f.path ?? "no path")); re-link it in UniReader")
        }
        let tab = sessionsShowing(id).first
        let hash = tab?.session.contentHash.isEmpty == false ? tab!.session.contentHash : f.hash
        let align = tab.map { $0.session.scanAlign } ?? ws.scanAlign(contentHash: hash, pageCount: doc.pageCount)
        return DocTarget(documentId: id, title: doc.title, path: p, contentHash: hash, store: ws.store,
                         currentPage: tab?.session.currentPageIndex, align: align)
    }

    /// `get_document` 用：库里那一行的 DTO（库外文件没有）。
    func documentDTO(documentId: String) -> MCPObject? {
        for m in WorkspaceRegistry.shared.openManagers {
            if let d = m.document(id: documentId) { return documentDTO(m, d) }
        }
        return nil
    }

    // MARK: - get_current_view（批 2）

    func currentView(windowId: String?) throws -> MCPObject {
        let c: ReaderWindowController
        if let windowId { c = try controller(windowId: windowId) }
        else {
            guard let k = keyController else { throw MCPToolError("no reader window is open") }
            c = k
        }
        let tab = c.tabs.tab
        let s = tab.session
        let content = tab.content
        var o: MCPObject = ["window_id": c.windowId.uuidString,
                            "session_id": tab.id.uuidString,
                            "workspace": workspaceDTO(c.workspace),
                            "content_type": TabContent.kind(of: content).rawValue,
                            "document_id": NSNull()]
        // 按 `DocTabModel.content` 分支，键与 `MCPTools.getCurrentView` 的 schema 一一对应（自测 `mcpSchemas` 逐键校验）
        let docId: String
        switch content {
        case .markdown(let ref)?:
            o["title"] = ref.title
            o["link"] = link(c.workspace, markdown: ref.key)
            o["markdown"] = markdownDTO(c.workspace, ref, includeText: true)
            return o
        case .exercises(let scope)?:
            // 习题标签（2026-11-12，`EXERCISE-PLAN.md §27`）：哪一组、第几题、屏幕上显示的作答
            o["document_id"] = scope.documentId ?? NSNull()
            o["title"] = tab.tabTitle
            let state = exerciseTabState(c.workspace, scope: scope)
            if let id = (state["current"] as? MCPObject)?["id"] as? String { o["link"] = link(c.workspace, exercise: id) }
            o["exercises"] = state
            return o
        case .schedule?:
            // 日程标签（v26，`SCHEDULE-PLAN.md §6`）：看的是哪一天、选中了哪一件
            o["title"] = tab.tabTitle
            o["schedule"] = ["day": tab.scheduleShownDay.isEmpty ? ScheduleDay.today() : tab.scheduleShownDay,
                             "item_id": tab.scheduleSelectedItem ?? NSNull()] as MCPObject
            return o
        case .board(let bid)?:
            // 画板标签：只报是哪一块（看内容用 render_board）。原来没有这一支，报成 empty（P0-11）
            o["title"] = tab.tabTitle
            o["board_id"] = bid.uuidString
            return o
        case .web(let wid)?:
            // 网页标签（`WEB-DOC-PLAN.md`）：只报是哪一份
            o["title"] = tab.tabTitle
            o["web_id"] = wid
            return o
        case .image(let ref)?:
            // 图片标签：只报是哪一张（笔记源里的路径，同 `note_ref`）
            o["title"] = tab.tabTitle
            o["note_ref"] = ref.key
            return o
        case nil:
            return o
        case .pdf(let d)?:
            docId = d
        }
        o["document_id"] = docId
        o["title"] = tab.tabTitle
        let page = PageNo.external(s.scrollAnchor?.page ?? s.currentPageIndex)
        let frac = s.scrollAnchor?.frac ?? 0
        o["page"] = page
        o["frac"] = frac
        o["link"] = link(c.workspace, doc: docId, page: page, frac: frac)
        o["page_count"] = s.pdf?.pageCount ?? 0
        o["zoom"] = Double(s.readZoom)
        o["canvas_mode"] = s.canvasMode
        o["file_missing"] = tab.missingDoc != nil
        if let sel = s.currentSelection, !sel.text.isEmpty, let first = sel.rects.keys.min() {
            o["selection"] = ["page": PageNo.external(first),
                              "text": sel.text,
                              "rects": (sel.rects[first] ?? []).map(Self.rectArray)] as MCPObject
        }
        if !s.toc.isEmpty {
            let chapter = TOCEntry.chapterLabel(for: s.currentPageIndex, in: s.toc)
            if !chapter.isEmpty { o["chapter"] = chapter }
        }
        return o
    }

    // MARK: - goto（批 2，导航）

    /// 找目标会话：`session_id` > `document_id`（正显示它的标签，key 窗口优先）> `window_id`（活动标签）> key 窗口活动标签。
    private func targetTab(sessionId: String?, documentId: String?, windowId: String?) throws -> (ReaderWindowController, DocTabModel) {
        if let sessionId {
            guard let uuid = UUID(uuidString: sessionId),
                  let c = controllers.first(where: { $0.tabs.owns(uuid) }) else {
                throw MCPToolError("session '\(sessionId)' not found; call get_state")
            }
            return (c, c.tabs.tab)
        }
        if let documentId {
            let showing = sessionsShowing(documentId)
            guard !showing.isEmpty else {
                throw MCPToolError("document '\(documentId)' is not open in any tab; call open_document first")
            }
            let key = keyController
            let t = showing.first { key?.tabs.owns($0.id) == true } ?? showing[0]
            guard let c = controllers.first(where: { $0.tabs.owns(t.id) }) else { throw MCPToolError("window not found") }
            return (c, t)
        }
        let c: ReaderWindowController
        if let windowId { c = try controller(windowId: windowId) }
        else {
            guard let k = keyController else { throw MCPToolError("no reader window is open") }
            c = k
        }
        return (c, c.tabs.tab)
    }

    func goto(page: Int, frac: Double, sessionId: String?, documentId: String?, windowId: String?, activate: Bool) throws -> MCPObject {
        let (c, tab) = try targetTab(sessionId: sessionId, documentId: documentId, windowId: windowId)
        guard let pdf = tab.session.pdf else {
            throw MCPToolError("that tab has no document loaded")
        }
        let idx = try PageNo.index(page, pageCount: pdf.pageCount)
        let f = min(max(frac, 0), 1)
        tab.realize()   // 后台标签冷启动恢复时只记了要开哪篇，这里先装出来
        tab.session.jump(page: idx, frac: f, kind: .list, label: "Agent", origin: "mcp")
        if activate {
            NSApp.activate(ignoringOtherApps: true)
            c.window?.makeKeyAndOrderFront(nil)
        }
        return ["session_id": tab.id.uuidString, "window_id": c.windowId.uuidString,
                "document_id": tab.docID ?? NSNull(), "page": page, "frac": f,
                "link": link(c.workspace, doc: tab.docID, page: page, frac: f)]
    }
}
