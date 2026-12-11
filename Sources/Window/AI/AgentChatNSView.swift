import ACPModel
import AppKit
import Combine
import UniCore
import UniformTypeIdentifiers

/// Agent 面板的内容（AppKit 版，替代 SwiftUI `AgentChatView`，行为逐项同原版，`ACP-AGENT-PLAN.md`）：
/// 顶上一条标题行（标题 + 历史 / 上下文 / 更多 / 新对话）+ 状态条 + 对话记录 + 权限请求 + 输入区。
/// 🔴 系统控件、不自绘仿系统样式；玻璃 / 材质底上的文字一律 `labelColor`。
@MainActor
final class AgentChatNSView: NSView {
    let chat: AgentChat
    var workspaceName: String { didSet { refreshHeader() } }
    private let header = InlinePanelHeaderView()
    private let headerLine = NSBox()
    private let banners = NSStackView()
    private let transcript = AgentTranscriptView()
    private let empty = NSStackView()
    /// 空对话页上的「问 Kimi」：设置里换了 Agent 后点新对话，名字要跟着换（`refresh` 里落实）。
    private let emptyTitle = NSTextField(labelWithString: "")
    private let permissions = AgentPermissionCardsView()
    /// 回答中排上队的话（贴在输入框上方，`AgentChat.queued`）。
    private let queueView = AgentQueueView()
    /// 挂在输入框上、随下一句话带过去的已存上下文（`AgentChat.handoffs`，`ACP-AGENT-PLAN.md §12`）。
    private let handoffView = AgentQueueView(header: L("Context carried into your next message"), editable: false)
    private let composer: AgentComposerView
    private var bag = Set<AnyCancellable>()
    private lazy var refresher = CoalescedRefresh { [weak self] in self?.refresh() }
    private var started = false
    /// 上次按新尺寸摆过位的面板大小 / 那一刻的时间。连着变 = 正在拖，见 `layout`。
    private var lastLaidOutSize: NSSize = .zero
    private var lastSizeChange = Date.distantPast
    private var resizeTimer: Timer?
    /// 「值变了才重建」用的快照。流式回复每来一个碎片就走一次 `refresh()`，而标题行 / 提示条 /
    /// 权限卡片跟碎片全无关系——每次重建一遍纯属白费（同工具栏那条「值变了才写」的老规矩）。
    private var headerKey: String?
    private var bannerKey: String?

    init(chat: AgentChat, workspaceName: String) {
        self.chat = chat
        self.workspaceName = workspaceName
        composer = AgentComposerView(chat: chat)
        super.init(frame: .zero)
        // 拖动期间面板停住不摆位（见 `layout`），内容还是旧宽度，别让它画到面板外面去
        clipsToBounds = true
        headerLine.boxType = .separator
        banners.orientation = .vertical
        banners.spacing = 0
        buildEmpty()
        permissions.onAnswer = { [weak chat] request, option in
            guard let chat, let ask = chat.permissions.first(where: { $0.id == request }) else { return }
            chat.answer(ask, optionId: option)
        }
        queueView.isHidden = true
        queueView.onEdit = { [weak chat] in chat?.editQueued($0) }
        queueView.onRemove = { [weak chat] in chat?.removeQueued($0) }
        handoffView.isHidden = true
        handoffView.onRemove = { [weak chat] in chat?.removeHandoff($0) }
        for v in [header, headerLine, banners, transcript, empty, permissions, queueView, handoffView, composer] as [NSView] {
            addSubview(v)
        }
        chat.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.queueRefresh() }
            .store(in: &bag)
        AgentPanelModel.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.queueRefresh() }
            .store(in: &bag)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsLayout = true
        guard window != nil, !started else { return }
        started = true
        chat.start()
        composer.focus()
    }

    /// 从别的页切回来：藏着的时候没摆过位（见 `layout`），补一次。
    override func viewDidUnhide() {
        super.viewDidUnhide()
        needsLayout = true
        if refreshSkipped { refresh() }
    }

    // MARK: 几个标签之间（`NATIVE-TABS-PLAN.md §10.3`）

    /// 看得见：没藏（并行对话里不在眼前的那几段、Inspector 切到了别的页都算藏），且窗口是它那组里正显示着的标签。
    /// 对话按工作区共用，每个标签各有一份视图；后台标签的那份不跟着流式回复刷新，切过来时（`catchUp`）补一次。
    var isOnScreen: Bool { !isHiddenOrHasHiddenAncestor && isInFrontTab }

    /// 切到这个标签、窗口画出来之前（`ReaderWindowController.tabWillShow` → Inspector → `AgentChatsView`）：
    /// 不在前面时攒下的刷新补上，输入框换成别的标签里改过的草稿。
    func catchUp() {
        if refreshSkipped { refresh() }
        composer.adoptDraft()
    }

    /// 对话记录滚到哪（切标签时从上一个标签抄过来，见 `ReaderWindowController.ChromeSnapshot`）。
    var scrollPosition: AgentTranscriptView.ScrollPosition { transcript.scrollPosition }

    /// 照另一个标签的滚动位置摆（见 `AgentTranscriptView.apply`）。
    func applyScrollPosition(_ p: AgentTranscriptView.ScrollPosition) {
        guard window != nil, !isHiddenOrHasHiddenAncestor, chat.phase != .loading, p != scrollPosition else { return }
        layoutSubtreeIfNeeded()
        transcript.apply(p)
    }

    private func buildEmpty() {
        let icon = NSImageView(image: NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 30, weight: .regular)
        icon.contentTintColor = .labelColor
        let t = emptyTitle
        t.font = .systemFont(ofSize: 17, weight: .bold)
        t.textColor = .labelColor
        let d = NSTextField(wrappingLabelWithString: L("It can read and edit the Markdown note you are looking at, find PDF pages, and add PDF notes, highlights and bookmarks."))
        d.alignment = .center
        d.textColor = .labelColor
        d.preferredMaxLayoutWidth = 260
        empty.orientation = .vertical
        empty.spacing = 8
        for v in [icon, t, d] { empty.addArrangedSubview(v) }
    }

    // MARK: 布局

    override func layout() {
        super.layout()
        // 🔴 看不见就不摆位：`InspectorViewController.viewDidLayout` 每次布局都会给 Agent 页及其子视图设 frame，
        // 不管这页显不显示——拖分隔条时逐帧来一遍。切回来时 `viewDidUnhide` 会补一次。
        guard window != nil, !isHiddenOrHasHiddenAncestor else { return }
        // 尺寸连着变（拖分隔条 / 拖窗口）：**照常摆位**，露在视口里的回复正文当场跟着重排（`StaticMarkdownView` 自己管：
        // 视口外的停手再排），停手后 `finishResize` 再把没排的补齐、对一次滚动条。
        // 2026-09-21 用户定过「拖拽过程中不更新 UI」（当时逐帧把每条回复整篇重排，很卡）；2026-11-12 用户要「拖的时候也重排」，
        // 正文改成按段显示、只排看得见的，于是改回边拖边排（2026-12-02 换引擎后由引擎包的 `StaticMarkdownView` 接手）。
        var resizing = false
        if bounds.size != lastLaidOutSize {
            let now = Date()
            defer { lastSizeChange = now }
            if now.timeIntervalSince(lastSizeChange) < Self.resizeQuiet {
                armResizeEnd()
                resizing = true
            }
        }
        if !resizing {
            resizeTimer?.invalidate()
            resizeTimer = nil
        }
        lastLaidOutSize = bounds.size
        let b = bounds
        header.frame = NSRect(x: 0, y: 0, width: b.width, height: InlinePanelHeaderView.height)
        headerLine.frame = NSRect(x: 0, y: InlinePanelHeaderView.height, width: b.width, height: 1)
        var y = InlinePanelHeaderView.height + 1
        let bh = banners.fittingSize.height
        banners.frame = NSRect(x: 0, y: y, width: b.width, height: bh)
        y += bh
        let ch = composer.preferredHeight
        composer.frame = NSRect(x: 12, y: b.height - 12 - ch, width: b.width - 24, height: ch)
        var bottom = composer.frame.minY - 4
        for box in [handoffView, queueView] where !box.isHidden {
            let qh = box.preferredHeight
            box.frame = NSRect(x: 12, y: bottom - 4 - qh, width: b.width - 24, height: qh)
            bottom = box.frame.minY
        }
        if !permissions.isEmpty {
            permissions.fit(width: b.width - 24)
            let ph = permissions.fittingSize.height
            permissions.frame = NSRect(x: 12, y: bottom - 8 - ph, width: b.width - 24, height: ph)
            bottom = permissions.frame.minY
        }
        transcript.frame = NSRect(x: 0, y: y, width: b.width, height: max(0, bottom - y))   // 尺寸变了它自己重新对齐滚动条
        let es = empty.fittingSize
        empty.frame = NSRect(x: (b.width - es.width) / 2, y: y + (bottom - y - es.height) / 2, width: es.width, height: es.height)
    }

    /// 尺寸不再变多久算「停手」。比一帧长不少，又短到松手时看不出等待。
    private static let resizeQuiet: TimeInterval = 0.12

    private func armResizeEnd() {
        resizeTimer?.invalidate()
        let t = Timer(timeInterval: Self.resizeQuiet, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.resizeTimer = nil
                self?.finishResize()
            }
        }
        resizeTimer = t
        RunLoop.main.add(t, forMode: .common)   // .common：拖动期间这只表也得照常走
    }

    /// 停手了：按新尺寸摆好位 → 对话流立刻按新宽度重排 → 滚动条重新判断。
    private func finishResize() {
        lastSizeChange = .distantPast   // 让这一趟 `layout` 认得出「不是在拖」
        needsLayout = true
        layoutSubtreeIfNeeded()
        transcript.finishResize()
    }

    // MARK: 刷新

    private func queueRefresh() { refresher.request() }

    /// 藏着的时候来过更新、没刷（见 `refresh`）。
    private var refreshSkipped = false

    private func refresh() {
        // 🔴 看不见就不刷（并行对话里不在眼前的那几段、Inspector 切到了别的页、后台标签）：后台的对话照常收流式回复，
        // 每个碎片都刷一遍就是白建视图、白求解约束（整个窗口共用一个约束引擎），开 N 个标签就是 N 份。
        // 记一笔，露出来时补一次（`viewDidUnhide` / 切标签时的 `catchUp`）。
        guard isOnScreen else { refreshSkipped = true; return }
        refreshSkipped = false
        let ask = String(format: L("Ask %@"), chat.agentName)
        if emptyTitle.stringValue != ask { emptyTitle.stringValue = ask }
        refreshHeader()
        refreshBanners()
        refreshTranscript()
        permissions.update(chat.permissions.map { .init(id: $0.id, title: $0.title, detail: $0.detail, options: $0.options) })
        queueView.update(chat.queued.map { .init(id: $0.id, text: $0.text, images: $0.images.count) })
        queueView.isHidden = chat.queued.isEmpty
        handoffView.update(chat.handoffs.map { h in
            .init(id: h.id, text: h.context.agent.isEmpty ? h.context.title : "\(h.context.title) · \(h.context.agent)",
                  images: 0)
        })
        handoffView.isHidden = chat.handoffs.isEmpty
        composer.refresh()
        needsLayout = true
    }

    private func refreshHeader() {
        let key = "\(chat.displayTitle ?? "")\u{1}\(workspaceName)\u{1}\(chat.agentName)"
        guard key != headerKey else { return }
        headerKey = key
        header.configure(icon: "sparkles", title: chat.displayTitle ?? chat.agentName, subtitle: workspaceName, buttons: [
            .init(symbol: "clock.arrow.circlepath", tip: L("Earlier Chats"), menu: { [weak self] in self?.historyMenu() ?? NSMenu() }),
            .init(symbol: "tray.full", tip: L("Contexts"), menu: { [weak self] in self?.contextsMenu() ?? NSMenu() }),
            .init(symbol: "ellipsis", tip: L("More"), menu: { AgentMenus.options() }),
            .init(symbol: "square.and.pencil", tip: L("New Chat"), action: { [weak self] in self?.chat.newChat() }),
        ])
    }

    private func historyMenu() -> NSMenu { AgentMenus.history(chat) }

    /// 「上下文」菜单（`ACP-AGENT-PLAN.md §12`）：保存这段 / 带上已存的 / 管理。
    private func contextsMenu() -> NSMenu {
        AgentMenus.contexts(chat, manage: { [weak self] in self?.presentContextsSheet() },
                            memories: { [weak self] in self?.presentMemoriesSheet() })
    }

    /// 「管理记忆…」（`ACP-AGENT-PLAN.md §21`）。
    private func presentMemoriesSheet() {
        guard let ws = chat.workspaceProvider(), let host = window?.contentViewController else { return }
        host.presentAsSheet(AgentMemoriesSheetController(workspace: ws))
    }

    private func presentContextsSheet() {
        guard let ws = chat.workspaceProvider(), let host = window?.contentViewController else { return }
        let vc = AgentContextsSheetController(workspace: ws)
        vc.onAttach = { [weak self] c in
            self?.chat.attachContext(c)
            self?.composer.focus()
        }
        host.presentAsSheet(vc)
    }

    private func refreshBanners() {
        let key = "\(chat.missingMCP)\u{1}\(chat.phase)\u{1}\(chat.agentName)"
        guard key != bannerKey else { return }
        bannerKey = key
        for v in banners.arrangedSubviews { banners.removeArrangedSubview(v); v.removeFromSuperview() }
        if chat.missingMCP {
            banners.addArrangedSubview(bannerRow("exclamationmark.triangle", L("The MCP service is off, so the agent cannot see the reader."),
                                                 button: L("Start and Reconnect")) { [weak self] in
                AppDelegate.shared?.appModel.mcp.start()
                self?.chat.newChat()
            })
        }
        switch chat.phase {
        case .connecting:
            banners.addArrangedSubview(bannerRow(nil, String(format: L("Starting %@…"), chat.agentName)))
        case .loading:
            banners.addArrangedSubview(bannerRow(nil, L("Loading chat…")))
        case .failed(let msg):
            banners.addArrangedSubview(bannerRow("exclamationmark.triangle", msg, button: L("Retry")) { [weak self] in self?.chat.newChat() })
        default:
            break
        }
        for v in banners.arrangedSubviews {
            v.widthAnchor.constraint(equalTo: banners.widthAnchor).isActive = true
        }
    }

    private func bannerRow(_ icon: String?, _ text: String, button: String? = nil, action: (() -> Void)? = nil) -> NSView {
        let bar = NSVisualEffectView()
        bar.material = .headerView
        bar.blendingMode = .withinWindow
        var views: [NSView] = []
        if let icon {
            let i = NSImageView(image: NSImage(systemSymbolName: icon, accessibilityDescription: nil) ?? NSImage())
            i.contentTintColor = .labelColor
            views.append(i)
        } else {
            let s = NSProgressIndicator()
            s.style = .spinning
            s.controlSize = .small
            s.startAnimation(nil)
            views.append(s)
        }
        let t = NSTextField(wrappingLabelWithString: text)
        t.font = .preferredFont(forTextStyle: .callout)
        t.textColor = .labelColor
        t.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        views.append(t)
        if let button {
            let b = ClosureButton { action?() }
            b.title = button
            b.bezelStyle = .push
            b.controlSize = .small
            views.append(b)
        }
        let row = NSStackView(views: views)
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        row.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(row)
        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(line)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            row.topAnchor.constraint(equalTo: bar.topAnchor),
            row.bottomAnchor.constraint(equalTo: line.topAnchor),
            line.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            line.bottomAnchor.constraint(equalTo: bar.bottomAnchor),
        ])
        return bar
    }

    /// 对话记录（增量更新、分段建视图、钉住条目都在 `AgentTranscriptView`）；这里只管空对话页与回放状态。
    private func refreshTranscript() {
        let loading = chat.phase == .loading
        let isEmpty = !loading && chat.items.isEmpty && chat.phase == .idle && chat.sessionId != nil
        empty.isHidden = !isEmpty
        transcript.isHidden = isEmpty
        transcript.update(items: chat.items, loading: loading, running: chat.phase == .running && chat.permissions.isEmpty)
    }
}

#if DEBUG
extension AgentChatNSView {
    /// 界面测试：对话记录里眼下建了视图的条目（各条目的 id），与藏着时有没有攒下没刷的。
    var selfTestShownItemIDs: [UUID] { chat.items.map(\.id).filter { transcript.view(for: $0) != nil } }
    var selfTestRefreshSkipped: Bool { refreshSkipped }
    /// 界面测试：某条条目眼下的视图（看工具卡片上显示的是什么状态）。
    func selfTestItemView(_ id: UUID) -> NSView? { transcript.view(for: id) }
}
#endif
