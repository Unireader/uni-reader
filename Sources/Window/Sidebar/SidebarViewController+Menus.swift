import AppKit
import Combine
import Quartz
import UniCore
import UniStore

/// 侧栏的右键菜单：按条目种类各一个构建函数、复制名称 / 在 Agent 中引用、手动排序、改名 / 新建 / 删除等弹窗（清理方案 T18 / WC C1 从 SidebarViewController 拆出）。
extension SidebarViewController {
    // MARK: 右键菜单

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let n = outline.item(atRow: outline.clickedRow) as? SidebarNode else { return }
        buildMenu(menu, for: n)
    }

    /// 右键点在节点 `n` 上时的菜单（自测按节点直接调它）。
    func buildMenu(_ menu: NSMenu, for n: SidebarNode) {
        switch n.kind {
        case .section(let group?, _) where !group.isEmpty:
            menu.addItem(ClosureMenuItem(L("Rename Group…")) { [weak self] in self?.promptGroup(rename: group) })
            menu.addItem(ClosureMenuItem(L("Delete Group")) { [weak self] in self?.workspace.renameGroup(from: group, to: "") })
        case .doc(let doc):
            buildDocMenu(menu, doc: doc)
        case .md(let note):
            buildNoteMenu(menu, note: note)
        case .image(let ref):
            buildImageMenu(menu, ref: ref, node: n)
        case .noteSection(let source, _):
            buildNoteSectionMenu(menu, source: source)
        case .boardSection:
            menu.addItem(ClosureMenuItem(L("New Board…")) { [weak self] in self?.onNewBoard() })
        case .board(let b):
            buildBoardMenu(menu, board: b)
        case .webSection:
            menu.addItem(ClosureMenuItem(L("Import Web Page Folder…")) { [weak self] in self?.onImportWebFolder(nil) })
        case .web(let w):
            buildWebMenu(menu, web: w)
        case .exercise(let scope, _, _, _):
            buildExerciseMenu(menu, scope: scope, hasChildren: !n.children.isEmpty)
        case .noteFolder(let source, let folder):
            buildNoteFolderMenu(menu, source: source, folder: folder)
        default:
            break
        }
        addReferenceItems(menu, clicked: n)
    }

    /// 笔记目录里的图片：开成新标签、快速查看、在 Finder 里显示。
    private func buildImageMenu(_ menu: NSMenu, ref: NoteRef, node n: SidebarNode) {
        menu.addItem(ClosureMenuItem(L("Open in New Tab")) { [weak self] in self?.tabs.openImageShared(ref, independent: true) })
        menu.addItem(ClosureMenuItem(L("Quick Look")) { [weak self] in
            guard let self else { return }
            let row = self.outline.row(forItem: n)
            if row >= 0, !self.outline.selectedRowIndexes.contains(row) {
                self.outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            }
            self.showQuickLook()
        })
        menu.addItem(ClosureMenuItem(L("Show in Finder")) { [weak self] in
            guard let url = self?.imageURL(ref) else { return }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        })
    }

    /// 一组题（全部 / 错题本 / 收藏 / 书 / 章 / 不关联 PDF 的分组）。
    private func buildExerciseMenu(_ menu: NSMenu, scope: ExerciseScope, hasChildren: Bool) {
        // 习题默认都在公用标签里换（`TabsModel.openExercises`）；想并排留着就单独开
        menu.addItem(item(L("Open in New Tab"), "plus.square.on.square") { [weak self] in
            self?.tabs.openExercises(scope, newTab: true)
        })
        // 「全部」底下的一本书：移除 / 恢复章节分级（§14）。错题本、收藏底下的那几行只是筛出来的视图，不放
        if scope.list == .all, case .document(let docId) = scope.place {
            buildExerciseBookMenu(menu, documentId: docId, hasChapters: hasChildren)
        }
        // 不关联 PDF 的题的一个分组（§33）：改名。错题本、收藏底下的那几行只是筛出来的视图，不放
        if scope.list == .all, case .chapter(ExerciseScope.looseId, let path) = scope.place, path.count == 1 {
            menu.addItem(.separator())
            menu.addItem(item(L("Rename Group…"), "pencil") { [weak self] in self?.promptExerciseGroup(rename: path[0]) })
        }
        // 清除这一组的做题记录（§31）：哪一级都有（全部 / 错题本 / 收藏 / 书 / 章），这一组一道都没做过就不放
        let ids = workspace.exercises(in: scope).map(\.id)
        if let t = ExerciseRecordClear.menuTitle(ids: ids, workspace: workspace) {
            if menu.numberOfItems > 0 { menu.addItem(.separator()) }
            menu.addItem(item(t, "arrow.counterclockwise") { [weak self] in
                guard let self else { return }
                ExerciseRecordClear.confirm(ids: ids, workspace: self.workspace, on: self.view.window)
            })
        }
    }

    /// 笔记的子目录：在这里新建笔记 / 文件夹（服务器镜像只读）、在 Finder 里显示。
    private func buildNoteFolderMenu(_ menu: NSMenu, source: NoteRoot, folder: NoteFolder) {
        let readOnly = workspace.isMirrorSource(source.id)      // 服务器镜像：不能往里加
        menu.autoenablesItems = false
        let new = ClosureMenuItem(L("New Note Here")) { [weak self] in
            guard let self else { return }
            self.expand(source, folder.path)
            do { self.tabs.openMarkdown(try self.workspace.createNote(title: L("Untitled Note"), in: source.id, folder: folder.path)) }
            catch { Alerts.report(error, in: self.view.window) }
        }
        new.isEnabled = !readOnly
        menu.addItem(new)
        let newFolder = ClosureMenuItem(L("New Folder…")) { [weak self] in
            self?.promptNewNoteFolder(source: source, parent: folder.path)
        }
        newFolder.isEnabled = !readOnly
        menu.addItem(newFolder)
        menu.addItem(ClosureMenuItem(L("Show in Finder")) { [weak self] in
            guard let root = self?.workspace.noteRootURL(source) else { return }
            NSWorkspace.shared.activateFileViewerSelecting([root.appendingPathComponent(folder.path)])
        })
    }

    // MARK: 复制名称 / 在 Agent 中引用（`ACP-AGENT-PLAN.md §11`）

    /// 侧栏每一种条目（顶上的同步提示条除外）末尾都有这两项（用户 2026-10-31 要求）。
    /// 点在多选里的那一行 → 对选中的全部；否则只对这一行。
    private func addReferenceItems(_ m: NSMenu, clicked: SidebarNode) {
        if case .notice = clicked.kind { return }
        let selected = outline.selectedRowIndexes.compactMap { outline.item(atRow: $0) as? SidebarNode }
            .filter { if case .notice = $0.kind { return false } else { return true } }
        let nodes = selected.contains(clicked) ? selected : [clicked]
        m.autoenablesItems = false
        if m.numberOfItems > 0 { m.addItem(.separator()) }
        m.addItem(item(L("Copy Name"), "doc.on.doc") { [weak self] in
            guard let self else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(nodes.map(self.displayName).joined(separator: "\n"), forType: .string)
        })
        let agent = item(L("Reference in Agent"), "at") { [weak self] in self?.referenceInAgent(nodes) }
        agent.isEnabled = AgentPanelModel.shared.canAttach(from: tabs.tab.id)
        m.addItem(agent)
    }

    /// 侧栏上这一行显示的名字（「复制名称」复制的就是它）。
    private func displayName(_ n: SidebarNode) -> String {
        switch n.kind {
        case .notice: return ""
        case .schedule: return L("Schedule")
        case .section(_, let title): return title
        case .doc(let d): return d.title
        case .md(let note): return note.title
        case .image(let ref): return ref.fileName
        case .noteFolder(_, let folder): return folder.name
        case .noteSection(let source, _): return source.name
        case .board(let b): return b.displayName
        case .boardSection: return L("Boards")
        case .web(let w): return w.title
        case .webSection: return L("Web Pages")
        case .exercise(_, let title, _, _): return title
        case .exerciseSection: return L("Exercises")
        }
    }

    /// 这一行在 Agent 那边是什么（`AgentMention+Workspace`）。
    private func mention(_ n: SidebarNode) -> AgentMention? {
        switch n.kind {
        case .notice, .schedule, .web, .webSection: return nil
        case .section(let group, let title):
            let docs = n.children.compactMap { if case .doc(let d) = $0.kind { d } else { nil } }
            switch group {
            case nil: return .documents(docs, key: "library", title: title, what: "All PDFs", in: workspace)
            case ""?: return .documents(docs, key: "ungrouped", title: title, what: "The PDFs in no group", in: workspace)
            case let g?: return .documents(docs, key: "group:" + g, title: title, what: "The PDFs in the group \"\(g)\"",
                                           in: workspace)
            }
        case .doc(let d): return .pdf(d, in: workspace)
        case .md(let note): return .note(note, in: workspace)
        case .image: return nil
        case .noteFolder(let source, let folder): return .folder(source: source, path: folder.path, in: workspace)
        case .noteSection(let source, _): return .folder(source: source, path: "", in: workspace)
        case .board(let b): return .board(b, in: workspace)
        case .boardSection: return .boards(workspace.boards, title: L("Boards"), in: workspace)
        case .exercise(let scope, _, let count, _): return .exercises(scope, count: count, in: workspace)
        case .exerciseSection: return .exercises(.all, count: workspace.exerciseSummary.total, in: workspace)
        }
    }

    private func referenceInAgent(_ nodes: [SidebarNode]) {
        let ms = nodes.compactMap(mention)
        guard !ms.isEmpty, !AgentPanelModel.shared.reference(ms, from: tabs.tab.id) else { return }
        let a = NSAlert()
        a.messageText = String(format: L("%@ is not available."), AgentPanelModel.shared.agentName(for: tabs.tab.id))
        Alerts.present(a, in: view.window)
    }

    /// 习题里一本书那一行的章节分级（`EXERCISE-PLAN.md §14`）：有章节树 → 「移除章节分级…」（先确认）；
    /// 没有 → 「按目录分章节」（每道题按页码去 PDF 自带目录里找，同列表右键「设置章节…」的「按页码自动」）。
    private func buildExerciseBookMenu(_ m: NSMenu, documentId: String, hasChapters: Bool) {
        m.addItem(.separator())
        if hasChapters {
            m.addItem(item(L("Remove Chapters…"), "list.bullet") { [weak self] in self?.confirmRemoveChapters(documentId) })
        } else {
            m.addItem(item(L("Group by Table of Contents"), "list.bullet.indent") { [weak self] in
                self?.groupExercisesByTOC(documentId)
            })
        }
    }

    /// 习题分组改名（`EXERCISE-PLAN.md §33`）：分组就是这些题章节路径的第一级，改名 = 这一组题都换成新名字；
    /// 新名字已经有了 = 并进那个分组。各窗口里开着这个分组的习题标签跟着换。
    private func promptExerciseGroup(rename old: String) {
        textPrompt(title: L("Rename Group"), placeholder: L("Group Name"), initial: old) { [weak self] raw in
            guard let self else { return }
            do { try self.renameExerciseGroup(old, to: raw) } catch { Alerts.report(error, in: self.view.window) }
        }
    }

    /// 问到新名字之后那一步（自测绕过问话框直接调）：改名 → 各窗口里开着这个分组的习题标签跟着换。
    func renameExerciseGroup(_ old: String, to raw: String) throws {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != old else { return }
        try workspace.renameExerciseGroup(old, to: name)
        for c in workspace.readers.all { c.tabs.exerciseGroupRenamed(from: old, to: name) }
    }

    private func confirmRemoveChapters(_ documentId: String) {
        let a = NSAlert()
        a.messageText = String(format: L("Remove the chapters of “%@”?"), workspace.exerciseScopeTitle(.document(documentId)))
        a.informativeText = L("Its questions will no longer be grouped by chapter in the sidebar. The questions, your answers, mistakes, stars and notes stay as they are. Questions imported into this book later won’t be grouped either. To group them again, right-click the book and choose Group by Table of Contents; chapters you set by hand can’t be brought back.")
        a.addButton(withTitle: L("Remove Chapters"))
        a.addButton(withTitle: L("Cancel"))
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard let self, resp == .alertFirstButtonReturn else { return }
            do { try self.removeExerciseChapters(documentId) } catch { Alerts.report(error, in: self.view.window) }
        }
        Alerts.present(a, in: view.window, then: finish)
    }

    /// 确认之后那一步（自测绕过确认框直接调）：移除章节 → 各窗口里开着这本书某一章的习题标签退回整本书（不然留着一个空章节）。
    func removeExerciseChapters(_ documentId: String) throws {
        try workspace.clearExerciseChapters(documentId: documentId)
        for c in workspace.readers.all { c.tabs.exerciseChaptersRemoved(documentId: documentId) }
    }

    /// 右键「按目录分章节」：有目录就按目录重分；PDF 没有目录弹一句说明。
    func groupExercisesByTOC(_ documentId: String) {
        let ws = workspace
        ExerciseOriginal.chapters(documentId: documentId, workspace: ws) { [weak self] toc in
            guard toc.isEmpty else {
                do { try ws.autoAssignExerciseChapters(ids: ws.exercises(in: .document(documentId)).map(\.id), toc: toc) }
                catch { Alerts.report(error, in: self?.view.window) }
                return
            }
            let a = NSAlert()
            a.messageText = L("This PDF has no table of contents")
            a.informativeText = L("Chapters can only be found from a PDF’s own table of contents. You can still set a chapter by hand: right-click questions in the list and choose Set Chapter…, or ask the agent to fill them in.")
            a.addButton(withTitle: L("OK"))
            Alerts.present(a, in: self?.view.window)
        }
    }

    /// 改名一篇笔记：侧栏右键「重命名…」与菜单「文件 › 重命名笔记…」共用（存盘 → 改名 → 标签跟过去 → 联动改 `[[…]]`，
    /// `NoteRelink.renameFromUI`）。服务器镜像只读，不弹。
    func promptRenameNote(_ ref: NoteRef) {
        guard !workspace.isMirrorSource(ref.sourceID) else { NSSound.beep(); return }
        textPrompt(title: L("Rename Note"), placeholder: L("Note name"), initial: ref.title) { [weak self] name in
            guard let self else { return }
            do { try NoteRelink.renameFromUI(ref, to: name, in: self.workspace, window: self.view.window) }
            catch { Alerts.report(error, in: self.view.window) }
        }
    }

    /// md 笔记的右键菜单。没有「分组 / 排序 / 关联为同一文档」那一排——那些是 PDF 书库的事。
    private func buildNoteMenu(_ m: NSMenu, note: NoteItem) {
        let external = workspace.noteSource(id: note.ref.sourceID)?.kind == .reference
        let readOnly = workspace.isMirrorSource(note.ref.sourceID)      // 服务器镜像：不能改名 / 删
        m.autoenablesItems = false
        m.addItem(ClosureMenuItem(L("Open in New Tab")) { [weak self] in self?.tabs.openMarkdownShared(note.ref, independent: true) })
        m.addItem(ClosureMenuItem(L("Open in Small Window")) { [weak self] in self?.onOpenNoteWindow(note.ref) })
        m.addItem(.separator())
        let rename = ClosureMenuItem(L("Rename…")) { [weak self] in self?.promptRenameNote(note.ref) }
        rename.isEnabled = !readOnly
        m.addItem(rename)
        m.addItem(ClosureMenuItem(L("Show in Finder")) { [weak self] in
            guard let url = self?.workspace.noteURL(note.ref) else { return }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        })
        m.addItem(.separator())
        let trash = ClosureMenuItem(L("Move to Trash…")) { [weak self] in
            guard let self else { return }
            let a = NSAlert()
            a.messageText = String(format: L("Move “%@” to the Trash?"), note.title)
            a.informativeText = external
                ? String(format: L("This file lives in a referenced folder outside the workspace:\n%@"),
                         self.workspace.noteURL(note.ref)?.path ?? note.ref.relPath)
                : L("Links pointing at it will show as broken.")
            a.addButton(withTitle: L("Move to Trash"))
            a.addButton(withTitle: L("Cancel"))
            guard a.runModal() == .alertFirstButtonReturn else { return }
            do { try self.workspace.deleteNote(note.ref) } catch { Alerts.report(error, in: self.view.window); return }
            for t in self.workspace.readers.tabs { t.closeMarkdownIfGone() }
        }
        trash.isEnabled = !readOnly
        m.addItem(trash)
    }

    /// 画板笔记的右键菜单：新建 / 改名 / 删除（进回收站，可从「文件 › 最近删除」恢复）。
    private func buildBoardMenu(_ m: NSMenu, board b: BoardNote) {
        m.addItem(ClosureMenuItem(L("New Board…")) { [weak self] in self?.onNewBoard() })
        m.addItem(.separator())
        m.addItem(ClosureMenuItem(L("Rename…")) { [weak self] in
            self?.textPrompt(title: L("Rename Board"), placeholder: L("Board name"), initial: b.title) { name in
                self?.renameBoard(b.id, to: name)
            }
        })
        m.addItem(.separator())
        m.addItem(ClosureMenuItem(L("Delete…")) { [weak self] in
            guard let self else { return }
            let a = NSAlert()
            a.messageText = String(format: L("Delete “%@”?"), b.displayName)
            a.informativeText = L("They go to Recently Deleted and can be put back from File ▸ Recently Deleted.")
            let del = a.addButton(withTitle: L("Delete"))
            del.hasDestructiveAction = true
            a.addButton(withTitle: L("Cancel"))
            let finish: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
                guard let self, resp == .alertFirstButtonReturn else { return }
                // 开着它的标签先把没落库的结清，再归档 → 删除（顺序见 `trashBoard`）
                for t in self.workspace.readers.tabs where t.boardID == b.id { t.flushPersist() }
                do { try self.workspace.trashBoard(id: b.id) } catch { Alerts.report(error, in: self.view.window) }
            }
            Alerts.present(a, in: self.view.window, then: finish)
        })
    }

    /// 网页的右键菜单：在浏览器中打开 / 改名 / 重新导入 / 删除（进回收站）。
    private func buildWebMenu(_ m: NSMenu, web w: LibWebDoc) {
        m.addItem(ClosureMenuItem(L("Open in New Tab")) { [weak self] in self?.tabs.openWebDoc(w.id) })
        m.addItem(ClosureMenuItem(L("Open in Browser")) { [weak self] in
            guard let self else { return }
            do { try WebDocLocalServer.shared.open(webId: w.id, workspace: self.workspace, path: nil) } catch {
                Alerts.report(error, in: self.view.window)
            }
        })
        m.addItem(.separator())
        m.addItem(ClosureMenuItem(L("Rename…")) { [weak self] in
            self?.textPrompt(title: L("Rename Web Page"), placeholder: L("Name"), initial: w.title) { name in
                self?.workspace.renameWebDoc(id: w.id, title: name)
            }
        })
        // 入口页：课件里有几个 html 时可以换一个当首页
        let htmls = w.entries.map(\.p).filter(WebAssets.isHTML).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        if htmls.count > 1 {
            let sub = NSMenu()
            for p in htmls.prefix(60) {
                let it = ClosureMenuItem(p) { [weak self] in self?.workspace.setWebDocEntry(id: w.id, entry: p) }
                it.state = p == w.entry ? .on : .off
                sub.addItem(it)
            }
            let entry = NSMenuItem(title: L("Start Page"), action: nil, keyEquivalent: "")
            entry.submenu = sub
            m.addItem(entry)
        }
        m.addItem(ClosureMenuItem(L("Re-import from Folder…")) { [weak self] in self?.onImportWebFolder(w.id) })
        m.addItem(.separator())
        m.addItem(ClosureMenuItem(L("Import Web Page Folder…")) { [weak self] in self?.onImportWebFolder(nil) })
        m.addItem(.separator())
        m.addItem(ClosureMenuItem(L("Delete…")) { [weak self] in
            guard let self else { return }
            let a = NSAlert()
            a.messageText = String(format: L("Delete “%@”?"), w.title)
            a.informativeText = L("They go to Recently Deleted and can be put back from File ▸ Recently Deleted.")
            let del = a.addButton(withTitle: L("Delete"))
            del.hasDestructiveAction = true
            a.addButton(withTitle: L("Cancel"))
            let finish: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
                guard let self, resp == .alertFirstButtonReturn else { return }
                do { try self.workspace.trashWebDoc(id: w.id) } catch { Alerts.report(error, in: self.view.window) }
            }
            Alerts.present(a, in: self.view.window, then: finish)
        })
    }

    /// 改名：开着它的标签里那张「纸」的名字是会话里的真源（落库时会写回），所以两边都改。
    private func renameBoard(_ id: UUID, to name: String) {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var touched = false
        for tab in workspace.readers.tabs where tab.session.board?.id == id {
            if let i = tab.session.scratchPads.firstIndex(where: { $0.id == id }), tab.session.scratchPads[i].title != t {
                tab.session.scratchPads[i].title = t
                tab.session.scratchPads[i].updatedAt = .now
            }
            touched = true
        }
        if !touched { workspace.renameBoard(id: id, title: t) }
    }

    /// 笔记段头的右键菜单：新建、在访达里显示；引用源还能改名 / 取消引用。
    private func buildNoteSectionMenu(_ m: NSMenu, source: NoteRoot) {
        m.autoenablesItems = false
        // 引用目录在这台电脑上一条路径都不在：新建 / 在访达里显示都没处去
        let here = source.kind != .reference || source.localPath() != nil
        let new = ClosureMenuItem(L("New Note Here")) { [weak self] in
            guard let self else { return }
            do { self.tabs.openMarkdown(try self.workspace.createNote(title: L("Untitled Note"), in: source.id)) }
            catch { Alerts.report(error, in: self.view.window) }
        }
        let readOnly = workspace.isMirrorSource(source.id)      // 服务器镜像：不能往里加
        new.isEnabled = here && !readOnly
        m.addItem(new)
        let newFolder = ClosureMenuItem(L("New Folder…")) { [weak self] in
            self?.promptNewNoteFolder(source: source, parent: "")
        }
        newFolder.isEnabled = here && !readOnly
        m.addItem(newFolder)
        let reveal = ClosureMenuItem(L("Show in Finder")) { [weak self] in
            guard let url = self?.workspace.noteRootURL(source) else { return }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
        reveal.isEnabled = here
        m.addItem(reveal)
        guard source.kind == .reference else { return }
        m.addItem(.separator())
        // 同一个目录在几台电脑上各在各的位置（内容由外部工具同步）：每台电脑把自己那条加进来，用本机存在的那条
        m.addItem(ClosureMenuItem(L("Add Location on This Mac…")) { [weak self] in self?.addNotesLocation(source) })
        m.addItem(locationsItem(source))
        m.addItem(.separator())
        m.addItem(ClosureMenuItem(L("Rename…")) { [weak self] in
            self?.textPrompt(title: L("Rename Folder"), placeholder: L("Display name"), initial: source.name) { name in
                self?.workspace.renameReferencedNotesFolder(id: source.id, name: name)
            }
        })
        // 转为导入：整个复制进 `Notes/`、取消引用；本机没有、也没有服务器镜像时没得复制
        let convert = ClosureMenuItem(L("Convert to Imported…")) { [weak self] in self?.convertToImported(source) }
        convert.isEnabled = here || readOnly
        m.addItem(convert)
        m.addItem(ClosureMenuItem(L("Remove Reference")) { [weak self] in
            guard let self else { return }
            let a = NSAlert()
            a.messageText = String(format: L("Stop showing “%@”?"), source.name)
            a.informativeText = String(format: L("The folder itself is not touched:\n%@"),
                                       source.paths.map { ($0 as NSString).abbreviatingWithTildeInPath }.joined(separator: "\n"))
            a.addButton(withTitle: L("Remove"))
            a.addButton(withTitle: L("Cancel"))
            guard a.runModal() == .alertFirstButtonReturn else { return }
            self.workspace.removeReferencedNotesFolder(id: source.id)
            for t in self.workspace.readers.tabs { t.closeMarkdownIfGone() }
        })
    }

    /// 「转为导入…」（2026-11-18）：引用目录整个复制进工作区 `Notes/<显示名>/`，复制全部成功才取消引用；原目录不动。
    /// 开着的笔记标签 / 小窗跟到新位置（先存盘，再搬，再同步换位置——同改名那套）。
    private func convertToImported(_ source: NoteRoot) {
        let a = NSAlert()
        a.messageText = String(format: L("Convert “%@” to imported notes?"), source.name)
        a.informativeText = String(format: L("The whole folder is copied into Notes/%@ in this workspace and the reference is removed. The original folder is not touched; later changes on either side no longer affect the other. Other devices follow after the next sync."),
                                   MarkdownImport.safeFileName(source.name))
        a.addButton(withTitle: L("Convert"))
        a.addButton(withTitle: L("Cancel"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        MarkdownDocView.flushEditors(inSource: source.id, in: workspace)
        do {
            let r = try workspace.convertReferenceToImported(id: source.id)
            if r.converted {
                // 侧栏展开记忆：引用源里开着的目录，在 `Notes/<目录名>/` 下照样开着
                expansion.moveSource(source.id, intoNotesFolder: r.report.folderName)
                saveExpanded()
                for m in r.moves { ReaderWindowController.noteMoved(from: m.from, to: m.to, in: workspace) }
            }
            ReaderWindowController.presentImportReport(r.report, converted: r.converted)
        } catch {
            Alerts.report(error, in: view.window)
        }
    }

    /// 「新建文件夹…」（段头 = 源根，子目录行 = 它底下）：问名字 → 建空目录 → 上级展开，新目录就在眼前。
    /// 空目录侧栏本来就列（`refreshNotes`），往里加笔记用它自己的右键「在这里新建」。
    private func promptNewNoteFolder(source: NoteRoot, parent: String) {
        textPrompt(title: L("New Folder"), placeholder: L("Folder name"), initial: L("Untitled Folder")) { [weak self] name in
            guard let self else { return }
            do { _ = try self.newNoteFolder(source: source, parent: parent, name: name) } catch {
                Alerts.report(error, in: self.view.window)
            }
        }
    }

    /// 问到名字之后的那一步（自测绕过问话框直接调）：上级展开 → 建空目录。返回新目录的源内相对路径。
    func newNoteFolder(source: NoteRoot, parent: String, name: String) throws -> String {
        expand(source, parent)
        let rel = try workspace.createNoteFolder(named: name, in: source.id, parent: parent)
        DiagLog.ws("[MD] 新建文件夹 \(source.id):\(rel)")
        return rel
    }

    /// 让某个笔记目录在下一次重建侧栏时是展开的（记进展开记忆；段头本来就恒展开，`path` 为空时不用记）。
    /// 要在改动目录**之前**调：改完 `refreshNotes()` 触发的重建排在下一拍，到时按记忆展开。
    private func expand(_ source: NoteRoot, _ path: String) {
        guard !path.isEmpty else { return }
        expansion.expandFolder(source: source.id, path: path)   // 上面几级也得开着，不然展开不到它
        saveExpanded()
    }

    /// 「位置」子菜单：这个引用目录记着的每条路径，本机正在用的那条打勾；每条可以在访达里显示、移除（至少留一条）。
    private func locationsItem(_ source: NoteRoot) -> NSMenuItem {
        let here = source.localPath()
        let sub = NSMenu()
        sub.autoenablesItems = false
        for p in source.paths {
            let exists = NoteRoot.directoryExists(p)
            let shown = (p as NSString).abbreviatingWithTildeInPath
            let it = NSMenuItem(title: exists ? shown : String(format: L("%@ (not on this Mac)"), shown),
                                action: nil, keyEquivalent: "")
            it.state = p == here ? .on : .off
            let actions = NSMenu()
            actions.autoenablesItems = false
            let reveal = ClosureMenuItem(L("Show in Finder")) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)])
            }
            reveal.isEnabled = exists
            actions.addItem(reveal)
            let remove = ClosureMenuItem(L("Remove This Location")) { [weak self] in
                self?.workspace.removeReferencedNotesLocation(id: source.id, path: p)
            }
            remove.isEnabled = source.paths.count > 1
            actions.addItem(remove)
            it.submenu = actions
            sub.addItem(it)
        }
        let parent = NSMenuItem(title: L("Locations"), action: nil, keyEquivalent: "")
        parent.submenu = sub
        return parent
    }

    /// 「添加这台电脑上的位置…」：选这台电脑上那份同步过来的目录。
    private func addNotesLocation(_ source: NoteRoot) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = L("Add")
        panel.message = String(format: L("Choose where “%@” is on this Mac (the same folder, synced here by another app)."),
                               source.name)
        let done: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard let self, resp == .OK, let dir = panel.url else { return }
            switch self.workspace.addReferencedNotesLocation(id: source.id, url: dir) {
            case .added, .alreadyThere: break
            case .insideWorkspace: Alerts.report(message: L("That folder is already inside this workspace."), in: self.view.window)
            case .usedByOther(let name):
                Alerts.report(message: String(format: L("That folder is already referenced as “%@”."), name), in: self.view.window)
            }
        }
        Alerts.present(panel, in: view.window, then: done)
    }


    /// 右键的作用对象：被点者在选中集内 → 整个选中集；否则仅被点者（macOS 惯例）。
    private func targets(for id: String) -> Set<String> {
        let sel = selectedDocIDs()
        return sel.contains(id) ? sel : [id]
    }

    private func buildDocMenu(_ m: NSMenu, doc: LibDocument) {
        let targets = targets(for: doc.id)
        m.autoenablesItems = false
        m.addItem(ClosureMenuItem(L("Open in New Tab")) { [weak self] in self?.tabs.openDocShared(doc.id, independent: true) })
        m.addItem(.separator())
        if workspace.isServerWorkspace { addServerFileItems(m, targets: targets) }
        if targets.count == 1 {
            m.addItem(item(L("Open in New Window"), "macwindow.badge.plus") { [weak self] in self?.onOpenInNewWindow(doc.id) })
            // 改的是库里的书名（侧栏 / 标签 / 窗口标题显示的那个），磁盘上的文件名不动（2026-11-02 用户要求）
            m.addItem(item(L("Rename…"), "pencil") { [weak self] in
                self?.textPrompt(title: L("Rename Document"), placeholder: L("Document name"), initial: doc.title) { raw in
                    let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty, name != doc.title else { return }
                    self?.workspace.rename(documentId: doc.id, title: name)
                }
            })
        }
        // 后台 OCR：「OCR 全部页」/「停止 OCR」（书不用开着，标签关了照跑）
        let ocrIds = workspace.documents.map(\.id).filter { targets.contains($0) }
        let ocrItems = OCRMenuItems.make(documentIds: ocrIds, in: workspace) { [weak self] in self?.view.window }
        if !ocrItems.isEmpty {
            m.addItem(.separator())
            ocrItems.forEach(m.addItem)
        }
        addOrderAndGroupItems(m, targets: targets)
        if targets.count == 1 { addFileItems(m, doc: doc) }
        m.addItem(.separator())
        m.addItem(item(L("Delete"), "trash") { [weak self] in
            self?.confirmDelete(Array(targets))
        })
    }

    /// 服务器工作区（§13.8 / §13.15）：下载（多选时只算其中没下载的，都在下了就灰掉）/ 保持离线（勾选项，本设备的偏好）/
    /// 移除本机文件（服务器确认有了才删）。本地工作区没有这几项。
    private func addServerFileItems(_ m: NSMenu, targets: Set<String>) {
        let sync = ServerSyncCoordinator.shared
        let ids = workspace.documents.map(\.id).filter { targets.contains($0) }
        let idle = ids.filter { sync.downloadProgress(workspace, documentId: $0) == nil }
        let pending = idle.filter { !workspace.hasLocalFileCached($0) }
        let dl = item(L("Download from Server"), "icloud.and.arrow.down") { [weak self] in self?.download(pending) }
        dl.isEnabled = !pending.isEmpty
        m.addItem(dl)
        let keptCount = ids.filter { sync.isKeptOffline(workspace, documentId: $0) }.count
        let keep = item(L("Keep Offline"), "arrow.down.circle") { [weak self] in
            self?.setKeepOffline(ids, on: keptCount < ids.count)
        }
        keep.state = keptCount == 0 ? .off : keptCount == ids.count ? .on : .mixed
        m.addItem(keep)
        let removable = idle.filter { workspace.hasLocalFileCached($0) }
        let rm = item(L("Remove Local File…"), "xmark.circle") { [weak self] in self?.confirmRemoveLocal(removable) }
        rm.isEnabled = !removable.isEmpty
        m.addItem(rm)
        m.addItem(.separator())
    }

    /// 上移 / 下移（同一分组段内）与「移到分组」。
    private func addOrderAndGroupItems(_ m: NSMenu, targets: Set<String>) {
        // 边界上 / 跨分组混选时灰掉而不是隐藏（忽隐忽现比灰着更难用）
        let up = item(L("Move Up"), "arrow.up") { [weak self] in self?.moveSelection(targets, up: true) }
        up.isEnabled = canMove(targets, up: true)
        let down = item(L("Move Down"), "arrow.down") { [weak self] in self?.moveSelection(targets, up: false) }
        down.isEnabled = canMove(targets, up: false)
        m.addItem(up)
        m.addItem(down)
        m.addItem(.separator())
        let groupMenu = NSMenu()
        if targets.contains(where: { workspace.document(id: $0)?.group.isEmpty == false }) {
            groupMenu.addItem(item(L("No Group"), "circle.dashed") { [weak self] in self?.workspace.setGroup(ids: targets, group: "") })
        }
        for g in workspace.groups {
            groupMenu.addItem(ClosureMenuItem(g) { [weak self] in self?.workspace.setGroup(ids: targets, group: g) })
        }
        groupMenu.addItem(.separator())
        groupMenu.addItem(item(L("New Group…"), "plus") { [weak self] in self?.promptGroup(newFor: Array(targets)) })
        let groupParent = item(L("Move to Group"), "folder") {}
        groupParent.submenu = groupMenu
        m.addItem(groupParent)
    }

    /// 单选一本：在 Finder 里显示、移出 / 拷进工作区、关联成同一本。
    private func addFileItems(_ m: NSMenu, doc: LibDocument) {
        if workspace.currentFilePath(documentId: doc.id) != nil {
            m.addItem(item(L("Show in Finder"), "folder") { [weak self] in self?.workspace.revealInFinder(documentId: doc.id) })
        }
        m.addItem(item(L("Show Workspace in Finder"), "folder.badge.gearshape") { [weak self] in
            self?.workspace.revealWorkspaceInFinder()
        })
        m.addItem(.separator())
        if workspace.isInWorkspace(doc.id) {
            m.addItem(item(L("Remove from Workspace"), "folder.badge.minus") { [weak self] in
                self?.workspace.removeFromWorkspace(documentId: doc.id)
            })
        } else {
            m.addItem(item(L("Copy into Workspace"), "folder.badge.plus") { [weak self] in
                guard let self else { return }
                do { try self.workspace.copyToWorkspace(documentId: doc.id) } catch { Alerts.report(error, in: self.view.window) }
            })
        }
        let others = workspace.documents.filter { $0.id != doc.id }
        if !others.isEmpty {
            let sub = NSMenu()
            for target in others {
                sub.addItem(ClosureMenuItem(target.title) { [weak self] in self?.confirmMerge(source: doc, target: target) })
            }
            let link = item(L("Link as Same Document"), "link") {}
            link.submenu = sub
            m.addItem(link)
        }
    }

    /// 从服务器下载（几本一起下）；进度显示在各自那一行上，没下成的最后一起说。
    private func download(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        let ws = workspace
        Task { @MainActor [weak self] in
            var failed: [(title: String, message: String)] = []
            await withTaskGroup(of: (title: String, message: String)?.self) { group in
                for id in ids {
                    group.addTask { @MainActor in
                        do {
                            try await ServerSyncCoordinator.shared.downloadPDF(ws, documentId: id)
                            return nil
                        } catch {
                            return (ws.document(id: id)?.title ?? id, error.localizedDescription)
                        }
                    }
                }
                for await r in group { if let r { failed.append(r) } }
            }
            guard let self, !failed.isEmpty else { return }
            let a = NSAlert()
            if failed.count == 1, let f = failed.first {
                a.messageText = String(format: L("Couldn’t download “%@”"), f.title)
                a.informativeText = f.message
            } else {
                a.messageText = L("Some documents couldn’t be downloaded")
                a.informativeText = failed.map { "\($0.title): \($0.message)" }.joined(separator: "\n")
            }
            a.addButton(withTitle: L("OK"))
            if let win = self.view.window { a.beginSheetModal(for: win, completionHandler: nil) } else { a.runModal() }
        }
    }

    /// 勾上 / 取消「保持离线」：勾上时本机还没有的马上下（同「从服务器下载」，没下成的告诉用户）。
    private func setKeepOffline(_ ids: [String], on: Bool) {
        download(ServerSyncCoordinator.shared.setKeepOffline(workspace, ids: Set(ids), on: on))
    }

    /// 「移除本机文件…」：正开着的先拦下（让用户先关）；确认后逐本让服务器确认有同一份再删（`removeLocalFile`），没删成的最后一起说。
    private func confirmRemoveLocal(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        let ws = workspace
        let title = { (id: String) in ws.document(id: id)?.title ?? id }
        let finishAlert: (NSAlert, ((NSApplication.ModalResponse) -> Void)?) -> Void = { [weak self] a, done in
            if let win = self?.view.window { a.beginSheetModal(for: win, completionHandler: done) } else { done?(a.runModal()) }
        }
        let open = ids.filter { ServerSyncCoordinator.isShowing(ws, $0) }
        if !open.isEmpty {
            let a = NSAlert()
            a.messageText = L("Close these books first")
            a.informativeText = String(format: L("They’re open in a tab or the reference window, so their files can’t be removed now: %@"),
                                       open.map(title).joined(separator: "、"))
            a.addButton(withTitle: L("OK"))
            finishAlert(a, nil)
            return
        }
        let a = NSAlert()
        a.messageText = ids.count == 1 ? String(format: L("Remove the PDF of “%@” from this Mac?"), title(ids[0]))
            : String(format: L("Remove the PDFs of %d books from this Mac?"), ids.count)
        var text = L("The server keeps its copy, and notes and ink aren’t affected. You can download it again at any time. Each file is removed only after the server confirms it has the same file; it won’t be downloaded automatically afterwards.")
        if ids.contains(where: { ServerSyncCoordinator.shared.isKeptOffline(ws, documentId: $0) }) {
            text += "\n\n" + L("“Keep Offline” is turned off for them.")
        }
        a.informativeText = text
        a.addButton(withTitle: L("Remove")).hasDestructiveAction = true
        a.addButton(withTitle: L("Cancel"))
        finishAlert(a) { resp in
            guard resp == .alertFirstButtonReturn else { return }
            Task { @MainActor in
                var failed: [(title: String, message: String)] = []
                for id in ids {
                    do { try await ServerSyncCoordinator.shared.removeLocalFile(ws, documentId: id) } catch {
                        failed.append((title(id), error.localizedDescription))
                    }
                }
                ws.documentMarksChanged()     // 「保持离线」的标记也要跟着去掉
                guard !failed.isEmpty else { return }
                let b = NSAlert()
                if failed.count == 1, let f = failed.first {
                    b.messageText = String(format: L("Couldn’t remove the file of “%@”"), f.title)
                    b.informativeText = f.message
                } else {
                    b.messageText = L("Some files weren’t removed")
                    b.informativeText = failed.map { "\($0.title): \($0.message)" }.joined(separator: "\n")
                }
                b.addButton(withTitle: L("OK"))
                finishAlert(b, nil)
            }
        }
    }

    /// 删除文档：**先确认，再移入回收站**（`BACKUP-PLAN.md §2.4`）。
    ///
    /// 2026-09-21 之前这里是点一下直接 `DELETE FROM document`，`note` / `ink_layer` / `scratch_pad`
    /// 全部级联删掉且没有任何撤销路径 —— 手滑一下就是一篇书的全部笔迹。
    private func confirmDelete(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        let a = NSAlert()
        let titles = ids.compactMap { workspace.document(id: $0)?.title }
        a.messageText = ids.count == 1
            ? String(format: L("Delete “%@”?"), titles.first ?? "")
            : String(format: L("Delete %d documents?"), ids.count)
        var lines = ids.compactMap { workspace.deletionSummary(documentId: $0) }.filter { !$0.isEmpty }
        lines.append(L("They go to Recently Deleted and can be put back from File ▸ Recently Deleted."))
        // 删 PDF 不删题（`EXERCISE-PLAN.md §33`）：有题的话说清楚题会留下、去哪了
        let kept = ids.reduce(0) { $0 + (workspace.exerciseSummary.byDocument[$1] ?? 0) }
        if kept > 0 {
            lines.append(String(format: L("The %d exercise(s) are kept: they move to a group named after the book, without the link to the PDF."), kept))
        }
        a.informativeText = lines.joined(separator: "\n")
        let del = a.addButton(withTitle: L("Delete"))
        del.hasDestructiveAction = true
        a.addButton(withTitle: L("Cancel"))
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard let self, resp == .alertFirstButtonReturn else { return }
            // 一本没删成不挡后面的：做完再把没删成的原因一起说
            var failures: [String] = []
            for id in ids {
                do { try self.workspace.trashDocument(id: id) } catch { failures.append(error.localizedDescription) }
            }
            if !failures.isEmpty { Alerts.report(message: failures.joined(separator: "\n"), in: self.view.window) }
        }
        Alerts.present(a, in: view.window, then: finish)
    }

    private func item(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> NSMenuItem {
        let i = ClosureMenuItem(title, action: action)
        i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return i
    }

    // MARK: 手动排序（同一分组段内上移 / 下移，多选整批）

    private func sameGroup(_ ids: Set<String>) -> String? {
        let groups = Set(ids.compactMap { workspace.document(id: $0)?.group })
        return groups.count == 1 ? groups.first : nil
    }

    /// 这几本在它们那一组里上移 / 下移一格后的整份书库顺序（`SidebarOrder.shift` + `fill`）；不在同一组 / 挪不动 → nil。
    private func shiftedOrder(_ ids: Set<String>, up: Bool) -> [String]? {
        guard let g = sameGroup(ids) else { return nil }
        let all = docsInOrder
        guard let moved = SidebarOrder.shift(all.filter { $0.group == g }.map(\.id), selected: ids, up: up) else { return nil }
        return SidebarOrder.fill(all.map(\.id), group: moved)
    }

    private func canMove(_ ids: Set<String>, up: Bool) -> Bool { shiftedOrder(ids, up: up) != nil }

    private func moveSelection(_ ids: Set<String>, up: Bool) {
        guard let order = shiftedOrder(ids, up: up) else { return }
        do { try workspace.reorderDocuments(order) } catch { Alerts.report(error, in: view.window) }
    }

    // MARK: 弹窗

    private func textPrompt(title: String, placeholder: String, initial: String, done: @escaping (String) -> Void) {
        guard let win = view.window else { return }
        Alerts.askText(title, initial: initial, placeholder: placeholder, confirm: L("OK"), in: win, then: done)
    }

    func renameWorkspace() {
        textPrompt(title: L("Rename Workspace"), placeholder: L("Name"), initial: workspace.name) { [weak self] name in
            self?.workspace.rename(name)
        }
    }

    private func promptGroup(newFor ids: [String]) {
        textPrompt(title: L("New Group"), placeholder: L("Group Name"), initial: "") { [weak self] raw in
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return }
            self?.workspace.setGroup(ids: ids, group: name)
        }
    }

    private func promptGroup(rename old: String) {
        textPrompt(title: String(format: L("Rename Group “%@”"), old), placeholder: L("Group Name"), initial: old) { [weak self] raw in
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name != old else { return }
            self?.workspace.renameGroup(from: old, to: name)
        }
    }

    private func confirmMerge(source: LibDocument, target: LibDocument) {
        guard let win = view.window else { return }
        let a = NSAlert()
        a.messageText = L("Link as Same Document")
        a.informativeText = String(format: L("“%@” becomes another version of “%@”; their notes merge and it leaves the list."),
                                   source.title, target.title)
        let ok = a.addButton(withTitle: String(format: L("Merge into “%@”"), target.title))
        ok.hasDestructiveAction = true
        a.addButton(withTitle: L("Cancel"))
        a.beginSheetModal(for: win) { [weak self] resp in
            guard let self, resp == .alertFirstButtonReturn else { return }
            self.workspace.mergeDocuments(sourceId: source.id, intoTargetId: target.id)
            if self.tabs.tab.docID == source.id { _ = self.tabs.open(target.id) }
        }
    }

    /// 删的是 GB 级数据、还可能带着没同步回来的笔迹 —— 必须确认一次，且把后果说清楚。
    func confirmDropMirror() {
        guard let win = view.window else { return }
        let a = NSAlert()
        a.messageText = L("Delete the offline copy?")
        a.informativeText = L("Anything written offline that hasn’t been synced back goes with it. To keep those, open the offline copy first and sync to the source.")
        let del = a.addButton(withTitle: L("Delete"))
        del.hasDestructiveAction = true
        a.addButton(withTitle: L("Cancel"))
        a.beginSheetModal(for: win) { [weak self] resp in
            if resp == .alertFirstButtonReturn { self?.dropMirror() }
        }
    }

    private func dropMirror() {
        guard let folder = workspace.folder,
              let p = registry.mirrorPath(forSource: folder, id: workspace.workspaceId) else { return }
        let url = URL(fileURLWithPath: p)
        workspace.forgetMirror(at: url)
        registry.setMirror(nil, forSource: folder, id: workspace.workspaceId)
        // 几 GB 的 removeItem 放后台；记录已摘干净，界面立刻就对
        DispatchQueue.global(qos: .utility).async { try? FileManager.default.removeItem(at: url) }
    }

    // 离线副本的两张面板：以 sheet 弹出，关掉时重算提示
    func presentMakeMirror() {
        let vc = MakeMirrorController(workspace: workspace)
        vc.onDismiss = { [weak self] in self?.workspace.mirrorMonitor.refresh() }
        presentAsSheet(vc)
    }

    // 兜底那两张面板（`BACKUP-PLAN.md`）：回收站 / 工作区备份

    /// 认领一条「弹面板」的通知：`object` 带工作区路径 = 点名给某个工作区（设置窗发的，
    /// 认领到要把自己这扇窗提到前面，否则 sheet 弹在设置窗背后没人看得见）；
    /// `object` 为空 = 菜单发的，key 窗口认领。
    func presentTrash() {
        let vc = TrashSheetController(workspace: workspace)
        presentAsSheet(vc)
    }

    func presentBackups() {
        let vc = BackupsSheetController(workspace: workspace)
        presentAsSheet(vc)
    }

    func presentSync(_ side: MirrorSyncController.Side, switchTo: URL?) {
        let vc = MirrorSyncController(workspace: workspace, side: side,
                                      onSynced: switchTo.map { src in { [weak self] _ in self?.switchBack(to: src) } })
        vc.onDismiss = { [weak self] in self?.workspace.mirrorMonitor.refresh() }
        presentAsSheet(vc)
    }
}
