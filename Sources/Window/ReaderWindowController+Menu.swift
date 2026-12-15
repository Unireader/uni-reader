import AppKit
import Combine
import PDFKit
import UniCore
import UniformTypeIdentifiers
import UniStore
import UniSync
import UniSyncClient

/// 响应者链上的菜单动作、菜单项的可用与勾选、编辑菜单（`NATIVE-TABS-PLAN.md §10.3`；清理方案 T18 / WC C2 从 ReaderWindowController 拆出）。
extension ReaderWindowController {
    // MARK: - 菜单动作（响应者链，`NATIVE-TABS-PLAN.md §10.3`）
    //
    // 菜单项 `target = nil`：系统发给 key 窗口那条响应者链，本窗口是 key 才到这里，不用自己判断。
    // 可用与勾选见 `validateMenuItem`。侧栏 / Inspector 的开合用分栏控制器的系统动作（`toggleSidebar:` / `toggleInspector:`），
    // 关闭用 `performClose:`，切标签用 `selectNextTab:` 这些，都不在这里。

    var sidebarVC: SidebarViewController? { sidebarItem.viewController as? SidebarViewController }

    @objc func openPDFFile(_ sender: Any?) { openPDF() }
    @objc func toggleSidebarPane(_ sender: Any?) { sidebarItem.animator().isCollapsed.toggle() }
    @objc func toggleInspectorPane(_ sender: Any?) { toggleInspector() }
    /// ⇧⌘W：关掉这一组的全部标签。先关别的、最后关自己：关的过程中组里选中的一直是自己，
    /// 不会一个个切过去（切过去就要把后台标签的界面和内容装出来，马上又关掉）。
    @objc func closeTabGroup(_ sender: Any?) {
        guard let win = window else { return }
        for w in (win.tabGroup?.windows ?? []).reversed() where w !== win { w.performClose(nil) }
        win.performClose(nil)
    }
    @objc func showQuickOpen(_ sender: Any?) { QuickOpenController.shared.toggle(for: self) }   // ⌘P（`QUICK-OPEN-PLAN.md`）
    @objc func createMarkdownNote(_ sender: Any?) { newMarkdownNote() }
    @objc func createNoteFolder(_ sender: Any?) { newNoteFolder() }
    @objc func renameCurrentNote(_ sender: Any?) {
        guard let ref = tabs.tab.noteRef else { NSSound.beep(); return }
        sidebarVC?.promptRenameNote(ref)
    }
    @objc func createBoard(_ sender: Any?) { presentNewBoard() }
    @objc func importNotesFolder(_ sender: Any?) { importMarkdownFolder() }
    @objc func referenceNotesFolder(_ sender: Any?) { referenceMarkdownFolder() }
    @objc func importWebPageFolder(_ sender: Any?) { importWebFolder(replacing: nil) }
    @objc func showRecentlyDeleted(_ sender: Any?) { sidebarVC?.presentTrash() }
    @objc func showWorkspaceBackups(_ sender: Any?) { sidebarVC?.presentBackups() }
    /// ⌘F：让工具栏的搜索框进入编辑态。
    @objc func beginReaderSearch(_ sender: Any?) { readerPane?.showFindBar() }
    @objc func findNextInReader(_ sender: Any?) { readerPane?.nextMatch() }
    /// 显示菜单：笔记里遮住的内容全部显示 / 全部遮住（只对当前这一篇）。
    @objc func showAllHiddenContent(_ sender: Any?) { readerPane?.mdView?.showAllHidden(true) }
    @objc func hideAllHiddenContent(_ sender: Any?) { readerPane?.mdView?.showAllHidden(false) }
    @objc func findPreviousInReader(_ sender: Any?) { readerPane?.prevMatch() }
    @objc func toggleSearchResultsList(_ sender: Any?) { readerPane?.toggleSearchResultsList() }
    /// 侧栏收着就先展开，再定位到本标签显示的那一行。
    @objc func revealInSidebar(_ sender: Any?) {
        sidebarItem.isCollapsed = false
        DispatchQueue.main.async { [weak self] in self?.sidebarVC?.revealActiveRow() }   // 展开后下一拍再滚过去
    }
    @objc func toggleReferenceWindow(_ sender: Any?) { toggleReference() }
    @objc func zoomInReader(_ sender: Any?) {
        if let iv = readerPane?.imageView { iv.zoom(factor: 1.25) } else { readerPane?.readerView?.commandZoom(factor: 1.25) }
    }
    @objc func zoomOutReader(_ sender: Any?) {
        if let iv = readerPane?.imageView { iv.zoom(factor: 1 / 1.25) } else { readerPane?.readerView?.commandZoom(factor: 1 / 1.25) }
    }
    /// 图片标签里 = 缩到整张放得下。
    @objc func zoomReaderToFitWidth(_ sender: Any?) {
        if let iv = readerPane?.imageView { iv.zoomToFit() } else { readerPane?.readerView?.commandZoomFit() }
    }
    @objc func addBookmarkHere(_ sender: Any?) { if session.documentId != nil { session.beginBookmarkAtCurrent() } }
    /// 返回 / 前进（2026-11-13 起跨标签的历史，`TabsModel+Navigation`）：网页标签里先走网页自己的历史。
    @objc func navigateBack(_ sender: Any?) { readerPane?.navigate(back: true) }
    @objc func navigateForward(_ sender: Any?) { readerPane?.navigate(back: false) }
    @objc func toggleJumpHistoryPanel(_ sender: Any?) { jumpPanel.toggle() }
    @objc func goToPage(_ sender: Any?) { readerPane?.promptGotoPage() }
    @objc func toggleCanvasMode(_ sender: Any?) { tabs.tab.toggleCanvasMode() }
    @objc func toggleScanAlign(_ sender: Any?) { tabs.tab.toggleScanAlign() }
    /// 扫描页增强：写偏好，各阅读区自己听到后换图。
    @objc func toggleScanEnhance(_ sender: Any?) {
        guard session.pdf != nil else { return }
        ScanEnhance.toggle(session.contentHash)
    }
    /// Agent 面板（`ACP-AGENT-PLAN.md`）：本窗口 Inspector 的「Agent」页开 ⇄ 收。
    @objc func toggleAgentPanel(_ sender: Any?) { toggleAgentTab() }

    /// 新建画板笔记：先弹一张选模式的表（无限画布 / 分页 + 页面大小 / 背景 / 页数，`BOARD-NOTE-PLAN.md §9.4`）。
    func presentNewBoard() {
        guard let win = window, win.attachedSheet == nil else { return }
        let vc = NewBoardSheetController()
        let sheet = NSWindow(contentViewController: vc)
        vc.onCancel = { [weak win, weak sheet] in if let sheet { win?.endSheet(sheet) } }
        vc.onCreate = { [weak self, weak win, weak sheet] spec in
            if let sheet { win?.endSheet(sheet) }
            do { try self?.tabs.newBoard(spec: spec) } catch { Alerts.report(error, in: win) }
        }
        win.beginSheet(sheet)
    }

    func toggleInspector() { setInspector(open: inspectorItem.isCollapsed) }

    /// 开合 Inspector（工具栏 / 菜单 / Agent 开关都走这里）。它是**真分栏**（不叠在阅读区上，Xcode 同款，
    /// 用户 2026-09-20 定）：开合时内容格外框跟着变窄 / 变宽，阅读区照常跟着布局，不需要我们自己驱动。
    /// 窗口尺寸不动，Inspector 直接挤开内容（「跟着 Inspector 加宽窗口」2026-09-20 用户定不要，留着的代码清理方案第 60 项删了）。
    func setInspector(open: Bool) {
        guard open == inspectorItem.isCollapsed, window != nil else { return }
        inspectorItem.animator().isCollapsed = !open
        refreshToolbarStates()
    }

    /// Agent 开关 / 框选截图投给 Agent：Inspector 切到「Agent」页并打开。
    func showAgentTab() {
        inspectorVC.show(tab: .agent)
        setInspector(open: true)
    }

    /// 工具栏 Agent 开关与菜单：已经开着且在 Agent 页 → 收起；否则切过去。
    func toggleAgentTab() {
        if !inspectorItem.isCollapsed && inspectorVC.currentTab == .agent { setInspector(open: false) } else { showAgentTab() }
    }
}

// MARK: - 菜单项的可用与勾选（响应者链上的菜单项由 key 窗口这一扇判断，`NATIVE-TABS-PLAN.md §10.3`）

extension ReaderWindowController: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let s = session
        switch menuItem.action {
        case #selector(toggleSidebarPane(_:)):
            menuItem.title = chromeRealized && !sidebarItem.isCollapsed ? L("Hide Sidebar") : L("Show Sidebar")
            return true
        case #selector(toggleInspectorPane(_:)):
            menuItem.title = chromeRealized && !inspectorItem.isCollapsed ? L("Hide Inspector") : L("Show Inspector")
            return true
        case #selector(toggleScanAlign(_:)):
            menuItem.state = s.scanAlign != nil ? .on : .off   // 勾 = 当前文档开着对齐；没开文档时灰掉
            return s.pdf != nil
        case #selector(toggleScanEnhance(_:)):
            menuItem.state = ScanEnhance.isOn(s.contentHash) ? .on : .off
            return s.pdf != nil && !s.contentHash.isEmpty
        case #selector(toggleCanvasMode(_:)):
            menuItem.state = s.canvasMode ? .on : .off
            return s.pdf != nil   // 画板模式只对 PDF 有意义
        case #selector(goToPage(_:)), #selector(addBookmarkHere(_:)):
            return s.pdf != nil   // 空标签 / Markdown 笔记没有「第几页」可言
        case #selector(zoomInReader(_:)), #selector(zoomOutReader(_:)), #selector(zoomReaderToFitWidth(_:)):
            return readerPane?.readerView != nil || readerPane?.imageView != nil
        case #selector(renameCurrentNote(_:)):
            return tabs.tab.noteRef != nil
        case #selector(toggleAgentPanel(_:)):
            menuItem.state = chromeRealized && !inspectorItem.isCollapsed && inspectorVC.currentTab == .agent ? .on : .off
            return AgentPanelModel.shared.enabled
        case #selector(toggleReferenceWindow(_:)):
            menuItem.state = refWindow.isOpen ? .on : .off
            return true
        case #selector(cut(_:)), #selector(copy(_:)), #selector(paste(_:)), #selector(delete(_:)), #selector(selectAll(_:)):
            return editSurface != nil
        case #selector(showAllHiddenContent(_:)), #selector(hideAllHiddenContent(_:)):
            return readerPaneStore?.mdView != nil   // 只有笔记标签有遮住的内容
        case #selector(toggleSearchResultsList(_:)):
            // ⌥⌘F：PDF 是搜索结果列表，笔记是系统查找栏的「查找和替换」（`ReaderPaneController.toggleSearchResultsList`）
            menuItem.title = readerPaneStore?.mdView != nil ? L("Find and Replace…") : L("Search Results List")
            return readerPaneStore?.visibleWebView == nil   // 网页只有系统查找栏，没有结果列表
        default:
            return true
        }
    }
}

// MARK: - 编辑菜单的剪切 / 拷贝 / 粘贴 / 删除 / 全选（`EditSurface`，清理方案第 67 项）
//
// 菜单项走响应者链（`target = nil`）：文字框、网页、Markdown 编辑区当第一响应者时它们自己接；落到这里（窗口的 nextResponder）
// 说明焦点不在那些地方（窗口本身、侧栏…），转给标签眼下显示的那一个。撤销 / 重做到不了这里，见 `ReaderNSWindow`。

extension ReaderWindowController {
    /// 标签眼下显示的编辑落点（界面还没建就没有，不为它建界面）。
    var editSurface: EditSurface? { readerPaneStore?.editSurface }

    @objc func cut(_ sender: Any?) { editSurface?.editCut() }
    @objc func copy(_ sender: Any?) { editSurface?.editCopy() }
    @objc func paste(_ sender: Any?) { editSurface?.editPaste() }
    @objc func delete(_ sender: Any?) { editSurface?.editDelete() }
    @objc override func selectAll(_ sender: Any?) { editSurface?.editSelectAll() }

    /// 让标签里的网页停在某一页 / 某个锚点（`AppDelegate.showWebPage`）：视图已在就当场跳，否则记在标签上、建视图时按它开。
    func showWebTarget(_ target: WebTarget, webId: String, in tab: DocTabModel) {
        if tab === tabs.tab, readerPaneStore?.navigateWeb(webId: webId, target: target) == true { return }
        tab.pendingWebTarget = (webId, target)
    }

    /// 一次按键（`ReaderNSWindow.sendEvent`，焦点不在能打字的地方时）。
    func handleKey(_ event: NSEvent) -> Bool { readerPaneStore?.handleKey(event) ?? false }
}
