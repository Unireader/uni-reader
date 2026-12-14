import AppKit
import Combine
import PDFKit
import UniCore
import UniformTypeIdentifiers
import UniStore
import UniSync
import UniSyncClient

/// 工具栏上的工作区菜单：最近 / 切换 / 离线副本 / 服务器同步那几项与确认框（清理方案 T18 / WC C2 从 ReaderWindowController 拆出）。
extension ReaderWindowController {
    // MARK: 工作区菜单
    //
    // 迁移前这是 SwiftUI 侧栏里一条 `.toolbar`（装进 hosting controller 后整块失效）。
    // 「打开 / 新建 / 最近」窗口层自己就能做；「重命名 / 离线副本 / 同步」要弹的是侧栏那边的
    // sheet，直接调本窗口的侧栏（`sidebarVC`）。

    func workspaceMenu() -> NSMenu {
        let m = NSMenu()
        m.delegate = self
        m.identifier = NSUserInterfaceItemIdentifier("workspace")
        buildWorkspaceMenu(m)
        return m
    }

    private func buildWorkspaceMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        // 启动页（本机最近的 + 各台服务器上的工作区），同「文件 › 工作区…」⇧⌘O
        add(menu, L("Workspaces…"), #selector(menuShowWorkspaces), symbol: "square.grid.2x2")
        menu.addItem(.separator())
        add(menu, L("Open Workspace…"), #selector(menuOpenWorkspace), symbol: "folder")
        add(menu, L("New Workspace…"), #selector(menuNewWorkspace), symbol: "folder.badge.plus")
        add(menu, L("Rename Workspace…"), #selector(menuRenameWorkspace), symbol: "pencil")
        // 旧数据改成新写法（2026-12-12 用户定：习题长链接改短，以后别的升级也放这里；`DataUpgrade`）
        add(menu, L("Upgrade Data…"), #selector(menuUpgradeData), symbol: "arrow.up.doc")
        add(menu, L("Open from Server…"), #selector(menuOpenFromServer), symbol: "server.rack")
        menu.addItem(.separator())
        // 服务器工作区（`SERVER-MODE-PLAN.md`）：本机缓存本身就是离线副本，不再给「保留离线副本」；
        // 打开 / 关闭时自动同步，开着时只推不拉，这里给一个立即推送的入口和一行状态。
        // 镜像与源盘互斥：镜像不能再做镜像，源盘也没有「同步回去」这回事——
        // 两个入口只出现一个，不给用户做无效选择的机会（沿用迁移前的判断）。
        if workspace.isServerWorkspace {
            menu.addItem(.sectionHeader(title: serverStatusLine))
            add(menu, L("Upload Changes Now"), #selector(menuPushNow), symbol: "arrow.up.circle")
            // 删得太多停下来了：在这里确认；同步时自动处理掉的冲突：在这里看
            if ServerSyncCoordinator.shared.pendingDeletes(of: workspace.folder) != nil {
                add(menu, L("Review Deletions…"), #selector(menuReviewDeletes), symbol: "exclamationmark.triangle")
            }
            let conflicts = ServerSyncCoordinator.shared.conflicts(of: workspace.folder).count
            if conflicts > 0 {
                add(menu, String(format: L("Sync Conflicts (%d)…"), conflicts), #selector(menuShowConflicts),
                    symbol: "arrow.triangle.branch")
            }
            // 就地变成缓存的原件（如移动硬盘上的）可以变回本地；App 缓存目录里的不给（变回了也还藏在 App 的数据目录里）
            if let folder = workspace.folder, !ServerSyncCoordinator.isInCachesFolder(folder) {
                add(menu, L("Convert to Local Workspace…"), #selector(menuConvertToLocal), symbol: "folder")
            }
            // 另存成一份独立的本地工作区（含全部 PDF、换新身份），这里的服务器工作区不动（§13.15）
            add(menu, L("Download as Local Workspace…"), #selector(menuDownloadAsLocal), symbol: "square.and.arrow.down")
        } else if workspace.isMirror {
            add(menu, L("Sync to Source…"), #selector(menuSyncToSource),
                symbol: "arrow.triangle.2.circlepath")
        } else {
            // 「保留离线副本」是**状态**不是动作：勾上 = 这个工作区我要能离线用。
            let keep = add(menu, L("Keep Offline Copy"), #selector(menuToggleOfflineCopy),
                           symbol: "externaldrive.badge.timemachine")
            keep.state = keptOffline ? .on : .off
            if keptOffline { menu.addItem(.sectionHeader(title: lastSyncedLine)) }
            add(menu, L("Upload to Server…"), #selector(menuUploadToServer), symbol: "icloud.and.arrow.up")
        }
        let recents = WorkspaceRegistry.shared.recents
        if !recents.isEmpty {
            menu.addItem(.separator())
            // 侧栏只留「快速切过去」；移除/清空统一在「文件 → 最近打开」。
            menu.addItem(.sectionHeader(title: L("Recent Workspaces")))
            for r in recents {
                let it = NSMenuItem(title: r.name, action: #selector(menuOpenRecent(_:)), keyEquivalent: "")
                it.target = self
                it.representedObject = WorkspaceRegistry.resolveOrSource(r).path
                // 换图标就够了，不加字：一眼看出「点它现在是离线读」
                it.image = NSImage(systemSymbolName: WorkspaceRegistry.opensOffline(r)
                                   ? "externaldrive.badge.timemachine" : "folder",
                                   accessibilityDescription: nil)
                menu.addItem(it)
            }
        }
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ sel: Selector, symbol: String? = nil) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: sel, keyEquivalent: "")
        it.target = self
        if let symbol { it.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        menu.addItem(it)
        return it
    }

    /// 这个工作区当下**确实**有一份可用的离线副本（记录挂着、文件也还在）。
    private var keptOffline: Bool {
        guard let folder = workspace.folder else { return false }
        return WorkspaceRegistry.shared.mirrorPath(forSource: folder, id: workspace.workspaceId) != nil
    }

    /// 借出记录就在源库自己的 meta 里，读它不额外开连接。
    private var lastSyncedLine: String {
        guard let at = workspace.checkouts.first?.lastSyncedAt, let d = ISO.date(at) else {
            return L("Never synced back")
        }
        return String(format: L("Last synced %@"), d.formatted(date: .abbreviated, time: .shortened))
    }

    /// 服务器工作区的那一行状态（菜单打开时现算）。
    private var serverStatusLine: String {
        let host = workspace.serverURL.flatMap { URL(string: $0)?.host } ?? ""
        switch ServerSyncCoordinator.shared.status(of: workspace.folder) {
        case .synced(let d)?:
            return String(format: L("Server %@ · synced %@"), host, d.formatted(date: .omitted, time: .shortened))
        case .syncing?: return String(format: L("Server %@ · syncing…"), host)
        case .offline?: return String(format: L("Server %@ · offline, using the local copy"), host)
        case .failed(let m)?: return String(format: L("Server %@ · sync failed: %@"), host, m)
        case .noAccount?: return L("Not signed in to this server (Settings › Servers)")
        case .needsConfirm(let n)?: return String(format: L("Server %@ · paused: %d deletions need your OK"), host, n)
        case nil: return String(format: L("Server %@"), host)
        }
    }

    @objc func menuUpgradeData() { DataUpgrade.run(workspace, window: window) }

    @objc private func menuOpenFromServer() {
        window?.contentViewController?.presentAsSheet(OpenFromServerController())
    }
    @objc private func menuUploadToServer() {
        window?.contentViewController?.presentAsSheet(UploadToServerController(workspace: workspace))
    }
    @objc private func menuPushNow() {
        let ws = workspace
        Task { await ServerSyncCoordinator.shared.push(ws) }
    }

    /// 「删得太多先问」：说清这次要从服务器删掉多少、各是什么，确认了才推。
    /// 同步卡住时主动弹的那次由工作区一级挑窗口（`WorkspaceWindows.offerDeleteReview`），这里是菜单「检查删除…」。
    @objc private func menuReviewDeletes() {
        guard let win = window, let x = ServerSyncCoordinator.shared.pendingDeletes(of: workspace.folder) else { return }
        presentDeleteReview(x, in: win)
    }

    func presentDeleteReview(_ x: SyncDeleteGuard.Excess, in win: NSWindow) {
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = String(format: L("Delete %d items from the server?"), x.total)
        let lines = x.byTable.prefix(6).map { "\(ServerSyncCoordinator.tableName($0.table)) × \($0.count)" }
        a.informativeText = L("These were deleted on this Mac. Uploading will delete them on the server and on your other devices too. Nothing has been uploaded yet.")
            + "\n\n" + lines.joined(separator: "\n")
        a.addButton(withTitle: L("Delete on Server"))
        a.addButton(withTitle: L("Not Now"))
        a.buttons.first?.hasDestructiveAction = true
        let ws = workspace
        a.beginSheetModal(for: win) { resp in
            if resp == .alertFirstButtonReturn { ServerSyncCoordinator.shared.confirmDeletes(ws) }
        }
    }

    /// 同步冲突报告：两边改了同一处时已经按规则自动处理了，这里列出来让用户知道（新的在上）。
    @objc private func menuShowConflicts() {
        guard let win = window else { return }
        let list = ServerSyncCoordinator.shared.conflicts(of: workspace.folder)
        guard !list.isEmpty else { return }
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 440, height: 220))
        text.isEditable = false
        text.drawsBackground = false
        text.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        text.textColor = .labelColor
        text.string = list.reversed().map { "\($0.at.formatted(date: .omitted, time: .shortened))  \($0.text)" }
            .joined(separator: "\n")
        let scroll = NSScrollView(frame: text.frame)
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.documentView = text
        let a = NSAlert()
        a.messageText = String(format: L("%d sync conflicts were resolved automatically"), list.count)
        a.informativeText = L("The same item was changed on two devices. The newer change was kept (for an edit against a delete, the edit). Nothing needs to be done unless something looks wrong.")
        a.accessoryView = scroll
        a.addButton(withTitle: L("OK"))
        a.addButton(withTitle: L("Clear List"))
        let folder = workspace.folder
        a.beginSheetModal(for: win) { resp in
            if resp == .alertSecondButtonReturn { ServerSyncCoordinator.shared.clearConflicts(of: folder) }
        }
    }
    /// 「变回本地工作区…」：确认后停同步、去掉库里记的服务器（服务器上那份不动）。
    /// 本机没有文件的书列出来：变回之后不会再从服务器下载（原本就缺文件的旧版本也在其中，所以只提示、不拦）。
    @objc private func menuConvertToLocal() {
        guard let win = window else { return }
        let ws = workspace
        let missing = ws.documents.filter { !ws.hasLocalFile($0.id) }.map(\.title)
        let a = NSAlert()
        a.messageText = String(format: L("Convert “%@” to a local workspace?"), ws.name.isEmpty ? L("Workspace") : ws.name)
        var text = L("It will stop syncing with the server. The copy on the server isn’t touched; changes you make here from now on stay on this Mac.")
        if !missing.isEmpty {
            let names = missing.prefix(8).joined(separator: "、") + (missing.count > 8 ? "…" : "")
            text += "\n\n" + String(format: L("%d PDFs aren’t on this Mac and won’t be downloaded from the server afterwards: %@"),
                                    missing.count, names)
        }
        a.informativeText = text
        a.addButton(withTitle: L("Convert to Local Workspace"))
        a.addButton(withTitle: L("Cancel"))
        a.beginSheetModal(for: win) { [weak self] resp in
            guard resp == .alertFirstButtonReturn else { return }
            Task { @MainActor in
                do {
                    try await ServerSyncCoordinator.shared.detach(ws)
                    self?.refreshToolbarStates()    // 工具栏的工作区图标不跟工作区的变化刷，这里推一次
                } catch {
                    Alerts.report(error, in: self?.window)
                }
            }
        }
    }

    /// 「下载为本地工作区…」：先选保存位置（默认名「<名字>（本地）」），再在面板里做（`DownloadAsLocalController`）。
    @objc private func menuDownloadAsLocal() {
        guard let win = window else { return }
        let ws = workspace
        let panel = NSSavePanel()
        panel.allowedContentTypes = [WorkspacePanels.workspaceType]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = String(format: L("%@ (Local)"), ws.name.isEmpty ? L("Workspace") : ws.name)
        panel.prompt = L("Save")
        panel.message = L("Choose where to save the local workspace. It gets every PDF, note and image, and doesn’t sync with the server.")
        panel.beginSheetModal(for: win) { [weak self] resp in
            guard resp == .OK, let url = panel.url, let self else { return }
            // 选到了已有的工作区：不覆盖（保存面板问过「替换」也不行，那是一整库笔记）
            if WorkspaceManager.hasLibrary(url) {
                Alerts.report(message: ServerExport.Failure.destinationIsWorkspace.localizedDescription, in: self.window)
                return
            }
            DispatchQueue.main.async {
                self.window?.contentViewController?.presentAsSheet(DownloadAsLocalController(workspace: ws, destination: url))
            }
        }
    }

    /// 这扇窗口眼下显示着这本书吗（标签、参考窗）。「移除本机文件」前要问（`ServerSyncCoordinator.removeLocalFile`）。
    func isShowing(documentId: String) -> Bool {
        tabs.tab.docID == documentId || (refWindow.docID == documentId && refWindow.pdf != nil)
    }

    @objc func addPDF() { openPDF() }
    @objc private func menuShowWorkspaces() { WorkspacesWindowController.show() }
    // 选已有的 / 新建工作区的面板与启动页共用（`WorkspacePanels`）
    @objc private func menuOpenWorkspace() { WorkspacePanels.chooseExisting() }
    @objc private func menuNewWorkspace() { WorkspacePanels.createNew() }
    // 工具栏里的工作区菜单是本窗口的：直接交给本窗口的侧栏（原先发广播、各窗口问「我是不是 key」）
    @objc private func menuRenameWorkspace() { sidebarVC?.renameWorkspace() }
    @objc private func menuSyncToSource() { sidebarVC?.presentSync(.fromMirror, switchTo: nil) }
    @objc private func menuToggleOfflineCopy() {
        if keptOffline { sidebarVC?.confirmDropMirror() } else { sidebarVC?.presentMakeMirror() }
    }
    @objc private func menuOpenRecent(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        openRecentWorkspace(URL(fileURLWithPath: path))
    }
}

extension ReaderWindowController: NSMenuDelegate {
    /// 工作区菜单**展开前**重建：离线副本的开关状态、最近列表都可能在两次点击之间变了。
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu.identifier?.rawValue == "workspace" else { return }
        buildWorkspaceMenu(menu)
    }
}
