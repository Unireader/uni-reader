import AppKit
import Combine
import PDFKit
import UniCore
import UniformTypeIdentifiers
import UniStore
import UniSync
import UniSyncClient

/// Markdown 笔记相关的窗口动作与笔记小窗（清理方案 T18 / WC C2 从 ReaderWindowController 拆出）。
extension ReaderWindowController {
    // MARK: - Markdown 笔记（v15，`MARKDOWN-NOTES-PLAN.md`）

    /// 新建一篇空笔记并在当前窗口打开。
    func newMarkdownNote() {
        do { tabs.openMarkdown(try workspace.createNote(title: L("Untitled Note"))) } catch { Alerts.report(error, in: window) }
    }

    /// 「文件 › 新建笔记文件夹…」：在内建 `Notes/` 根目录建一个空文件夹（子目录里建、引用目录里建走侧栏右键）。
    /// 内建源一篇笔记都没有时侧栏不列那一段，右键无处可点——第一个文件夹靠这一项建。
    func newNoteFolder() {
        guard let win = window else { return }
        Alerts.askText(L("New Folder"), initial: L("Untitled Folder"), placeholder: L("Folder name"), confirm: L("OK"), in: win) { [weak self] name in
            guard let self else { return }
            do { try self.workspace.createNoteFolder(named: name) } catch { Alerts.report(error, in: win) }
        }
    }

    /// 引用一个**外部**笔记目录：不复制，直接在那儿读写（2026-09-20 用户要的「引用模式」）。
    func referenceMarkdownFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = L("Reference")
        panel.message = L("Choose a notes folder to edit in place. UniReader does not copy or move it.")
        guard panel.runModal() == .OK, let dir = panel.url else { return }
        guard workspace.addReferencedNotesFolder(dir) != nil else {
            Alerts.report(message: L("That folder is already inside this workspace."), in: window)
            return
        }
    }

    /// 把一个现有笔记目录搬进工作区（**复制**，原目录一个字节不动）。
    ///
    /// 同步跑（要读一遍全部 md + 复制附件），跑完弹一张报告：导进来几篇 / 几张图 /
    /// 改写了几条链接 / 哪些没解析出来。**静默跳过是绝对不行的**（同离线镜像那条规矩）。
    func importMarkdownFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = L("Import")
        panel.message = L("Choose a folder of Markdown notes (an Obsidian vault or a folder inside one).")
        guard panel.runModal() == .OK, let dir = panel.url else { return }
        do {
            let report = try workspace.importMarkdown(from: dir)
            Self.presentImportReport(report)
        } catch {
            Alerts.report(error, in: window)
        }
    }

    /// 导入报告（「导入笔记目录…」与侧栏「转为导入」共用）。`converted`：引用转导入时，引用取消了没有（nil = 普通导入）。
    static func presentImportReport(_ r: WorkspaceManager.MarkdownImportReport, converted: Bool? = nil) {
        let a = NSAlert()
        if r.isEmpty && converted != true {
            a.messageText = L("No notes found")
            a.informativeText = L("That folder has no Markdown files in it.")
        } else {
            a.messageText = String(format: L("Imported %d notes"), r.notes)
            var lines = [String(format: L("Copied into Notes/%@ — %d files in all, nothing was changed."),
                                r.folderName, r.files)]
            if r.merged {
                lines.append(String(format: L("Merged into the existing folder Notes/%@: %d files were already the same, %d were replaced (the old copies are in the Trash)."),
                                    r.folderName, r.unchanged, r.replaced.count))
                if !r.replaced.isEmpty { lines.append(r.replaced.prefix(8).joined(separator: "、")) }
            }
            if r.externalImages > 0 {
                lines.append(String(format: L("%d images from elsewhere in the vault were copied along, keeping their paths."),
                                    r.externalImages))
            }
            if !r.missingImages.isEmpty {
                lines.append(String(format: L("%d images could not be found: %@"),
                                    r.missingImages.count, r.missingImages.prefix(8).joined(separator: "、")))
            }
            if !r.unresolved.isEmpty {
                lines.append(String(format: L("%d [[links]] point at notes that are not here: %@"),
                                    r.unresolved.count, r.unresolved.prefix(8).joined(separator: "、")))
            }
            for f in r.failed.prefix(8) { lines.append("⚠︎ \(f.path) — \(f.reason)") }
            if converted == true {
                lines.append(L("The reference was removed; the original folder was not touched."))
            } else if converted == false {
                lines.append(L("Some files could not be copied, so the folder is still referenced. Fix the problem and try again."))
            }
            a.informativeText = lines.joined(separator: "\n")
        }
        a.addButton(withTitle: L("OK"))
        a.runModal()
    }


    /// 导入一批 PDF（打开面板 / 拖拽都走这里）：逐个算 hash 入库，选中最后一个。
    func ingest(urls: [URL]) {
        let pdfs = urls.filter { $0.pathExtension.lowercased() == "pdf" }
        guard !pdfs.isEmpty else { return }
        tabs.tab.isHashing = true
        Task { [weak self] in
            guard let self else { return }
            var lastId: String?
            var failures: [String] = []
            for url in pdfs {
                do { lastId = try await self.workspace.importPDF(at: url).document.id }   // 与 MCP import_pdf 同一条路
                catch { failures.append(error.localizedDescription) }
            }
            self.tabs.tab.isHashing = false
            if let lastId { _ = self.tabs.open(lastId) }
            if !failures.isEmpty { Alerts.report(message: failures.joined(separator: "\n"), in: self.window) }
        }
    }

    /// 「最近工作区」里的一项：已不存在或已不是真实工作区 → 自动移除 + 在本窗口当场提示
    /// （原来写进 `WorkspaceRegistry.missingRecentName`、由每扇窗口的侧栏订阅、key 窗口那扇认领了再弹，清理方案 67.2）。
    func openRecentWorkspace(_ url: URL) {
        do {
            try WorkspaceManager.validate(url)
        } catch {
            WorkspaceRegistry.shared.removeRecent(url)
            let a = NSAlert()
            a.messageText = L("Workspace Not Found")
            a.informativeText = String(format: L("“%@” could not be found. It has been removed from your recent workspaces."),
                                       WorkspaceManager.defaultWorkspaceName(for: url))
            a.addButton(withTitle: L("OK"))
            Alerts.present(a, in: window)
            return
        }
        routeToWorkspace(url, strict: false)   // 刚验过，不必再验一遍
    }

    private func routeToWorkspace(_ url: URL, strict: Bool) {
        do { try WorkspaceRegistry.shared.route(to: url, strict: strict) }
        catch { present(error.localizedDescription) }
    }

    /// 选文件（面板留在窗口层），改库 + 重载交给标签自己（`DocTabModel.relocate`）。
    func relocate(_ doc: LibDocument) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = String(format: L("Choose the file for “%@”."), doc.title)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        tabs.tab.relocate(doc, url: url)
    }

    private func present(_ message: String) {
        let a = NSAlert()
        a.messageText = L("Workspace Error")
        a.informativeText = message
        a.addButton(withTitle: L("OK"))
        Alerts.present(a, in: window)
    }
}

extension ReaderWindowController {
    // MARK: 笔记小窗

    /// 把一篇笔记开成小窗。这篇已经有小窗了就把那扇提到前面（按笔记绑定，一篇一扇）。
    func openNoteWindow(_ ref: NoteRef) {
        if let hit = noteWindows.first(where: { $0.ref == ref }) {
            hit.show(attachedTo: window)
            return
        }
        let c = NoteWindowController(ref: ref, workspace: workspace)
        c.canSwitch = { [weak self, weak c] target in
            guard let self, let other = self.noteWindows.first(where: { $0 !== c && $0.ref == target }) else { return true }
            other.show(attachedTo: self.window)
            return false
        }
        c.onOpenInTab = { [weak self] ref in
            guard let self else { return }
            self.tabs.openMarkdown(ref)
            self.window?.makeKeyAndOrderFront(nil)
        }
        c.onClose = { [weak self] c in self?.noteWindows.removeAll { $0 === c } }
        noteWindows.append(c)
        workspace.noteWasOpened(ref)
        c.show(attachedTo: window)
    }

    /// 一篇 md 笔记改名 / 挪了目录（侧栏「重命名…」、MCP `rename_markdown`）：这个工作区**所有**窗口里开着它的
    /// 编辑器、标签、小窗都跟到新位置。编辑器原地换（光标 / 滚动 / 撤销都在），不重建。
    /// 🔴 必须在 `refreshNotes()` 之后**同步**调：标签与小窗是在下一拍（`$noteTrees` 经 `receive(on: .main)`）才去查
    /// 「这篇还在不在」的，赶在那之前换好，它们就不会把自己关掉。
    static func noteMoved(from old: NoteRef, to new: NoteRef, in workspace: WorkspaceManager) {
        guard old != new else { return }
        MarkdownDocView.noteMoved(from: old, to: new, in: workspace)
        for c in workspace.readers.all {
            c.tabs.noteMoved(from: old, to: new)
            for w in c.noteWindows where w.ref == old { w.noteMoved(to: new) }
        }
    }

    func dismissNoteWindows() {
        let all = noteWindows
        noteWindows = []
        for c in all { c.dismiss() }
    }

    func dismissRefWindow() {
        guard let c = refWindowController else { return }
        refWindowController = nil
        c.dismiss()
    }

    @objc func searchChanged(_ sender: NSSearchField) {
        readerPane?.setSearchQuery(sender.stringValue)
    }
}
