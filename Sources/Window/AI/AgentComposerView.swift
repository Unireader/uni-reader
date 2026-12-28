import ACPModel
import AppKit
import Combine
import UniCore
import UniformTypeIdentifiers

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
                      !self.isHiddenOrHasHiddenAncestor, self.isInFrontTab else { return }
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
        // 左侧已有独立的模式菜单时，不再在右侧配置菜单里重复列 mode（agy / Qwen / Claude 同时报 modes 与 configOptions.mode）
        let visible = chat.modes.isEmpty ? chat.configs : chat.configs.filter { $0.id != "mode" }
        let selects = visible.filter { if case .select = $0.kind { return true } else { return false } }
        let model = selects.first { $0.id == "model" } ?? selects.first
        guard let model, case .select(let current, let options) = model.kind else { configMenu.isHidden = true; return }
        configMenu.isHidden = false
        let key = visible.map { item in
            switch item.kind {
            case .select(let cur, let opts): return "\(item.id)=\(cur)/\(opts.count)"
            case .toggle(let on): return "\(item.id)=\(on)"
            }
        }.joined(separator: "\u{1}")
        guard key != configKey else { return }
        configKey = key
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: options.first { $0.value == current }?.name ?? current, action: nil, keyEquivalent: ""))
        for item in visible {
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

#if DEBUG
extension AgentComposerView {
    /// 界面测试：输入框本身（打字用 `insertText`，同用户敲字走的路）。
    var selfTestTextView: NSTextView { textView }
    var selfTestModeMenu: NSMenu? { modeMenu.menu }
    var selfTestConfigMenu: NSMenu? { configMenu.menu }
}
#endif
