import AppKit
import Combine
import PDFKit
import UniCore
import UniStore

// MARK: - 分页画板：页的右键菜单与「页面」面板（`BOARD-NOTE-PLAN.md §9.4`）

extension ScratchPadNSView {
    /// 右键点在第 i 页上：前 / 后插页、删页、这一页的背景、所有页的背景。
    func addPageItems(to m: NSMenu, at p: CGPoint) {
        let i = session.boardPageIndex(forCanvasY: Double(vp.toCanvas(p).y))
        guard session.boardPages.indices.contains(i) else { return }
        m.addItem(.separator())
        let head = NSMenuItem(title: String(format: L("Page %d"), i + 1), action: nil, keyEquivalent: "")
        head.isEnabled = false
        m.addItem(head)
        m.addItem(ClosureMenuItem(L("Insert Page Before"), action: { [weak self] in self?.session.insertBoardPage(at: i) }))
        m.addItem(ClosureMenuItem(L("Insert Page After"), action: { [weak self] in self?.session.insertBoardPage(at: i + 1) }))
        let one = NSMenu()
        for t in BoardTemplate.allCases {
            let item = ClosureMenuItem(t.label, action: { [weak self] in self?.session.setBoardTemplate(t, pages: [i]) })
            item.state = session.boardPages[i].template == t ? .on : .off
            one.addItem(item)
        }
        let bg = NSMenuItem(title: L("Page Background"), action: nil, keyEquivalent: "")
        bg.submenu = one
        m.addItem(bg)
        let all = NSMenu()
        for t in BoardTemplate.allCases {
            all.addItem(ClosureMenuItem(t.label, action: { [weak self] in
                guard let self else { return }
                self.session.setBoardTemplate(t, pages: Set(self.session.boardPages.indices))
            }))
        }
        let bgAll = NSMenuItem(title: L("Background for All Pages"), action: nil, keyEquivalent: "")
        bgAll.submenu = all
        m.addItem(bgAll)
        let del = ClosureMenuItem(L("Delete Page…"), action: { [weak self] in self?.confirmDeletePages([i]) })
        if session.boardPages.count <= 1 { del.action = nil }
        m.addItem(del)
    }

    /// 删页：页上有内容就先问一句（删页不进撤销栈——位置都变了）。
    fileprivate func confirmDeletePages(_ idx: Set<Int>) {
        let del = idx.filter { session.boardPages.indices.contains($0) }
        guard !del.isEmpty, del.count < session.boardPages.count else { NSSound.beep(); return }
        let hasContent = session.scratchStrokes.contains { del.contains(session.boardPageIndex(of: $0)) }
            || session.boardImages.contains { del.contains(session.boardPageIndex(of: $0)) }
        guard hasContent, let win = window else { session.deleteBoardPages(del); return }
        let a = NSAlert()
        a.messageText = del.count == 1 ? L("Delete this page?") : String(format: L("Delete %d pages?"), del.count)
        a.informativeText = L("The strokes and images on it are deleted too. This cannot be undone.")
        let b = a.addButton(withTitle: L("Delete"))
        b.hasDestructiveAction = true
        a.addButton(withTitle: L("Cancel"))
        a.beginSheetModal(for: win) { [weak self] r in
            if r == .alertFirstButtonReturn { self?.session.deleteBoardPages(del) }
        }
    }

    /// 工具条「页面」：底部分段切「本页」（视口中心所在页的背景 / 插页 / 删页）与「所有页」
    /// （整本尺寸、页列表多选 → 批量背景 / 插页 / 删页）。
    func showPagesPanel(from anchor: NSView) {
        let panel = BoardPagesPanel(session: session, currentPage: currentPageIndex)
        panel.onDelete = { [weak self] idx in self?.confirmDeletePages(idx) }
        panel.onJump = { [weak self] i in
            guard let self else { return }
            self.animateViewport(to: self.pageTop(i))
        }
        let vc = NSViewController()
        vc.view = panel
        let pop = NSPopover()
        pop.contentViewController = vc
        pop.behavior = .transient
        pop.contentSize = panel.frame.size
        panel.onResize = { [weak pop] s in pop?.contentSize = s }
        pop.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
    }
}
