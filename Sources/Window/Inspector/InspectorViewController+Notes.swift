import AppKit
import Combine
import UniCore
import UniStore

/// Inspector「笔记」页：文字 / 高亮 / 图片 / 书签 / 笔迹 / 草稿纸各分区（清理方案 T18 / WC C3 从 InspectorViewController 拆出）。
extension InspectorViewController {
    // MARK: 笔记页

    /// 列表内容的指纹（没变就不重建）。🔴 别拿字符串拼：会话每变一下（翻页也算）都要跑一次，
    /// 上千条笔记时每次都在造一个几十 KB 的串再扔掉；一路 `Hasher` 只出 8 个字节。
    func notesSignature() -> String {
        let s = session
        var h = Hasher()
        h.combine(notesSection)
        switch notesSection {
        case .text:
            for n in s.textNotes { h.combine(n.id); h.combine(n.updatedAt) }
            switch s.noteTypeFilter {
            case .all: h.combine(0)
            case .only(let id): h.combine(1); h.combine(id)
            }
            for t in s.noteTypes { h.combine(t.id) }
        case .highlight:
            for x in s.highlights { h.combine(x.id); h.combine(x.updatedAt) }
        case .image:
            for x in s.imageNotes { h.combine(x.id); h.combine(x.updatedAt) }
        case .bookmark:
            for b in s.bookmarks { h.combine(b.id); h.combine(b.title); h.combine(b.page) }
        case .review:
            let f = Self.reviewFilter
            h.combine(f.wholeWorkspace); h.combine(f.tag); h.combine(f.period); h.combine(ReviewMark.advanceStep)
            if f.wholeWorkspace { h.combine(s.documentId) }   // 「当前文档」那一行的强调跟着换
            for m in reviewSource() { h.combine(m.id); h.combine(m.updatedAt) }
        case .ink:
            for k in inkSummaries { h.combine(k.page); h.combine(k.count) }
            h.combine(inkExpanded)
        case .scratch:
            for p in s.scratchPads { h.combine(p.id) }
            h.combine(s.scratchStrokes.count)
        }
        return String(h.finalize())
    }

    func notesRows() -> InspectorRows {
        switch notesSection {
        case .text: return textRows()
        case .highlight: return highlightRows()
        case .image: return imageRows()
        case .bookmark: return bookmarkRows()
        case .review: return reviewRows()
        case .ink: return inkRows()
        case .scratch: return scratchRows()
        }
    }

    func jump(_ page: Int, _ frac: Double) { session.jump(page: page, frac: frac, kind: .list) }

    private func textRows() -> InspectorRows {
        let s = session
        let filtered = s.textNotes.filter { n in
            switch s.noteTypeFilter {
            case .all: return true
            case .only(let id): return n.typeId == id
            }
        }
        var head: [NSView] = [sectionTitle("\(L("Text Notes")) · \(filtered.count)")]
        guard !s.textNotes.isEmpty else { head.append(hint(L("No text notes yet."))); return InspectorRows(head: head) }
        head.append(typeFilterButton())
        return InspectorRows(head: head, items: lazyItems(filtered) { me, n in me.textCard(n) })
    }

    private func textCard(_ n: TextNote) -> NSView {
        let s = session
        let t = NoteType.resolve(n.typeId, in: s.noteTypes)
        let dot = NSView()
        dot.wantsLayer = true
        dot.layer?.backgroundColor = t.nsColor.cgColor
        dot.layer?.cornerRadius = 4
        dot.widthAnchor.constraint(equalToConstant: 8).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 8).isActive = true
        var head: [NSView] = [dot, symbolLabel(t.icon, String(format: L("Page %d"), n.page + 1))]
        if t.id != NoteType.generalID {
            let tn = label(t.name, .caption1); tn.textColor = .labelColor; head.append(tn)
        }
        var lines: [NSView] = [hstack(head)]
        if !n.text.isEmpty { lines.append(multiline(NoteMarkdown.plain(n.text), .callout, lines: 2)) }
        if !n.quote.isEmpty {
            let q = multiline(n.quote.flattenedQuote, .caption1, lines: 2)
            q.textColor = .labelColor
            lines.append(q)
        }
        var buttons: [NSButton] = []
        if let src = n.source, src.isAgent {
            let b = iconButton("terminal", String(format: L("Written by an agent (%@)"), src.provider), tint: .labelColor) {}
            b.isEnabled = false
            buttons.append(b)
        }
        let id = n.id
        // 编辑：交给本窗口的阅读区，由它弹批注编辑器（`ReaderView.openNoteEditor`）
        buttons.append(iconButton("pencil.circle.fill", L("Edit this note"), tint: .labelColor) { [weak self] in
            self?.onNoteCommand(.editText, id)
        })
        buttons.append(iconButton("xmark.circle.fill", L("Delete this note")) { [weak self] in
            guard let s = self?.session else { return }
            s.inkEdit("Delete", kind: .delete) { s.textNotes.removeAll { $0.id == id } }
        })
        let card = InspectorCard(content: vstack(lines, spacing: 5), buttons: buttons)
        card.onTap = { [weak self] in self?.jump(n.page, max(0, Double(n.anchor.minY) - 0.03)) }
        return card
    }

    private func typeFilterButton() -> NSView {
        let s = session
        let title: String
        switch s.noteTypeFilter {
        case .all: title = L("All Types")
        case .only(let id):
            title = id.flatMap { i in s.noteTypes.first { $0.id == i }?.name } ?? L("General")
        }
        let b = NSPopUpButton(frame: .zero, pullsDown: true)
        b.isBordered = false
        b.font = .preferredFont(forTextStyle: .caption1)
        let menu = NSMenu()
        let head = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        head.image = NSImage(systemSymbolName: "line.3.horizontal.decrease.circle", accessibilityDescription: nil)
        menu.addItem(head)
        let all = ClosureMenuItem(L("All Types")) { [weak s] in s?.noteTypeFilter = .all }
        all.image = NSImage(systemSymbolName: "line.3.horizontal.decrease.circle", accessibilityDescription: nil)
        menu.addItem(all)
        let gen = ClosureMenuItem(L("General")) { [weak s] in s?.noteTypeFilter = .only(nil) }
        gen.image = NSImage(systemSymbolName: NoteType.general.iconName, accessibilityDescription: nil)
        menu.addItem(gen)
        for t in s.noteTypes {
            let i = ClosureMenuItem(t.name) { [weak s] in s?.noteTypeFilter = .only(t.id) }
            i.image = NSImage(systemSymbolName: t.icon, accessibilityDescription: nil)
            menu.addItem(i)
        }
        b.menu = menu
        return b
    }

    private func highlightRows() -> InspectorRows {
        let s = session
        var head: [NSView] = [sectionTitle("\(L("Highlights")) · \(s.highlights.count)")]
        guard !s.highlights.isEmpty else { head.append(hint(L("No highlights yet."))); return InspectorRows(head: head) }
        return InspectorRows(head: head, items: lazyItems(s.highlights) { me, h in me.highlightCard(h) })
    }

    private func highlightCard(_ h: Highlight) -> NSView {
        let swatch = NSView()
        swatch.wantsLayer = true
        swatch.layer?.backgroundColor = h.color.nsColor.cgColor
        swatch.layer?.cornerRadius = 3
        swatch.widthAnchor.constraint(equalToConstant: 12).isActive = true
        swatch.heightAnchor.constraint(equalToConstant: 12).isActive = true
        var lines: [NSView] = [symbolLabel(h.style.iconName, String(format: L("Page %d"), h.page + 1))]
        if !h.quote.isEmpty {
            let q = multiline(h.quote.flattenedQuote, .caption1, lines: 2)
            q.textColor = .labelColor
            lines.append(q)
        }
        let id = h.id
        let card = InspectorCard(content: hstack([swatch, vstack(lines, spacing: 5)], alignment: .top, spacing: 8),
                                 buttons: [iconButton("xmark.circle.fill", L("Delete this highlight")) { [weak self] in
                                     self?.session.deleteHighlight(id)
                                 }])
        card.onTap = { [weak self] in self?.jump(h.page, max(0, Double(h.anchor.minY) - 0.03)) }
        // 右键：换色 / 换画法 / 删除（与页面上的高亮气泡对应）
        card.menuProvider = { [weak self] in
            let m = NSMenu()
            let colors = NSMenu()
            for item in Highlight.palette {
                colors.addItem(ClosureMenuItem(L(item.name)) { self?.recolor(id, item.color) })
            }
            let c = NSMenuItem(title: L("Highlight Color"), action: nil, keyEquivalent: "")
            c.submenu = colors
            m.addItem(c)
            let styles = NSMenu()
            for st in HighlightStyle.allCases {
                let i = ClosureMenuItem(st.title) { self?.restyle(id, st) }
                i.state = h.style == st ? .on : .off
                styles.addItem(i)
            }
            let sm = NSMenuItem(title: L("Mark"), action: nil, keyEquivalent: "")
            sm.submenu = styles
            m.addItem(sm)
            m.addItem(ClosureMenuItem(L("Delete Highlight")) { self?.session.deleteHighlight(id) })
            return m
        }
        return card
    }

    private func recolor(_ id: UUID, _ c: InkColor) { session.recolorHighlight(id, color: c) }

    private func restyle(_ id: UUID, _ st: HighlightStyle) { session.restyleHighlight(id, style: st) }

    private func imageRows() -> InspectorRows {
        let s = session
        var head: [NSView] = [sectionTitle("\(L("Image Notes")) · \(s.imageNotes.count)")]
        guard !s.imageNotes.isEmpty else {
            head.append(hint(L("No image notes yet. ⌥⇧-drag on a page to clip one, or drop an image file onto a page.")))
            return InspectorRows(head: head)
        }
        return InspectorRows(head: head, items: lazyItems(s.imageNotes) { me, n in me.imageCard(n) })
    }

    /// 缩略图在这里才读盘 / 才解码——分页之后没滚到的图片笔记就不读（`ImageThumbCache` 仍然负责缓存，
    /// 解好了 `InspectorImageThumb` 自己换上）。
    private func imageCard(_ n: ImageNote) -> NSView {
        let info = workspace.imageInfo(sha256: n.image)
        let thumb = InspectorImageThumb(url: info?.url, side: 48)
        let title = multiline(n.caption.isEmpty ? n.sourceLabel : NoteMarkdown.plain(n.caption), .callout, lines: 2)
        let sub = label(n.caption.isEmpty ? String(format: L("Page %d"), n.page + 1)
                                          : "\(String(format: L("Page %d"), n.page + 1)) · \(n.sourceLabel)", .caption1)
        sub.textColor = .labelColor
        let req: (NoteCommand) -> Void = { [weak self] cmd in self?.onNoteCommand(cmd, n.id) }
        let id = n.id
        let delete: () -> Void = { [weak self] in
            guard let s = self?.session else { return }
            s.inkEdit("Delete Image Note", kind: .delete) { s.imageNotes.removeAll { $0.id == id } }
        }
        let card = InspectorCard(content: hstack([thumb, vstack([title, sub], spacing: 2)], alignment: .top, spacing: 8),
                                 buttons: [iconButton("pencil.circle.fill", L("Edit this image note"), tint: .labelColor) { req(.editImage) },
                                           iconButton("xmark.circle.fill", L("Delete this image note"), action: delete)])
        // 图片笔记摆到视口中间（贴顶看不全图，用户 2026-10-13）；导入的是点锚，高 0 = 对准落点
        card.onTap = { [weak self] in
            self?.session.jump(page: n.page, frac: Double(n.anchor.minY), kind: .list, centerSpan: Double(n.anchor.height))
        }
        card.menuProvider = {
            let m = NSMenu()
            m.addItem(ClosureMenuItem(L("Edit…")) { req(.editImage) })
            let v = ClosureMenuItem(L("View Full Size")) { req(.viewImage) }
            v.isEnabled = info != nil
            m.autoenablesItems = false
            m.addItem(v)
            m.addItem(.separator())
            m.addItem(ClosureMenuItem(L("Delete Image Note"), action: delete))
            return m
        }
        return card
    }

    private func bookmarkRows() -> InspectorRows {
        let s = session
        var head: [NSView] = [sectionTitle("\(L("Bookmarks")) · \(s.bookmarks.count)")]
        let add = NSButton(title: L("Add Bookmark"), image: NSImage(systemSymbolName: "bookmark", accessibilityDescription: nil) ?? NSImage(),
                           target: self, action: #selector(addBookmark))
        add.isBordered = false
        add.contentTintColor = .labelColor
        add.imagePosition = .imageLeading
        head.append(add)
        guard !s.bookmarks.isEmpty else { head.append(hint(L("No bookmarks yet."))); return InspectorRows(head: head) }
        return InspectorRows(head: head, items: lazyItems(s.bookmarks) { me, b in me.bookmarkCard(b) })
    }

    private func bookmarkCard(_ b: Bookmark) -> NSView {
        let sub = label(String(format: L("Page %d"), b.page + 1), .caption1)
        sub.textColor = .labelColor
        let card = InspectorCard(content: vstack([symbolLabel("bookmark.fill", b.title), sub], spacing: 2),
                                 buttons: [iconButton("pencil.circle.fill", L("Rename this bookmark"), tint: .labelColor) { [weak self] in
                                               self?.session.beginBookmarkRename(b)
                                           },
                                           iconButton("xmark.circle.fill", L("Delete this bookmark")) { [weak self] in
                                               self?.session.deleteBookmark(id: b.id)
                                           }])
        card.onTap = { [weak self] in self?.session.jump(page: b.page, frac: b.frac, kind: .toc, label: b.title) }
        return card
    }
}
