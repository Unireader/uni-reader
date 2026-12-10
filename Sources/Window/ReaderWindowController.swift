import AppKit
import Combine
import PDFKit
import UniCore
import UniformTypeIdentifiers
import UniStore
import UniSync
import UniSyncClient

/// 本窗口的「外壳状态」——内容层要知道、但不属于任何模型的那几样。
///
/// 单独一个 `ObservableObject` 而不是塞进 `DocSession`：它是**窗口级**的（一扇窗一份），
/// 而会话是**标签级**的（一个标签一份）。阅读区要的 `isActiveWindow` 正是窗口级。
@MainActor
final class WindowChrome {
    @Published var isKeyWindow = false
}

/// 一扇阅读窗 = 一个 controller（方案 `archive/APPKIT-WINDOW-PLAN.md` §3）。
///
/// 它持有本窗口的 `WorkspaceManager`（同路径共享同一实例这条红线不变，仍走
/// `WorkspaceRegistry.acquire`）与 `TabsModel`，并负责：窗口生命周期、三段分栏、工具栏、
/// 菜单命令的认领、以及原先散在 `ContentView` 里的那批**窗口级动作**（开 PDF / 选工作区 / 重定位…）。
///
/// 🔴 `RootView` 那套「本窗口属于哪个工作区」的判定整体搬到了 `AppDelegate.openReaderWindow`——
/// 那里是同步的，不再有「body 求值 vs onAppear」的时序问题，`isStrayWindow` 连同它的四条判据
/// 一起删掉了（窗口只在我们调用时才建，没有凭空多出来的）。
@MainActor
final class ReaderWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate {

    let app: AppModel
    let workspace: WorkspaceManager
    let tabs: TabsModel
    let chrome = WindowChrome()

    /// 两个浮窗的窗口级状态（切标签不重建，正是它们要的）。
    let refWindow = RefWindowModel()
    let jumpPanel = JumpHistoryPanel()
    /// 参考窗的独立窗口形态（`refWindow.mode == .window` 且开着时才存在，关掉即销毁——
    /// 位置/尺寸靠 frame autosave 记，下次重建照旧）。
    var refWindowController: RefWindowController?
    /// 这扇阅读窗开着的 Markdown 笔记小窗（`NoteWindowController`，一篇一扇）。
    var noteWindows: [NoteWindowController] = []

    /// 窗口身份 = 它装的那个标签的 id（一个标签 = 一扇窗口，`TabsModel.tab` 建好就不换）。
    /// `WorkspaceRegistry` 的登记号（关窗时按它归还工作区实例）、MCP 的 `window_id`、Agent 面板的宿主都用它。
    /// 原来窗口、`TabsModel`、`DocSession` 各生成一个 UUID，与标签 id 一共四个身份、一一对应（清理方案 65.5 / `app-session.md` B21）。
    var windowId: UUID { tabs.tab.id }
    private var bag = Set<AnyCancellable>()
    /// 已结清过（见 `shutdown()`）。
    private var didShutdown = false

    private let splitVC = NSSplitViewController()
    /// 当前弹着的面板（目录/OCR/平板共用一个，一次只开一个）。
    /// 工具栏弹出的面板（一次只开一个，再点同一枚就关）。
    let panels = PopoverToggle()
    /// 搜索项（⌘F 要让它进入编辑态，校验时也要同步文本）。
    var searchItem: NSSearchToolbarItem?
    /// 工作区菜单项（标题要跟着工作区名走）。
    var workspaceItem: NSMenuToolbarItem?
    var zoomItem: NSToolbarItemGroup?
    // 下面几个界面对象由 `realizeChrome` 建；取值时先确保建过（后台标签被哪条路径先碰到就当场建）。
    private var sidebarItemStore: NSSplitViewItem!
    private var inspectorItemStore: NSSplitViewItem!
    var readerPaneStore: ReaderPaneController?
    var sidebarItem: NSSplitViewItem! {
        get { realizeChrome(); return sidebarItemStore }
        set { sidebarItemStore = newValue }
    }
    var inspectorItem: NSSplitViewItem! {
        get { realizeChrome(); return inspectorItemStore }
        set { inspectorItemStore = newValue }
    }
    /// 阅读窗格（AppKit）。
    var readerPane: ReaderPaneController? {
        get { realizeChrome(); return readerPaneStore }
        set { readerPaneStore = newValue }
    }

    var session: DocSession { tabs.tab.session }

    /// 夜间 / 工作区那两枚工具栏按钮此刻挂的图标名（同一个就别再换，换图标会让工具栏重排，见 `refreshToolbarStates`）。
    var nightSymbol: String?
    var workspaceSymbol: String?

    // MARK: - 建窗

    /// `lazyChrome`：后台标签（冷启动恢复的那一组里没选中的）只建壳——窗口、标题、标签模型；
    /// 侧栏 / 阅读窗格 / Inspector / 工具栏等第一次要显示时才建（`realizeChrome`，`NATIVE-TABS-PLAN.md §4`）。
    /// `initialFrame`：开成某扇窗口标签组里的新标签时传宿主的外框——建界面之前就摆成这个尺寸、不读存档的窗口位置
    /// （标签组的位置大小本来就统一；原先读存档要 60~70ms，还让刚建好的整个界面按另一个尺寸多排一遍版，2026-11-28 采样）。
    init(app: AppModel, workspace: WorkspaceManager, launchDocId: String?, lazyChrome: Bool = false,
         initialFrame: NSRect? = nil) {
        self.app = app
        self.workspace = workspace
        self.tabs = TabsModel(app: app, workspace: workspace)

        // 🔴 **`.fullSizeContentView` 不能省**：没有它，内容区从标题栏**下方**才开始，侧栏就被切在
        // 标题栏之下——2026-09-01 用户报的「侧边栏不是 macOS 新版本的（没顶到窗口顶部）」。
        // 现代侧栏（Finder/Mail 那样一路延伸到顶、标题栏浮在它上面）要三件齐备：这条 styleMask、
        // `NSSplitViewItem(sidebarWithViewController:)`（下面）、以及工具栏里的
        // `.sidebarTrackingSeparator`。内容的安全区由 AppKit 自动下推，SwiftUI 那边照旧遵守。
        let win = ReaderNSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 860),
                           styleMask: [.titled, .closable, .miniaturizable, .resizable,
                                       .fullSizeContentView],
                           backing: .buffered, defer: false)
        // 一个标签 = 一扇阅读窗口（`NATIVE-TABS-PLAN.md`）：同一工作区的阅读窗口归进同一组系统标签，
        // 不同工作区不混在一组（标签不跨工作区，同 `archive/MAC-TABS-PLAN.md` 的拍板）。
        win.tabbingMode = .preferred
        win.tabbingIdentifier = "UniReader.reader." + (workspace.folder?.standardizedFileURL.path ?? "")
        win.minSize = NSSize(width: 720, height: 480)
        // 🔴 **窗口后备存储用 sRGB，与页图（`PageBitmap`：sRGB + BGRX）同一个色彩空间**（2026-09-13 实测定）。
        // 默认值是所在显示器的 ICC（Color LCD / 外接屏各自一套）：一不相等，SwiftUI 显示每张页图都要经
        // `_SwiftUIProxyImage prepare → CA::Render::create_image_by_rendering` 用 CG 整张**重画一遍做色彩转换**——
        // 一张 2800px 页图除了我们的 mmap 缓冲，还多出 CA 副本 41.7MB + CG 给源图挂的转换缓存 43.7MB
        //（purgeable zone、非 volatile、不随页图释放，攒到 CG 自己的上限才丢）。平板驱动阅读区跟随时
        // 页图进出频繁，10 秒就攒出 600MB（用户报「连接设备后内存飙升」，`malloc_history` 抓到的栈）。
        // 两边同为 sRGB，CA 直接引用我们的缓冲：零副本、零转换、prepare-image 线程也不再烧 CPU；
        // 显示器色彩匹配由窗口服务器在合成时做（GPU），观感不变。对照实验记在 `docs/history/2026-09.md`（红线⑤，lint 规则 `window-srgb` 守）。
        win.colorSpace = .sRGB
        // 系统的窗口状态恢复照旧关掉：本 app 自己管着「上次开了哪些文档」（每个工作区的打开集 →
        // restoreTabs），系统再恢复一遍是重复的。迁移前这是 `.restorationBehavior(.disabled)`。
        win.isRestorable = false
        super.init(window: win)

        win.delegate = self
        if let f = initialFrame { win.setFrame(f, display: false) }   // 空窗口改尺寸很便宜：先摆好，界面只按它排一次
        // 先登记再建界面：建界面时就可能要查同工作区的其余标签（`WorkspaceWindows`）
        workspace.readers.register(self, app: app)
        if !lazyChrome { realizeChrome() }

        tabs.noteWindowObject(win)
        WorkspaceRegistry.shared.windowAppeared(for: workspace)   // 弹盘切副本时等着它出现的激活请求

        bindTitle()
        // 设置 ›「始终显示标签页栏」切换（后台标签也挂：每扇管自己那一组，见 `tabBarPreferenceMaybeChanged`）
        Prefs.changes(Self.alwaysShowTabBarKey)
            .sink { [weak self] in self?.tabBarPreferenceMaybeChanged() }
            .store(in: &bag)
        decideInitialContent(launchDocId: launchDocId)

        // ⚠️ `NSWindowController.shouldCascadeWindows` 默认 true，`showWindow` 时会**覆盖**
        // 我们刚恢复的位置（AppKit 文档原话：设了 frame 记忆就该把它关掉）。多开时的错位由
        // `AppDelegate.openReaderWindow` 自己做。
        shouldCascadeWindows = false
        // 开成标签组里的新标签：外框一开始就是宿主的（建界面不会再把它压小，见 `realizeChrome`）；独立的窗口照存档摆
        if initialFrame == nil { restoreFrame(win) }
        frameRestored = true
        // 切标签由 `ReaderTabGroups` 观察系统标签组、叫 `tabWillShow`；这里只兜一种情况：
        // 后台标签没被选中就直接上屏（把没选中的标签拖出去成了新窗口），上屏前界面还没建就先建
        win.beforeOrderIn = { [weak self] in self?.realizeChrome() }
        ReaderTabGroups.shared.track(win)
    }

    /// 界面建了没有（`realizeChrome`）。
    var chromeRealized = false


    /// 侧栏选中当场跟上本标签显示的内容（新开的标签装好内容后调：窗口先露面、内容后装，等订阅下一拍才同步的话，
    /// 那一行先不亮、过一下才亮——用户报「点了会闪烁一下」）。
    func syncSidebarSelectionNow() {
        guard chromeRealized else { return }
        (sidebarItem.viewController as? SidebarViewController)?.syncSelectionNow()
    }

    // MARK: 同组标签之间的窗口状态（`NATIVE-TABS-PLAN.md §3`）

    /// 侧栏 / Inspector 的开合与宽度、Inspector 当前页、侧栏的展开状态与滚动位置（存值不存对象：关掉的标签也要能留一份）。
    struct ChromeSnapshot {
        var sidebarCollapsed: Bool
        var sidebarWidth: CGFloat
        var inspectorCollapsed: Bool
        var inspectorWidth: CGFloat
        var inspectorTab: InspectorTab
        var sidebarState: SidebarViewController.ViewState?
        /// Agent 对话记录滚到哪（对话按工作区共用，滚动位置是各扇自己的视图状态，同侧栏滚动位置一样随切标签抄）。
        var agentScroll: AgentChatsView.ScrollSpot?
    }

    /// 这扇窗口眼下的窗口状态（界面还没建就没有）。
    func chromeSnapshot() -> ChromeSnapshot? {
        guard chromeRealized else { return nil }
        return ChromeSnapshot(sidebarCollapsed: sidebarItem.isCollapsed,
                              sidebarWidth: sidebarItem.viewController.view.frame.width,
                              inspectorCollapsed: inspectorItem.isCollapsed,
                              inspectorWidth: inspectorItem.viewController.view.frame.width,
                              inspectorTab: inspectorVC.currentTab,
                              sidebarState: (sidebarItem.viewController as? SidebarViewController)?.viewState,
                              agentScroll: inspectorVC.agentScrollSpot)
    }

    /// 这扇窗口是不是它那组里正显示着的标签。不是的时候侧栏 / 阅读窗格 / Agent 对话只记一笔、不重建，`tabWillShow` 时补。
    var isFrontTab: Bool { window?.isSelectedTab ?? false }

    /// 切到这个标签（`ReaderTabGroups`：系统标签组的选中刚换成本窗口，窗口还没画出来）：
    /// 后台标签先把界面建出来 → 各部件把不在前面时攒下的补上 → 照刚才那个标签摆好侧栏 / Inspector / Agent 滚动位置。
    /// `previous` = 刚才选中的那扇（关掉选中的标签时就是正在关的那扇，此刻它的界面还在）；新窗口第一次上屏时为 nil。
    func tabWillShow(after previous: ReaderWindowController?) {
        realizeChrome()
        // 成为眼下在用的标签：App 不在前台时切标签（链接 / MCP 打开）窗口不发 didBecomeKey（`spike/native-tabs-probe.swift`），
        // 只靠 `windowDidBecomeKey` 的话 `front` / `isActive` 会停在旧标签上
        workspace.readers.cameToFront(self, recordHistory: false)
        (sidebarItem.viewController as? SidebarViewController)?.prepareToShow()
        readerPane?.prepareToShow()
        inspectorVC.prepareToShow()
        if let previous, previous !== self, let snap = previous.chromeSnapshot() { adoptChrome(snap) }
        applyTabBarPreferenceOnce()
    }

    // MARK: - 始终显示标签页栏（设置 › 通用，2026-12-05）

    /// 设置项的键（`SettingsView` 用同一把）。
    static let alwaysShowTabBarKey = "alwaysShowTabBar"
    private var tabBarPreferenceApplied = false
    private var lastAlwaysShowTabBar: Bool?

    /// 窗口第一次上屏时按设置把标签页栏打开（只做一次：之后用户在「显示」菜单里手动收起，不再给他翻回来）。
    /// 只用系统动作 `toggleTabBar`。系统自己会在同一个 `tabbingIdentifier`（一个工作区）的窗口间沿用最后一次的显示状态，
    /// 但只记在内存里、重启就忘（`spike/tabbar-always-probe.swift` 实测），所以每扇窗口上屏时补一次。
    private func applyTabBarPreferenceOnce() {
        guard !tabBarPreferenceApplied, let win = window, let g = win.tabGroup else { return }
        tabBarPreferenceApplied = true
        lastAlwaysShowTabBar = UserDefaults.standard.bool(forKey: Self.alwaysShowTabBarKey)
        if lastAlwaysShowTabBar == true, !g.isTabBarVisible { (g.selectedWindow ?? win).toggleTabBar(nil) }
    }

    /// 设置项被切换：打开 → 收着的标签页栏都打开；关掉 → 只有一个标签的窗口收起（多个标签时系统本来就显示）。
    /// 订 `Prefs.changes`，值真变了才来；每扇窗口管自己那一组，同组第二扇看到状态已对就不动。
    private func tabBarPreferenceMaybeChanged() {
        let on = UserDefaults.standard.bool(forKey: Self.alwaysShowTabBarKey)
        guard tabBarPreferenceApplied, on != lastAlwaysShowTabBar else { return }
        lastAlwaysShowTabBar = on
        guard let win = window, let g = win.tabGroup else { return }
        if on, !g.isTabBarVisible {
            (g.selectedWindow ?? win).toggleTabBar(nil)
        } else if !on, g.isTabBarVisible, g.windows.count == 1 {
            (g.selectedWindow ?? win).toggleTabBar(nil)
        }
    }

    /// 照另一个标签摆侧栏 / Inspector（一个标签 = 一扇窗口，各扇各有一份；同 Safari / Xcode，
    /// 切标签时侧栏、Inspector 不跳——用户 2026-11-28「切换窗口 tab 的时候其他元素能保持不动嘛」）。只在切过来的这一下抄，平时各扇互不打扰。
    private func adoptChrome(_ snap: ChromeSnapshot) {
        guard chromeRealized else { return }
        if sidebarItem.isCollapsed != snap.sidebarCollapsed { sidebarItem.isCollapsed = snap.sidebarCollapsed }
        if inspectorItem.isCollapsed != snap.inspectorCollapsed { inspectorItem.isCollapsed = snap.inspectorCollapsed }
        let split = splitVC.splitView
        split.layoutSubtreeIfNeeded()
        // 宽度用绝对值摆：之后窗口外框再变，侧栏 / Inspector 的持守优先级高于内容区，宽度不动
        if !snap.sidebarCollapsed, abs(sidebarItem.viewController.view.frame.width - snap.sidebarWidth) > 0.5 {
            split.setPosition(snap.sidebarWidth, ofDividerAt: 0)
        }
        if !snap.inspectorCollapsed, abs(inspectorItem.viewController.view.frame.width - snap.inspectorWidth) > 0.5 {
            split.setPosition(split.bounds.width - snap.inspectorWidth - split.dividerThickness, ofDividerAt: 1)
        }
        if inspectorVC.currentTab != snap.inspectorTab { inspectorVC.show(tab: snap.inspectorTab) }
        if let state = snap.sidebarState, let mine = sidebarItem.viewController as? SidebarViewController {
            mine.adopt(state)
        }
        if let spot = snap.agentScroll {
            split.layoutSubtreeIfNeeded()   // Inspector 宽度刚换过：先按新宽度排好，滚动位置才对得上
            inspectorVC.adoptAgentScroll(spot)
        }
    }

    /// 建窗口的界面：三段分栏、工具栏，以及只对看得见的窗口才有意义的订阅（工具栏状态、Agent 预加载——
    /// 后台标签各自预加载就是每个标签起一个 Agent 子进程）。幂等。
    /// 下面几个界面属性的取值处也会调它：哪条路径先碰到还没建的界面，就当场建出来，不会取到空值。
    private func realizeChrome() {
        guard !chromeRealized, let win = window else { return }
        chromeRealized = true
        // 🔴 **先挂工具栏、再放界面**（2026-11-28 采样）：反过来的话，挂工具栏时窗口要让出工具栏的高度，
        // 刚放进去的整个界面被完整重排一遍（`setToolbar:` → `_layoutViewTree`，新开一个标签的耗时里占了一大半）。
        // 空窗口挂工具栏几乎不花钱；工具栏里跟着分栏线走的两个占位项照样对得上（离屏实测两种次序位置一致）。
        win.toolbarStyle = .unified
        win.toolbar = makeToolbar()
        adoptNewToolbarItems()
        buildPanes()
        // 装 `contentViewController` 时窗口会按它视图的尺寸改大小：先把视图摆成窗口内容区的尺寸，窗口就不动
        //（不然一扇按存档 / 宿主摆好的窗口会被压到最小尺寸，原先只好事后再 `setFrame` 摆回去）
        splitVC.view.frame = NSRect(origin: .zero, size: win.contentRect(forFrameRect: win.frame).size)
        win.contentViewController = splitVC
        observeToolbarStates()
        observeAgentPreload()
        // 🔴 工具栏刚建好时各按钮是默认状态（AI 按钮显示、缩放组可用…）：窗口画出来之前就按本标签刷成最终状态。
        // 不刷的话要等下一次会话变化才刷，那时窗口已经上屏，藏起 AI 按钮让相邻的玻璃按钮当场融合变形
        //（2026-12-04 用户报：后台网页标签第一次切过去，日志里晚一秒才出现「AI 按钮 isHidden → true」）。
        // 放在 `buildPanes` 之后：刷新要读 Inspector 的状态。
        refreshToolbarStates()
        if frameRestored { DiagLog.ws("后台标签建界面：\(tabs.tab.tabTitle)") }
    }

    /// 两侧栏的最小宽度（pt）。用户 2026-09-03 定：原来的 200/240 太窄，信息页里
    /// 「Title / Last Opened」这类左键右值的行挤成两截。
    ///
    /// 用 `minimumThickness` 而不是给 SwiftUI 内容加 `.frame(minWidth:)`：这一处同时管住
    /// **初始宽度**（AppKit 展开一栏至少给到最小厚度）和**拖动下限**，而且四个页签
    /// （信息/目录/笔记/AI）一视同仁——挂在某个页签的内容上就只有那一页撑得开。
    ///
    /// 🔴 **不做跨重启的宽度记忆**（2026-09-03 用户明确否决）：`setPosition`（要等布局稳定，
    /// 早于上屏调就被抹掉）、`preferredThicknessFraction`（初始布局吃、**展开时不吃**）、
    /// 宽度约束（priority 压在 `holdingPriority` 之下）三条路都试过，
    /// 「先动画展到默认宽、再瞬间跳到记忆宽」那下补偿始终甩不掉，观感不合格。想再做先解决这个。
    private static let paneMinWidth: CGFloat = 300

    /// 所有阅读窗共用一个 frame 记忆名（多开时靠 `AppDelegate` 错开摆位）。
    static let frameAutosaveName = "UniReaderReaderWindow"
    /// 初始 frame 已经定好了 —— 在此之前不许存（见 `saveFrame`）。
    private var frameRestored = false

    /// 恢复上次的窗口尺寸与位置。
    ///
    /// 🔴 **不能用 `setFrameAutosaveName`**（2026-09-02 用户报「关掉窗口再开就变成中小尺寸」，
    /// 日志实证）：那个名字要求**整个 app 内唯一**，而「关掉再开一扇」时旧 `NSWindow` 往往还没
    /// 析构、名字仍被它占着 —— 第二扇拿到 `false`，于是**既不恢复、以后也不自动存**，窗口就停在
    /// `contentViewController` 把它压下去的 `minSize`（720×500）。日志原文：第一扇
    /// `autosave=true` frame 1442×854，第二扇 `autosave=false` frame 720×500。
    ///
    /// 改成两头自己管：这里显式 `setFrameUsingName`（不看名字归谁，任何时候都生效），
    /// 存挂在 `windowDidResize`/`windowDidMove`（停手再存，见 `scheduleSaveFrame`）/`shutdown` 上。键与 AppKit 那套完全一样
    /// （`NSWindow Frame <名字>`），老用户存下的尺寸原样接着用。
    private func restoreFrame(_ win: NSWindow) {
        guard !win.setFrameUsingName(Self.frameAutosaveName) else { return }
        // 从没记过（首次运行）→ 给个像样的初始尺寸再居中。**不能就这么让它去**：
        // `contentViewController` 已经把窗口压到 minSize 了，不管就是一扇 720×500 的小窗。
        win.setContentSize(NSSize(width: 1280, height: 860))
        win.center()
    }

    /// 记住窗口尺寸与位置。理由见 `restoreFrame` 的红线——AppKit 那套在名字被占用时不替我们存。
    private func saveFrame() {
        guard frameRestored, let w = window,
              !w.styleMask.contains(.fullScreen)   // 全屏时 frame = 整块屏，记下来下次会开出一扇巨窗
        else { return }
        Probe.hit(.windowSaveFrame)   // 真的存了一次窗口位置（自测：拖窗口时停手才存）
        w.saveFrame(usingName: Self.frameAutosaveName)
    }

    /// 拖动 / 缩放窗口时每帧都来：停手 0.4 秒再存一次。
    /// 🔴 原来每帧都存（2026-12-05 性能排查）：每存一次写一次偏好，当时全 App 十几处在听整个 `UserDefaults.didChangeNotification`
    /// （66.2 起只有 `Prefs` 一处听、按键分发），开几个标签就是几倍。松手（`windowDidEndLiveResize`）与关窗当场存。
    private func scheduleSaveFrame() {
        frameSaveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveFrame() }
        frameSaveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }
    private var frameSaveWork: DispatchWorkItem?

    func windowDidResize(_ notification: Notification) { scheduleSaveFrame() }
    func windowDidMove(_ notification: Notification) { scheduleSaveFrame() }
    func windowDidEndLiveResize(_ notification: Notification) {
        frameSaveWork?.cancel()
        saveFrame()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持——窗口一律由代码建") }

    /// 关窗结清后 controller 本身应当立刻释放（`AppDelegate.forget` 放掉最后一个强引用）。
    /// 没来这一行 = 又有谁攥着它；来了但 `TabsModel 释放` 没来 = 窗口对象图里还有环（见 `TabsModel.window`）。
    deinit { DiagLog.ws("ReaderWindowController 释放") }

    /// 三段分栏：侧栏 / 阅读区 / Inspector，各装一个 `NSHostingController`。
    ///
    /// 🔴 用 `NSSplitViewController` 而不是继续套 `NavigationSplitView`：后者会往
    /// `window.toolbar` 里塞侧栏按钮和搜索框，等于又来抢工具栏——那正是这次迁移要根除的
    /// （方案 §2）。侧栏/Inspector 用系统的 `sidebarWithViewController` /
    /// `inspectorWithViewController`，观感与折叠动画都是系统的，不自绘。
    private func buildPanes() {
        // 侧栏：AppKit（`APPKIT-REWRITE-PLAN.md` 第 4 步，替代 SwiftUI `SidebarView`）
        let sidebar = SidebarViewController(tabs: tabs, workspace: workspace)
        sidebar.onOpenRecent = { [weak self] in self?.openRecentWorkspace($0) }
        sidebar.onDropFiles = { [weak self] in self?.ingest(urls: $0) }
        sidebar.onOpenPDF = { [weak self] in self?.openPDF() }
        sidebar.onNewBoard = { [weak self] in self?.presentNewBoard() }
        sidebar.onImportWebFolder = { [weak self] replacing in self?.importWebFolder(replacing: replacing) }
        sidebar.onOpenNoteWindow = { [weak self] ref in self?.openNoteWindow(ref) }
        sidebar.onOpenInNewWindow = { [weak self] docId in
            self?.openInNativeTab(docId: docId)   // 一律新开一个系统标签（原来是另开一扇窗口）
        }

        // 阅读窗格：AppKit（`APPKIT-REWRITE-PLAN.md` 第 3 步，替代 SwiftUI `ReaderPane`）
        let content = ReaderPaneController(tabs: tabs, chrome: chrome, refWindow: refWindow, jumpPanel: jumpPanel,
                                           app: app, workspace: workspace)
        content.onRelocate = { [weak self] doc in self?.relocate(doc) }
        content.onIngest = { [weak self] urls in self?.ingest(urls: urls) }
        content.onBeginSearch = { [weak self] in self?.searchItem?.beginSearchInteraction() }
        readerPane = content

        // Inspector：AppKit（第 4 步，替代 SwiftUI `InspectorView`）
        let inspector = InspectorViewController(tabs: tabs, workspace: workspace)
        inspector.onTabChange = { [weak self] in self?.refreshToolbarStates() }
        inspector.onNoteCommand = { [weak self] cmd, id in self?.readerPane?.readerView?.perform(cmd, note: id) }
        inspectorVC = inspector

        // 🔴 **三段都要关掉尺寸传播**：`NSHostingController` 默认把 SwiftUI 内容的 fitting size
        // 报成 `preferredContentSize`，AppKit 于是拿它去调整窗口——2026-09-01 用户实测的两个症状
        // 都是它：⌘T 开一个空标签（内容只有一个 `ContentUnavailableView`）整扇窗当场缩成一小块；
        // autosave 存下来的窗口尺寸也会被这一下覆盖，看起来就是「窗口大小没恢复」。
        // 窗口尺寸该由 autosave 和用户拖动决定，内容只负责填满给它的地方。
        // （三个 hosting controller 的泛型参数各不相同，装不进同一个数组，只能逐个设。）

        sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.allowsFullHeightLayout = true   // 侧栏一路铺到标题栏后面（默认就是 true，写明意图）
        sidebarItem.minimumThickness = Self.paneMinWidth
        sidebarItem.maximumThickness = 420
        let contentItem = NSSplitViewItem(viewController: content)
        contentItem.minimumThickness = 400
        // 🔴 **保持系统默认的 false = Inspector 不叠在阅读区上，内容格真的变窄**（Xcode 同款，用户 2026-09-20 定）。
        // 设成 true 的那阵子（09-19 ~ 09-20）Inspector 是浮在阅读区上的玻璃，被遮住的宽度以 `safeAreaInsets`
        // 交给阅读区用 `contentInsets` 让开——代价是每次开合都要逐帧改 `contentInsets`，而这会让系统把工具栏的
        // 滚动边缘状态重判一次：页面滚到工具栏底下时，开合 Inspector 工具栏底色就闪一下（用户录屏实测，
        // 只有 Inspector 会，左侧栏 / 滚动 / 拖窗口都不会）。改回真分栏后阅读区的 `contentInsets.right` 恒为 0。
        contentItem.automaticallyAdjustsSafeAreaInsets = false
        inspectorItem = NSSplitViewItem(inspectorWithViewController: inspector)
        inspectorItem.minimumThickness = Self.paneMinWidth
        inspectorItem.maximumThickness = 560   // Agent 对话也住在这里，给它留够宽度

        // 左侧栏 / Inspector 记住上次开合（用户 2026-09-19）：全 app 一份偏好，新窗口按它开。
        // 首次（没记过）：侧栏开、Inspector 收——与原来的默认一致。
        let d = UserDefaults.standard
        sidebarItem.isCollapsed = d.bool(forKey: Self.sidebarCollapsedKey)
        inspectorItem.isCollapsed = d.object(forKey: Self.inspectorCollapsedKey) as? Bool ?? true

        splitVC.addSplitViewItem(sidebarItem)
        splitVC.addSplitViewItem(contentItem)
        splitVC.addSplitViewItem(inspectorItem)

        // 开合的入口不止一条（工具栏 / 菜单 / 快捷键 / 拖到最窄自动收起），所以不在各入口记，直接盯分栏项本身
        paneObservations = [
            sidebarItem.observe(\.isCollapsed, options: [.new]) { item, _ in
                UserDefaults.standard.set(item.isCollapsed, forKey: Self.sidebarCollapsedKey)
            },
            inspectorItem.observe(\.isCollapsed, options: [.new]) { [weak self] item, _ in
                UserDefaults.standard.set(item.isCollapsed, forKey: Self.inspectorCollapsedKey)
                DispatchQueue.main.async {
                    guard let self else { return }
                    if !item.isCollapsed { self.inspectorVCStore?.flushIfShowing() }   // 收起时攒下的刷新补上
                    self.refreshToolbarStates()
                }
            },
        ]
    }

    private static let sidebarCollapsedKey = "readerSidebarCollapsed"
    private static let inspectorCollapsedKey = "readerInspectorCollapsed"
    private var paneObservations: [NSKeyValueObservation] = []
    private var inspectorVCStore: InspectorViewController!
    var inspectorVC: InspectorViewController! {
        get { realizeChrome(); return inspectorVCStore }
        set { inspectorVCStore = newValue }
    }

    // MARK: - 标题

    /// 标题 = PDF 文档名或 Markdown 笔记名，副标题 = PDF 当前页/总页数。
    /// 迁移前这是 `navigationTitle`/`navigationSubtitle`（SwiftUI 接管标题栏后不许再直写
    /// `window.title`）；现在窗口是我们的，直写即可，那条禁令随之作废。
    private func bindTitle() {
        // 标题 / 副标题 / 工具栏按下态读的是标签（显示什么）与会话（页码、画板模式…）：两个都订
        tabs.tab.objectWillChange.merge(with: session.objectWillChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshTitle() }
            .store(in: &bag)
        refreshTitle()
    }

    private func observeToolbarStates() {
        refWindow.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshToolbarStates() }
            .store(in: &bag)
        // 参考窗的独立窗口按 model 开合：开着且是窗口形态 → 有这扇窗；否则没有。
        // model 是唯一真源——覆盖层顶栏的「弹出」、独立窗口工具栏的「改回内置」、工具栏开关、
        // 红色关闭钮，全都只改 model，窗口的存在与否由这一条订阅统一推。
        Publishers.CombineLatest(refWindow.$isOpen, refWindow.$mode)
            .receive(on: RunLoop.main)
            .sink { [weak self] open, mode in self?.syncRefWindow(open: open, mode: mode) }
            .store(in: &bag)
        jumpPanel.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshToolbarStates() }
            .store(in: &bag)
        // Agent 开关：总开关（模型发布）。按下态 = Inspector 开着且在 Agent 页，由 `setInspector` / `onTabChange` 刷
        AgentPanelModel.shared.$enabled
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshToolbarStates() }
            .store(in: &bag)
        NightMode.changes   // 工具栏按钮里读设置的只有夜间那一个
            .sink { [weak self] in self?.refreshToolbarStates() }
            .store(in: &bag)
    }

    private func refreshTitle() {
        Probe.hit(.windowTitle)   // 窗口标题刷新一次（同上）
        let s = session
        let tab = tabs.tab
        // 各种标签的名字都只在工具栏上显示一处（2026-11-28 用户：「不同 tab 打开后的统一…全部统一到 toolbar」）：
        //  · 笔记：标题 = 笔记名，副标题 = 路径（标签里原来那条标题区去掉了）；
        //  · 网页：标题 = 那一页的 HTML 标题（没有就用网页名），副标题 = 网页名（与标题相同时写「网页」）；
        //  · PDF：副标题 = 页码；其余照会话标题，会话标题为空时用标签名。
        // 只在真变了时写（标题 / 副标题在 Tahoe 上画在工具栏里，写一次可能让工具栏重排）
        // 🔴 同一个标签的副标题**有就一直有**、标题不先显示一个临时值再换（2026-12-04 用户报：从 PDF 切到网页，
        // 先只有大标题、过一会儿才冒出副标题，工具栏跟着重排、玻璃按钮变形）。网页标题没报上来之前用上次记下的
        // （`WebDocView.rememberedTitle`）。
        let title: String
        let subtitle: String
        if let ref = tab.noteRef {
            title = ref.title
            subtitle = MarkdownDocView.displayPath(ref, in: workspace)
        } else if let ref = tab.imageRef {
            title = ref.fileName
            subtitle = MarkdownDocView.displayPath(ref, in: workspace)
        } else if let wid = tab.webDocID {
            let name = workspace.webDocs.first(where: { $0.id == wid })?.title ?? s.title
            let reported = tab.webPageTitle.flatMap { $0.webId == wid ? $0.title : nil }
            let remembered = reported == nil
                ? (WebDocView.lastPath(webId: wid) ?? workspace.webDocs.first(where: { $0.id == wid })?.entry).flatMap { WebDocView.rememberedTitle(webId: wid, path: $0) }
                : nil
            let page = (reported ?? remembered ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            title = page.isEmpty ? name : page
            subtitle = title == name ? L("Web Page") : name
        } else {
            title = !s.title.isEmpty ? s.title : tab.isEmptyTab ? L("Library") : tab.tabTitle
            subtitle = s.pdf.map { "\(s.currentPageIndex + 1)/\($0.pageCount)" } ?? ""
        }
        if let w = window, w.title != title || w.subtitle != subtitle {
            if w.title != title { w.title = title }
            if w.subtitle != subtitle { w.subtitle = subtitle }
        }
        refreshToolbarStates()   // 会话的任何变化都过这里，画板模式的按下态跟着刷
    }

    /// 设置 › Agent ›「启动时在后台加载」：这扇窗一有工作区（启动时打开 / 换工作区）、或开关刚打开，
    /// 就替它把 Agent 对话建好（`AgentPanelModel.preloadChat`）。`receive(on:)` 推到下一拍再读：
    /// `@Published` 在 willSet 发出，当场读 `workspace.folder` 还是旧值。
    private func observeAgentPreload() {
        let agent = AgentPanelModel.shared
        Publishers.CombineLatest3(workspace.$folder, agent.$enabled, agent.$preloadAtLaunch)
            .receive(on: RunLoop.main)
            .sink { [weak self] folder, enabled, preload in
                guard let self, folder != nil, enabled, preload else { return }
                agent.preloadChat(for: self)
            }
            .store(in: &bag)
    }


    // MARK: - 工作区一级的变化（`WorkspaceWindows` 订阅一次、分给各扇）

    /// 画板笔记增删改名：标签标题跟着变，被删的标签退回空态。
    func workspaceBoardsChanged() {
        tabs.pruneMissingBoards()
    }

    /// 文档被删除 / 改名：标签跟着变（某篇的习题标签：那篇没了就跟着退）。
    func workspaceDocumentsChanged(_ docs: [LibDocument]) {
        tabs.pruneMissing(docs)
        tabs.pruneMissingExerciseScopes()
    }

    // MARK: - 窗口生命周期

    func windowDidBecomeKey(_ notification: Notification) {
        chrome.isKeyWindow = true
        // 这扇成了眼下在用的标签：「返回」历史记下离开的上一个标签；冷启动恢复时只记了要开哪篇的，到这时才真装，
        // 平板跟随也随之拉过来（`bringToFront`）
        realizeChrome()   // 兜底：正常是切标签时 `tabWillShow` 已经建过（重复调用是空操作）
        applyTabBarPreferenceOnce()
        workspace.readers.cameToFront(self)
        tabs.bringToFront()
    }

    func windowDidResignKey(_ notification: Notification) { chrome.isKeyWindow = false }

    /// 关窗结清。次序与迁移前的 `ContentView.onDisappear` **完全一致**（那套次序有讲究，
    /// 全在 `DocTabModel.close()` 里写着）——只是触发点从 SwiftUI 的生命周期换成了
    /// AppKit 的 `windowWillClose`，而后者每扇窗口只发一次、就是关闭那一刻。
    /// 有没存上的笔记（存盘失败过）先问一句，别关窗就丢字（清理方案 P0-7）。
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        MarkdownDocView.askBeforeClosing(sender) { sender.close() }
    }

    func windowWillClose(_ notification: Notification) { shutdown() }

    /// 本窗口的全部结清动作。**两个触发点共用同一份次序**：正常关窗（`windowWillClose`）
    /// 与 ⌘Q 退出（`AppDelegate.applicationShouldTerminate` 逐扇调）。
    ///
    /// 🔴 **AppKit 退出根本不关窗**：`NSApp.terminate:` 问完 `applicationShouldTerminate`
    /// 就直接发 `willTerminate` 并结束进程，**一扇窗的 `windowWillClose` 都不发**。
    /// 迁移前这条链路是 SwiftUI 的 `onDisappear` 兜着的（它在 ⌘Q 时**会**触发——代码里为此
    /// 还专门有 `AppDelegate.isTerminating` 守卫去区分「退出关窗」和「⌘W 关窗」），
    /// 换成 AppKit 自建窗口后就断了：表现是 **⌘Q 退出后进度、最后一笔笔迹/注解没落库**
    /// （用户 2026-09-02 报）。所以退出时必须由 delegate 显式把每扇窗都结清一遍。
    ///
    /// 幂等（`didShutdown`）：万一将来某条路径两边都走到，第二次是空操作。
    func shutdown() {
        guard !didShutdown else { return }
        didShutdown = true
        frameSaveWork?.cancel()
        saveFrame()          // ⌘Q 不发 `windowWillClose`，最后这一下尺寸靠这里落下来
        refWindow.close()
        dismissRefWindow()   // 订阅要下一拍才跑，关窗/退出等不起，这里直接关
        dismissNoteWindows() // 先存再关（退出时 `willTerminate` 也会补存，这里不依赖它）
        // 这个工作区的最后一个标签也关了：Agent 对话才一并结束，几组习题的进度也放掉（P0-27）
        if workspace.readers.unregister(self) {
            AgentPanelModel.shared.workspaceClosed(workspace)
            ExerciseDeck.forget(workspace: workspace)
        }
        tabs.closeWindow()   // 先结清：进度落库、会话放手
        WorkspaceRegistry.shared.release(workspace)   // 再放手实例：最后一扇窗口 → 关库（`maybeTeardown`）
        AppDelegate.shared?.forget(self)
    }

    // MARK: - 初始内容

    /// 本窗口开哪篇。工作区归属在建窗前就定好了，这里只管选文档：
    /// `launchDocId` 指定了就用它，否则恢复该工作区的「上次打开集」（每个工作区只做一次）。
    private func decideInitialContent(launchDocId: String? = nil) {
        if let id = launchDocId { _ = tabs.open(id); return }
        guard let folder = workspace.folder else { return }
        guard WorkspaceRegistry.shared.claimRestore(folder) else {
            DiagLog.ws("decideInitialContent：本工作区已恢复过，留空窗口")
            return
        }
        DiagLog.time("恢复标签(读库+开 PDF)") { tabs.restoreTabs() }
    }

    // MARK: - 原生窗口标签（`NATIVE-TABS-PLAN.md`）

    /// 在本窗口的系统标签组里新开一个标签装这篇（即使已经有标签开着它）。
    func openInNativeTab(docId: String) {
        tabs.spawn { $0.select(docId) }
    }

    /// 系统标签栏右端的「+」（以及「窗口 › 新建标签页」）。
    @objc override func newWindowForTab(_ sender: Any?) { newTab() }

    /// 新建标签：⌘N、⌘T、标签栏「+」共用。当前标签空着 → 就在这里弹 ⌘P 快速打开（不再多开一个空标签）；
    /// 否则在本组新开一个空标签，在它上面弹（取消了就留一个空标签，同 Safari）。选中的项落进这个空标签（`TabsModel.place`）。
    /// 原来弹的是只列 PDF 的选文档弹窗，用户 2026-11-28 换成快速打开（模糊搜索、笔记 / 画板 / 习题都能挑）。
    func newTab() {
        if tabs.tab.isEmptyTab {
            QuickOpenController.shared.show(for: self)
            return
        }
        guard let c = AppDelegate.shared?.spawnTab(after: tabs, select: true) else {
            QuickOpenController.shared.show(for: self)
            return
        }
        c.tabs.focusWindow()
        // 下一拍再弹：新标签切过来的那一下系统还在换 key 窗口，当场弹的面板会被抢走 key、随即收起（失去 key 就收）
        DispatchQueue.main.async { QuickOpenController.shared.show(for: c) }
    }

    // MARK: - 窗口级动作（原先散在 ContentView 里）

    func openPDF() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }
        ingest(urls: panel.urls)
    }

}


#if DEBUG
// MARK: - 自测用的访问口（`Sources/SelfTest/`，只在 Debug 包里有）
extension ReaderWindowController {
    var selfTestReaderView: ReaderView? { readerPane?.readerView }
    /// 窗格里眼下的整页内容（笔记 / 习题 / 日程 / 网页 / 图片；没有 = nil）。
    var selfTestPage: NSView? { readerPane?.page }
    var selfTestInspector: InspectorViewController { inspectorVC }
    var selfTestInspectorCollapsed: Bool { inspectorItem.isCollapsed }
    var selfTestSidebar: SidebarViewController? { sidebarVC }
    var selfTestScratchPad: ScratchPadNSView? { readerPane?.selfTestScratchPad }
}
#endif
