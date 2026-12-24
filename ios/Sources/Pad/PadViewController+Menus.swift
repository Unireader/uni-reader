import UIKit
import UniCore

/// 输入板的工具条与两个菜单（看哪一篇 / 眼下这一样能做什么）。
extension PadViewController {
    // MARK: 工具条

    func tools() -> [UIBarButtonItem] {
        func item(_ title: String, _ image: UIImage?, on: Bool = false, _ f: @escaping (PadViewController) -> Void) -> UIBarButtonItem {
            let b = UIBarButtonItem(title: title, image: image, primaryAction: UIAction(title: title, image: image) { [weak self] _ in if let self { f(self) } })
            b.isSelected = on
            return b
        }
        var out = [item(L("Scroll"), UIImage(systemName: "arrow.up.and.down.and.arrow.left.and.right"), on: tool == .read) { $0.use(tool: .read) }]
        let finger = UIAction(title: L("Draw with Finger"), image: UIImage(systemName: "hand.draw"), state: InkPrefs.fingerDraws ? .on : .off) { [weak self] _ in self?.toggleFinger() }
        let narrow = traitCollection.horizontalSizeClass == .compact
        if !narrow {
            out += pens.enumerated().map { i, p in item(p.type.label, InkToolbar.image(p), on: tool == .write && i == penIndex) { $0.pick(pen: i) } }
        } else if pens.indices.contains(penIndex) {   // 窄屏放不下几支笔：收进一个菜单
            let picks = pens.enumerated().map { i, p in
                UIAction(title: p.type.label, image: InkToolbar.image(p), state: i == penIndex ? .on : .off) { [weak self] _ in self?.pick(pen: i) }
            }
            let b = UIBarButtonItem(title: L("Pen"), image: InkToolbar.image(pens[penIndex]),
                                    menu: UIMenu(children: [UIMenu(options: .displayInline, children: picks), finger]))
            b.isSelected = tool == .write
            out.append(b)
        }
        out.append(item(L("Eraser"), UIImage(systemName: "eraser"), on: tool == .erase) { $0.use(tool: .erase) })
        out.append(item(L("Lasso Select"), UIImage(systemName: "lasso"), on: tool == .lasso) { $0.use(tool: .lasso) })
        out.append(.flexibleSpace())
        if !narrow {
            let b = UIBarButtonItem(primaryAction: finger)
            b.isSelected = InkPrefs.fingerDraws
            out += [b, .flexibleSpace()]
        }
        out.append(item(L("Undo"), UIImage(systemName: "arrow.uturn.backward")) { $0.undo(redo: false) })
        out.append(item(L("Redo"), UIImage(systemName: "arrow.uturn.forward")) { $0.undo(redo: true) })
        return out
    }

    private func action(_ title: String, _ symbol: String?, state: UIMenuElement.State = .off, _ f: @escaping (PadViewController) -> Void) -> UIAction {
        UIAction(title: title, image: symbol.flatMap { UIImage(systemName: $0) }, state: state) { [weak self] _ in if let self { f(self) } }
    }

    // MARK: 看哪一篇

    /// Mac 上开着的标签（切过去）、跟着 Mac 走、书库里没打开的与画板（请 Mac 打开）。
    func docMenu() -> [UIMenuElement] {
        guard link.state == .connected else { return [] }
        let many = Set(docs.map(\.ws)).count > 1
        let open = docs.map { d in
            UIAction(title: d.title, subtitle: many ? d.ws : nil, state: d.id == selectedDoc ? .on : .off) { [weak self] _ in self?.link.send(["type": "selectDoc", "id": d.id]) }
        }
        let follow = action(L("Follow the Mac"), "macbook", state: following ? .on : .off) { $0.link.send(["type": "selectDoc", "id": ""]) }
        let rest = library.list.filter { !$0.open }.map { d in action(d.title, nil) { $0.link.send(["type": "openDoc", "id": d.id]) } }
        let boardItems = boards.map { b in action(b.title, nil, state: kind == 2 && b.id == currentBoard ? .on : .off) { $0.link.send(["type": "boardOpen", "id": b.id]) } }
        var out: [UIMenuElement] = [follow, UIMenu(options: .displayInline, children: open)]
        if !rest.isEmpty { out.append(UIMenu(title: L("Open from Library"), subtitle: library.ws, image: UIImage(systemName: "books.vertical"), children: rest)) }
        out.append(UIMenu(title: L("Boards"), image: UIImage(systemName: "rectangle.on.rectangle.angled"),
                          children: [action(L("New Board"), "plus") { $0.link.send(["type": "boardAdd"]) }, UIMenu(options: .displayInline, children: boardItems)]))
        let groups = exerciseMenu()
        if !groups.isEmpty { out.append(UIMenu(title: L("Exercises"), image: UIImage(systemName: "checklist"), children: groups)) }
        return out
    }

    /// 习题分组（Mac 侧栏那棵树，摊平了带层级）：有下级的展开成子菜单，第一项是它自己。
    private func exerciseMenu() -> [UIMenuElement] {
        let rows = exerciseGroups
        func build(_ i: inout Int, _ depth: Int) -> [UIMenuElement] {
            var out: [UIMenuElement] = []
            while i < rows.count, PadWire.int(rows[i], "depth") >= depth {
                let d = rows[i], key = PadWire.str(d, "key"), title = PadWire.str(d, "title"), done = d["done"].map { _ in PadWire.int(d, "done") } ?? 0xFFFF
                let count = done == 0xFFFF ? "\(PadWire.int(d, "count"))" : "\(done) / \(PadWire.int(d, "count"))"
                i += 1
                let mine = UIAction(title: title, subtitle: count, state: exercise.scope == key ? .on : .off) { [weak self] _ in self?.open(exercises: key) }
                let kids = build(&i, PadWire.int(d, "depth") + 1)
                out.append(kids.isEmpty ? mine : UIMenu(title: title, subtitle: count, children: [mine, UIMenu(options: .displayInline, children: kids)]))
            }
            return out
        }
        var i = 0
        return build(&i, 0)
    }

    // MARK: 做题

    func exerciseTools() -> [UIBarButtonItem] {
        func item(_ title: String, _ symbol: String, _ on: Bool, _ f: @escaping (PadViewController) -> Void) -> UIBarButtonItem {
            let b = UIBarButtonItem(primaryAction: action(title, symbol, f))
            b.isEnabled = on
            return b
        }
        return [item(L("Previous"), "chevron.left", exercise.index > 0) { $0.exercise.go($0.exercise.index - 1) }, .flexibleSpace(),
                item(L("List"), "list.bullet", true) { $0.showExerciseList() },
                item(L("Scratch Paper"), "pencil.and.scribble", true) { $0.exerciseScratch = true }, .flexibleSpace(),
                item(L("Next"), "chevron.right", exercise.index < exercise.items.count - 1) { $0.exercise.go($0.exercise.index + 1) }]
    }

    private func showExerciseList() {
        let items = exercise.items
        present(panel: ExerciseListViewController(items: items.map(\.exercise), index: exercise.index,
                                                  answer: { e in items.first { $0.exercise.id == e.id }?.answer }) { [weak self] i in self?.exercise.go(i) })
    }

    private func questionMenu() -> [UIMenuElement] {
        guard let it = exercise.current else { return [] }
        var one: [UIMenuElement] = [action(it.exercise.starred ? L("Unstar") : L("Star"), it.exercise.starred ? "star.fill" : "star") { $0.exercise.toggleStar() }]
        if it.hasOriginal {
            one.append(action(L("Original"), "photo", state: exercise.showsOriginal ? .on : .off) { $0.exercise.toggleOriginal() })
            one.append(action(L("Open Page"), "book") { $0.exercise.openSource(); $0.exercise.close() })
        }
        if it.exercise.wrong { one.append(action(L("Remove from Mistakes"), "minus.circle") { $0.exercise.removeMistake() }) }
        func filter(_ title: String, _ symbol: String, _ f: ExerciseFilter) -> UIAction {
            action(title, symbol, state: exercise.filter == f ? .on : .off) { $0.exercise.setFilter($0.exercise.filter == f ? .all : f) }
        }
        let all = (exercise.offersUnanswered ? [filter(L("Not Done Only"), "circle.dashed", .unanswered)] : [])
            + [filter(L("Redo Last Wrong"), "xmark.circle", .lastWrong), action(L("Redo All Questions"), "arrow.counterclockwise") { $0.exercise.redoAll() }]
        return [UIMenu(options: .displayInline, children: one), UIMenu(options: .displayInline, children: all)]
    }

    // MARK: 眼下这一样

    func moreMenu() -> [UIMenuElement] {
        guard link.state == .connected else { return [] }
        switch shown {
        case .page: return pageMenu()
        case .scratch: return canvasMenu()
        case .board, .exerciseScratch: return canvasMenu()
        case .exercise: return questionMenu()
        case .note, .nothing: return []
        }
    }

    private func pageMenu() -> [UIMenuElement] {
        let papers = pads.enumerated().map { i, p in
            UIAction(title: p.displayName(index: i), subtitle: String(format: L("Page %d"), p.anchorPage + 1)) { [weak self] _ in self?.open(pad: i) }
        }
        return [
            action(L("Contents"), "list.bullet") { me in me.session.map { me.present(panel: ContentsViewController(session: $0)) } },
            action(L("Add Bookmark"), "bookmark") { $0.askBookmark() },
            UIMenu(title: L("Scratchpads"), image: UIImage(systemName: "square.and.pencil"),
                   children: [action(L("New Scratchpad"), "plus") { $0.newPad() }, UIMenu(options: .displayInline, children: papers)]),
        ]
    }

    private var here: (page: Int, frac: Double) { session?.scrollAnchor.map { ($0.page, $0.frac) } ?? (session?.currentPageIndex ?? 0, 0) }

    private func newPad() { link.send(["type": "scratchAdd", "page": here.page, "nx": 0.5, "ny": min(1, here.frac + 0.2)]) }

    private func askBookmark() {
        let at = here
        Alerts.ask(L("Add Bookmark"), placeholder: String(format: L("Page %d"), at.page + 1), ok: L("Add"), in: self) { [weak self] name in
            let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
            _ = self?.session?.addBookmark(page: at.page, frac: at.frac, title: t.isEmpty ? String(format: L("Page %d"), at.page + 1) : t)
        }
    }

    private func canvasMenu() -> [UIMenuElement] {
        guard pads.indices.contains(openIndex), let v = canvas else { return [] }
        let p = pads[openIndex], i = openIndex
        let paper = ScratchPadViewController.paperMenus(p) { [weak self] in self?.changePad($0) }
        let rename = action(L("Rename"), "pencil") { me in
            Alerts.ask(L("Rename"), text: p.title, placeholder: me.title ?? "", ok: L("Save"), in: me) { t in me.changePad { $0.title = t } }
        }
        if v.paged {
            let at = v.currentPage, now = canvasSession?.boardPages[at].template
            let templates = UIMenu(title: L("Page Background"), image: UIImage(systemName: "square.grid.3x3"), children: BoardTemplate.allCases.map { t in
                action(t.label, nil, state: t == now ? .on : .off) { $0.link.send(["type": "boardPageTemplate", "index": at, "template": Int(t.code)]) }
            })
            return [templates, paper[0], rename]
        }
        var out: [UIMenuElement] = [action(L("Recenter"), "scope") { $0.canvas?.recenter() },
                                    action(L("Fit Content"), "arrow.up.left.and.arrow.down.right") { $0.canvas?.fitContent() }]
        if shown == .scratch {
            out.append(action(String(format: L("Show Page %d"), p.anchorPage + 1), "doc.text", state: p.showPage ? .on : .off) { $0.changePad { $0.showPage.toggle() } })
        }
        out += shown == .exerciseScratch ? paper : paper + [rename]
        if shown == .scratch {
            let delete = action(L("Delete"), "trash") { me in
                let n = me.canvasSession?.scratchStrokes.count ?? 0
                Alerts.confirm(String(format: L("Delete “%@”?"), me.title ?? ""), message: n > 0 ? String(format: L("%d strokes on it will be deleted too."), n) : nil,
                               ok: L("Delete"), in: me) { [weak me] in me?.link.send(["type": "scratchDelete", "index": i]) }
            }
            delete.attributes = .destructive
            out.append(delete)
        }
        return out
    }
}
