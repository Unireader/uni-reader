import ACPModel
import AppKit
import Combine
import UniCore
import UniformTypeIdentifiers

/// Agent 面板的内容（AppKit 版，替代 SwiftUI `AgentChatView`，行为逐项同原版，`ACP-AGENT-PLAN.md`）：
/// 状态条 + 对话记录 + 权限请求 + 输入区；内置形态顶上多一条标题行（独立窗口的操作在窗口工具栏上）。
/// 🔴 系统控件、不自绘仿系统样式；玻璃 / 材质底上的文字一律 `labelColor`。
@MainActor
final class AgentChatNSView: NSView {
    let chat: AgentChat
    private let showsHeader: Bool
    var workspaceName: String { didSet { refreshHeader() } }
    /// 内置形态标题行右边的额外按钮（目前没有；留口子）。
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
    private var queued = false
    private var started = false
    /// 上次按新尺寸摆过位的面板大小 / 那一刻的时间。连着变 = 正在拖，见 `layout`。
    private var lastLaidOutSize: NSSize = .zero
    private var lastSizeChange = Date.distantPast
    private var resizeTimer: Timer?
    /// 「值变了才重建」用的快照。流式回复每来一个碎片就走一次 `refresh()`，而标题行 / 提示条 /
    /// 权限卡片跟碎片全无关系——每次重建一遍纯属白费（同工具栏那条「值变了才写」的老规矩）。
    private var headerKey: String?
    private var bannerKey: String?

    init(chat: AgentChat, workspaceName: String, showsHeader: Bool) {
        self.chat = chat
        self.workspaceName = workspaceName
        self.showsHeader = showsHeader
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
        header.isHidden = !showsHeader
        headerLine.isHidden = !showsHeader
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
    var isOnScreen: Bool { !isHiddenOrHasHiddenAncestor && (window?.isSelectedTab ?? true) }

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
        // 尺寸连着变（拖分隔条 / 拖窗口）：**照常摆位**，露在视口里的回复正文当场跟着重排（`AgentMarkdownView` 自己管：
        // 视口外的停手再排），停手后 `finishResize` 再把没排的补齐、对一次滚动条。
        // 2026-09-21 用户定过「拖拽过程中不更新 UI」（当时逐帧把每条回复整篇重排，很卡）；2026-11-12 用户要「拖的时候也重排」，
        // 正文改成按段显示（各段只重新折行，`AgentMarkdownBlocksView.swift`）、只排看得见的，于是改回边拖边排。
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
        var y: CGFloat = 0
        if showsHeader {
            header.frame = NSRect(x: 0, y: 0, width: b.width, height: InlinePanelHeaderView.height)
            headerLine.frame = NSRect(x: 0, y: InlinePanelHeaderView.height, width: b.width, height: 1)
            y = InlinePanelHeaderView.height + 1
        }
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
        transcript.logGeometry("停手前")
        needsLayout = true
        layoutSubtreeIfNeeded()
        transcript.finishResize()
    }

    // MARK: 刷新

    private func queueRefresh() {
        guard !queued else { return }
        queued = true
        DispatchQueue.main.async { [weak self] in
            self?.queued = false
            self?.refresh()
        }
    }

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
        guard showsHeader else { return }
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

    func historyMenu() -> NSMenu { AgentMenus.history(chat) }

    /// 「上下文」菜单（`ACP-AGENT-PLAN.md §12`）：保存这段 / 带上已存的 / 管理。
    func contextsMenu() -> NSMenu {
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

// MARK: - 菜单（内置标题行与独立窗口工具栏共用）

@MainActor
enum AgentMenus {
    /// 历史对话（按工作目录过滤；无标题的空会话不列）。
    static func history(_ chat: AgentChat) -> NSMenu {
        let m = NSMenu()
        if chat.history.isEmpty {
            let i = NSMenuItem(title: L("No earlier chats"), action: nil, keyEquivalent: "")
            i.isEnabled = false
            m.addItem(i)
        }
        for s in chat.history.prefix(30) {
            let i = ClosureMenuItem(AgentChat.sessionLabel(s)) { [weak chat] in chat?.load(s) }
            i.state = s.sessionId.value == chat.sessionId ? .on : .off
            m.addItem(i)
        }
        return m
    }

    /// 上下文（`ACP-AGENT-PLAN.md §12`）：让 Agent 把这段对话写成交接摘要存进工作区；已存的点一下 = 挂到输入框上、
    /// 随下一句话带过去（再点一下取下）；「管理上下文…」看 / 改 / 删。
    static func contexts(_ chat: AgentChat, manage: @escaping () -> Void, memories: @escaping () -> Void) -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        let save = ClosureMenuItem(L("Save This Chat as a Context")) { [weak chat] in chat?.saveContext() }
        save.image = NSImage(systemSymbolName: "tray.and.arrow.down", accessibilityDescription: nil)
        save.subtitle = String(format: L("%@ writes a summary of this chat; any agent can carry on from it."), chat.agentName)
        save.isEnabled = chat.canSaveContext
        m.addItem(save)
        let saved = chat.workspaceProvider()?.agentContexts ?? []
        m.addItem(.separator())
        m.addItem(.sectionHeader(title: L("Attach to Your Next Message")))
        if saved.isEmpty {
            let i = NSMenuItem(title: L("No saved contexts"), action: nil, keyEquivalent: "")
            i.isEnabled = false
            m.addItem(i)
        }
        let attached = Set(chat.handoffs.map(\.context.id))
        for c in saved.prefix(30) {
            let on = attached.contains(c.id)
            let i = ClosureMenuItem(c.title) { [weak chat] in
                guard let chat else { return }
                if on { chat.handoffs.filter { $0.context.id == c.id }.forEach { chat.removeHandoff($0.id) } }
                else { chat.attachContext(c) }
            }
            let when = c.updatedAt.formatted(date: .abbreviated, time: .omitted)
            i.subtitle = c.agent.isEmpty ? when : "\(c.agent) · \(when)"
            i.state = on ? .on : .off
            i.isEnabled = chat.sessionId != nil
            m.addItem(i)
        }
        m.addItem(.separator())
        let manageItem = ClosureMenuItem(L("Manage Contexts…"), action: manage)
        manageItem.isEnabled = chat.workspaceProvider() != nil
        m.addItem(manageItem)
        // 工作区记忆（`ACP-AGENT-PLAN.md §21`）：Agent 记下的长期备忘，每段新对话自动带上
        m.addItem(.separator())
        let count = chat.workspaceProvider()?.agentMemories.count ?? 0
        let memoryItem = ClosureMenuItem(L("Manage Memories…"), action: memories)
        memoryItem.image = NSImage(systemSymbolName: "brain", accessibilityDescription: nil)
        memoryItem.subtitle = count == 0 ? L("Agents save facts worth remembering here; every new chat gets them.")
                                         : String(format: L("%d memories, attached to every new chat"), count)
        memoryItem.isEnabled = chat.workspaceProvider() != nil
        m.addItem(memoryItem)
        return m
    }

    /// 面板本身的设置：跟随 Agent。
    static func options() -> NSMenu {
        let panel = AgentPanelModel.shared
        let m = NSMenu()
        let follow = ClosureMenuItem(L("Follow Agent")) { panel.setFollow(!panel.follow) }
        follow.state = panel.follow ? .on : .off
        m.addItem(follow)
        return m
    }

    /// 模式（审批方式）：Kimi 的三档给本地化名字与说明，认不出的 id 用 Agent 给的名字。
    static func modeInfo(_ m: ModeInfo) -> (name: String, detail: String, icon: String) {
        switch m.id {
        case "default": return (L("Ask Every Time"), L("Tools run only after you approve them."), "hand.raised")
        case "plan": return (L("Plan Only"), L("Read-only: the agent plans but runs no tools."), "list.bullet.clipboard")
        case "auto": return (L("Approve for Me"), L("Safe operations are approved automatically."), "checkmark.shield")
        case "dontAsk": return (L("Never Ask"), L("Only pre-approved tools run; everything else is denied."), "nosign")
        case "auto-edit", "acceptEdits": return (L("Approve Edits"), L("File edits are approved automatically; commands still ask."), "pencil.line")
        case "yolo", "bypassPermissions": return (L("Approve Everything"), L("Every tool runs without asking."), "exclamationmark.shield")
        default: return (m.name, m.description ?? "", "slider.horizontal.3")
        }
    }
}

// MARK: - 对话记录的各类条目

@MainActor
enum AgentItemViews {
    static func make(_ item: AgentItem) -> NSView {
        switch item.kind {
        case .user(let s, let images, let ctx): return AgentUserMessageView(text: s, images: images, context: ctx, id: item.id)
        case .agent(let s): return agent(s, id: item.id)
        case .thought(let s): return thought(s, id: item.id)
        case .tool(let call): return tool(call)
        case .plan(let entries): return plan(entries)
        case .notice(let s, let isError): return notice(s, isError)
        }
    }

    /// 同一条条目又来了新内容（流式）：能就地更新就别重建视图。
    /// - Returns: 吃下了这次更新（调用方据此跳过重建）。
    static func update(_ view: NSView, from old: AgentItem.Kind, to kind: AgentItem.Kind) -> Bool {
        switch kind {
        case .tool(let call):
            // 🔴 工具输出是一片片推过来的（2026-11-10 采样：Kimi 生成 `import_exercises` 的参数时每出一段就推一次带全文的更新）。
            // 原来每推一次就把整条拆了重建，光新建那个最长 4000 字的换行标签（建的时候要整段量一遍）加上随后的
            // 释放 / 重排 / 重画，主线程一直占着 80% 以上。只有输出变了（状态、标题都没动，本来就是带折叠正文的那种）
            // 就只换正文文字；折着时正文不在视图树里，换文字不触发排版。别的变化照旧整条重建。
            guard case .tool(var was) = old, !was.output.isEmpty, !call.output.isEmpty,
                  let v = view as? AgentDisclosureView else { return false }
            was.output = call.output
            guard was == call else { return false }
            return v.update(plain: toolOutput(call))

        case .agent(let s):
            guard let v = view as? AgentMarkdownView else { return false }
            v.update(text: s)
            return true
        case .thought(let s):
            guard let v = view as? AgentDisclosureView, v.markdown != nil else { return false }
            v.update(text: s)
            return true
        case .user(let s, let images, let ctx):
            // 回放时同一句话可能分几片推回来：图片、上下文都没变、正文还在，就地换文字（上下文变了整条重建：回放期间不建视图，代价小）
            guard let v = view as? AgentUserMessageView, v.images == images, v.context == ctx else { return false }
            return v.update(text: s)
        case .plan(let entries):
            // 计划每次推的都是完整清单：就地换内容，别整条重建
            guard let v = view as? AgentPlanView else { return false }
            v.update(entries)
            return true
        default:
            return false
        }
    }

    /// Agent 的回复：Markdown 引擎只读渲染（标题 / 列表 / 代码块 / 表格 / 公式，`AgentMarkdownView`）。
    private static func agent(_ s: String, id: UUID) -> NSView {
        AgentMarkdownView(text: s, fontSize: AgentMarkdown.bodyFontSize, documentId: "agent-\(id)")
    }

    /// 思考过程：折叠起来，正文同样走 Markdown 渲染（小一号）。
    private static func thought(_ s: String, id: UUID) -> NSView {
        let md = AgentMarkdownView(text: s, fontSize: AgentMarkdown.thoughtFontSize, documentId: "thought-\(id)")
        return AgentDisclosureView(header: AgentDisclosureView.headerRow(title: L("Thinking"), symbol: "brain"),
                                   body: md, markdown: md)
    }

    /// 工具输出展示出来的那一段（最多 4000 字）。
    private static func toolOutput(_ call: AgentToolCall) -> String {
        call.output.count > 4000 ? String(call.output.prefix(4000)) + "…" : call.output
    }

    private static func tool(_ call: AgentToolCall) -> NSView {
        let status: NSView
        switch call.status {
        case .inProgress, .pending, .none:
            let s = NSProgressIndicator()
            s.style = .spinning
            s.controlSize = .mini
            s.startAnimation(nil)
            status = s
        case .completed:
            let i = NSImageView(image: NSImage(systemSymbolName: "checkmark.circle", accessibilityDescription: nil) ?? NSImage())
            i.contentTintColor = .systemGreen
            status = i
        case .failed:
            let i = NSImageView(image: NSImage(systemSymbolName: "xmark.circle", accessibilityDescription: nil) ?? NSImage())
            i.contentTintColor = .systemRed
            status = i
        }
        let t = NSTextField(labelWithString: call.title)
        t.font = .monospacedSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize, weight: .regular)
        t.lineBreakMode = .byTruncatingMiddle
        t.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // 不用 NSStackView：对话记录条目里套 stack 是 Agent 记笔记时整窗卡住的根因之一（见 `AgentRowView`）
        let label = AgentRowView([status, t], spacing: 6)
        guard !call.output.isEmpty else { return label }
        // 工具输出是 JSON / diff 这类原样的东西，不当 Markdown 渲染：浅底块里等宽照原样显示，长的先显示开头（`AgentToolOutputView`）
        return AgentDisclosureView(header: label, body: AgentToolOutputView(text: toolOutput(call)))
    }

    /// 计划（Kimi 的待办）：`AgentPlanView`，就地更新。
    private static func plan(_ entries: [AgentPlanEntry]) -> NSView { AgentPlanView(entries: entries) }

    private static func notice(_ s: String, _ isError: Bool) -> NSView {
        let i = NSImageView(image: NSImage(systemSymbolName: isError ? "exclamationmark.triangle" : "info.circle",
                                           accessibilityDescription: nil) ?? NSImage())
        let t = NSTextField(wrappingLabelWithString: s)
        t.font = .preferredFont(forTextStyle: .callout)
        let color: NSColor = isError ? .systemRed : .labelColor
        i.contentTintColor = color
        t.textColor = color
        let row = NSStackView(views: [i, t])
        row.alignment = .top
        row.spacing = 6
        return row
    }
}

/// 图片缩略图（输入框上待发的 / 对话里用户发过的）：**固定的圆角正方形，等比填满、裁掉多余**，
/// 不追求看清内容（2026-09-24 用户定：原先按宽高比显示，宽截图成了一长条，不好看）。
/// 看内容：**悬停**一会儿弹系统 popover 预览（同工具栏「目录」面板那种），移开就收；**单击**开固定窗口看原图
/// （`AgentImageViewer`）。
final class AgentImageThumbView: NSView {
    private let image: AgentImage
    private var hoverTimer: Timer?
    private var preview: NSPopover?

    /// 悬停多久才弹预览：鼠标只是划过去时不闪一下。
    private static let hoverDelay: TimeInterval = 0.35
    /// 预览里图片最长边（点）。
    private static let previewMax: CGFloat = 360

    init(image: AgentImage, side: CGFloat) {
        self.image = image
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.cgColor
        layer?.contentsGravity = .resizeAspectFill
        if let img = NSImage(data: image.data) { layer?.contents = img }
        widthAnchor.constraint(equalToConstant: side).isActive = true
        heightAnchor.constraint(equalToConstant: side).isActive = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    deinit { hoverTimer?.invalidate() }

    // MARK: 单击 = 固定窗口

    override func mouseDown(with event: NSEvent) {}   // 别让输入框那层把它当成「点空白处进输入态」
    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        closePreview()
        AgentImageViewer.shared.show(image, near: window)
    }
    override func resetCursorRects() { addSafeCursorRect(bounds, cursor: .pointingHand) }

    // MARK: 悬停 = popover 预览

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        hoverTimer?.invalidate()
        hoverTimer = Timer.scheduledTimer(withTimeInterval: Self.hoverDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.showPreview() }
        }
    }

    override func mouseExited(with event: NSEvent) { closePreview() }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { closePreview() }
        super.viewWillMove(toWindow: newWindow)
    }

    private func showPreview() {
        guard window != nil, preview == nil, let img = NSImage(data: image.data) else { return }
        let scale = window?.backingScaleFactor ?? 2
        if let rep = img.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            img.size = NSSize(width: CGFloat(rep.pixelsWide) / scale, height: CGFloat(rep.pixelsHigh) / scale)
        }
        let fit = min(1, Self.previewMax / max(img.size.width, img.size.height, 1))
        let size = NSSize(width: max(40, img.size.width * fit), height: max(40, img.size.height * fit))
        let view = NSImageView(frame: NSRect(origin: .zero, size: size))
        view.image = img
        view.imageScaling = .scaleProportionallyUpOrDown
        let vc = NSViewController()
        vc.view = view
        let p = NSPopover()
        p.contentViewController = vc
        p.contentSize = size
        // 自己管开合（移开就收），不交给 transient：那种要点一下别处才收
        p.behavior = .applicationDefined
        preview = p
        p.show(relativeTo: bounds, of: self, preferredEdge: .maxY)
    }

    private func closePreview() {
        hoverTimer?.invalidate()
        hoverTimer = nil
        preview?.close()
        preview = nil
    }
}

// MARK: - 上下文占用

/// 上下文占用（`AgentContextUsage`）：输入框底行发送钮左边的「7%」，字号 / 颜色 / 高度同旁边的模型菜单；
/// 悬停看具体数字，单击弹菜单：具体数字 +「压缩上下文」（Agent 报了压缩命令才有，`AgentChat.compactCommand`）。
/// Agent 没报占用时藏起来（不自己估），由输入区管显隐。
///
/// 2026-10-27 用户实测嫌丑（截图）后改成只有百分比：原来左边还有一个系统圆形进度（确定进度的 spinning 样式），
/// Tahoe 上画成细线圆圈里一块扇形，像个钟面；用户在纯百分比 / 容量条 / token 数三种离屏样张里选了这种。
/// 百分比用无边框按钮而不是下拉按钮：下拉按钮自带箭头和留白，「5%」要占 100pt。
@MainActor
final class AgentUsageView: NSButton {
    private var menuToShow = NSMenu()
    /// 「值变了才重建」用的快照（同输入区那几个菜单）。
    private var key: String?

    init() {
        super.init(frame: .zero)
        title = ""
        isBordered = false
        target = self
        action = #selector(showMenu)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    /// 摆在底行时要多宽。🔴 别用 `sizeToFit()` 量：它连高度一起改小，摆位时宽度没变就不会再设 frame，
    /// 文字留在缩小后的框里、比旁边的模型菜单高出一截（2026-10-27 用户截图里的「7%」偏上就是这个）。
    var preferredWidth: CGFloat { ceil(intrinsicContentSize.width) }

    func update(_ usage: AgentContextUsage, compact: (() -> Void)?, canCompact: Bool) {
        guard let short = usage.shortText, let detail = usage.detailText else { return }
        let k = "\(usage.used)/\(usage.size)\u{1}\(compact != nil)\u{1}\(canCompact)"
        guard k != key else { return }
        key = k
        // 字号同模型菜单（callout）；数字等宽，变了宽度不跳；颜色显式 labelColor（无边框按钮不设颜色会画得很淡）
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize, weight: .regular)
        attributedTitle = NSAttributedString(string: short, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        setAccessibilityLabel(detail)
        toolTip = detail
        let menu = NSMenu()
        menu.autoenablesItems = false   // 「压缩上下文」回答中要灰掉，不能交给自动校验
        let info = NSMenuItem(title: detail, action: nil, keyEquivalent: "")
        info.isEnabled = false
        menu.addItem(info)
        if let compact {
            menu.addItem(.separator())
            let i = ClosureMenuItem(L("Compact Context"), action: compact)
            i.subtitle = L("Replace the conversation so far with a summary to free up context.")
            i.isEnabled = canCompact
            menu.addItem(i)
        }
        menuToShow = menu
    }

    /// 菜单贴着按钮下沿弹出（同底行那两个下拉菜单）。
    @objc private func showMenu() {
        menuToShow.popUp(positioning: nil, at: NSPoint(x: 0, y: isFlipped ? bounds.height + 2 : -2), in: self)
    }
}

// MARK: - 输入区

/// 输入区：一个圆角框，上面是待发图片，中间多行输入，下面一行「附件 / 模式 …… 模型 / 占用 / 发送」。
/// **回车发送，⇧回车 / ⌥回车换行**；🔴 输入法组字时的回车是上屏，不是发送（中文用户，必须）。
/// 默认约三行高，随内容长高，到上限后框内滚动。图片文件直接拖到框上、或 ⌘V 粘贴图片也能附上。
@MainActor
final class AgentComposerView: NSView, NSTextViewDelegate {
    private let chat: AgentChat
    private let strip = NSStackView()
    private let stripScroll = NSScrollView()
    private let textScroll = NSScrollView()
    private let textView = ComposerTextView()
    private let placeholder = NSTextField(labelWithString: "")
    private let attach = NSButton()
    private let modeMenu = NSPopUpButton(frame: .zero, pullsDown: true)
    private let configMenu = NSPopUpButton(frame: .zero, pullsDown: true)
    private let usageView = AgentUsageView()
    private let send = NSButton()
    private var textHeight: CGFloat = 56
    /// 「值变了才重建」用的快照（同 `AgentChatNSView`）：两个下拉菜单动辄几十项，
    /// 而流式回复每个碎片都会叫一次 `refresh()`。
    private var attachmentKey: [UUID] = []
    private var modeKey: String?
    private var configKey: String?
    private var sendKey: String?
    /// `@` 提及（`ACP-AGENT-PLAN.md §8`）：候选浮窗、正在输入的那个 `@…` 的范围、
    /// 这次弹出时取的候选（一次弹出只取一次，打字只重新过滤）、按 Esc 关掉的是哪个 `@`（它不再自己弹出来）、
    /// 以及已经选进输入框的文件（发送时还留在正文里的才附上）。
    private let mentionPopup = AgentMentionPopup()
    private var mentionRange: NSRange?
    private var mentionCandidates: [AgentMention]?
    private var dismissedMentionAt: Int?
    private var pickedMentions: [AgentMention] = []
    /// 对齐到了 `chat.composerRevision` 的哪一次（几个标签共用一份草稿，`AgentChat.setComposer`）。
    private var seenRevision = -1
    private var syncBag = Set<AnyCancellable>()

    init(chat: AgentChat) {
        self.chat = chat
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.cgColor
        layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
        strip.spacing = 8
        stripScroll.documentView = strip
        stripScroll.drawsBackground = false
        stripScroll.hasHorizontalScroller = false
        textView.isRichText = false
        textView.font = .systemFont(ofSize: NSFont.systemFontSize)
        textView.drawsBackground = false
        textView.delegate = self
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 5
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.onSend = { [weak self] in self?.returnPressed() }
        textView.onKey = { [weak self] in self?.handleMentionKey($0) ?? false }
        textView.onPasteImage = { [weak self] in self?.pasteImages(from: $0) ?? false }
        mentionPopup.onPick = { [weak self] in self?.pickMention($0) }
        textScroll.documentView = textView
        textScroll.drawsBackground = false
        textScroll.hasVerticalScroller = true
        textScroll.autohidesScrollers = true
        placeholder.textColor = .placeholderTextColor   // 系统给占位字的颜色（同 NSTextField 的占位字）
        attach.image = NSImage(systemSymbolName: "photo.badge.plus", accessibilityDescription: L("Attach Images…"))
        attach.imagePosition = .imageOnly
        attach.isBordered = false
        attach.contentTintColor = .labelColor
        attach.toolTip = L("Attach Images…")
        attach.target = self
        attach.action = #selector(attachTapped)
        for p in [modeMenu, configMenu] {
            p.isBordered = false
            p.font = .preferredFont(forTextStyle: .callout)
        }
        modeMenu.toolTip = L("How the agent asks before running tools")
        configMenu.toolTip = L("Model")
        send.bezelStyle = .circular
        send.imagePosition = .imageOnly
        send.target = self
        send.action = #selector(sendTapped)
        usageView.isHidden = true
        for v in [stripScroll, textScroll, placeholder, attach, modeMenu, configMenu, usageView, send] as [NSView] { addSubview(v) }
        registerForDraggedTypes([.fileURL])
        // 新开的标签：接着别的标签里没发出去的字
        adoptDraft()
        // 别的标签改了草稿：看得见的输入框当场跟上（同一工作区并排开着的两扇窗口都看得见）；
        // 后台标签的等切过来时再装（`AgentChatNSView.catchUp`）
        chat.composerChanged
            .sink { [weak self] who in
                guard let self, who != ObjectIdentifier(self),
                      !self.isHiddenOrHasHiddenAncestor, self.window?.isSelectedTab == true else { return }
                self.adoptDraft()
            }
            .store(in: &syncBag)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override var isFlipped: Bool { true }

    func focus() { window?.makeFirstResponder(textView) }

    /// 把共用草稿装进输入框（别的标签改过才装）。组字中不动，免得把输入法正在上屏的字冲掉。
    func adoptDraft() {
        guard seenRevision != chat.composerRevision, !textView.hasMarkedText() else { return }
        seenRevision = chat.composerRevision
        guard textView.string != chat.composerDraft || pickedMentions != chat.composerMentions else { return }
        closeMention()
        textView.string = chat.composerDraft
        textView.setSelectedRange(NSRange(location: (chat.composerDraft as NSString).length, length: 0))
        pickedMentions = chat.composerMentions
        textChanged()
    }

    /// 输入框里的字改了：记进共用草稿，别的标签切过来时照它装。
    private func publishDraft() {
        chat.setComposer(textView.string, mentions: pickedMentions, from: self)
        seenRevision = chat.composerRevision
    }

    /// 待发图片缩略图的边长（正方形，2026-09-24 从 56 收小；悬停预览、单击看原图）。
    static let thumbHeight: CGFloat = 44

    var preferredHeight: CGFloat {
        10 + (chat.attachments.isEmpty ? 0 : Self.thumbHeight + 8) + textHeight + 8 + 26 + 8
    }

    // MARK: 刷新

    func refresh() {
        // 别处放进来的一句话（习题「让 Agent 批改」）：输入框里已有字就接在后面
        if let d = chat.draftRequest {
            chat.draftRequest = nil
            pickedMentions += chat.draftMentions   // 排队的话退回来时带着它的 `@` 文件
            chat.draftMentions = []
            let has = !textView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            textView.string = has ? textView.string + "\n" + d : d
            textDidChange(Notification(name: NSText.didChangeNotification))
            window?.makeFirstResponder(textView)
        }
        // 侧栏「在 Agent 中引用」（`ACP-AGENT-PLAN.md §11`）：插到光标处，前面不是空白就补一个空格
        if !chat.mentionRequest.isEmpty {
            let ms = chat.mentionRequest
            chat.mentionRequest = []
            insertMentions(ms)
        }
        refreshAttachments()
        placeholder.isHidden = !textView.string.isEmpty
        textView.isEditable = chat.sessionId != nil
        attach.isEnabled = chat.sessionId != nil
        refreshModeMenu()
        refreshConfigMenu()
        refreshUsage()
        refreshSendButton()
        needsLayout = true
    }

    /// 上下文占用：Agent 报了才显示（新会话 / 发了压缩命令都会先收起，见 `AgentContextUsage`）。
    private func refreshUsage() {
        guard let u = chat.usage, u.percent != nil else { usageView.isHidden = true; return }
        usageView.isHidden = false
        let compact: (() -> Void)? = chat.compactCommand == nil ? nil : { [weak self] in self?.chat.compact() }
        usageView.update(u, compact: compact, canCompact: chat.phase == .idle)
    }

    /// 待发图片。缩略图只在这排图片真的变了时重建；显隐与占位文字每次都要落实
    /// （它俩管着输入框怎么摆位，漏一次空的图片条就白占一条缩略图的高度）。
    private func refreshAttachments() {
        defer {
            stripScroll.isHidden = chat.attachments.isEmpty
            let hint = chat.phase == .running ? L("Press Return to send after this reply…")
                : !chat.handoffs.isEmpty ? L("Say what to do next with this context…")
                : chat.attachments.isEmpty ? String(format: L("Ask %@…"), chat.agentName)
                : L("Ask about the image…")
            if placeholder.stringValue != hint { placeholder.stringValue = hint }
        }
        let ids = chat.attachments.map(\.id)
        guard ids != attachmentKey else { return }
        attachmentKey = ids
        for v in strip.arrangedSubviews { strip.removeArrangedSubview(v); v.removeFromSuperview() }
        for img in chat.attachments {
            let thumb = AgentImageThumbView(image: img, side: Self.thumbHeight)
            let remove = ClosureButton { [weak self] in self?.chat.removeAttachment(img.id) }
            // 移除钮压在缩略图左上角：系统的 xmark.circle.fill，白叉 + 深色半透明圆底，
            // 白底的截图上也看得清（原先右上角那颗 mini 圆钮在白图上几乎看不见，2026-09-24 用户报）
            let symbol = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
                .applying(.init(paletteColors: [.white, NSColor.black.withAlphaComponent(0.6)]))
            remove.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: L("Remove"))?
                .withSymbolConfiguration(symbol)
            remove.imagePosition = .imageOnly
            remove.isBordered = false
            remove.toolTip = L("Remove")
            let holder = NSView()
            thumb.translatesAutoresizingMaskIntoConstraints = false
            remove.translatesAutoresizingMaskIntoConstraints = false
            holder.addSubview(thumb)
            holder.addSubview(remove)
            NSLayoutConstraint.activate([
                thumb.leadingAnchor.constraint(equalTo: holder.leadingAnchor),
                thumb.trailingAnchor.constraint(equalTo: holder.trailingAnchor),
                thumb.topAnchor.constraint(equalTo: holder.topAnchor),
                thumb.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
                remove.leadingAnchor.constraint(equalTo: thumb.leadingAnchor, constant: 2),
                remove.topAnchor.constraint(equalTo: thumb.topAnchor, constant: 2),
                remove.widthAnchor.constraint(equalToConstant: 16),
                remove.heightAnchor.constraint(equalToConstant: 16),
            ])
            strip.addArrangedSubview(holder)
        }
    }

    /// 发送 / 停止。
    private func refreshSendButton() {
        let key = "\(chat.phase)\u{1}\(canSend)"
        guard key != sendKey else { return }
        sendKey = key
        if chat.phase == .running {
            send.image = NSImage(systemSymbolName: "stop.fill", accessibilityDescription: L("Stop"))
            send.toolTip = L("Stop")
            send.keyEquivalent = "."
            send.keyEquivalentModifierMask = .command
            send.isEnabled = true
        } else {
            send.image = NSImage(systemSymbolName: "arrow.up", accessibilityDescription: L("Send"))
            send.toolTip = L("Send")
            send.keyEquivalent = ""
            send.isEnabled = canSend
        }
        send.bezelColor = .controlAccentColor
        needsLayout = true
    }

    private func refreshModeMenu() {
        modeMenu.isHidden = chat.modes.isEmpty
        guard !chat.modes.isEmpty else { return }
        let key = chat.modes.map(\.id).joined(separator: "\u{1}") + "\u{2}" + (chat.currentMode ?? "")
        guard key != modeKey else { return }
        modeKey = key
        let menu = NSMenu()
        let cur = chat.modes.first { $0.id == chat.currentMode }.map(AgentMenus.modeInfo)
        let head = NSMenuItem(title: cur?.name ?? L("Mode"), action: nil, keyEquivalent: "")
        head.image = NSImage(systemSymbolName: cur?.icon ?? "hand.raised", accessibilityDescription: nil)
        menu.addItem(head)
        for m in chat.modes {
            let info = AgentMenus.modeInfo(m)
            let i = ClosureMenuItem(info.name) { [weak self] in self?.chat.setMode(m.id) }
            i.subtitle = info.detail
            i.state = m.id == chat.currentMode ? .on : .off
            menu.addItem(i)
        }
        modeMenu.menu = menu
    }

    private func refreshConfigMenu() {
        let selects = chat.configs.filter { if case .select = $0.kind { return true } else { return false } }
        let model = selects.first { $0.id == "model" } ?? selects.first
        guard let model, case .select(let current, let options) = model.kind else { configMenu.isHidden = true; return }
        configMenu.isHidden = false
        let key = chat.configs.map { item in
            switch item.kind {
            case .select(let cur, let opts): return "\(item.id)=\(cur)/\(opts.count)"
            case .toggle(let on): return "\(item.id)=\(on)"
            }
        }.joined(separator: "\u{1}")
        guard key != configKey else { return }
        configKey = key
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: options.first { $0.value == current }?.name ?? current, action: nil, keyEquivalent: ""))
        for item in chat.configs {
            switch item.kind {
            case .select(let cur, let opts):
                let header = NSMenuItem(title: item.name, action: nil, keyEquivalent: "")
                header.isEnabled = false
                menu.addItem(header)
                for o in opts {
                    let i = ClosureMenuItem(o.name) { [weak self] in self?.chat.setConfig(item.id, value: o.value) }
                    i.state = o.value == cur ? .on : .off
                    i.indentationLevel = 1
                    menu.addItem(i)
                }
            case .toggle(let on):
                let i = ClosureMenuItem(item.name) { [weak self] in self?.chat.setConfig(item.id, flag: !on) }
                i.state = on ? .on : .off
                menu.addItem(i)
            }
        }
        configMenu.menu = menu
    }

    // MARK: 布局

    override func layout() {
        super.layout()
        let b = bounds
        var y: CGFloat = 10
        if !stripScroll.isHidden {
            stripScroll.frame = NSRect(x: 12, y: y, width: b.width - 24, height: Self.thumbHeight)
            strip.frame = NSRect(origin: .zero, size: strip.fittingSize)
            y += Self.thumbHeight + 8
        }
        textScroll.frame = NSRect(x: 12 - 5, y: y, width: b.width - 24 + 10, height: textHeight)
        // 🔴 文字视图至少和输入区一样高（2026-11-13 用户报「输入框很难激活，激活区域小」）：它只有内容那么高，
        // 空的时候就一行，下面那一大块是滚动视图自己的空白，点上去不进输入态
        let visible = textScroll.contentSize
        if textView.minSize.height != visible.height { textView.minSize = NSSize(width: 0, height: visible.height) }
        if textView.frame.height < visible.height - 0.5 {
            textView.setFrameSize(NSSize(width: visible.width, height: visible.height))
        }
        placeholder.frame = NSRect(x: 12, y: y, width: b.width - 24, height: 18)
        let rowY = b.height - 8 - 26
        attach.frame = NSRect(x: 10, y: rowY, width: 26, height: 26)
        send.frame = NSRect(x: b.width - 12 - 28, y: rowY - 1, width: 28, height: 28)
        // 占用紧挨着发送钮，按原宽摆（就几个字），两个下拉菜单再分剩下的
        var right = send.frame.minX - 6
        if !usageView.isHidden {
            let w = usageView.preferredWidth
            usageView.frame = NSRect(x: right - w, y: rowY, width: w, height: 26)
            right = usageView.frame.minX - 4
        }
        // 两个下拉菜单分「附图」与「占用 / 发送」之间的宽度：放得下按原宽；放不下一起收窄（标题自动省略号截断），
        // 太窄就先让模式菜单让位——各按原宽摆会叠在一起（2026-09-19 用户报面板变窄后挤成一团）
        let left = attach.frame.maxX + 4
        let avail = max(0, right - left)
        let gap: CGFloat = 4
        modeMenu.sizeToFit()
        configMenu.sizeToFit()
        let wantM = modeMenu.isHidden ? 0 : modeMenu.frame.width
        let wantC = configMenu.isHidden ? 0 : configMenu.frame.width
        var wM = wantM, wC = wantC
        if wantM + wantC + (wantM > 0 && wantC > 0 ? gap : 0) > avail {
            if wantM > 0, wantC > 0 {
                wC = min(wantC, max(avail * 0.55, avail - wantM - gap))
                wM = avail - gap - wC
                if wM < 48 { wM = 0; wC = min(wantC, avail) }   // 太窄：模式菜单先不显示
            } else {
                wM = min(wantM, avail)
                wC = min(wantC, avail)
            }
        }
        let modeShown = wM > 0
        modeMenu.alphaValue = modeShown ? 1 : 0
        modeMenu.frame = NSRect(x: left, y: rowY, width: modeShown ? wM : 0, height: 26)
        configMenu.frame = NSRect(x: right - wC, y: rowY, width: wC, height: 26)
    }

    // MARK: 输入

    func textDidChange(_ notification: Notification) {
        textChanged()
        updateMention()
        publishDraft()
    }

    /// 字变了之后的摆位：占位字、发送键、随内容长高。
    private func textChanged() {
        placeholder.isHidden = !textView.string.isEmpty
        send.isEnabled = chat.phase == .running || canSend
        // 随内容长高：约三行起步，最多 200，超出框内滚
        textView.layoutManager?.ensureLayout(for: textView.textContainer!)
        let used = textView.layoutManager?.usedRect(for: textView.textContainer!).height ?? 0
        let h = min(200, max(56, used + 4))
        if abs(h - textHeight) > 0.5 {
            textHeight = h
            superview?.needsLayout = true
        }
    }

    func textViewDidChangeSelection(_ notification: Notification) { updateMention() }

    func textDidEndEditing(_ notification: Notification) { closeMention() }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { closeMention() }   // 子窗口挂在旧窗口上，得先摘掉
        super.viewWillMove(toWindow: newWindow)
    }

    // MARK: @ 提及

    /// 光标前正在输入 `@…` 就弹出 / 刷新候选，否则收起。组字中（输入法还没上屏）先不动。
    private func updateMention() {
        guard !textView.hasMarkedText() else { return }
        let sel = textView.selectedRange()
        // 斜杠命令：整段话以 `/` 开头、光标还在命令名里 → 候选是 Agent 报上来的命令（没报过就不弹，照样能手打）
        if textView.isEditable, let win = textView.window, sel.length == 0, !chat.commands.isEmpty,
           let hit = AgentSlash.activeQuery(in: textView.string as NSString, caret: sel.location) {
            if dismissedMentionAt == hit.range.location { return }
            dismissedMentionAt = nil
            mentionRange = hit.range
            let list = AgentSlash.rank(chat.commands, query: hit.query).map { c in
                AgentMention(kind: .command, id: "/" + c.name, name: "/" + c.name,
                             detail: [c.description, c.hint ?? ""].filter { !$0.isEmpty }.joined(separator: "  "), uri: "")
            }
            // 一个都不中、或者已经把唯一那条完整打出来了：收起（回车就该是发送，不是再「选」一遍）
            guard !list.isEmpty, !(list.count == 1 && list[0].name == "/" + hit.query) else { mentionPopup.hide(); return }
            let anchor = textView.firstRect(forCharacterRange: NSRange(location: 0, length: 0), actualRange: nil)
            mentionPopup.show(list, anchor: anchor, parent: win)
            return
        }
        guard textView.isEditable, let win = textView.window, sel.length == 0,
              let hit = AgentMentionMatch.activeQuery(in: textView.string as NSString, caret: sel.location) else {
            closeMention()
            return
        }
        if dismissedMentionAt == hit.range.location { return }
        dismissedMentionAt = nil
        if mentionCandidates == nil || mentionRange?.location != hit.range.location {
            mentionCandidates = chat.mentionProvider()
        }
        mentionRange = hit.range
        let list = AgentMentionMatch.rank(mentionCandidates ?? [], query: hit.query)
        guard !list.isEmpty else { mentionPopup.hide(); return }
        let anchor = textView.firstRect(forCharacterRange: NSRange(location: hit.range.location, length: 0),
                                        actualRange: nil)
        mentionPopup.show(list, anchor: anchor, parent: win)
    }

    private func closeMention() {
        mentionPopup.hide()
        mentionRange = nil
        mentionCandidates = nil
        dismissedMentionAt = nil
    }

    /// 候选开着时，输入框把这几个键交给候选：↑↓（及 ⌃P / ⌃N）选、回车 / Tab 确认、Esc 关掉。
    private func handleMentionKey(_ event: NSEvent) -> Bool {
        guard mentionPopup.isShown else { return false }
        let ctrl = event.modifierFlags.contains(.control)
        let ch = event.charactersIgnoringModifiers ?? ""
        switch event.keyCode {
        case 125: mentionPopup.move(1); return true
        case 126: mentionPopup.move(-1); return true
        case 36, 76, 48:
            if let m = mentionPopup.selectedItem { pickMention(m) }
            return true
        case 53:
            let at = mentionRange?.location
            closeMention()
            dismissedMentionAt = at
            return true
        default:
            if ctrl, ch == "n" { mentionPopup.move(1); return true }
            if ctrl, ch == "p" { mentionPopup.move(-1); return true }
            return false
        }
    }

    /// 把 `@查询` 换成 `@文件名 `（走 `insertText`，能撤销），记下这个文件，发送时附上。
    private func pickMention(_ m: AgentMention) {
        guard let r = mentionRange, NSMaxRange(r) <= (textView.string as NSString).length else { closeMention(); return }
        closeMention()
        window?.makeFirstResponder(textView)
        if m.kind == .command {   // 斜杠命令：换成 `/命令名 `，后面接着写参数；它不是引用，不记进 pickedMentions
            textView.insertText(m.name + " ", replacementRange: r)
            return
        }
        textView.insertText(m.token + " ", replacementRange: r)
        pickedMentions.append(m)
        publishDraft()   // `insertText` 那一下已经记过字，选进来的文件这时才加上
    }

    /// 别处送来的引用（侧栏右键）：在光标处插 `@名字 `（几样之间空一格），记下它们，发送时照 `@` 选的一样附上。
    /// 直接改字串而不走 `insertText`：会话还没建好时输入框不可编辑，`insertText` 会被拒。
    private func insertMentions(_ ms: [AgentMention]) {
        let s = textView.string as NSString
        var r = textView.selectedRange()
        if r.location == NSNotFound || NSMaxRange(r) > s.length { r = NSRange(location: s.length, length: 0) }
        var piece = ms.map(\.token).joined(separator: " ") + " "
        if r.location > 0, let prev = UnicodeScalar(s.character(at: r.location - 1)),
           !CharacterSet.whitespacesAndNewlines.contains(prev) { piece = " " + piece }
        textView.string = s.replacingCharacters(in: r, with: piece)
        textView.setSelectedRange(NSRange(location: r.location + (piece as NSString).length, length: 0))
        pickedMentions += ms
        textDidChange(Notification(name: NSText.didChangeNotification))
        window?.makeFirstResponder(textView)
    }

    /// 有字、有会话、空闲或正在回答（回答中发 = 排队，`AgentChat.queued`）。
    private var canSend: Bool {
        (chat.phase == .idle || chat.phase == .running) && chat.sessionId != nil
            && !textView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 回车：有字就发（回答中 = 排队）。🔴 回答中输入框空着按回车什么都不做——原先回车和按钮走同一个
    /// `sendTapped`，回答中一回车就把回答停了（用户 2026-10-27：「不能必需打断才能发消息」）。停止只走按钮 / ⌘.。
    private func returnPressed() {
        guard canSend else { return }
        sendText()
    }

    /// 按钮：回答中是「停止」，否则是「发送」。
    @objc private func sendTapped() {
        if chat.phase == .running { chat.cancel(); return }
        guard canSend else { return }
        sendText()
    }

    private func sendText() {
        let text = textView.string
        chat.send(text, mentions: AgentMention.stillReferenced(pickedMentions, in: text))
        pickedMentions = []
        closeMention()
        textView.string = ""
        textDidChange(Notification(name: NSText.didChangeNotification))
    }

    @objc private func attachTapped() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        let done: (NSApplication.ModalResponse) -> Void = { [weak self] r in
            if r == .OK { self?.chat.attachFiles(panel.urls) }
        }
        if let w = window { panel.beginSheetModal(for: w, completionHandler: done) } else { panel.begin(completionHandler: done) }
    }

    // 图片文件拖到框上 = 附上
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { imageURLs(sender).isEmpty ? [] : .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = imageURLs(sender)
        guard !urls.isEmpty else { return false }
        chat.attachFiles(urls)
        return true
    }
    private func imageURLs(_ info: NSDraggingInfo) -> [URL] { Self.imageURLs(info.draggingPasteboard) }

    private static func imageURLs(_ pb: NSPasteboard) -> [URL] {
        let urls = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        return urls.filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }
    }

    /// ⌘V：剪贴板里是图片就挂到输入框上（同附件按钮），否则返回 false 照常粘文字。怎么认见 `AgentPaste`。
    private func pasteImages(from pb: NSPasteboard) -> Bool {
        guard chat.sessionId != nil else { return false }
        let urls = Self.imageURLs(pb)
        switch AgentPaste.classify(types: (pb.types ?? []).map(\.rawValue), imageFileCount: urls.count) {
        case .imageFiles:
            chat.attachFiles(urls)
            return true
        case .bitmap(let type):
            guard let data = pb.data(forType: NSPasteboard.PasteboardType(type)) else { return false }
            chat.attachPasted(data)
            return true
        case .text:
            return false
        }
    }

    // 点框里空白处也进输入态
    override func mouseDown(with event: NSEvent) { focus() }

    /// 占位提示文字盖在输入区上面：点它等于点输入区（不然点在提示字上进不了输入态）。
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if hit === placeholder { return textView }
        return hit
    }
}

/// 输入框：回车发送；⇧ / ⌥ 回车换行；组字中（有 marked text）回车交给输入法上屏。
final class ComposerTextView: NSTextView {
    var onSend: () -> Void = {}
    /// 先给宿主看一眼（`@` 候选开着时要截 ↑↓ / 回车 / Tab / Esc）；返回 true = 已处理。组字中不问。
    var onKey: (NSEvent) -> Bool = { _ in false }
    /// 粘贴前先给宿主看剪贴板：是图片就由它挂成附件（返回 true），否则照常粘文字。
    var onPasteImage: (NSPasteboard) -> Bool = { _ in false }

    override func paste(_ sender: Any?) {
        if isEditable, onPasteImage(.general) { return }
        super.paste(sender)
    }

    /// 纯文本输入框只认文字类型，剪贴板里只有图片时右键菜单的「粘贴」会是灰的；有位图就放行。
    /// （编辑菜单那一项由 `MenuActions` 管，本来就一直可点。）
    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)), isEditable,
           AgentPaste.bitmapType(in: (NSPasteboard.general.types ?? []).map(\.rawValue)) != nil { return true }
        return super.validateUserInterfaceItem(item)
    }

    override func keyDown(with event: NSEvent) {
        if !hasMarkedText(), onKey(event) { return }
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        if isReturn, !hasMarkedText(), event.modifierFlags.intersection([.shift, .option]).isEmpty {
            onSend()
            return
        }
        super.keyDown(with: event)
    }
}
