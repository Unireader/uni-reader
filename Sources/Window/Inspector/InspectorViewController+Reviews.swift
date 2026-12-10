import AppKit
import Combine
import UniCore
import UniStore

/// Inspector 笔记页里的「回顾」分区（`TOC-REVIEW-PLAN.md §3`；清理方案 T18 / WC C3 从 InspectorViewController 拆出）。
extension InspectorViewController {
    // MARK: 回顾（`TOC-REVIEW-PLAN.md §3`）

    /// 筛选前的全部回顾点：当前文档 = 会话里那份；整个工作区 = 读库（有缓存）。
    func reviewSource() -> [ReviewMark] {
        guard Self.reviewFilter.wholeWorkspace else { return session.reviewMarks }
        if let c = allReviewsCache { return c }
        let all = workspace.allReviewMarks()
        allReviewsCache = all
        return all
    }

    func reviewRows() -> InspectorRows {
        let s = session
        let f = Self.reviewFilter
        let source = reviewSource()
        let titles = Dictionary(workspace.documents.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
        let shown = source.filter(f.matches).sorted { a, b in
            if a.period != b.period { return a.period < b.period }
            if a.documentId != b.documentId {
                return (titles[a.documentId] ?? "").localizedStandardCompare(titles[b.documentId] ?? "") == .orderedAscending
            }
            return ReviewMark.before(a, b)
        }
        var head: [NSView] = [sectionTitle("\(L("Reviews")) · \(shown.count)")]
        let add = NSButton(title: L("Add Review Point"), image: NSImage(systemSymbolName: "plus.circle", accessibilityDescription: nil) ?? NSImage(),
                           target: self, action: #selector(addReviewAtCurrent))
        add.isBordered = false
        add.contentTintColor = .labelColor
        add.imagePosition = .imageLeading
        add.isEnabled = s.documentId != nil
        head.append(add)
        // 面板窄：两个一行
        head.append(hstack([reviewScopeButton(), reviewTagButton(source)], spacing: 2))
        head.append(hstack([reviewPeriodButton(source), reviewStepButton()], spacing: 2))
        guard !shown.isEmpty else {
            head.append(hint(source.isEmpty ? L("No review points yet. Right-click a page and choose Add Review Point Here.")
                                            : L("No review points match the filter.")))
            return InspectorRows(head: head)
        }
        return InspectorRows(head: head, items: lazyItems(shown) { me, m in
            me.reviewCard(m, docTitle: f.wholeWorkspace ? titles[m.documentId] : nil)
        })
    }

    private func reviewCard(_ m: ReviewMark, docTitle: String?) -> NSView {
        let periodLabel = label(String(format: L("Period %d"), m.period), .subheadline)
        periodLabel.textColor = .labelColor
        var rows: [NSView] = [hstack([badge(m.tag, .controlAccentColor), periodLabel])]
        if !m.remark.isEmpty { rows.append(multiline(m.remark, .body, lines: 3)) }
        var sub = String(format: L("Page %d"), m.page + 1)
        if let docTitle { sub = "\(docTitle) · \(sub)" }
        if m.reviews > 0 { sub += " · " + String(format: L("Reviewed %d time(s)"), m.reviews) }
        let subLabel = label(sub, .caption1)
        subLabel.textColor = .labelColor
        subLabel.lineBreakMode = .byTruncatingMiddle
        rows.append(subLabel)
        let step = ReviewMark.advanceStep
        let card = InspectorCard(content: vstack(rows, spacing: 3),
                                 buttons: [iconButton("checkmark.circle.fill", String(format: L("Reviewed — move to period %d"), m.period + step),
                                                      tint: .controlAccentColor) { [weak self] in
                                               guard let self else { return }
                                               TOCReviewActions.advanceReview(m, self.workspace, window: self.view.window)
                                           },
                                           iconButton("pencil.circle.fill", L("Edit this review point"), tint: .labelColor) { [weak self] in
                                               guard let self else { return }
                                               TOCReviewActions.editReview(m, self.workspace, window: self.view.window)
                                           },
                                           iconButton("xmark.circle.fill", L("Delete this review point")) { [weak self] in
                                               guard let self else { return }
                                               TOCReviewActions.deleteReview(m, self.workspace, window: self.view.window)
                                           }])
        card.onTap = { [weak self] in self?.openReview(m) }
        return card
    }

    /// 点一条回顾：本篇就地跳；别的文档先打开（与链接、MCP 共用 `AppDelegate.show`）再跳。
    private func openReview(_ m: ReviewMark) {
        if m.documentId == session.documentId {
            session.jump(page: m.page, frac: m.frac, kind: .list, label: m.tag)
            return
        }
        guard let delegate = AppDelegate.shared, workspace.document(id: m.documentId) != nil,
              let (_, tab) = try? delegate.show(.pdf(documentID: m.documentId), in: workspace, activate: true) else { NSSound.beep(); return }
        tab.session.jump(page: m.page, frac: m.frac, kind: .list, label: m.tag)
    }

    @objc private func addReviewAtCurrent() {
        let s = session
        let mark = s.currentMark
        TOCReviewActions.addReview(s, workspace, page: mark.page, frac: mark.frac, window: view.window)
    }

    private func setReviewFilter(_ change: (inout ReviewFilter) -> Void) {
        change(&Self.reviewFilter)
        lastSignature = ""
        resetPaging()
        refresh()
    }

    /// 下拉按钮（Inspector 里筛选器的统一样式：无边框、小字、第一项 = 标题）。
    private func filterPopup(_ title: String, symbol: String, items: [(String, Bool, () -> Void)]) -> NSPopUpButton {
        let b = NSPopUpButton(frame: .zero, pullsDown: true)
        b.isBordered = false
        b.font = .preferredFont(forTextStyle: .caption1)
        let menu = NSMenu()
        let head = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        head.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        menu.addItem(head)
        for (t, on, act) in items {
            let i = ClosureMenuItem(t, action: act)
            i.state = on ? .on : .off
            menu.addItem(i)
        }
        b.menu = menu
        return b
    }

    private func reviewScopeButton() -> NSView {
        let f = Self.reviewFilter
        return filterPopup(f.wholeWorkspace ? L("Whole Workspace") : L("This Document"), symbol: "scope", items: [
            (L("This Document"), !f.wholeWorkspace, { [weak self] in self?.setReviewFilter { $0.wholeWorkspace = false } }),
            (L("Whole Workspace"), f.wholeWorkspace, { [weak self] in self?.setReviewFilter { $0.wholeWorkspace = true } }),
        ])
    }

    private func reviewTagButton(_ source: [ReviewMark]) -> NSView {
        let f = Self.reviewFilter
        let tags = Array(Set(source.map(\.tag))).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        var items: [(String, Bool, () -> Void)] = [(L("All Tags"), f.tag == nil, { [weak self] in self?.setReviewFilter { $0.tag = nil } })]
        for t in tags { items.append((t, f.tag == t, { [weak self] in self?.setReviewFilter { $0.tag = t } })) }
        if let t = f.tag, !tags.contains(t) { items.append((t, true, {})) }
        return filterPopup(f.tag ?? L("All Tags"), symbol: "tag", items: items)
    }

    private func reviewPeriodButton(_ source: [ReviewMark]) -> NSView {
        let f = Self.reviewFilter
        let periods = Array(Set(source.filter { f.tag == nil || $0.tag == f.tag }.map(\.period))).sorted()
        var items: [(String, Bool, () -> Void)] = [(L("All Periods"), f.period == nil, { [weak self] in self?.setReviewFilter { $0.period = nil } })]
        for p in periods { items.append((String(format: L("Period %d"), p), f.period == p, { [weak self] in self?.setReviewFilter { $0.period = p } })) }
        if let p = f.period, !periods.contains(p) { items.append((String(format: L("Period %d"), p), true, {})) }
        return filterPopup(f.period.map { String(format: L("Period %d"), $0) } ?? L("All Periods"), symbol: "number", items: items)
    }

    /// 「看完后推几期」：常用几档 + 自己填。
    private func reviewStepButton() -> NSView {
        let k = ReviewMark.advanceStep
        var choices = [1, 2, 3, 5, 7, 10]
        if !choices.contains(k) { choices.append(k); choices.sort() }
        var items: [(String, Bool, () -> Void)] = choices.map { n in
            (String(format: L("Move %d period(s) when reviewed"), n), n == k, { [weak self] in
                ReviewMark.advanceStep = n
                self?.setReviewFilter { _ in }
            })
        }
        items.append((L("Custom…"), false, { [weak self] in self?.askReviewStep() }))
        return filterPopup(String(format: L("Move %d period(s) when reviewed"), k), symbol: "forward", items: items)
    }

    private func askReviewStep() {
        let a = NSAlert()
        a.messageText = L("Periods to Move When Reviewed")
        a.addButton(withTitle: L("OK"))
        a.addButton(withTitle: L("Cancel"))
        let field = NSTextField(string: "\(ReviewMark.advanceStep)")
        let fmt = NumberFormatter()
        fmt.allowsFloats = false
        fmt.minimum = 1
        fmt.maximum = 999
        field.formatter = fmt
        field.frame = NSRect(x: 0, y: 0, width: 120, height: 24)
        a.accessoryView = field
        a.window.initialFirstResponder = field
        let apply: (NSApplication.ModalResponse) -> Void = { [weak self] r in
            guard r == .alertFirstButtonReturn, let n = Int(field.stringValue), n >= 1 else { return }
            ReviewMark.advanceStep = n
            self?.setReviewFilter { _ in }
        }
        Alerts.present(a, in: view.window, then: apply)
    }

    func inkRows() -> InspectorRows {
        let total = inkSummaries.reduce(0) { $0 + $1.count }
        let title = NSButton(title: "\(L("Ink")) · \(total)", target: self, action: #selector(toggleInk))
        title.setButtonType(.pushOnPushOff)
        title.bezelStyle = .disclosure
        title.state = inkExpanded ? .on : .off
        title.imagePosition = .imageLeading
        title.font = .systemFont(ofSize: NSFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .semibold)
        var head: [NSView] = [title]
        guard inkExpanded else { return InspectorRows(head: head) }
        guard !inkSummaries.isEmpty else { head.append(hint(L("No ink yet."))); return InspectorRows(head: head) }
        return InspectorRows(head: head, items: lazyItems(inkSummaries) { me, s in me.inkCard(s) })
    }

    private func inkCard(_ s: InkPageSummary) -> NSView {
        var parts: [NSView] = [symbolLabel("pencil.tip", String(format: L("Page %d"), s.page + 1)), flexible()]
        for c in s.colors.prefix(6) {
            let dot = NSView()
            dot.wantsLayer = true
            dot.layer?.backgroundColor = c.nsColor.cgColor
            dot.layer?.cornerRadius = 5
            dot.widthAnchor.constraint(equalToConstant: 10).isActive = true
            dot.heightAnchor.constraint(equalToConstant: 10).isActive = true
            parts.append(dot)
        }
        let n = label("\(s.count)", .caption1)
        n.textColor = .labelColor
        parts.append(n)
        let page = s.page
        let card = InspectorCard(content: hstack(parts), buttons: [iconButton("xmark.circle.fill", L("Delete ink on this page")) { [weak self] in
            guard let sess = self?.session else { return }
            sess.inkEnsureLoaded?(page)   // 不在装载窗口里的页先补读，走内存这条路才可撤销
            sess.inkEdit("Delete", kind: .delete) { sess.strokes.removeAll { $0.page == page } }
        }], plain: true)
        card.onTap = { [weak self] in self?.jump(s.page, max(0, s.minY - 0.05)) }
        return card
    }

    @objc private func toggleInk() {
        inkExpanded.toggle()
        lastSignature = ""
        refresh()
    }

    func scratchRows() -> InspectorRows {
        let s = session
        // 画板笔记标签：会话里那张「纸」就是画板本身，不能在这里当草稿纸列出来（删它 = 删掉整篇画板的笔迹）
        if s.isBoard {
            return InspectorRows(head: [sectionTitle(L("Scratchpads")), hint(L("Boards have no scratchpads."))])
        }
        var head: [NSView] = [sectionTitle("\(L("Scratchpads")) · \(s.scratchPads.count)")]
        guard !s.scratchPads.isEmpty else {
            head.append(hint(L("No scratchpads yet. Right-click in the page to add one.")))
            return InspectorRows(head: head)
        }
        let pads = Array(s.scratchPads.enumerated())
        return InspectorRows(head: head, items: lazyItems(pads) { me, e in me.scratchCard(e.element, index: e.offset) })
    }

    private func scratchCard(_ pad: ScratchPad, index: Int) -> NSView {
        let s = session
        let count = s.scratchStrokes.count { $0.padId == pad.id }
        let n = label("\(count)", .caption1)
        n.textColor = .labelColor
        let id = pad.id
        let card = InspectorCard(content: hstack([symbolLabel("square.and.pencil", pad.displayName(index: index)), flexible(), n]),
                                 buttons: [iconButton("scope", L("Go to anchor"), tint: .labelColor) { [weak self] in
                                               self?.jump(pad.anchorPage, pad.anchorY)
                                           },
                                           iconButton("xmark.circle.fill", L("Delete this scratchpad and its ink")) { [weak self] in
                                               guard let s = self?.session else { return }
                                               if s.openPadID == id { s.openPadID = nil; s.scratchLive = nil }
                                               s.scratchPads.removeAll { $0.id == id }
                                               s.scratchStrokes.removeAll { $0.padId == id }
                                           }], plain: true)
        card.toolTip = String(format: L("Open · anchored on page %d"), pad.anchorPage + 1)
        card.onTap = { [weak self] in self?.session.openPadID = id }
        return card
    }
}

#if DEBUG
extension InspectorViewController {
    /// 自测：点回顾分区里的一张卡片（同鼠标点的那条路）。
    func selfTestOpenReview(_ m: ReviewMark) { openReview(m) }
}
#endif
