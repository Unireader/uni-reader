import AppKit
import UniCore

/// 快速打开的结果：过滤、排版、正文（搜索索引）命中（清理方案 T18 / WC C4 从 QuickOpenController 拆出）。
extension QuickOpenController {
    // MARK: 过滤 / 排版

    /// 重取工作区里的全部条目。文件和习题组当场取（规整结果按条目记住）；目录项和单道题主线程只取原料，
    /// 条目在后台建、按工作区缓存：有缓存先用缓存，后台对一遍原料，变了才重建、换上（2026-12-04，`QUICK-OPEN-PLAN.md §9`）。
    /// PDF 自带目录在后台解析，到位后再进来一次（保住当前选中的那条）。
    func reload(keepSelection: Bool) {
        guard let c = reader else { return }
        let ws = c.workspace
        loadGeneration += 1
        let gen = loadGeneration
        light = QuickOpenItem.all(in: ws)
        if fieldsMemo.count > 20_000 { fieldsMemo = [:] }
        lightFields = light.map { item in
            let key = FieldsKey(item)
            if let f = fieldsMemo[key] { return f }
            let f = item.fields
            fieldsMemo[key] = f
            return f
        }
        let toc = QuickOpenTOCCache.shared.entries(in: ws) { [weak self, weak c] in
            guard let self, let c, self.panel.isVisible, self.reader === c else { return }
            self.reload(keepSelection: true)
        }
        let input = QuickOpenItem.heavyInput(in: ws, toc: toc)
        let wsKey = ws.store?.workspaceId ?? ws.folder?.path ?? ""
        let cached = heavyCache[wsKey]
        if let cached { heavy = cached.items; heavyFields = cached.fields }
        combine()
        refilter(keepSelection: keepSelection)
        Task.detached(priority: .userInitiated) { [weak self, weak c] in
            if let cached, cached.input == input { return }
            let items = QuickOpenItem.heavyItems(input)
            let fields = items.map(\.fields)
            await MainActor.run {
                guard let self else { return }
                self.heavyCache[wsKey] = HeavyCache(input: input, items: items, fields: fields)
                guard let c, self.loadGeneration == gen, self.panel.isVisible, self.reader === c else { return }
                self.heavy = items
                self.heavyFields = fields
                self.combine()
                self.refilter(keepSelection: true)
            }
        }
    }

    private func combine() {
        all = light + heavy
        allFields = lightFields + heavyFields
    }

    func refilter(keepSelection: Bool = false) {
        let q = QuickOpenMatch.parse(field.stringValue)
        updateContent(q)
        rebuildRows(q, keepSelection: keepSelection)
    }

    /// 这一组列几条：全部里每组先列几条（最佳匹配 1 条），点了「显示更多」或选了范围 = 全列。
    private func cap(_ s: Section, browsing: Bool) -> Int {
        if mode != nil || expanded.contains(s) { return 500 }
        switch s {
        case .top: return 1
        case .recent: return browsing ? 20 : 5
        case .exercises: return browsing ? 8 : 5
        default: return 5
        }
    }

    func rebuildRows(_ q: QuickOpenMatch.Query, keepSelection: Bool) {
        let prev = keepSelection ? selectedItem : nil
        var groups: [(section: Section, items: [QuickOpenItem], total: Int)] = []
        if q.isEmpty {
            groups = browse(q)
        } else {
            for g in QuickOpenMatch.groups(allFields, query: q, mode: mode, topHit: mode == nil,
                                           limit: { self.cap($0, browsing: false) }) {
                groups.append((g.section, g.items.map { all[$0] }, g.total))
            }
            if QuickOpenMatch.contentKinds(q, mode: mode) != nil, !contentItems.isEmpty {
                groups.append((.content, Array(contentItems.prefix(cap(.content, browsing: false))), contentItems.count))
            }
        }
        rows = groups.flatMap { g in [Row.header(g.section, total: g.total, shown: g.items.count)] + g.items.map(Row.item) }
        table.reloadData()
        // 先定结果区的高再滚：弹出时结果区高 0（条目下一拍才取），在 0 高里「滚到可见」会把整列推下去，组头吸顶盖住第一行
        resize()
        let row = prev.flatMap { p in rows.firstIndex(of: .item(p)) } ?? rows.firstIndex { $0.item != nil }
        if let row {
            table.selectRowIndexes([row], byExtendingSelection: false)
            reveal(row)
        } else {
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    /// 把这一行滚进可见区。组头吸顶（分组行），顶上总压着一个组头高：往上滚时给它让出位置，
    /// 组里第一行就连组头一起露出来；`scrollRowToVisible` 不知道吸顶的组头，会把行停在组头底下。
    func reveal(_ row: Int) {
        let r = table.rect(ofRow: row)
        let clip = scroll.contentView
        var origin = clip.bounds.origin
        if !rows[..<row].contains(where: { $0.item != nil }) {
            origin.y = 0   // 第一组的第一行：滚到最顶（连表格样式自带的上边距）
        } else if r.minY - Self.headerHeight < origin.y {
            origin.y = max(0, r.minY - Self.headerHeight)
        } else if r.maxY > origin.y + clip.bounds.height {
            origin.y = r.maxY - clip.bounds.height
        } else {
            return
        }
        clip.scroll(to: origin)
        scroll.reflectScrolledClipView(clip)
    }

    /// 没输入（或只写了 `kind:`）：最近打开的文件、习题各组；选了目录范围 = 当前这本书的目录。
    private func browse(_ q: QuickOpenMatch.Query) -> [(section: Section, items: [QuickOpenItem], total: Int)] {
        let kinds = QuickOpenMatch.itemKinds(q, mode: mode)
        let narrowed = kinds != nil
        var out: [(section: Section, items: [QuickOpenItem], total: Int)] = []
        let fileKinds: Set<QuickOpenMatch.Kind> = [.pdf, .markdown, .board]
        let files = all.filter { fileKinds.contains($0.kind) && (kinds?.contains($0.kind) ?? true) }
        if !files.isEmpty {
            out.append((.recent, Array(files.prefix(narrowed ? 500 : cap(.recent, browsing: true))), files.count))
        }
        if kinds?.contains(.exerciseGroup) ?? true {
            let groups = all.filter { $0.kind == .exerciseGroup }
            if !groups.isEmpty {
                out.append((.exercises, Array(groups.prefix(narrowed ? 500 : cap(.exercises, browsing: true))), groups.count))
            }
        }
        if kinds?.contains(.toc) == true, let id = reader?.tabs.tab.docID {
            let toc = all.filter { if case .toc(let d, _, _, _) = $0.target { return d == id }; return false }
            if !toc.isEmpty { out.append((.toc, toc, toc.count)) }
        }
        return out
    }

    /// 结果区为空时那一行字；nil = 不显示结果区。
    private var emptyMessage: String? {
        guard rows.isEmpty else { return nil }
        let q = QuickOpenMatch.parse(field.stringValue)
        if q.isEmpty {
            switch mode {
            case .content?: return L("Type words to find in PDFs, notes and annotations")
            case .toc?: return L("Open a PDF to browse its contents here, or type to search all contents")
            default: return field.stringValue.isEmpty ? nil : L("No Results")
            }
        }
        return contentPending ? L("Searching…") : L("No Results")
    }

    /// 结果区的高：各行高度相加（最多约 8 行，再多就滚）；空着有提示 = 一行；没输入也没东西 = 不显示。
    var listHeight: CGFloat {
        if !rows.isEmpty {
            let h = rows.reduce(CGFloat(0)) { $0 + ($1.item == nil ? Self.headerHeight : Self.rowHeight) }
            return min(h + 12, Self.maxListHeight)
        }
        return emptyMessage == nil ? 0 : Self.rowHeight
    }

    /// 高度随结果变，顶边不动。
    func resize() {
        let list = listHeight
        let h = Self.searchHeight + (list > 0 ? 1 + list : 0)
        var f = panel.frame
        f.origin.y = f.maxY - h
        f.size.height = h
        panel.setFrame(f, display: true)
        layoutContent(width: f.width)
        refreshShadow()
    }

    /// 阴影按窗口内容的形状算、且不会自己跟着变：改了高度 / 刚弹出都要重算。当场算一次，
    /// 下一拍玻璃画好了再算一次（当场那次用的可能还是旧画面）。
    func refreshShadow() {
        panel.invalidateShadow()
        DispatchQueue.main.async { [weak self] in self?.panel.invalidateShadow() }
    }

    /// 摆各部件（`content` 是翻转坐标，从上往下）。离屏测试直接调它。
    func layoutContent(width: CGFloat) {
        let list = listHeight
        let h = Self.searchHeight + (list > 0 ? 1 + list : 0)
        content.frame = NSRect(x: 0, y: 0, width: width, height: h)
        icon.frame = NSRect(x: 18, y: (Self.searchHeight - 24) / 2, width: 24, height: 24)
        let s = Self.modeButtonSize, gap = Self.modeButtonGap
        let buttonsWidth = CGFloat(modeButtons.count) * s + CGFloat(max(0, modeButtons.count - 1)) * gap
        var x = width - 14 - buttonsWidth
        for b in modeButtons {
            b.frame = NSRect(x: x, y: (Self.searchHeight - s) / 2, width: s, height: s)
            x += s + gap
        }
        let fh = ceil(field.intrinsicContentSize.height)
        field.frame = NSRect(x: 52, y: (Self.searchHeight - fh) / 2, width: max(60, width - 52 - 14 - buttonsWidth - 10), height: fh)
        separator.isHidden = list == 0
        separator.frame = NSRect(x: 0, y: Self.searchHeight, width: width, height: 1)
        let listRect = NSRect(x: 0, y: Self.searchHeight + 1, width: width, height: list)
        scroll.isHidden = rows.isEmpty
        scroll.frame = listRect
        let message = emptyMessage
        emptyLabel.isHidden = message == nil
        emptyLabel.stringValue = message ?? ""
        let lh = ceil(emptyLabel.intrinsicContentSize.height)
        emptyLabel.frame = NSRect(x: 16, y: listRect.minY + (list - lh) / 2, width: width - 32, height: lh)
    }

    // MARK: 正文（搜索索引）

    func resetContent() {
        contentTask?.cancel()
        contentTask = nil
        contentItems = []
        contentKey = nil
        contentPending = false
        indexBuilding = false
    }

    /// 按这次的输入决定要不要查正文；要查就停手 0.15 秒再查，结果回来重排（保住选中的那条）。
    /// 上一轮的结果留到新结果回来再换（打字时不一闪一闪）。
    private func updateContent(_ q: QuickOpenMatch.Query) {
        guard let kinds = QuickOpenMatch.contentKinds(q, mode: mode), let c = reader,
              q.pieces.reduce(0, { $0 + $1.whole.count }) >= (mode == .content ? 1 : 2) else {
            resetContent()
            return
        }
        let limit = mode == .content ? 100 : 30
        let key = q.text + "|" + kinds.sorted().joined(separator: ",") + "|\(limit)"
        guard key != contentKey else { return }
        contentKey = key
        contentTask?.cancel()
        let ws = c.workspace
        guard let index = SearchService.index(for: ws, refreshInBackground: !indexKicked) else {
            contentPending = false
            return
        }
        indexKicked = true   // 这个面板第一次搜时在后台对过一遍账了
        contentPending = true
        let text = q.text
        // 打开后填进查找框的词：输入里最长的那一段（查找框按整串找，多段拼起来找不到）
        let term = text.split(whereSeparator: { $0.isWhitespace }).map(String.init).max { $0.count < $1.count } ?? text
        contentTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            let r = await index.keyword(text, filter: .init(kinds: kinds), limit: limit)
            let building = await index.progress.building
            guard let self, !Task.isCancelled, self.contentKey == key else { return }
            // 「每个词都要出现」没有结果时索引会退回「任一词」——⌘P 不要这种（同 Spotlight：每个词都要中）
            self.contentItems = r.relaxed ? [] : r.hits.compactMap { QuickOpenItem.content($0, in: ws, terms: r.terms, term: term) }
            self.contentPending = false
            self.indexBuilding = building
            self.rebuildRows(QuickOpenMatch.parse(self.field.stringValue), keepSelection: true)
        }
    }
}
