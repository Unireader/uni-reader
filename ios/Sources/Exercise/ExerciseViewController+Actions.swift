import MarkdownEngineNative
import UIKit
import UniCore

/// 练习页的操作：选 / 交 / 判 / 重做、写作答与笔记、高亮、原题图、菜单。写库没做成都说原因（`Alerts.report`）。
extension ExerciseViewController {
    private static let autoNextKey = "exerciseAutoNext"   // 键同 Mac
    static var autoNext: Bool {
        get { UserDefaults.standard.bool(forKey: autoNextKey) }
        set { UserDefaults.standard.set(newValue, forKey: autoNextKey) }
    }

    private func report(_ body: () throws -> Void) {
        do { try body() } catch { Alerts.report(error, in: self) }
    }

    func go(_ i: Int) {
        guard deck.items.indices.contains(i), i != deck.index else { return }
        pendingAutoNext = nil
        view.endEditing(true)
        deck.go(to: i)
    }

    /// 点了文章里的空号：跳到填那一空的题。
    func goBlank(_ key: String) {
        guard let pk = deck.current?.passageKey, let i = deck.items.firstIndex(where: { $0.passageKey == pk && $0.payload.blank == key }) else { return }
        go(i)
    }

    // MARK: 作答

    /// 单选点了就交；多选先勾着。
    func toggle(_ key: String) {
        guard let e = deck.current, deck.answer(for: e) == nil else { return }
        if e.kind == .single {
            picked = [key]
            submit()
        } else {
            if picked.remove(key) == nil { picked.insert(key) }
            refreshState()
        }
    }

    /// 眼下写着的：选择题是勾着的，填空是输入框里的，主观题是草稿（在编辑面板里写）。
    func currentResponse(_ e: Exercise) -> ExerciseResponse {
        switch e.kind {
        case .single, .multiple: ExerciseResponse(keys: picked)
        case .fill: ExerciseResponse(blanks: blanks.map { ($0.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) })
        case .subjective: ExerciseResponse(text: deck.drafts[e.id]?.text ?? "")
        }
    }

    func submit() {
        guard let e = deck.current, deck.answer(for: e) == nil else { return }
        _ = submit(currentResponse(e), for: e)
    }

    /// 返回 false = 没记进库（已提示），这一题仍算没答，写的都还在。
    @discardableResult
    private func submit(_ r: ExerciseResponse, for e: Exercise) -> Bool {
        guard !r.isEmpty(e.kind) else { return false }
        do { try deck.submit(r, elapsedMs: Int(Date().timeIntervalSince(shownAt) * 1000), id: e.id) } catch {
            Alerts.report(error, in: self)
            return false
        }
        picked = []
        view.endEditing(true)
        refreshState()
        if let right = deck.answer(for: e)?.correct { UINotificationFeedbackGenerator().notificationOccurred(right ? .success : .error) }
        scheduleAutoNext(e)
        return true
    }

    /// 输入框里的字变了：存草稿（翻走、退出都还在），「提交」能不能点跟着变。
    func blanksEdited() {
        guard let e = deck.current, deck.answer(for: e) == nil else { return }
        let r = currentResponse(e)
        deck.drafts[e.id] = r.isEmpty(e.kind) ? nil : r
        submitButton.isEnabled = !r.isEmpty(e.kind)
    }

    /// 键盘上的「下一项 / 完成」：到下一空；最后一空只收键盘，不替用户交。
    func blankReturned(_ i: Int) {
        if blanks.indices.contains(i + 1) { blanks[i + 1].becomeFirstResponder() }
    }

    func writeAnswer() {
        guard let e = deck.current, deck.answer(for: e) == nil else { return }
        let sheet = MarkdownSheet(title: L("Your Answer"), text: deck.drafts[e.id]?.text ?? "", hint: L("Write your answer here. Use $…$ for formulas."),
                                  done: L("Submit"), needsText: true, workspace: workspace) { [weak self] text in
            guard let self, self.deck.answer(for: e) == nil else { return }
            let r = ExerciseResponse(text: text)
            self.deck.drafts[e.id] = r.isEmpty(e.kind) ? nil : r
            self.refreshState()
        } onDone: { [weak self] text in self?.submit(ExerciseResponse(text: text), for: e) ?? false }
        open(sheet, for: e)
    }

    private func open(_ sheet: MarkdownSheet, for e: Exercise) {
        guard presentedViewController == nil else { return }
        sheetFor = (e.id, sheet)
        sheet.present(from: self)
    }

    /// 自己判 / 改判（填空、主观题）：后判的为准，判错进错题本。
    func judge(_ right: Bool) {
        guard let e = deck.current else { return }
        report { try deck.judge(e, correct: right) }
        refreshState()
        if right { scheduleAutoNext(e) }
    }

    func flipVerdict() {
        guard let e = deck.current, let now = deck.answer(for: e)?.correct else { return }
        report { try deck.judge(e, correct: !now) }
        refreshState()
    }

    func retry() {
        pendingAutoNext = nil
        picked = []
        shownAt = Date()
        deck.retry()
        blanks.forEach { $0.text = "" }
        refreshState()
        scroll.setContentOffset(CGPoint(x: 0, y: -scroll.adjustedContentInset.top), animated: true)
    }

    /// 刚交的判为对 → 过一会儿翻到下一题。到时候再核一遍：开关还开着、还停在这一道、显示的仍是这一轮答对的那次。
    private func scheduleAutoNext(_ e: Exercise) {
        func right() -> Bool { deck.answer(for: e).map { $0.earlier == nil && $0.correct == true } ?? false }
        guard Self.autoNext, right() else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingAutoNext = nil
            guard Self.autoNext, self.view.window != nil, self.presentedViewController == nil, self.deck.current?.id == e.id, right() else { return }
            self.go(self.deck.index + 1)
        }
        pendingAutoNext = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    // MARK: 结果

    func refreshResult(_ e: Exercise, answer: ExerciseDeck.Answer?) {
        let free = !e.kind.isChoice
        resultIcon.superview?.isHidden = answer == nil
        switch answer?.correct {
        case true?: resultIcon.image = UIImage(systemName: "checkmark.circle.fill"); resultIcon.tintColor = .systemGreen
        case false?: resultIcon.image = UIImage(systemName: "xmark.circle.fill"); resultIcon.tintColor = .systemRed
        case nil: resultIcon.image = UIImage(systemName: "questionmark.circle"); resultIcon.tintColor = .label
        }
        resultLabel.text = answer?.resultText(for: e)
        let canJudge = free && answer?.attemptId != nil
        rightButton.superview?.isHidden = !(canJudge && answer?.correct == nil)
        flipButton.isHidden = !(canJudge && answer?.correct != nil)
        flipButton.configuration?.title = answer?.correct == true ? L("Mark as Wrong") : L("Mark as Right")
        feedback.set(answer?.attemptId.map(deck.feedback(attemptId:)) ?? "")
        let lines = answer.map { remarkLines(e, $0) } ?? []
        remarks.text = lines.joined(separator: "\n")
        remarks.isHidden = lines.isEmpty
    }

    /// 结果下面几行小字：做过几次、答案是 Agent 算的、书上写过的作答。
    private func remarkLines(_ e: Exercise, _ a: ExerciseDeck.Answer) -> [String] {
        var out: [String] = []
        let stat = deck.stats[e.id]
        if case .practiced(let at)? = a.earlier {
            let counts = String(format: L("%d tries, %d right"), stat?.attempts ?? 0, stat?.correct ?? 0)
            out.append(at.map { $0.formatted(date: .abbreviated, time: .shortened) + " · " + counts } ?? counts)
        }
        if e.answerFromAgent { out.append(L("The answer was worked out by the Agent and has not been checked against the book.")) }
        if a.earlier != .book, let m = stat?.markedAnswer {   // 显示的就是书上那条时，结果那行已经说了
            let verdict = stat?.markedCorrect.map { $0 ? L("right") : L("wrong") } ?? L("not judged")
            out.append(e.kind.isChoice ? String(format: L("In the book you chose %@ (%@)."), m, verdict)
                       : String(format: L("In the book you wrote: %@ (%@)."), ExerciseResponse.decode(e.kind, answer: m).summary(e.kind), verdict))
        }
        return out
    }

    // MARK: 笔记、收藏、错题本

    func writeNote() {
        guard let e = deck.current else { return }
        func save(_ text: String) -> Bool {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard t != workspace.exercise(id: e.id)?.note else { return true }
            do { try deck.setNote(id: e.id, t); return true } catch { Alerts.report(error, in: self); return false }
        }
        let sheet = MarkdownSheet(title: L("My Note"), text: e.note, hint: L("Write a note for this question. Use $…$ for formulas."),
                                  done: L("Done"), needsText: false, workspace: workspace) { text in
            // 自动存不存空的（同 Mac）：清空要点「完成」才算数
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { _ = save(text) }
        } onDone: { save($0) }
        open(sheet, for: e)
    }

    func toggleStar() { if let e = deck.current { deck.setStarred(e, !e.starred) } }
    func removeMistake() { if let e = deck.current, e.wrong { deck.setWrong(e, false) } }

    // MARK: 高亮（判完才能划、才显示，`EXERCISE-PLAN.md §32`）

    func refreshMarks(_ e: Exercise, judged: Bool) {
        func apply(_ v: MarkdownStaticView, _ field: String, blank: String? = nil) {
            var out: [(NSRange, UIColor)] = []
            for m in e.marks where judged && m.field == field {
                if let r = ExerciseMark.locate(m.text, nth: m.nth, in: v.markdown) { out.append((r, .systemYellow.withAlphaComponent(0.4))) }
            }
            if let blank, let r = ExerciseMark.locate(ExercisePassage.blankLabel(blank), nth: 0, in: v.markdown) {
                out.append((r, view.tintColor.withAlphaComponent(0.28)))
            }
            v.setHighlights(out)
        }
        apply(stemView, ExerciseMark.stem)
        apply(passageView, ExerciseMark.passage, blank: e.payload.blank)
        for o in options { apply(o.body, ExerciseMark.option(o.key)) }
    }

    /// 选中文字的菜单里加「高亮 / 去掉高亮」。
    func addMarkMenu(to v: MarkdownStaticView, field: String) {
        v.menuCustomizer = { [weak self, weak v] menu, _ in
            guard let self, let v, let e = self.deck.current, self.deck.answer(for: e) != nil else { return menu }
            let extra = self.markActions(e, field: field, range: v.engine.selectedRange, in: v)
            return extra.isEmpty ? menu : menu.replacingChildren([UIMenu(options: .displayInline, children: extra)] + menu.children)
        }
    }

    func markActions(_ e: Exercise, field: String, range: NSRange, in v: MarkdownStaticView) -> [UIAction] {
        guard range.length > 0 else { return [] }
        let mine = e.marks.filter { $0.field == field }
        let hits = mine.filter { m in ExerciseMark.locate(m.text, nth: m.nth, in: v.markdown).map { NSIntersectionRange($0, range).length > 0 } ?? false }
        func set(_ marks: [ExerciseMark]) {
            report { try deck.setMarks(id: e.id, marks) }
            v.clearSelection()
        }
        var out: [UIAction] = []
        if let m = ExerciseMark.make(field: field, range: range, in: v.markdown), !mine.contains(m) {
            out.append(UIAction(title: L("Highlight"), image: UIImage(systemName: "highlighter")) { _ in set(e.marks + [m]) })
        }
        if !hits.isEmpty {
            out.append(UIAction(title: L("Remove Highlight"), image: UIImage(systemName: "eraser")) { _ in set(e.marks.filter { !hits.contains($0) }) })
        }
        return out
    }

    // MARK: 原题图

    func loadOriginal(_ e: Exercise, show: Bool) {
        guard show, let src = ExerciseOriginal.source(for: e, workspace: workspace) else {
            originalFor = ""
            if originalView.image != nil || !originalView.isHidden { setOriginal(nil) }
            return
        }
        let want = "\(e.id)|\(src.path)#\(src.cacheKey)"
        guard originalFor != want else { return }
        originalFor = want
        setOriginal(nil)
        let px = Int(min(1600, max(600, view.bounds.width * traitCollection.displayScale)))
        ExerciseOriginal.image(src, pixelWidth: px) { [weak self] img in
            guard let self, self.originalFor == want else { return }
            self.setOriginal(img)
        }
    }

    private func toggleOriginal(_ e: Exercise) {
        let on = !(originalShown[e.id] ?? e.payload.figure)
        if on, let d = e.documentId, !workspace.hasLocalFileCached(d) { Alerts.tell(L("The PDF it comes from is not on this device."), in: self); return }
        originalShown[e.id] = on
        refreshState()
    }

    // MARK: 别的界面

    func openScratch() {
        guard let e = deck.current, let vc = ExerciseScratchViewController(exercise: e, workspace: workspace) else { return }
        pendingAutoNext = nil
        navigationController?.pushViewController(vc, animated: true)
    }

    func showList() {
        let nav = UINavigationController(rootViewController: ExerciseListViewController(deck: deck) { [weak self] i in self?.go(i) })
        nav.sheetPresentationController?.detents = [.medium(), .large()]
        nav.sheetPresentationController?.prefersGrabberVisible = true
        present(nav, animated: true)
    }

    // MARK: 菜单

    func menu() -> [UIMenuElement] {
        var out = [deckMenu()]
        guard let e = deck.current else { return out }
        var one: [UIMenuElement] = []
        if e.documentId != nil, e.page != nil {
            one.append(UIAction(title: L("Original"), image: UIImage(systemName: "photo"), state: (originalShown[e.id] ?? e.payload.figure) ? .on : .off) { [weak self] _ in
                self?.toggleOriginal(e)
            })
            one.append(UIAction(title: L("Open Page"), image: UIImage(systemName: "book")) { [weak self] _ in
                guard let d = e.documentId else { return }
                (self?.splitViewController as? WorkspaceSplitController)?.open(documentId: d, page: e.firstPage, fromLink: true)
            })
        }
        one.append(tagMenu(e))
        one.append(UIAction(title: L("Copy Question"), image: UIImage(systemName: "doc.on.doc")) { _ in UIPasteboard.general.string = ExerciseCopyText.text([e]) })
        one.append(UIAction(title: L("Delete Exercise…"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in self?.askDelete(e) })
        out.insert(UIMenu(options: .displayInline, children: one), at: 0)
        return out
    }

    /// 管整组的：只看没做过、重做上次做错的、按标签筛、全部重做、答对自动下一题。
    private func deckMenu() -> UIMenu {
        var items: [UIMenuElement] = []
        func filter(_ title: String, _ symbol: String, _ f: ExerciseFilter) -> UIAction {
            UIAction(title: title, image: UIImage(systemName: symbol), state: deck.filter == f ? .on : .off) { [deck] _ in deck.setFilter(deck.filter == f ? .all : f) }
        }
        if deck.offersUnansweredFilter { items.append(filter(L("Not Done Only"), "circle.dashed", .unanswered)) }
        items.append(filter(L("Redo Last Wrong"), "xmark.circle", .lastWrong))
        if !deck.availableTags.isEmpty {
            items.append(UIMenu(title: L("Tags"), subtitle: deck.tagFilter, image: UIImage(systemName: "line.3.horizontal.decrease"), children:
                [UIAction(title: L("All Tags"), state: deck.tagFilter == nil ? .on : .off) { [deck] _ in deck.setTagFilter(nil) }]
                + deck.availableTags.map { t in UIAction(title: t, state: deck.tagFilter == t ? .on : .off) { [deck] _ in deck.setTagFilter(t) } }))
        }
        items.append(UIAction(title: L("Redo All Questions"), image: UIImage(systemName: "arrow.counterclockwise"),
                              attributes: deck.hasShownAnswers ? [] : .disabled) { [weak self] _ in self?.redoAll() })
        items.append(UIAction(title: L("Next When Right"), image: UIImage(systemName: "forward"), state: Self.autoNext ? .on : .off) { [weak self] _ in
            Self.autoNext.toggle()
            if !Self.autoNext { self?.pendingAutoNext = nil }
        })
        return UIMenu(options: .displayInline, children: items)
    }

    private func redoAll() {
        pendingAutoNext = nil
        picked = []
        if deck.filter == .lastWrong { deck.startLastWrongRound(); return }
        deck.perform(by: .mac) {
            deck.redo(deck.items.map(\.id))
            deck.go(to: 0)
        }
        blanks.forEach { $0.text = "" }
        shownAt = Date()
    }

    private func tagMenu(_ e: Exercise) -> UIMenu {
        func set(_ tags: [String]) { report { try deck.setTags(ids: [e.id], tags, mode: .replace) } }
        let known = ExerciseTag.merged(deck.availableTags, e.tags).map { t in
            UIAction(title: t, state: ExerciseTag.has(e, t) ? .on : .off) { _ in set(ExerciseTag.has(e, t) ? e.tags.filter { $0 != t } : e.tags + [t]) }
        }
        let new = UIAction(title: L("Add Tags…"), image: UIImage(systemName: "plus")) { [weak self] _ in
            Alerts.ask(L("Add Tags"), ok: L("Add"), in: self) { text in
                set(ExerciseTag.merged(e.tags, text.components(separatedBy: CharacterSet(charactersIn: ",，"))))
            }
        }
        return UIMenu(title: L("Edit Tags"), image: UIImage(systemName: "tag"), children: known + [new])
    }

    private func askDelete(_ e: Exercise) {
        Alerts.confirm(L("Delete this exercise?"), message: L("Its practice history is deleted too. You can put it back from Recently Deleted."), ok: L("Delete"), in: self) { [weak self] in
            guard let self else { return }
            self.report { try self.workspace.trashExercises(ids: [e.id]) }
        }
    }
}
