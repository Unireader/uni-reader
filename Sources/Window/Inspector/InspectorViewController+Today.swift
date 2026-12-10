import AppKit
import Combine
import UniCore
import UniStore

/// Inspector「今天」页（`SCHEDULE-PLAN.md §4.4`；清理方案 T18 / WC C3 从 InspectorViewController 拆出）。
extension InspectorViewController {
    // MARK: 「今天」页（`SCHEDULE-PLAN.md §4.4`）


    func refreshToday() {
        Probe.hit(.inspectorToday)   // 「今天」页重读日程一次（要查三遍库）
        todayDirty = false
        guard workspace.store != nil else {
            todayShown = ""
            rebuild([hint(L("Open a workspace to see its schedule."))])
            return
        }
        let today = ScheduleDay.today()
        let items = workspace.scheduleItems(from: today, to: today)
        let overdue = workspace.overdueScheduleItems(before: today)
        let plans = Dictionary(workspace.schedulePlans.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
        let sig = ([today] + (items + overdue).map { "\($0.id)|\($0.title)|\($0.isDone)|\($0.startMin)|\($0.day)|\($0.durationMin)|\(plans[$0.planId] ?? "")" })
            .joined(separator: "\n")
        guard sig != todayShown else { return }
        let refocus = todayAddField.map { f in view.window?.firstResponder === f.currentEditor() } ?? false
        todayShown = sig
        var rows: [NSView] = []
        let open = ClosureButton { [weak self] in self?.tabs.openSchedule(focus: ScheduleFocus(day: today, itemId: nil)) }
        open.title = L("Open Schedule")
        open.bezelStyle = .push
        open.controlSize = .small
        let title = sectionTitle(ScheduleFormat.day(today, today: today))
        let done = items.filter(\.isDone).count
        let count = label(items.isEmpty ? "" : String(format: L("Done %d of %d"), done, items.count), .caption1)
        count.textColor = .labelColor
        rows.append(hstack([vstack([title, count], spacing: 2), flexible(), open]))
        let field = NSTextField()
        field.placeholderString = L("Add for today, press Return")
        field.target = self
        field.action = #selector(addTodayItem(_:))
        todayAddField = field
        rows.append(field)
        if items.isEmpty {
            rows.append(hint(L("Nothing planned for today.")))
        } else {
            rows += items.map { todayCard($0, planTitle: plans[$0.planId], today: today) }
        }
        if !overdue.isEmpty {
            rows.append(spacer(4))
            let moveAll = ClosureButton { [weak self] in
                self?.report { try self?.workspace.moveScheduleItems(ids: overdue.map(\.id), to: today) }
            }
            moveAll.title = L("Move All to Today")
            moveAll.bezelStyle = .push
            moveAll.controlSize = .small
            rows.append(hstack([sectionTitle(String(format: L("Overdue (%d)"), overdue.count)), flexible(), moveAll]))
            rows += overdue.map { todayCard($0, planTitle: plans[$0.planId], today: today) }
        }
        rebuild(rows)
        if refocus { view.window?.makeFirstResponder(field) }
    }

    /// 一件事：勾选框（打勾 = 做完）+ 标题 + 小字（哪天 · 几点 · 计划）；点它 = 到日程里看这一件。
    private func todayCard(_ m: LibScheduleItem, planTitle: String?, today: String) -> NSView {
        let check = ClosureButton { [weak self] in self?.report { try self?.workspace.setScheduleDone(ids: [m.id], done: !m.isDone) } }
        check.setButtonType(.switch)
        check.title = ""
        check.state = m.isDone ? .on : .off
        check.toolTip = m.isDone ? L("Mark as Not Done") : L("Mark as Done")
        var attrs: [NSAttributedString.Key: Any] = [.font: NSFont.preferredFont(forTextStyle: .body), .foregroundColor: NSColor.labelColor]
        if m.isDone { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        let t = multiline(m.title, .body, lines: 2)
        t.attributedStringValue = NSAttributedString(string: m.title, attributes: attrs)
        var col: [NSView] = [t]
        let subText = ScheduleFormat.subtitle(m, planTitle: planTitle, showDay: m.day != today, today: today)
        if !subText.isEmpty {
            let sub = label(subText, .caption1)
            sub.textColor = .labelColor
            col.append(sub)
        }
        let content = hstack([check, vstack(col, spacing: 2)], alignment: .top, spacing: 4)
        let card = InspectorCard(content: content, buttons: [])
        card.onTap = { [weak self] in self?.tabs.openSchedule(focus: ScheduleFocus(day: m.day.isEmpty ? nil : m.day, itemId: m.id)) }
        card.toolTip = m.detail.isEmpty ? nil : String(m.detail.prefix(400))
        card.menuProvider = { [weak self] in
            guard let self else { return nil }
            let menu = NSMenu()
            menu.addItem(ClosureMenuItem(m.isDone ? L("Mark as Not Done") : L("Mark as Done")) { [weak self] in
                self?.report { try self?.workspace.setScheduleDone(ids: [m.id], done: !m.isDone) }
            })
            if let tomorrow = ScheduleDay.adding(1, to: today) {
                menu.addItem(ClosureMenuItem(L("Move to Tomorrow")) { [weak self] in
                    self?.report { try self?.workspace.moveScheduleItems(ids: [m.id], to: tomorrow) }
                })
            }
            if m.day != today {
                menu.addItem(ClosureMenuItem(L("Move to Today")) { [weak self] in
                    self?.report { try self?.workspace.moveScheduleItems(ids: [m.id], to: today) }
                })
            }
            menu.addItem(.separator())
            menu.addItem(ClosureMenuItem(L("Show in Schedule")) { [weak self] in
                self?.tabs.openSchedule(focus: ScheduleFocus(day: m.day.isEmpty ? nil : m.day, itemId: m.id))
            })
            return menu
        }
        return card
    }

    @objc private func addTodayItem(_ sender: NSTextField) {
        let t = sender.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        do {
            try workspace.addScheduleItems([.init(title: t, day: ScheduleDay.today())], planId: "", agent: "")
            sender.stringValue = ""
        } catch {
            Alerts.report(error, in: view.window)
        }
    }

    /// 写库没做成：在这扇窗口上说原因（清理方案 P0-7）。
    private func report(_ body: () throws -> Void) {
        do { try body() } catch { Alerts.report(error, in: view.window) }
    }
}

#if DEBUG
// MARK: - 自测用的访问口：在「今天」页屏幕上那些控件上操作
extension InspectorViewController {
    private func selfTestAll<T: NSView>(_ type: T.Type, in v: NSView? = nil) -> [T] {
        let root = v ?? view
        return root.subviews.flatMap { ((($0 as? T).map { [$0] }) ?? []) + selfTestAll(type, in: $0) }
    }
    /// 「今天」页上的卡片（今天的在前、过期的在后）与它们的标题。
    var selfTestTodayCards: [(card: InspectorCard, title: String)] {
        selfTestAll(InspectorCard.self).map { c in
            (c, selfTestAll(NSTextField.self, in: c).first?.stringValue ?? "")
        }
    }
    /// 点卡片上的勾选框。
    func selfTestToggleToday(_ card: InspectorCard) {
        selfTestAll(NSButton.self, in: card).first { $0 is ClosureButton }?.performClick(nil)
    }
    /// 「加一件」框里打字回车。
    func selfTestAddToday(_ text: String) {
        guard let f = todayAddField else { return }
        f.stringValue = text
        addTodayItem(f)
    }
    /// 点「全部挪到今天」。
    func selfTestMoveAllToToday() {
        selfTestAll(NSButton.self).first { $0.title == L("Move All to Today") }?.performClick(nil)
    }
}
#endif
