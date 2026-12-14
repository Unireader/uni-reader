import AppKit
import CryptoKit
import Foundation
import UniCore
import UniStore

/// 🔴 全项目**唯一**碰 App 活状态的 MCP 入口（方案 §5.1 / §5.3 第 3 条）：把 `AppDelegate` 的窗口、
/// `TabsModel` 的标签、`DocSession`、`WorkspaceManager` / `WorkspaceRegistry` 拼成给 Agent 的 DTO。
/// 全部 `@MainActor`，工具从自己的队列 `await MainActor.run { … }` 进来；**这里只拼装、不遍历笔迹点、不读 PDF**。
@MainActor
final class MCPFacade {
    static let shared = MCPFacade()

    // MARK: - 窗口

    var controllers: [ReaderWindowController] { AppDelegate.shared?.readerWindowControllers ?? [] }

    /// key 窗口；没有 key 的（App 不在前台）取最靠前那扇；一扇都没有 → nil。
    var keyController: ReaderWindowController? { AppDelegate.shared?.frontmostReader }

    func controller(windowId: String) throws -> ReaderWindowController {
        guard let c = controllers.first(where: { $0.windowId.uuidString == windowId }) else {
            throw MCPToolError("window '\(windowId)' not found; call get_state for current window ids")
        }
        return c
    }

    func controllers(for ws: WorkspaceManager) -> [ReaderWindowController] { ws.readers.all }

    /// 目标工作区：给了就要它（必须已开着，方案 §7.4 红线）；没给 = key 窗口的那个。
    /// 给的可以是 `.unrd` 路径，也可以是工作区的名字（2026-12-12：Agent 反映每次都得抄完整路径）——名字按显示名或文件夹名认，
    /// 不分大小写；同名的开着好几个就报错、列出各自的路径。
    func manager(workspacePath: String?) throws -> WorkspaceManager {
        if let p = workspacePath, !p.isEmpty {
            let url = URL(fileURLWithPath: (p as NSString).expandingTildeInPath)
            if let m = WorkspaceRegistry.shared.openManager(at: url) { return m }
            let open = WorkspaceRegistry.shared.openManagers
            let named = open.filter { Self.workspace($0, isNamed: p) }
            if named.count == 1 { return named[0] }
            if named.count > 1 {
                throw MCPToolError("several open workspaces are named “\(p)”: \(named.map { $0.folder?.path ?? $0.name }.joined(separator: ", ")); pass the .unrd path")
            }
            let names = open.map { "“\($0.name)”" }.joined(separator: ", ")
            throw MCPToolError("workspace is not open: \(p)" + (names.isEmpty ? "" : " (open: \(names))") + "; call open_workspace first")
        }
        guard let c = keyController else {
            throw MCPToolError("no reader window is open; call open_workspace first")
        }
        return c.workspace
    }

    /// 名字对得上：显示名，或文件夹名（带不带 `.unrd` 都行），不分大小写。路径（带 `/`）不按名字认。
    static func workspace(_ ws: WorkspaceManager, isNamed raw: String) -> Bool {
        let s = raw.trimmingCharacters(in: .whitespaces)
        guard !s.contains("/") else { return false }
        let bare = s.lowercased().hasSuffix("." + WorkspaceManager.packageExtension) ? String(s.dropLast(WorkspaceManager.packageExtension.count + 1)) : s
        let folder = ws.folder?.deletingPathExtension().lastPathComponent
        return [ws.name, folder].compactMap { $0 }.contains { $0.caseInsensitiveCompare(bare) == .orderedSame }
    }

    /// 按 id 找东西时挨个看的工作区：给了 `workspace` 就只它；否则 key 窗口的在前，再是其余开着的（不重复）。
    func candidateWorkspaces(explicit workspacePath: String?) throws -> [WorkspaceManager] {
        if let p = workspacePath, !p.isEmpty { return [try manager(workspacePath: p)] }
        var out = [keyController?.workspace].compactMap { $0 }
        for m in WorkspaceRegistry.shared.openManagers where !out.contains(where: { $0 === m }) { out.append(m) }
        return out
    }

    /// 这几篇文档在哪个工作区（全部工具同一条规则，清理方案 T8 / MS B2：原来 7 份、候选顺序各不相同）：
    /// 显式给的 > key 窗口里都有的 > 任一开着的都有的；显式给了但不全在里面也报错（列出缺的）。
    func workspace(containing ids: [String], explicit workspacePath: String?) throws -> WorkspaceManager {
        let all = try candidateWorkspaces(explicit: workspacePath)
        if let ws = all.first(where: { m in ids.allSatisfy { m.document(id: $0) != nil } }) { return ws }
        if let p = workspacePath, !p.isEmpty, let ws = all.first {
            let missing = ids.filter { ws.document(id: $0) == nil }
            throw MCPToolError("not in workspace “\(ws.name)”: \(missing.joined(separator: ", ")); call list_documents")
        }
        throw MCPToolError((ids.count == 1 ? "document '\(ids[0])' not" : "documents \(ids.joined(separator: ", ")) not")
                           + " found in any open workspace; call list_documents")
    }

    /// 一篇文档与它所在的工作区。
    func document(_ id: String, explicit workspacePath: String?) throws -> (WorkspaceManager, LibDocument) {
        let ws = try workspace(containing: [id], explicit: workspacePath)
        guard let doc = ws.document(id: id) else { throw MCPToolError("document '\(id)' not found; call list_documents") }
        return (ws, doc)
    }

    /// 没给 `document_id` 时 = key 窗口正开着的那篇。
    func documentIdOrActive(_ documentId: String?) throws -> String {
        if let documentId, !documentId.isEmpty { return documentId }
        guard let key = keyController else { throw MCPToolError("no reader window is open; pass document_id") }
        guard let d = key.tabs.tab.docID else { throw MCPToolError("the key window has no document open; pass document_id") }
        return d
    }

    // MARK: - DTO

    func workspaceDTO(_ ws: WorkspaceManager) -> MCPObject {
        ["id": ws.store?.meta("workspace_id") ?? "",
         "name": ws.name,
         "path": ws.folder?.path ?? "",
         "is_mirror": ws.isMirror]
    }

    func markdownDTO(_ ws: WorkspaceManager, _ ref: NoteRef, includeText: Bool) -> MCPObject {
        let source = ws.noteSource(id: ref.sourceID)
        let fileExists = ws.noteURL(ref).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        var o: MCPObject = ["ref": ref.key,
                            "title": ref.title,
                            "source": source?.name ?? ref.sourceID,
                            "source_kind": source?.kind.rawValue ?? "unknown",
                            "relative_path": ref.relPath,
                            "link": link(ws, markdown: ref.key),
                            "file_missing": !fileExists]
        if includeText {
            let text = liveMarkdown(ws, ref).text ?? ""
            o["text"] = text
            o["revision"] = Self.markdownRevision(text)
            o["line_count"] = MCPMarkdownText.lineCount(text)
        }
        return o
    }

    static func markdownRevision(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - get_state

    func state(mcp: MCPServer?) -> MCPObject {
        let key = keyController
        let app = AppDelegate.shared?.appModel
        return ["app": ["version": MCPServer.appVersion,
                        "pid": Int(ProcessInfo.processInfo.processIdentifier),
                        "writes_enabled": MCPServer.allowWrites,
                        "bind": (mcp ?? app?.mcp)?.effectiveBind.rawValue ?? MCPServer.bind.rawValue,
                        "deep_link": DeepLink.formatHint] as MCPObject,
                "key_window_id": key?.windowId.uuidString ?? NSNull(),
                "windows": controllers.map { windowDTO($0, isKey: $0 === key) },
                "tablet": ["running": app?.server.isRunning ?? false,
                           "clients": app?.server.clientCount ?? 0] as MCPObject]
    }

    // MARK: - list_workspaces

    func workspaces() -> MCPObject {
        let reg = WorkspaceRegistry.shared
        var seen = Set<String>()
        var out: [MCPObject] = []
        // 开着的排前面（含不在「最近」里的）
        for m in reg.openManagers {
            guard let folder = m.folder else { continue }
            seen.insert(WorkspaceRegistry.key(folder))
            out.append(["id": m.store?.meta("workspace_id") ?? "", "name": m.name, "path": folder.path,
                        "is_open": true, "is_mirror": m.isMirror,
                        "window_ids": controllers(for: m).map { $0.windowId.uuidString }])
        }
        for r in reg.recents {
            let url = WorkspaceRegistry.resolveOrSource(r)
            let k = WorkspaceRegistry.key(url)
            if seen.contains(k) { continue }
            seen.insert(k)
            var o: MCPObject = ["id": r.id, "name": r.name, "path": r.sourcePath, "is_open": false,
                                "available": FileManager.default.fileExists(atPath: url.path),
                                "window_ids": [String]()]
            if let mp = r.mirrorPath { o["mirror_path"] = mp }
            out.append(o)
        }
        return ["workspaces": out]
    }

    // MARK: - open_workspace

    func openWorkspace(path: String, activate: Bool) throws -> MCPObject {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
        do { try WorkspaceManager.validate(url) } catch {
            throw MCPToolError("not a UniReader workspace: \(path) (\(error.localizedDescription))")
        }
        let reg = WorkspaceRegistry.shared
        if let m = reg.openManager(at: url), let c = controllers(for: m).first {
            if activate { reg.activateWindow(forWorkspace: url) }
            return ["workspace": workspaceDTO(m), "window_id": c.windowId.uuidString, "was_open": true]
        }
        guard let delegate = AppDelegate.shared else { throw MCPToolError("app is not ready") }
        let c = try delegate.makeReaderWindow(workspacePath: url.path, docId: nil, activate: activate)
        return ["workspace": workspaceDTO(c.workspace), "window_id": c.windowId.uuidString, "was_open": false]
    }

    // MARK: - list_documents

    func documents(workspacePath: String?, group: String?) throws -> MCPObject {
        let ws = try manager(workspacePath: workspacePath)
        var docs = ws.documents
        if let group { docs = docs.filter { $0.group == group } }
        return ["workspace": workspaceDTO(ws),
                "groups": ws.groups,
                "documents": docs.map { documentDTO(ws, $0) }]
    }

    // MARK: - open_document

    func openDocument(documentId: String, workspacePath: String?, windowId: String?, page: Int?, activate: Bool) throws -> MCPObject {
        // 工作区：显式给的 > 指定窗口的 > 哪个开着的工作区有这篇 > key 窗口的
        let ws = windowId != nil ? try controller(windowId: windowId!).workspace
                                 : try workspace(containing: [documentId], explicit: workspacePath)
        guard let doc = ws.document(id: documentId) else {
            throw MCPToolError("document '\(documentId)' not found in workspace '\(ws.name)'; call list_documents")
        }

        let c: ReaderWindowController
        let tab: DocTabModel
        if let windowId {
            let host = try controller(windowId: windowId)
            tab = host.tabs.open(documentId)
            // 标签 = 系统窗口标签：可能切到 / 新开在组里另一扇窗口，回给 Agent 的 window_id 要是装着它的那扇
            c = AppDelegate.shared?.controller(owning: tab) ?? host
        } else {
            // 「已在显示 → 切过去；该工作区有窗 → 开标签；没窗 → 新开一扇」与 `unireader://` 链接共用
            // `AppDelegate.show`，别在这里另写一份。
            guard let delegate = AppDelegate.shared else { throw MCPToolError("app is not ready") }
            (c, tab) = try delegate.show(.pdf(documentID: documentId), in: ws, activate: activate)
        }
        if let page {
            let count = tab.session.pdf?.pageCount ?? doc.pageCount
            let idx = try PageNo.index(page, pageCount: count)
            tab.session.jump(page: idx, frac: 0, kind: .list, label: "Agent", origin: "mcp")
        }
        if activate {
            AppFront.activate()
            AppFront.show(c.window)
        }
        return ["session_id": tab.id.uuidString,
                "window_id": c.windowId.uuidString,
                "document": documentDTO(ws, doc),
                "page": PageNo.external(tab.session.currentPageIndex),
                "link": link(ws, doc: doc.id, page: PageNo.external(tab.session.currentPageIndex))]
    }

    // MARK: - 小工具

    nonisolated static func rectArray(_ r: CGRect) -> [Double] {
        [Double(r.minX), Double(r.minY), Double(r.width), Double(r.height)]
    }

    static func hex(_ c: InkColor) -> String {
        String(format: "#%02X%02X%02X", Int(c.r.rounded()), Int(c.g.rounded()), Int(c.b.rounded()))
    }
}
