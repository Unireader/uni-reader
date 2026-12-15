import AppKit
import UniCore

/// 窗格里整页内容的样子：顶上让出工具栏的高度（`topInset`），其余铺满。
@MainActor
protocol PaneContentView: NSView {
    var topInset: CGFloat { get set }
    /// 编辑菜单与单键的落点（习题页的草稿纸）；没有就是 nil。
    var editSurface: EditSurface? { get }
}

extension PaneContentView {
    var editSurface: EditSurface? { nil }
}

extension MarkdownDocView: PaneContentView {}
extension ExerciseTabView: PaneContentView {}
extension ScheduleTabView: PaneContentView {}
extension WebDocView: PaneContentView {}
extension ImageTabView: PaneContentView {}

/// 整页内容的装卸（清理方案 65.6）：`refresh()` 每次调 `syncPage()`——眼下的不是标签要的就拆，没有就建，还是那一个就跟上。
extension ReaderPaneController {

    func syncPage() {
        let want = tab.content
        if let p = page, !shows(p, want) { removePage() }
        if let p = page {
            update(p)
        } else if let v = makePage(want) {
            if v.superview == nil { view.addSubview(v, positioned: .below, relativeTo: placeholder) }
            page = v
            view.needsLayout = true
        }
        pruneParkedWebViews()
    }

    /// 眼下这一页还是标签要显示的那个吗。
    private func shows(_ p: PaneContentView, _ want: TabContent?) -> Bool {
        switch want {
        case .markdown(let ref)?: return (p as? MarkdownDocView)?.ref == ref
        case .exercises(let scope)?: return (p as? ExerciseTabView)?.scope == scope
        case .schedule?: return p is ScheduleTabView
        case .web(let id)?: return (p as? WebDocView)?.webId == id && webViewTab == tab.id
        case .image(let ref)?: return (p as? ImageTabView)?.ref == ref
        case .pdf?, .board?, nil: return false
        }
    }

    /// 拆掉眼下这一页：笔记先补存（离开窗口前），网页藏起来留着（切回来不重新载入），其余直接拆。
    private func removePage() {
        guard let p = page else { return }
        if p is WebDocView { parkWebView(); return }
        (p as? MarkdownDocView)?.flush()
        p.removeFromSuperview()
        page = nil
        pageEvents = nil
    }

    /// 还是那一个：跟上变化（网页改名 / 重新导入 / 文件下完）。日程的新去处经 `scheduleFocus` 当场送到。
    private func update(_ p: PaneContentView) {
        (p as? WebDocView)?.refreshFromWorkspace()
    }

    /// 按标签内容建一页（PDF、画板、空标签没有整页内容 → nil）。
    private func makePage(_ want: TabContent?) -> PaneContentView? {
        switch want {
        case .exercises(let scope)?:
            // 练到哪了在 `ExerciseDeck.shared` 里，拆了不丢
            let v = ExerciseTabView(scope: scope, workspace: workspace, app: app)
            v.onOpenSource = { [weak self] e in self?.openExerciseSource(e) }
            // 题目草稿纸（`EXERCISE-PLAN.md §29`）：换了一张纸 → 笔架绑过去；那一块挪了 → 笔架跟着摆
            v.onScratchChange = { [weak self] in self?.queueRefresh() }
            v.onScratchLayout = { [weak self] in self?.view.needsLayout = true }
            v.agentWindow = { [weak self] in self?.session.id }
            return v
        case .schedule?:
            // 停在哪一天记在标签上，重建时接着看那一天；带了去处就过去
            let f = tab.scheduleFocus.take()
            let v = ScheduleTabView(workspace: workspace, day: f?.day ?? (tab.scheduleShownDay.isEmpty ? nil : tab.scheduleShownDay),
                                    itemId: f?.itemId ?? (f == nil ? tab.scheduleSelectedItem : nil))
            if let f, f.day == nil, f.itemId != nil { v.focus(f) }
            v.agentWindow = { [weak self] in self?.session.id }
            v.onOpenLink = { [weak self] raw in
                guard let self, let t = self.workspace.linkTarget(raw) else { return }
                self.openLink(t)
            }
            let tabRef = tab
            v.onSelectionChange = { [weak tabRef, weak self] day, item in
                let dayChanged = tabRef?.scheduleShownDay != day
                tabRef?.scheduleShownDay = day
                tabRef?.scheduleSelectedItem = item
                if dayChanged { self?.tabs.persist() }   // 停在哪一天进标签组存档（重开 App 接着看那一天）
            }
            v.reportSelection()
            // 开着时又带来的去处（菜单「日程」/ MCP `open_schedule`）当场过去
            pageEvents = tab.scheduleFocus.receive { [weak v] f in v?.focus(f) }
            return v
        case .web(let wid)?:
            // 每个标签一份 `WebDocView`，切走藏起来留着（`parkedWebViews`）
            webViewTab = tab.id
            let start = tab.pendingWebTarget.flatMap { $0.webId == wid ? $0.target : nil }   // MCP 要它停在哪一页 / 哪个锚点
            tab.pendingWebTarget = nil
            if let v = parkedWebViews.removeValue(forKey: tab.id), v.webId == wid {
                v.isHidden = false
                v.isParked = false
                v.refreshFromWorkspace()   // 藏着时可能重新导入过 / 同步来了新版
                if let start { v.navigate(to: start) }
                return v
            }
            let v = WebDocView(webId: wid, workspace: workspace, start: start)
            // 页面标题报给标签（工具栏的窗口标题用它）；藏起来留着的网页视图仍对应建它时的那个标签
            let owner = tab
            v.onPageTitle = { [weak owner] t in
                guard let owner else { return }
                if owner.webPageTitle?.webId != wid || owner.webPageTitle?.title != t { owner.webPageTitle = (wid, t) }
            }
            return v
        case .image(let ref)?:
            return ImageTabView(ref: ref, url: workspace.noteFileURL(ref))
        case .markdown(let ref)?:
            // 换一篇就重建（旧那份离开窗口时自己补存）
            let v = MarkdownDocView(ref: ref, workspace: workspace)
            v.onOpenNote = { [weak self] t in self?.openLink(t) }
            v.onSearchStateChange = { [weak self] in self?.queueRefresh() }
            return v
        case .pdf?, .board?, nil:
            return nil
        }
    }
}

// MARK: - 编辑菜单与单键的落点（`EditSurface`，清理方案第 67 项）

extension ReaderPaneController {
    /// 眼下显示的是谁：整页内容自带的（习题页的草稿纸）、开着的草稿纸 / 画板，否则阅读区。
    var editSurface: EditSurface? {
        if let p = page { return p.editSurface }
        if let pad = scratchPad, pad.isOpenPad { return pad }
        return readerView
    }

    /// 网页标签眼下显示的就是这份网页：当场跳过去（MCP `open_web_page` 带路径 / 锚点）。不是（还没建 / 正要换）返回 false。
    func navigateWeb(webId: String, target: WebTarget) -> Bool {
        guard let v = page as? WebDocView, v.webId == webId, tab.content == .web(webId) else { return false }
        v.navigate(to: target)
        return true
    }

    /// 一次按键（阅读窗口在没有打字焦点时先问这里）：落点先接；草稿纸开着时没接的工具键（选笔、橡皮…）仍归阅读区。
    func handleKey(_ event: NSEvent) -> Bool {
        if let s = editSurface, s.handleKey(event) { return true }
        if page == nil, editSurface !== readerView, let r = readerView { return r.handleToolKey(event) }
        return false
    }
}
