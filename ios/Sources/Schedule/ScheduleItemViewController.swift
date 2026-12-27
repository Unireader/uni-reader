import Combine
import MarkdownEngineNative
import UIKit
import UniCore
import UniStore

/// 一件事：标题、哪天、几点、多久、说明（Markdown，链接能点）、做得怎样。已有的改了就存；新的点「添加」才写进库。
@MainActor
final class ScheduleItemViewController: UIViewController, UITextViewDelegate {
    private let workspace: WorkspaceManager
    private let isNew: Bool
    private(set) var item: LibScheduleItem
    private let check = UIButton(configuration: .plain())
    let titleField = UITextField()
    let dateSwitch = UISwitch(), datePicker = UIDatePicker()
    let timeSwitch = UISwitch(), timePicker = UIDatePicker()
    private let durationButton = UIButton(configuration: .gray())
    private var detailView: MarkdownStaticView!
    private let detailButton = UIButton(configuration: .plain())
    let resultView = UITextView()
    private let doneLabel = UILabel(), metaLabel = UILabel()
    private lazy var autosave = AutosaveScheduler(delay: 0.8) { [weak self] in self?.commit() }
    private var bag = Set<AnyCancellable>()
    /// 常用时长（分钟），0 = 不定。同 Mac。
    private static let durations = [0, 15, 30, 45, 60, 90, 120, 180, 240]

    init(workspace: WorkspaceManager, item: LibScheduleItem) {
        self.workspace = workspace
        self.item = item
        isNew = false
        super.init(nibName: nil, bundle: nil)
    }

    init(workspace: WorkspaceManager, newOn day: String) {
        self.workspace = workspace
        item = LibScheduleItem(id: "", planId: "", title: "", detail: "", day: day, startMin: -1, durationMin: 0, doneAt: nil, result: "", seq: 0,
                               agent: "", createdAt: .now, updatedAt: .now)
        isNew = true
        super.init(nibName: nil, bundle: nil)
        title = L("New Item")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    // MARK: 搭界面

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.largeTitleDisplayMode = .never
        detailView = NoteText.makeView(workspace, compact: true) { [weak self] t in (self?.splitViewController as? WorkspaceSplitController)?.open(t) }
        TapToEdit.install(on: detailView) { [weak self] in self?.editDetail() }
        setUpControls()
        layoutForm()
        if isNew {
            navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
            navigationItem.rightBarButtonItem = UIBarButtonItem(title: L("Add"), primaryAction: UIAction { [weak self] _ in self?.add() })
            navigationItem.rightBarButtonItem?.style = .prominent
        } else {
            workspace.events.receive(on: DispatchQueue.main).sink { [weak self] e in if case .scheduleChanged = e { self?.reload() } }.store(in: &bag)
        }
        show()
    }

    private func setUpControls() {
        titleField.font = .preferredFont(forTextStyle: .title3)
        titleField.adjustsFontForContentSizeCategory = true
        titleField.placeholder = L("Title")
        titleField.returnKeyType = .done
        titleField.addAction(UIAction { [weak self] _ in self?.edited() }, for: .editingChanged)
        titleField.addAction(UIAction { _ in }, for: .editingDidEndOnExit)
        check.addAction(UIAction { [weak self] _ in self?.toggleDone() }, for: .primaryActionTriggered)
        for p in [datePicker, timePicker] {
            p.preferredDatePickerStyle = .compact
            p.calendar = ScheduleDay.calendar
            p.timeZone = .current
            p.addAction(UIAction { [weak self] _ in self?.controlChanged() }, for: .valueChanged)
        }
        datePicker.datePickerMode = .date
        timePicker.datePickerMode = .time
        for s in [dateSwitch, timeSwitch] { s.addAction(UIAction { [weak self] _ in self?.controlChanged() }, for: .valueChanged) }
        dateSwitch.accessibilityLabel = L("Date")
        timeSwitch.accessibilityLabel = L("Time")
        durationButton.showsMenuAsPrimaryAction = true
        detailButton.addAction(UIAction { [weak self] _ in self?.editDetail() }, for: .primaryActionTriggered)
        resultView.font = .preferredFont(forTextStyle: .body)
        resultView.adjustsFontForContentSizeCategory = true
        resultView.isScrollEnabled = false
        resultView.backgroundColor = .secondarySystemBackground
        resultView.layer.cornerRadius = 10
        resultView.textContainerInset = .init(top: 10, left: 8, bottom: 10, right: 8)
        resultView.delegate = self
        resultView.accessibilityLabel = L("How It Went")
        for l in [doneLabel, metaLabel] {
            l.font = .preferredFont(forTextStyle: .footnote)
            l.adjustsFontForContentSizeCategory = true
            l.numberOfLines = 0
        }
    }

    private func layoutForm() {
        func row(_ views: [UIView]) -> UIStackView {
            let s = UIStackView(arrangedSubviews: views)
            s.spacing = 10
            s.alignment = .center
            return s
        }
        func label(_ t: String, _ style: UIFont.TextStyle = .body) -> UILabel {
            let l = UILabel()
            l.text = t
            l.font = .preferredFont(forTextStyle: style)
            l.adjustsFontForContentSizeCategory = true
            return l
        }
        check.isHidden = isNew
        check.configuration?.contentInsets = .zero
        check.setContentHuggingPriority(.required, for: .horizontal)
        let result = UIStackView(arrangedSubviews: [label(L("How It Went"), .headline), resultView])
        result.axis = .vertical
        result.spacing = 8
        result.isHidden = isNew
        let stack = UIStackView(arrangedSubviews: [
            row([check, titleField]), doneLabel, metaLabel,
            row([label(L("Date")), UIView(), datePicker, dateSwitch]), row([label(L("Time")), UIView(), timePicker, timeSwitch]),
            row([label(L("Duration")), UIView(), durationButton]),
            row([label(L("Details"), .headline), UIView(), detailButton]), detailView, result,
        ])
        stack.axis = .vertical
        stack.spacing = 16
        let scroll = UIScrollView()
        scroll.alwaysBounceVertical = true
        scroll.keyboardDismissMode = .interactive
        for v in [scroll, stack] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false }
        view.addSubview(scroll)
        scroll.addSubview(stack)
        view.keyboardLayoutGuide.usesBottomSafeArea = false
        let wide = stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -40)
        wide.priority = .defaultHigh
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor), scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -28),
            stack.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
            wide, stack.widthAnchor.constraint(lessThanOrEqualTo: scroll.frameLayoutGuide.widthAnchor, constant: -40), stack.widthAnchor.constraint(lessThanOrEqualToConstant: 640),
        ])
        setContentScrollView(scroll)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if isNew { titleField.becomeFirstResponder() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        autosave.flush()
    }

    // MARK: 显示

    private func show() {
        let m = item
        // 正在打的、打完还没到点存的，不许被库里的旧内容刷掉（上一次改动的通知可能正好这时回来）
        if !isNew, !autosave.isPending {
            if !titleField.isFirstResponder { titleField.text = m.title }
            if !resultView.isFirstResponder { resultView.text = m.result }
        }
        check.configuration?.image = UIImage(systemName: m.isDone ? "checkmark.circle.fill" : "circle", withConfiguration: UIImage.SymbolConfiguration(textStyle: .title2))
        check.accessibilityLabel = m.isDone ? L("Mark as Not Done") : L("Mark as Done")
        dateSwitch.isOn = !m.day.isEmpty
        datePicker.isHidden = m.day.isEmpty
        datePicker.date = ScheduleDay.date(m.day) ?? ScheduleDay.date(ScheduleDay.today()) ?? .now
        timeSwitch.isOn = m.startMin >= 0
        timePicker.isHidden = m.startMin < 0
        timePicker.date = ScheduleDay.calendar.startOfDay(for: .now).addingTimeInterval(Double(m.startMin >= 0 ? m.startMin : 9 * 60) * 60)
        durationButton.configuration?.title = m.durationMin == 0 ? L("No Duration") : ScheduleFormat.duration(m.durationMin)
        // 不在常用时长里的（Agent 给的 50 分钟这类）也列出来
        durationButton.menu = UIMenu(children: (Self.durations.contains(m.durationMin) ? Self.durations : (Self.durations + [m.durationMin]).sorted()).map { d in
            UIAction(title: d == 0 ? L("No Duration") : ScheduleFormat.duration(d), state: d == m.durationMin ? .on : .off) { [weak self] _ in
                self?.item.durationMin = d
                self?.controlChanged()
            }
        })
        doneLabel.text = m.doneAt.map { String(format: L("Done %@"), ScheduleFormat.doneAt($0)) }
        doneLabel.isHidden = m.doneAt == nil
        let plan = workspace.schedulePlan(id: m.planId)
        let meta = [plan.map { String(format: L("Plan: %@"), $0.title) }, m.agent.isEmpty ? nil : String(format: L("Planned by %@"), m.agent)].compactMap { $0 }
        metaLabel.text = meta.joined(separator: " · ")
        metaLabel.isHidden = meta.isEmpty
        if detailView.markdown != m.detail { detailView.markdown = m.detail }
        detailView.isHidden = m.detail.isEmpty
        detailButton.configuration?.title = m.detail.isEmpty ? L("Add Details") : L("Edit")
        navigationItem.rightBarButtonItem?.isEnabled = !isNew || !(titleField.text ?? "").trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// 别处改了（同步、列表上打勾）：没在打字的跟着变；被删了就退回。
    private func reload() {
        guard let m = workspace.scheduleItem(id: item.id) else {
            autosave.cancel()
            navigationController?.popViewController(animated: true)
            return
        }
        guard m != item else { return }
        item = m
        show()
    }

    // MARK: 改

    private func edited() {
        if isNew { show() } else { autosave.touch() }
    }

    func textViewDidChange(_ textView: UITextView) { edited() }

    /// 开关、日期、时间、时长：动了就存。
    func controlChanged() {
        item.day = dateSwitch.isOn ? ScheduleDay.string(datePicker.date) : ""
        let c = ScheduleDay.calendar.dateComponents([.hour, .minute], from: timePicker.date)
        item.startMin = timeSwitch.isOn ? (c.hour ?? 9) * 60 + (c.minute ?? 0) : -1
        if !isNew { commit() }
        show()
    }

    private func toggleDone() {
        autosave.flush()
        do { try workspace.setScheduleDone(ids: [item.id], done: !item.isDone) } catch { Alerts.report(error, in: self) }
    }

    private func editDetail() {
        let sheet = MarkdownSheet(title: L("Details"), text: item.detail, hint: "", done: L("Done"), needsText: false, workspace: workspace) { [weak self] in
            self?.setDetail($0)
        } onDone: { [weak self] in self?.setDetail($0); return true }
        sheet.present(from: self)
    }

    private func setDetail(_ text: String) {
        item.detail = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !isNew { commit() }
        show()
    }

    /// 写回库（没变的不写，由 `updateScheduleItems` 认）。标题清空 = 不改标题。
    private func commit() {
        guard !isNew, isViewLoaded, var m = workspace.scheduleItem(id: item.id) else { return }
        (m.title, m.result) = (titleField.text ?? "", resultView.text ?? "")
        (m.day, m.startMin, m.durationMin, m.detail) = (item.day, item.startMin, item.durationMin, item.detail)
        do { if let saved = try workspace.updateScheduleItems([m]).first { item = saved } } catch { Alerts.report(error, in: self) }
    }

    func add() {
        do {
            try workspace.addScheduleItems([.init(title: titleField.text ?? "", day: item.day, startMin: item.startMin, durationMin: item.durationMin, detail: item.detail)],
                                           planId: "", agent: "")
            dismiss(animated: true)
        } catch { Alerts.report(error, in: self) }
    }
}
