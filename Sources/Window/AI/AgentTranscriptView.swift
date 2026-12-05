import AppKit
import Combine
import UniCore

/// 对话记录滚动条的几何打点。**默认关**，同 `mcpLog` 的做法用文件开关：
/// ```
/// touch ~/Library/Logs/UniReader-agent-scroll.log    # 开启
/// rm    ~/Library/Logs/UniReader-agent-scroll.log    # 关闭
/// ```
/// 排「拖完分隔条竖滚动条不见了」这类问题用：每次对齐滚动位置记一行几何，
/// 看得出内容高 / 视口高 / 滚动条状态三者是不是对得上。
enum AgentScrollLog {
    static let url = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Logs/UniReader-agent-scroll.log")

    static func write(_ s: String) {
        guard let h = try? FileHandle(forWritingTo: url) else { return }   // 文件不在 = 没开
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: Data("\(Date.now.formatted(date: .omitted, time: .standard)) \(s)\n".utf8))
    }
}

/// Agent 面板的对话记录（2026-12-05 从 `AgentChatNSView` 拆出，清理方案第 51 项）：自己管滚动视图与里面那排条目视图——
/// 按条目 id 增量更新、长对话分段建视图（往上翻再往前补，贴着底往下说时从顶上摘）、没贴底时钉住视口里最上面那条。
/// 面板每次刷新把条目交过来（`update`）；建条目视图默认用 `AgentItemViews`，测试换成固定高度的空视图来测这里的算法
/// （`Tests/UniReaderTests/AgentTranscriptTests.swift`）。
@MainActor
final class AgentTranscriptView: NSScrollView {
    /// 对话记录滚到哪（切标签时从上一个标签抄过来，见 `ReaderWindowController.ChromeSnapshot`）。
    struct ScrollPosition: Equatable {
        /// 贴着底（回答往下长时跟着走）。
        var stickBottom: Bool
        /// 没贴底时：视口里最上面露出来的那条，与它的顶离视口顶的距离。
        var anchorItem: UUID?
        var offset: CGFloat
    }

    /// 一次 `update` 做了什么。
    struct UpdateResult: Equatable {
        /// 这排视图动过。
        var moved: Bool
        /// 条目只在末尾追加（同一段对话往下说）；否则是换了一段（新对话 / 回放完 / 清空）。
        var appended: Bool
        /// 顶上摘掉了一截视图（`trimTop`）。
        var trimmed: Bool
    }

    private let stack = FlippedStackView()
    /// 回答中排在最后的转圈。
    let spinner = NSProgressIndicator()
    private let makeView: @MainActor (AgentItem) -> NSView
    private let updateView: @MainActor (NSView, AgentItem.Kind, AgentItem.Kind) -> Bool

    /// 上次交过来的全部条目（不论建没建视图）。
    private(set) var items: [AgentItem] = []
    /// 正在回放：Agent 把整段历史一条条推过来，这时一条视图都不建。
    private var loading = false
    private var itemViews: [UUID: (kind: AgentItem.Kind, view: NSView)] = [:]
    /// 上次刷新时的全部条目 id。
    private var order: [UUID] = []
    /// 只有 `items[shownFrom...]` 建了视图：长对话先建最后一段，往上翻到离顶不足一屏再往前补一段
    /// （`AgentTranscript.windowStart`）；贴着底往下说、攒多了再从顶上摘（`trimTop`）。
    private(set) var shownFrom = 0
    private var earlierQueued = false
    /// 没贴底时钉住的那条（视口里最上面露出来的条目）与它离视口顶的距离：它上面补进新条目、
    /// 或上面的正文排完版变高时，照这个把滚动位置挪回去，眼前的内容不跳。
    private var anchor: (view: NSView, offset: CGFloat)?
    /// 我们自己在挪滚动位置（不是用户在滚）：这时别重新取钉住的条目。
    private var adjustingScroll = false
    /// 正文高度最后一次变化之后等这么久，再看上面是不是不足一屏、要不要往前补（高度是排完版异步报回来的，
    /// 刚建出来每条只有一行高，当场判断会把整段对话一口气全补出来）。
    private var settleTimer: Timer?
    /// 此刻是不是贴着底（用户自己往上翻过就不是了）。正文高度是 Markdown 排完版才报回来的，
    /// 那时再按几何去判断已经晚了，所以滚动时就记下来。
    private(set) var stickBottom = true
    private var bottomQueued = false
    private var purgeWork: DispatchWorkItem?
    private var bag = Set<AnyCancellable>()

    init(makeView: @escaping @MainActor (AgentItem) -> NSView = AgentItemViews.make,
         updateView: @escaping @MainActor (NSView, AgentItem.Kind, AgentItem.Kind) -> Bool = AgentItemViews.update) {
        self.makeView = makeView
        self.updateView = updateView
        super.init(frame: .zero)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
        documentView = stack
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.widthAnchor.constraint(equalTo: contentView.widthAnchor).isActive = true
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.publisher(for: NSView.boundsDidChangeNotification, object: contentView)
            .sink { [weak self] _ in self?.noteScrolled() }
            .store(in: &bag)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    /// 这排视图（测试看）。
    var arrangedViews: [NSView] { stack.arrangedSubviews }
    /// 某条条目的视图（没建就是 nil）。
    func view(for id: UUID) -> NSView? { itemViews[id]?.view }

    /// 🔴 尺寸变了（拖 Inspector 分隔条 / 改窗口大小）也得让滚动视图重新判断一次：内容高度不一定跟着变
    /// （正文没重排就没人报高度），而它自己不会重算——表现就是拖完滚动条不见了（AGENTS.md 里记着这条；2026-09-21 又踩一次）。
    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { keepBottom() }
    }

    // MARK: 刷新

    /// 按条目 id 增量更新（流式回复每个碎片只改最后一条，别整段重建）。`running` = 回答中（最后排一个转圈）。
    ///
    /// 🔴 **别每次刷新都把整排视图拆下来再装回去**（2026-09-21 用户实测「回答太多会卡顿」的根因）：
    /// `NSStackView` 每增删一个 arranged subview 都要重建一整串间距 / 对齐约束，回答越长这排视图越多，
    /// 而流式期间每个碎片都来一次——于是越说越卡。这里先算出这排视图**应该**是什么样，
    /// 再只动第一处不一样的位置往后那一段；最常见的情况（只是最后一条回复又长了一段）一动不动。
    @discardableResult
    func update(items newItems: [AgentItem], loading isLoading: Bool, running: Bool) -> UpdateResult {
        items = newItems
        loading = isLoading
        // 回放中：Agent 把整段历史一条条推过来，这时一条视图都不建（长对话大半用不上），回放完再只建最后一段。
        if isLoading {
            if !order.isEmpty || !itemViews.isEmpty { clear() }
            return UpdateResult(moved: false, appended: false, trimmed: false)
        }
        let ids = items.map(\.id)
        // 条目只在末尾追加 = 同一段对话往下说；否则是换了一段（新对话 / 回放完 / 清空）。
        // 上次一条都没有也算换了一段：回放完第一次刷新就是这样，要从最后一段建起。
        let appended = !order.isEmpty && ids.count >= order.count && Array(ids.prefix(order.count)) == order
        let resetAt: Date? = appended ? nil : Date()
        if !appended {
            let keep = Set(ids)
            for (id, v) in itemViews where !keep.contains(id) { v.view.removeFromSuperview(); itemViews.removeValue(forKey: id) }
            shownFrom = AgentTranscript.windowStart(items, before: ids.count, budget: AgentTranscript.initialBudget)
            anchor = nil
        }
        shownFrom = min(shownFrom, ids.count)
        // 贴着底往下说：顶上远处的旧条目视图摘掉，这排视图不许越攒越多。要在下面算这排视图之前摘，
        // 摘完 stack 里剩下的正好是新序列的开头，`applyViews` 才不会把整排拆了重装。
        let trimmed = appended && trimTop()
        var views: [NSView] = []
        views.reserveCapacity(ids.count - shownFrom + 1)
        // 🔴 这一轮新建的条目视图。宽度约束**必须等它进了 stack 再激活**：约束两端要有共同祖先，
        // 刚 `make` 出来的视图还没有父视图，当场激活 = Auto Layout 抛异常、进程 abort
        // （2026-09-21 实测，一点历史对话就崩）。
        var fresh: [NSView] = []
        for item in items[shownFrom...] {
            if let cur = itemViews[item.id], cur.kind == item.kind {
                views.append(cur.view)
            } else if let cur = itemViews[item.id], updateView(cur.view, cur.kind, item.kind) {
                // 流式：同一条回复 / 思考又长了一段，就地换文字，别重建视图（见 `AgentMarkdownView`）
                itemViews[item.id] = (item.kind, cur.view)
                views.append(cur.view)
            } else {
                itemViews[item.id]?.view.removeFromSuperview()
                let v = makeItemView(item)
                views.append(v)
                fresh.append(v)
            }
        }
        if running {
            views.append(spinner)
            spinner.startAnimation(nil)
        } else {
            spinner.stopAnimation(nil)
        }
        let moved = applyViews(views)
        // 进了 stack 才有共同祖先，这时才能激活（只在新建时加一次：重排时视图仍是子视图，约束还在）。
        // `superview` 那道判断是保险：没进去就跳过——宽度不对总好过整个 App 挂掉。
        for v in fresh where v.superview != nil { activateWidth(v) }
        order = ids
        if let t0 = resetAt, shownFrom > 0 {
            agentLog(String(format: "对话记录 %d 条，先建最后 %d 条，%.0fms",
                            ids.count, ids.count - shownFrom, Date().timeIntervalSince(t0) * 1000))
        }
        // 🔴 **用户自己往上翻过就别再把他拽回底下**：原来只要条目数组变了就无条件滚到底，
        // 而回答期间新条目（工具调用 / 新一段回复）不断冒出来，表现就是「回答时根本滚不上去」
        // （2026-09-21 用户实测）。只有换了一段对话（回放 / 新对话）才强制回底。
        if !appended {
            DispatchQueue.main.async { [weak self] in self?.scrollToBottom() }
            armSettle()   // 最后一段要是没有会报高度的正文（全是工具调用这类），也得看一眼满不满一屏
        } else if moved || trimmed {
            // 顶上摘掉了一截：当场回底，等下一拍再滚，中间那一帧眼前的内容会往上跳一下
            if trimmed { syncScroll() }
            keepBottom()   // 这排视图变了 = 内容高度会变，滚动条得重新判断（滚不滚由 `stickBottom` 定）
        }
        return UpdateResult(moved: moved, appended: appended, trimmed: trimmed)
    }

    /// 条目视图宽 = 这排的宽减去左右边距。
    private func activateWidth(_ v: NSView) {
        v.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -28).isActive = true
    }

    /// 贴着底往下说的时候，把顶上远处的旧条目视图摘掉（往上翻时 `loadEarlier` 照常补回来）。
    ///
    /// 🔴 **这排视图不能只增不减**（2026-10-10 采样：Agent 连着记了几个钟头笔记，主线程被约束求解占满、整窗卡）：
    /// 整个窗口共用一个约束引擎，条目视图越多，每来一条新条目（一次工具调用一来一回就是好几次刷新）要重新求解的规模越大，
    /// 离屏实测（原来套三层 `NSStackView` 的工具调用条目）40 条时追加一条 26ms、200 条 630ms；条目拍平之后
    /// （`AgentRowView`）200 条也还要 15ms，照样不能无限攒。打开时只建最后一段（`windowStart`），之后往下说的
    /// 也得按同一个分量收着：建了视图的那段超过 `liveBudget` 就从顶上摘，最后 `initialBudget` 那段不动，
    /// 而且只摘离视口顶两屏以外的——`loadEarlierIfNeeded` 是不足一屏就补，留两屏才不会摘了马上又补回来。
    /// 用户往上翻着（没贴底）不摘：眼前的内容不能动，等回到底再摘。
    /// - Returns: 摘过。
    private func trimTop() -> Bool {
        guard stickBottom, shownFrom < items.count else { return false }
        let live = items[shownFrom...].reduce(0) { $0 + AgentTranscript.weight($1.kind) }
        guard live > AgentTranscript.liveBudget else { return false }
        let keepFrom = AgentTranscript.windowStart(items, before: items.count, budget: AgentTranscript.initialBudget)
        let clip = contentView
        let limit = clip.bounds.minY - 2 * clip.bounds.height
        var to = shownFrom
        while to < keepFrom, let v = itemViews[items[to].id]?.view, v.superview === stack, v.frame.maxY < limit {
            to += 1
        }
        guard to > shownFrom else { return false }
        for item in items[shownFrom..<to] { itemViews.removeValue(forKey: item.id)?.view.removeFromSuperview() }
        agentLog("对话记录顶上摘掉 \(to - shownFrom) 条视图（前面共 \(to) 条没建）")
        shownFrom = to
        return true
    }

    /// 给一条条目建视图并登记（正文排完版报高度时让对话记录重新对齐滚动位置）。还没进 stack，宽度约束由调用方进了再加。
    private func makeItemView(_ item: AgentItem) -> NSView {
        let v = makeView(item)
        if let md = v as? AgentMarkdownView { md.onHeightChange = { [weak self] in self?.keepBottom() } }
        if let d = v as? AgentDisclosureView { d.markdown?.onHeightChange = { [weak self] in self?.keepBottom() } }
        if let u = v as? AgentUserMessageView { u.markdown?.onHeightChange = { [weak self] in self?.keepBottom() } }
        if let p = v as? AgentPlanView { p.onHeightChange = { [weak self] in self?.keepBottom() } }
        itemViews[item.id] = (item.kind, v)
        return v
    }

    /// 回放开始：旧对话的视图全部摘掉。
    private func clear() {
        for (_, v) in itemViews { v.view.removeFromSuperview() }
        itemViews.removeAll()
        order = []
        shownFrom = 0
        anchor = nil
    }

    /// 视口顶离对话记录顶不足一屏、前面还有没建的条目：下一拍往前补一段。
    private func loadEarlierIfNeeded() {
        guard shownFrom > 0, !earlierQueued, !loading, !isHidden, window != nil, !isHiddenOrHasHiddenAncestor else { return }
        let clip = contentView
        guard clip.bounds.minY < clip.bounds.height else { return }
        earlierQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.earlierQueued = false
            self.loadEarlier()
        }
    }

    /// 在最上面补建更早的一段。直接插到这排视图的最前面（不走 `applyViews`：
    /// 它从第一处不同往后整排重装，开头一变等于全部拆了重装）。
    func loadEarlier() {
        guard shownFrom > 0, !loading, shownFrom <= items.count else { return }
        let t0 = Date()
        // 钉住眼前最上面那条：补进来的条目和它们之后排完版长高，都不许把它推走（贴底时由贴底管）
        if !stickBottom, anchor == nil { anchor = topVisibleItem() }
        let from = AgentTranscript.windowStart(items, before: shownFrom, budget: AgentTranscript.earlierBudget)
        var fresh: [NSView] = []
        for (k, item) in items[from..<shownFrom].enumerated() {
            let v = itemViews[item.id]?.view ?? makeItemView(item)
            stack.insertArrangedSubview(v, at: k)
            fresh.append(v)
        }
        // 同 `update`：进了 stack 再激活宽度约束
        for v in fresh where v.superview != nil { activateWidth(v) }
        shownFrom = from
        agentLog(String(format: "对话记录往前补 %d 条（还剩 %d 条没建），%.0fms",
                        fresh.count, from, Date().timeIntervalSince(t0) * 1000))
        syncScroll()
        armSettle()   // 补进来的要是没有会报高度的正文，同样得再看一眼
    }

    /// 视口里最上面露出来的那条，与它的顶离视口顶的距离。
    private func topVisibleItem() -> (view: NSView, offset: CGFloat)? {
        let top = contentView.bounds.minY
        for v in stack.arrangedSubviews where v.frame.maxY > top {
            return (v, v.frame.minY - top)
        }
        return nil
    }

    /// 把这排视图摆成 `views`：从第一处不一样的位置往后重装，前面原样不动。
    /// - Returns: 真的动过（调用方据此决定要不要重新对齐滚动位置）。
    private func applyViews(_ views: [NSView]) -> Bool {
        let current = stack.arrangedSubviews
        var k = 0
        while k < current.count, k < views.count, current[k] === views[k] { k += 1 }
        guard k < current.count || k < views.count else { return false }
        let keep = Set(views.map(ObjectIdentifier.init))
        for v in current[k...] {
            stack.removeArrangedSubview(v)
            // 不再要的（被替换掉的条目视图、停下来的转圈）才真的摘掉
            if !keep.contains(ObjectIdentifier(v)) { v.removeFromSuperview() }
        }
        for v in views[k...] { stack.addArrangedSubview(v) }
        return true
    }

    // MARK: 滚动位置

    var scrollPosition: ScrollPosition {
        if stickBottom { return ScrollPosition(stickBottom: true, anchorItem: nil, offset: 0) }
        guard let a = anchor ?? topVisibleItem(),
              let id = itemViews.first(where: { $0.value.view === a.view })?.key else {
            return ScrollPosition(stickBottom: true, anchorItem: nil, offset: 0)
        }
        return ScrollPosition(stickBottom: false, anchorItem: id, offset: a.offset)
    }

    /// 照另一个标签的滚动位置摆：贴底就回底；否则把那条（还没建视图就往前补到它）钉回原来离视口顶的距离。
    func apply(_ p: ScrollPosition) {
        if p.stickBottom {
            stickBottom = true
            anchor = nil
            scrollToBottom()
            return
        }
        guard let id = p.anchorItem, let idx = items.firstIndex(where: { $0.id == id }) else { return }
        while shownFrom > idx {
            let before = shownFrom
            loadEarlier()
            if shownFrom == before { break }
        }
        guard let v = itemViews[id]?.view, v.superview === stack else { return }
        stickBottom = false
        anchor = (v, p.offset)
        syncScroll()
    }

    /// 滚动（或改窗口大小）之后记一下还在不在底上。
    private func noteScrolled() {
        let clip = contentView
        stickBottom = clip.bounds.maxY >= stack.frame.height - 40
        guard !adjustingScroll else { return }   // 我们自己挪的：钉住的条目不变
        anchor = stickBottom ? nil : topVisibleItem()
        loadEarlierIfNeeded()                    // 用户往上翻到离顶不足一屏：马上往前补
        schedulePurge()
    }

    /// 滚动停下 1 秒后：滚出视口的正文释放排版缓存（Markdown 引擎一条约 240 KB → 21 KB；滚回来画的时候引擎自己重排，
    /// 短回复不到 1 ms）。对话记录里几百条时省下的是几十 MB。
    private func schedulePurge() {
        purgeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            for (_, entry) in self.itemViews {
                (entry.view as? AgentMarkdownView)?.purgeIfOffscreen()
                (entry.view as? AgentDisclosureView)?.markdown?.purgeIfOffscreen()
                (entry.view as? AgentUserMessageView)?.markdown?.purgeIfOffscreen()
            }
        }
        purgeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }

    /// 正文排完版高度变了（Markdown 渲染是异步报回来的）：本来贴着底就继续贴着，没贴底的也得让滚动视图重算一遍。
    /// 推到下一拍再做：这个回调是在排版过程中来的，当场 `layoutSubtreeIfNeeded` 等于在布局里再布局一次。
    func keepBottom() {
        armSettle()
        guard !bottomQueued else { return }
        bottomQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.bottomQueued = false
            self.syncScroll()
        }
    }

    /// 高度停止变化一会儿之后，再看上面是不是不足一屏（见 `settleTimer`）。
    private func armSettle() {
        settleTimer?.invalidate()
        guard shownFrom > 0 else { return }
        let t = Timer(timeInterval: 0.25, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.settleTimer = nil
                self?.loadEarlierIfNeeded()
            }
        }
        settleTimer = t
        RunLoop.main.add(t, forMode: .common)
    }

    /// 停手了（面板拖完分隔条 / 改完窗口大小、已按新尺寸摆好位）：没排的正文立刻按新宽度排完，再对一次滚动条。
    func finishResize() {
        for (_, entry) in itemViews {
            (entry.view as? AgentMarkdownView)?.flushNow()
            (entry.view as? AgentDisclosureView)?.markdown?.flushNow()
            (entry.view as? AgentUserMessageView)?.markdown?.flushNow()
        }
        syncScroll()
        keepBottom()   // 正文是排完版才异步报高度的，下一拍再对一次滚动条
    }

    /// 内容高度变了之后把滚动视图对齐：滚到该在的位置 + 重算滚动条。
    ///
    /// 🔴 **非重算不可**：正文高度是引擎排完版**异步**报回来的，那一刻滚动视图自己的 frame 没动，
    /// 它就不会重新 `tile`——竖滚动条停在上一次的判断上。表现是拖宽 Inspector（内容重排变矮）之后
    /// 滚动条整个消失，改一下窗口大小又回来（2026-09-20 用户实测）。
    func syncScroll(toBottom: Bool = false) {
        stack.layoutSubtreeIfNeeded()
        let clip = contentView
        let maxY = max(0, stack.frame.height - clip.bounds.height)
        adjustingScroll = true
        defer { adjustingScroll = false }
        if toBottom || stickBottom {
            clip.scroll(to: NSPoint(x: 0, y: maxY))
        } else if let a = anchor, a.view.superview === stack {
            // 没贴底：钉住的那条留在视口里原来的位置（它上面补进条目 / 排完版变高都不许把它推走）
            let y = min(maxY, max(0, a.view.frame.minY - a.offset))
            if abs(y - clip.bounds.origin.y) > 0.5 { clip.scroll(to: NSPoint(x: 0, y: y)) }
        } else if clip.bounds.origin.y > maxY {
            clip.scroll(to: NSPoint(x: 0, y: maxY))   // 内容变矮了，原来的位置已经超出去
        }
        // 🔴 **别手动调 `tile()`**：它会把系统 overlay 滚动条的布局搅乱——knob 变成一小块方块卡在角上，
        // 竖的横的都一样（2026-09-20 实测）。要让滚动条重新判断，标记 `needsLayout`，
        // 由 AppKit 在自己的布局周期里去 tile。
        needsLayout = true
        reflectScrolledClipView(clip)
        logGeometry(toBottom ? "回底" : "对齐")
    }

    func scrollToBottom() { syncScroll(toBottom: true) }

    /// 打一行几何（默认不开，见 `AgentScrollLog`）。
    func logGeometry(_ tag: String) {
        let clip = contentView
        let content = stack.frame.height, viewport = clip.bounds.height
        let panel = superview?.bounds.size ?? .zero
        AgentScrollLog.write("""
            \(tag) 面板\(Int(panel.width))×\(Int(panel.height)) 滚动视图\(Int(frame.width))×\
            \(Int(frame.height)) 视口\(Int(clip.bounds.width))×\(Int(viewport)) \
            内容高\(Int(content)) 该有竖条=\(content > viewport + 0.5) 竖条\
            \(verticalScroller == nil ? "无" : (verticalScroller!.isHidden ? "藏" : "显"))\
            宽\(Int(verticalScroller?.frame.width ?? 0)) 位置\(Int(clip.bounds.origin.y)) \
            贴底=\(stickBottom) 条目\(stack.arrangedSubviews.count)
            """)
    }
}
