import AppKit
import Combine
import PDFKit
import UniCore
import UniformTypeIdentifiers
import UniStore
import UniSync
import UniSyncClient

/// 阅读窗的工具栏：item 定义与工厂、按状态刷新、工具栏动作、弹出面板（清理方案 T18 / WC C2 从 ReaderWindowController 拆出）。
extension ReaderWindowController {
    // MARK: - 工具栏
    //
    // 🔴 **每枚按钮一个独立 item，分组靠 `.space` 断开**，不用 `NSToolbarItemGroup`：group 在
    // 「自定工具栏…」面板里是一整块、拆不开，而用户 2026-09-01 明确要的是一枚一枚能增删
    // （「一整个巨大的组！而不是一个一个（或者小组）」）。Tahoe 会把相邻的图标 item 自动粘成一个
    // 玻璃胶囊，正好用来表达四组：缩放 | 去哪儿 | 这一篇怎么读 | 另开一块。
    // **唯一的例外是缩放那三枚**（2026-09-07 用户改主意：「调整为固定（不可拆分）组」），见 `zoomGroup`。
    //
    // 🔴 **item id 沿用 SwiftUI 时期那套**（`zoom.out`…`inspector`）：系统按 id 记住用户摆好的
    // 工具栏，改 id 等于那一枚变成「新按钮」弹回默认位，用户白摆。
    //
    // ✅ 迁移的直接收益：这份 allowed 清单是我们自己写的——空格类只报一次（AppKit 惯例）、
    // 也不会混进 SwiftUI 那两个每次启动都变的 UUID 项。为此写的那两层兜底
    // （`ToolbarDelegateFilter` 去重代理、`ToolbarCustomizationEnabler` 的 KVO/didUpdate 双保险）
    // 已随 M3 删除——`allowsUserCustomization` 现在没人会把它拍回 false。

    private enum ToolID {
        static let addPDF = NSToolbarItem.Identifier("sidebar.addPDF")
        static let workspace = NSToolbarItem.Identifier("sidebar.workspace")
        /// 缩放三枚合成的**固定组**，见 `zoomGroup(_:)` 上那段红线。
        /// 🔴 raw value 仍是老的 `zoom.out`（**不是**笔误）：换 id 等于旧位置作废。
        static let zoom = NSToolbarItem.Identifier("zoom.out")
        static let contents = NSToolbarItem.Identifier("nav.contents")
        static let jumpBack = NSToolbarItem.Identifier("nav.back")
        static let jumpHistory = NSToolbarItem.Identifier("nav.history")
        static let ocr = NSToolbarItem.Identifier("doc.ocr")
        static let canvas = NSToolbarItem.Identifier("doc.canvas")
        static let night = NSToolbarItem.Identifier("doc.night")
        static let reference = NSToolbarItem.Identifier("aux.reference")
        static let tablet = NSToolbarItem.Identifier("aux.tablet")
        static let agent = NSToolbarItem.Identifier("aux.agent")
        static let search = NSToolbarItem.Identifier("search")
        static let inspector = NSToolbarItem.Identifier("inspector")
    }

    func makeToolbar() -> NSToolbar {
        let tb = NSToolbar(identifier: "reader")
        tb.delegate = self
        tb.displayMode = .iconOnly
        tb.allowsUserCustomization = true      // 🔴 这个开关现在是我们的了，没人会把它拍回去
        tb.autosavesConfiguration = true
        return tb
    }

    /// 🔴 **补插后加的 item**：`autosavesConfiguration` 存下来的是**用户当时**那份清单，后来新增的
    /// default item 不会自己冒出来——用户得先去「自定工具栏…」点恢复默认才看得见（2026-09-01
    /// 加回「加书 / 工作区菜单」两枚时踩到：它们在 default 清单里，屏幕上却没有）。
    /// 这里只补「配置里确实没有」的那几枚，用户主动拖走的不会被硬塞回来（拖走 = 配置里也没有，
    /// 但那是用户的选择——所以只在**第一次**引入某枚时补，靠 UserDefaults 记一笔）。
    func adoptNewToolbarItems() {
        guard let tb = window?.toolbar else { return }
        let key = "toolbarAdopted.reader"
        var adopted = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        var index = 1   // 紧跟在 toggleSidebar 之后
        for id in [ToolID.addPDF, ToolID.workspace] where !adopted.contains(id.rawValue) {
            adopted.insert(id.rawValue)
            if !tb.items.contains(where: { $0.itemIdentifier == id }) {
                tb.insertItem(withItemIdentifier: id, at: min(index, tb.items.count))
            }
            index += 1
        }
        // Agent（2026-09-19 加）：接在平板 / 参考窗后面；都被拖走了就放到弹性空白前
        // （同一天加的网页 AI 按钮 `aux.consult` 随网页 AI 删了：老配置里存着它的，系统拿不到这一项就跳过）
        for id in [ToolID.agent] where !adopted.contains(id.rawValue) {
            adopted.insert(id.rawValue)
            guard !tb.items.contains(where: { $0.itemIdentifier == id }) else { continue }
            let ids = tb.items.map(\.itemIdentifier)
            let at = [ToolID.agent, ToolID.tablet, ToolID.reference].lazy
                .compactMap { ids.lastIndex(of: $0) }.first.map { $0 + 1 }
                ?? ids.firstIndex(of: .flexibleSpace) ?? ids.count
            tb.insertItem(withItemIdentifier: id, at: at)
        }
        // Inspector 分界（2026-09-20 加，Inspector 改真分栏后必需）：插在 Inspector 开关前面。
        // 不补的话，`autosavesConfiguration` 存下来的老清单里没有它，搜索框照旧铺到 Inspector 上方。
        let sep = NSToolbarItem.Identifier.inspectorTrackingSeparator
        if !adopted.contains(sep.rawValue) {
            adopted.insert(sep.rawValue)
            if !tb.items.contains(where: { $0.itemIdentifier == sep }) {
                let ids = tb.items.map(\.itemIdentifier)
                tb.insertItem(withItemIdentifier: sep, at: ids.lastIndex(of: ToolID.inspector) ?? ids.count)
            }
        }
        UserDefaults.standard.set(Array(adopted), forKey: key)
    }

    /// 🔴 **`.sidebarTrackingSeparator` 不能省**：它是「侧栏区 ↔ 内容区」的分界，工具栏靠它知道
    /// 哪些 item 属于侧栏那一侧。少了它，侧栏开关会被当成普通 item 排到内容区里去
    /// （2026-09-01 用户实测：「左侧边栏按钮跑右边去了」）。
    /// 🔴 右边同理，**`.inspectorTrackingSeparator` 也不能省**（2026-09-20 用户实测）：Inspector 改成真分栏后
    /// 少了它，工具栏不知道「内容区 ↔ Inspector」的分界在哪，搜索框会一路铺到 Inspector 上方去。
    /// 它后面那枚 Inspector 开关就是 Inspector 那一段自己的工具栏（Xcode 右上角同款）。
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, ToolID.addPDF, ToolID.workspace, .sidebarTrackingSeparator,
         ToolID.zoom, .space,
         ToolID.contents, ToolID.jumpBack, ToolID.jumpHistory, .space,
         ToolID.ocr, ToolID.canvas, ToolID.night, .space,
         ToolID.reference, ToolID.tablet, .space,
         ToolID.agent,
         .flexibleSpace, ToolID.search, .inspectorTrackingSeparator, ToolID.inspector]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, ToolID.addPDF, ToolID.workspace, .sidebarTrackingSeparator,
         .space, .flexibleSpace,
         ToolID.zoom,
         ToolID.contents, ToolID.jumpBack, ToolID.jumpHistory,
         ToolID.ocr, ToolID.canvas, ToolID.night,
         ToolID.reference, ToolID.tablet, ToolID.agent,
         ToolID.search, .inspectorTrackingSeparator, ToolID.inspector]
    }

    /// Inspector 那枚钉死不许移除：它是笔记/目录/信息整个面板的唯一入口，拖丢了用户找不回来。
    func toolbarImmovableItemIdentifiers(_ toolbar: NSToolbar) -> Set<NSToolbarItem.Identifier> {
        [ToolID.inspector]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch id {
        case ToolID.addPDF:
            return button(id, L("Open PDF…"), "plus", #selector(addPDF))
        case ToolID.workspace:
            let it = NSMenuToolbarItem(itemIdentifier: id)
            it.label = L("Workspace")
            it.paletteLabel = L("Workspace")
            it.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
            it.menu = workspaceMenu()
            workspaceItem = it
            workspaceSymbol = "folder"   // 新建的这一枚挂的就是它；是镜像的话下一次刷新会换
            return it
        case ToolID.zoom:
            return zoomGroup(id)
        case ToolID.contents:
            return popoverButton(id, L("Contents"), "list.bullet.indent", #selector(showContents(_:)))
        case ToolID.jumpBack:
            return button(id, L("Back to Previous Position"), "arrow.uturn.backward", #selector(jumpBack))
        case ToolID.jumpHistory:
            return toggleButton(id, L("Jump History"), "clock.arrow.circlepath", #selector(toggleJumpHistory))
        case ToolID.ocr:
            return popoverButton(id, L("Text Recognition (OCR)"), "text.viewfinder", #selector(showOCR(_:)))
        case ToolID.canvas:
            return toggleButton(id, L("Canvas Mode"), "arrow.left.and.right.square", #selector(toggleCanvas))
        case ToolID.night:
            nightSymbol = "moon.fill"   // 同工作区那枚：记下新建时挂的图标
            return toggleButton(id, L("Night Mode"), "moon.fill", #selector(toggleNight))
        case ToolID.reference:
            return toggleButton(id, L("Reference Window"), "rectangle.on.rectangle", #selector(toggleReference))
        case ToolID.tablet:
            return popoverButton(id, L("Tablet"), "wifi", #selector(showTablet(_:)))
        case ToolID.agent:
            return toggleButton(id, L("Agent Panel"), "sparkles", #selector(toggleAgentPanel(_:)))
        case ToolID.inspector:
            return button(id, L("Inspector"), "sidebar.right", #selector(inspectorToggled))
        case ToolID.search:
            let it = NSSearchToolbarItem(itemIdentifier: id)
            it.label = L("Find in Document")
            it.paletteLabel = L("Find in Document")
            it.searchField.target = self
            it.searchField.action = #selector(searchChanged(_:))
            it.searchField.sendsWholeSearchString = false
            it.searchField.sendsSearchStringImmediately = true   // 边打边搜（会话内自带 250ms 防抖）
            searchItem = it
            return it
        default:
            return nil
        }
    }

    private func button(_ id: NSToolbarItem.Identifier, _ label: String,
                        _ symbol: String, _ sel: Selector) -> NSToolbarItem {
        ToolbarItems.button(id, label, symbol, target: self, action: sel)
    }

    /// 缩放三枚 = **一个不可拆分的 `NSToolbarItemGroup`**（2026-09-07 用户拍板）。
    ///
    /// 🔴 这是上面「每枚一个独立 item」那条原则**故意留的唯一例外**：缩小 / 实际大小 / 放大
    /// 语义上是一件事的三档，没人会只留其中一枚。做成 group 后「自定工具栏…」面板里它就是
    /// 一整块——只能整组拖走、整组拖回，拆不开。
    /// 🔴 **group 的 id 复用旧的 `zoom.out`**：`autosavesConfiguration` 存的是 id 清单，换新 id
    /// 等于这一枚变「新按钮」弹回默认位。沿用 `zoom.out` 后，老配置里的 `zoom.actual` / `zoom.in`
    /// 因为不在 allowed 清单里被系统丢掉，group 正好落在原来那三枚的位置上。
    /// 🔴 `controlRepresentation = .expanded`：`.automatic` 会在窄窗口里把整组塌成一枚下拉菜单，
    /// 缩放是高频动作，不能藏进二级菜单。
    /// ⚠️ 带 view 的 item 拿不到 `validateToolbarItem`（见 `toggleButton` 那条），group 走不走这条
    /// 校验只能真机看——所以启禁两边都写：这里留 `validateToolbarItem` 的分支，
    /// `refreshToolbarStates` 里再显式推一次 `isEnabled`。
    private func zoomGroup(_ id: NSToolbarItem.Identifier) -> NSToolbarItemGroup {
        let specs = [(L("Zoom Out"), "minus.magnifyingglass"),
                     (L("Actual Size"), "1.magnifyingglass"),
                     (L("Zoom In"), "plus.magnifyingglass")]
        let images = specs.map {
            NSImage(systemSymbolName: $0.1, accessibilityDescription: $0.0) ?? NSImage()
        }
        let g = NSToolbarItemGroup(itemIdentifier: id, images: images,
                                  selectionMode: .momentary, labels: specs.map(\.0),
                                  target: self, action: #selector(zoomSegment(_:)))
        g.label = L("Zoom")
        g.paletteLabel = L("Zoom")
        g.controlRepresentation = .expanded
        for (sub, spec) in zip(g.subitems, specs) { sub.toolTip = spec.0 }
        zoomItem = g
        return g
    }

    /// 开关型按钮（画板 / 夜间 / 参考窗 / 跳转历史窗）。
    ///
    /// 🔴 **必须用 `pushOnPushOff` 让系统画选中背景**：只换 SF Symbol 的 fill 变体那点差别
    /// 根本看不出来（2026-09-01 用户报「Canvas Mode 的 toggle 看不出来了」）。
    /// 🔴 而且这类 item **拿不到 `validateToolbarItem`**——AppKit 对带 view 的 item 不走那条校验，
    /// 状态得我们自己推（见 `refreshToolbarStates`）。
    private func toggleButton(_ id: NSToolbarItem.Identifier, _ label: String,
                              _ symbol: String, _ sel: Selector) -> NSToolbarItem {
        ToolbarItems.viewButton(id, label, symbol, target: self, action: sel, toggle: true)
    }

    /// 把开关型按钮的按下态刷成当前状态。挂在几条现成的信号上：标签/会话的任何变化
    /// （`tabs.objectWillChange`，画板模式就在里面）、参考窗开合、以及 `UserDefaults`
    /// （夜间模式是 `@AppStorage`，内容层和菜单都可能改它）。
    ///
    /// 🔴 **每一处都只在值真变了时才写**（2026-09-19 用户报：内置面板滑入结束时整排工具栏按钮闪）。
    /// 这个函数跟着会话的每次变化跑（翻页 / 缩放 / 适配宽度），而给工具栏 item 换图标、改 `isHidden`、
    /// 改启用状态，哪怕是同一个值也可能让工具栏重排一遍。图标尤其如此：每次 `NSImage(systemSymbolName:)`
    /// 都是新对象，系统没法知道它和原来那张一样。
    func refreshToolbarStates() {
        guard let items = window?.toolbar?.items else { return }
        let night = NightMode.isOn
        // 缩放组：group 走不走 `validateToolbarItem` 不好赌，这里显式推一次（两边同一个条件）。
        if let g = zoomItem {
            let on = session.pdf != nil
            if g.isEnabled != on { g.isEnabled = on }
            for sub in g.subitems where sub.isEnabled != on { sub.isEnabled = on }
        }
        func setState(_ btn: NSButton, _ on: Bool) {
            let s: NSControl.StateValue = on ? .on : .off
            if btn.state != s { btn.state = s }
        }
        for it in items {
            guard let btn = it.view as? NSButton else { continue }
            switch it.itemIdentifier {
            case ToolID.canvas:
                setState(btn, session.canvasMode)
                // 画板模式是 PDF 页边的功能：笔记 / 画板 / 习题等没有 PDF 的标签上灰掉
                let on = session.pdf != nil
                if btn.isEnabled != on { btn.isEnabled = on }
            case ToolID.night:
                setState(btn, night)
                let symbol = night ? "sun.max.fill" : "moon.fill"
                if nightSymbol != symbol {
                    nightSymbol = symbol
                    btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                }
            case ToolID.ocr:
                // 带 view 的按钮不走 `validateToolbarItem`，状态自己推：没有 PDF 的标签上灰掉
                let on = session.pdf != nil
                if btn.isEnabled != on { btn.isEnabled = on }
            case ToolID.contents:
                let on = session.pdf != nil || tabs.tab.noteRef != nil
                if btn.isEnabled != on { btn.isEnabled = on }
            case ToolID.reference: setState(btn, refWindow.isOpen)
            case ToolID.jumpHistory: setState(btn, jumpPanel.isOpen)
            case ToolID.agent:
                let p = AgentPanelModel.shared
                // 设置里关掉了就不显示（自定工具栏里仍在，打开后原位回来）
                if it.isHidden == p.enabled {
                    it.isHidden = !p.enabled
                }
                setState(btn, inspectorItem?.isCollapsed == false && inspectorVC?.currentTab == .agent)
            default: break
            }
        }
        // 工作区菜单那枚：标题/图标跟着当前工作区走（镜像换个图标就够了——用户要的是
        // 「一眼认出这不是硬盘上那份」，不是一段说明）。
        let tip = workspace.name.isEmpty ? L("Workspace") : workspace.name
        if workspaceItem?.toolTip != tip { workspaceItem?.toolTip = tip }
        let wsSymbol = workspace.isServerWorkspace ? "server.rack"
            : workspace.isMirror ? "externaldrive.badge.timemachine" : "folder"
        if let item = workspaceItem, workspaceSymbol != wsSymbol {
            workspaceSymbol = wsSymbol
            item.image = NSImage(systemSymbolName: wsSymbol, accessibilityDescription: nil)
        }
    }
    /// 上面两枚按钮此刻挂着的图标名（判断「真变了没有」用；新建的 `NSImage` 之间没法比）。

    /// 要弹面板的三枚（目录 / OCR / 平板）得自带一个 `NSButton` 当 view —— `NSPopover` 必须锚在
    /// 一个真实的 view 上，而标准 `NSToolbarItem` 不把它内部那个按钮交出来。
    /// ⚠️ 外观因此可能与相邻的标准 item 略有出入（Tahoe 的玻璃胶囊怎么处理带 view 的 item，
    /// 只能真机看）；若不一致，退路是把这三个面板改成浮在阅读区上的层（同跳转历史窗）。
    private func popoverButton(_ id: NSToolbarItem.Identifier, _ label: String,
                               _ symbol: String, _ sel: Selector) -> NSToolbarItem {
        ToolbarItems.viewButton(id, label, symbol, target: self, action: sel)
    }

    // MARK: 工具栏动作

    /// 整组共用一个 action，按 `selectedIndex` 分派（`.momentary` 下它就是刚点的那一格）。
    @objc private func zoomSegment(_ sender: NSToolbarItemGroup) {
        guard let r = readerPane?.readerView else { return }
        switch sender.selectedIndex {
        case 0: r.commandZoom(factor: 1 / 1.25)
        case 1: r.commandZoomActual()
        case 2: r.commandZoom(factor: 1.25)
        default: break
        }
    }
    /// 工具栏「返回」：网页标签里先走网页自己的历史（网页顶上那条的后退 / 前进 2026-11-28 去掉了，统一用这里），走到头再走窗口的历史。
    @objc private func jumpBack() { readerPane?.navigate(back: true) }
    @objc private func toggleJumpHistory() { jumpPanel.toggle() }
    @objc private func toggleCanvas() { tabs.tab.toggleCanvasMode() }
    @objc private func inspectorToggled() { toggleInspector() }

    @objc private func toggleNight() { NightMode.toggle() }

    @objc func toggleReference() {
        if refWindow.isOpen { refWindow.close() }
        else { refWindow.open(preferring: tabs.tab.docID, workspace: workspace) }
    }

    /// 参考窗独立窗口的开合（见 `observeToolbarStates` 里那条订阅）。
    func syncRefWindow(open: Bool, mode: RefWindowMode) {
        guard open, mode == .window else { dismissRefWindow(); return }
        if refWindowController == nil {
            refWindowController = RefWindowController(
                model: refWindow, workspace: workspace, app: app,
                currentDocID: { [weak self] in self?.tabs.tab.docID },
                onGotoMain: { [weak self] page in self?.session.jump(page: page, frac: 0, kind: .list) })
        }
        refWindowController?.show(attachedTo: window)
    }
}

extension ReaderWindowController {
    // MARK: 弹出面板

    @objc private func showContents(_ sender: NSButton) {
        if tabs.tab.noteRef != nil {
            let vc = NoteTOCPanelController(tabs: tabs, workspace: workspace)
            vc.onPicked = { [weak self] in self?.panels.close() }
            present(vc, from: sender)
            return
        }
        let vc = TOCPanelController(tabs: tabs)
        vc.onPicked = { [weak self] in self?.panels.close() }
        present(vc, from: sender)
    }

    @objc private func showOCR(_ sender: NSButton) {
        present(OCRPanelController(tabs: tabs), from: sender)
    }

    @objc private func showTablet(_ sender: NSButton) {
        present(ServerPanelController(server: app.server), from: sender)
    }

    /// 一次只开一个面板：再点同一枚就是关掉（与 SwiftUI `.popover(isPresented:)` 的手感一致）。
    ///
    /// 位置不对时先看这行日志（`touch ~/Library/Logs/UniReader-ws.log` 开）：锚点 view 到底在不在
    /// 窗口层级里、它在窗口坐标里的矩形是什么。**「面板跑到很高的地方」的两种成因完全不同**——
    /// 边选错了（上下颠倒）看 `翻转=`，锚点本身就不对（比如 AppKit 没用我们这个 view）看 `窗口内=`。
    private func present(_ vc: NSViewController, from view: NSView) {
        panels.toggle(from: view) {
            let p = PopoverToggle.popover(for: vc)
            let inWindow = view.superview?.convert(view.frame, to: nil) ?? .zero
            DiagLog.ws("popover 锚点：bounds=\(view.bounds) 窗口内=\(inWindow)"
                  + " 翻转=\(view.isFlipped) 尺寸=\(p.contentSize)"
                  + " 屏幕高=\(view.window?.screen?.frame.height ?? -1)"
                  + " 窗口frame=\(view.window?.frame ?? .zero)")
            return p
        }
    }

    /// 校验 + **顺带刷新图标**：AppKit 每轮事件循环都会调它，正好用来让那几枚开关型按钮的图标
    /// 跟着状态走（夜间的日月、画板的实心/空心、参考窗的开合），不必再各挂一条订阅。
    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        let s = session
        switch item.itemIdentifier {
        case ToolID.contents:
            return s.pdf != nil || tabs.tab.noteRef != nil   // 笔记标签：目录 = `#` 标题
        case ToolID.zoom, ToolID.ocr:
            return s.pdf != nil
        case ToolID.jumpBack:
            return tabs.canGoBack || readerPane?.webCanGoBack == true   // 跨标签的窗口历史 + 网页标签里网页自己的历史
        case ToolID.jumpHistory:
            return s.pdf != nil
        // 画板 / 夜间 / 参考窗 / 跳转历史这几枚是带 view 的开关，**不走这条校验**，
        // 状态由 `refreshToolbarStates` 推（见那里的红线）。
        case ToolID.search:
            // 搜索词可能被别处改（换标签会 clearSearch），同步回输入框——但**正在输入时不碰**，
            // 否则每轮校验都把光标顶掉。
            let query = readerPane?.searchQuery ?? s.searchQuery
            if let f = searchItem?.searchField, f.currentEditor() == nil,
               f.stringValue != query {
                f.stringValue = query
            }
            return s.pdf != nil || tabs.tab.noteRef != nil
        default:
            return true
        }
    }
}
