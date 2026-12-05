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
final class WindowChrome: ObservableObject {
    @Published var isKeyWindow = false
    /// 侧栏/Inspector 的折叠态由 `NSSplitViewItem` 说了算，这里只做镜像，供内容层排版参考。
    @Published var inspectorOpen = false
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
    private let refWindow = RefWindowModel()
    private let jumpPanel = JumpHistoryPanel()
    /// 参考窗的独立窗口形态（`refWindow.mode == .window` 且开着时才存在，关掉即销毁——
    /// 位置/尺寸靠 frame autosave 记，下次重建照旧）。
    private var refWindowController: RefWindowController?
    /// 这扇阅读窗开着的 Markdown 笔记小窗（`NoteWindowController`，一篇一扇）。
    private var noteWindows: [NoteWindowController] = []

    /// 在 `WorkspaceRegistry` 的登记号（关窗时按它归还工作区实例）。MCP 的 `window_id` 也用它（`MCPFacade`）。
    let windowId = UUID()
    private var bag = Set<AnyCancellable>()
    private var didChooseInitialDoc = false
    /// 已结清过（见 `shutdown()`）。
    private var didShutdown = false

    private let splitVC = NSSplitViewController()
    /// 当前弹着的面板（目录/OCR/平板共用一个，一次只开一个）。
    private var popover: NSPopover?
    /// 搜索项（⌘F 要让它进入编辑态，校验时也要同步文本）。
    private var searchItem: NSSearchToolbarItem?
    /// 工作区菜单项（标题要跟着工作区名走）。
    private var workspaceItem: NSMenuToolbarItem?
    private var zoomItem: NSToolbarItemGroup?
    // 下面几个界面对象由 `realizeChrome` 建；取值时先确保建过（后台标签被哪条路径先碰到就当场建）。
    private var sidebarItemStore: NSSplitViewItem!
    private var inspectorItemStore: NSSplitViewItem!
    private var readerPaneStore: ReaderPaneController?
    private var sidebarItem: NSSplitViewItem! {
        get { realizeChrome(); return sidebarItemStore }
        set { sidebarItemStore = newValue }
    }
    private var inspectorItem: NSSplitViewItem! {
        get { realizeChrome(); return inspectorItemStore }
        set { inspectorItemStore = newValue }
    }
    /// 阅读窗格（AppKit）。
    private var readerPane: ReaderPaneController? {
        get { realizeChrome(); return readerPaneStore }
        set { readerPaneStore = newValue }
    }

    private var session: DocSession { tabs.tab.session }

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
        // 显示器色彩匹配由窗口服务器在合成时做（GPU），观感不变。对照实验：`spike/window-colorspace-probe.swift`。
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

        WorkspaceRegistry.shared.noteRootWindow(windowId)
        WorkspaceRegistry.shared.bindRootWindow(windowId, workspace)
        tabs.noteWindowObject(win)

        bindTitle()
        // 设置 ›「始终显示标签页栏」切换（后台标签也挂：每扇管自己那一组，见 `tabBarPreferenceMaybeChanged`）
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.tabBarPreferenceMaybeChanged() }
            .store(in: &bag)
        observeDeletePrompt()
        observeMenuCommands()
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
        logFrame("init 末")
    }

    /// 界面建了没有（`realizeChrome`）。
    private var chromeRealized = false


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
    /// 挂在 `UserDefaults.didChangeNotification` 上，值真变了才动；每扇窗口管自己那一组，同组第二扇看到状态已对就不动。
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
        if frameRestored { wsLog("后台标签建界面：\(tabs.tab.tabTitle)") }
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
        Probe.hit("window.saveFrame")   // 真的存了一次窗口位置（自测：拖窗口时停手才存）
        w.saveFrame(usingName: Self.frameAutosaveName)
    }

    /// 拖动 / 缩放窗口时每帧都来：停手 0.4 秒再存一次。
    /// 🔴 原来每帧都存（2026-12-05 性能排查）：每存一次写一次偏好，发一次 `UserDefaults.didChangeNotification`，
    /// 全 App 十几处在听它（每个标签窗口自己就有两处），开几个标签就是几倍。松手（`windowDidEndLiveResize`）与关窗当场存。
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

    /// 窗口尺寸这条链路的打点（`~/Library/Logs/UniReader-ws.log` 存在时才写）。
    /// 「关掉窗口再开就变小」这类问题只能靠它定位：是恢复没生效，还是恢复完又被谁改了。
    private func logFrame(_ tag: String) {
        guard let w = window else { return }
        let saved = UserDefaults.standard.string(forKey: "NSWindow Frame \(Self.frameAutosaveName)") ?? "无"
        wsLog(String(format: "窗口 %@：frame=%.0f,%.0f %.0fx%.0f 屏=%.0fx%.0f 存档=[%@]",
                     tag, w.frame.minX, w.frame.minY, w.frame.width, w.frame.height,
                     w.screen?.frame.width ?? 0, w.screen?.frame.height ?? 0, saved))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持——窗口一律由代码建") }

    /// 关窗结清后 controller 本身应当立刻释放（`AppDelegate.forget` 放掉最后一个强引用）。
    /// 没来这一行 = 又有谁攥着它；来了但 `TabsModel 释放` 没来 = 窗口对象图里还有环（见 `TabsModel.window`）。
    deinit { wsLog("ReaderWindowController 释放") }

    /// 三段分栏：侧栏 / 阅读区 / Inspector，各装一个 `NSHostingController`。
    ///
    /// 🔴 用 `NSSplitViewController` 而不是继续套 `NavigationSplitView`：后者会往
    /// `window.toolbar` 里塞侧栏按钮和搜索框，等于又来抢工具栏——那正是这次迁移要根除的
    /// （方案 §2）。侧栏/Inspector 用系统的 `sidebarWithViewController` /
    /// `inspectorWithViewController`，观感与折叠动画都是系统的，不自绘。
    private func buildPanes() {
        // 侧栏：AppKit（`APPKIT-REWRITE-PLAN.md` 第 4 步，替代 SwiftUI `SidebarView`）
        let sidebar = SidebarViewController(tabs: tabs, workspace: workspace)
        sidebar.onChooseWorkspace = { [weak self] in self?.chooseWorkspace() }
        sidebar.onCreateWorkspace = { [weak self] in self?.createNewWorkspace() }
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
        chrome.inspectorOpen = !inspectorItem.isCollapsed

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
                    self.chrome.inspectorOpen = !item.isCollapsed
                    // 不是经 `setInspector` 收起的（比如拖到最窄被系统收起）：加宽过的那份不再还
                    if item.isCollapsed { self.widenedForInspector = nil }
                    else { self.inspectorVCStore?.flushIfShowing() }   // 收起时攒下的刷新补上
                    self.refreshToolbarStates()
                }
            },
        ]
    }

    private static let sidebarCollapsedKey = "readerSidebarCollapsed"
    private static let inspectorCollapsedKey = "readerInspectorCollapsed"
    private var paneObservations: [NSKeyValueObservation] = []
    private var inspectorVCStore: InspectorViewController!
    private var inspectorVC: InspectorViewController! {
        get { realizeChrome(); return inspectorVCStore }
        set { inspectorVCStore = newValue }
    }
    /// 打开 Inspector 时为它把窗口往右加宽过：(加了多宽, 加宽后的窗口外框)。收起时窗口还是这个外框（用户没动过）才还回去。
    private var widenedForInspector: (by: CGFloat, frame: NSRect)?

    // MARK: - 标题

    /// 标题 = PDF 文档名或 Markdown 笔记名，副标题 = PDF 当前页/总页数。
    /// 迁移前这是 `navigationTitle`/`navigationSubtitle`（SwiftUI 接管标题栏后不许再直写
    /// `window.title`）；现在窗口是我们的，直写即可，那条禁令随之作废。
    private func bindTitle() {
        tabs.objectWillChange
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
        // Agent / 咨询 AI 两枚开关：总开关（模型发布）、咨询 AI 形态切换与浮窗显示 / 隐藏 / 关闭（通知）。
        // Agent 开关的按下态 = Inspector 开着且在 Agent 页，由 `setInspector` / `onTabChange` 刷
        let agent = AgentPanelModel.shared, consult = AIPanelModel.shared
        Publishers.Merge3(consult.$inlineOpenWindows.map { _ in () }, consult.$mode.map { _ in () },
                          NotificationCenter.default.publisher(for: .auxPanelVisibilityChanged).map { _ in () })
            .merge(with: agent.$enabled.map { _ in () }, consult.$enabled.map { _ in () })
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.refreshToolbarStates() }
            .store(in: &bag)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshToolbarStates() }
            .store(in: &bag)
    }

    private func refreshTitle() {
        Probe.hit("window.title")   // 窗口标题刷新一次（同上）
        let s = session
        let tab = tabs.tab
        // 各种标签的名字都只在工具栏上显示一处（2026-11-28 用户：「不同 tab 打开后的统一…全部统一到 toolbar」）：
        //  · 笔记：标题 = 笔记名，副标题 = 路径（标签里原来那条标题区去掉了）；
        //  · 网页：标题 = 那一页的 HTML 标题（没有就用网页名），副标题 = 网页名（与标题相同时写「网页」）；
        //  · PDF：副标题 = 页码；其余照会话标题，会话标题为空时用标签名。
        // 只在真变了时写（标题 / 副标题在 Tahoe 上画在工具栏里，写一次可能让工具栏重排）；写了记一行 `[TB]`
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
            wsLog("[TB] 窗口标题 → \(title) · \(subtitle)")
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

    private func observeMenuCommands() {
        // 批注气泡里点的 `[[…]]`（收件人是气泡所在的窗口）：笔记在本窗口开；书 / 书页 / 批注走 `DeepLinkRouter.open`
        //（`KNOWLEDGE-LINKS-PLAN.md`）
        NotificationCenter.default.publisher(for: .openMarkdownNote, object: window)
            .sink { [weak self] note in
                guard let self, let key = note.userInfo?["id"] as? String, let t = self.workspace.linkTarget(key) else { return }
                if case .note(let ref) = t { self.tabs.openMarkdown(ref) } else { DeepLinkRouter.open(t, in: self.workspace) }
            }
            .store(in: &bag)

        // 平板请求打开工作区里尚未打开的文档 → 在它跟随的那扇窗口里开新标签
        app.$padOpenDocRequest
            .compactMap { $0 }
            .receive(on: RunLoop.main)
            .sink { [weak self] req in
                guard let self, self.tabs.owns(req.sessionID) else { return }
                self.app.padOpenDocRequest = nil
                _ = self.tabs.open(req.docId)
            }
            .store(in: &bag)

        // 平板请求打开 / 新建画板笔记 → 在它跟随的那扇窗口里开标签（`BOARD-NOTE-PLAN.md §4.2`）
        app.$padBoardRequest
            .compactMap { $0 }
            .receive(on: RunLoop.main)
            .sink { [weak self] req in
                guard let self, self.tabs.owns(req.sessionID) else { return }
                self.app.padBoardRequest = nil
                let spec = WorkspaceManager.BoardSpec(paged: req.paged.map {
                    (CGSize(width: $0.width, height: $0.height), $0.template, $0.count)
                })
                do {
                    let tab = try req.boardID.map { self.tabs.openBoard($0) } ?? self.tabs.newBoard(spec: spec)
                    if let tab { self.app.padFollowBoardTab(tab.session) }
                } catch {
                    Alerts.report(error, in: self.window)
                }
            }
            .store(in: &bag)
    }

    // MARK: - 工作区一级的变化（`WorkspaceWindows` 订阅一次、分给各扇）

    /// 画板笔记增删改名：标签标题跟着变，被删的标签退回空态。
    func workspaceBoardsChanged() {
        tabs.syncWorkspaceSnapshot()
        tabs.pruneMissingBoards()
    }

    /// 文档被删除 / 改名：标签跟着变（某篇的习题标签：那篇没了就跟着退）。
    func workspaceDocumentsChanged(_ docs: [LibDocument]) {
        tabs.pruneMissing(docs)
        tabs.pruneMissingExerciseScopes()
        tabs.syncWorkspaceSnapshot()
    }

    // MARK: - 菜单动作（响应者链，`NATIVE-TABS-PLAN.md §10.3`）
    //
    // 菜单项 `target = nil`：系统发给 key 窗口那条响应者链，本窗口是 key 才到这里，不用自己判断。
    // 可用与勾选见 `validateMenuItem`。侧栏 / Inspector 的开合用分栏控制器的系统动作（`toggleSidebar:` / `toggleInspector:`），
    // 关闭用 `performClose:`，切标签用 `selectNextTab:` 这些，都不在这里。

    private var sidebarVC: SidebarViewController? { sidebarItem.viewController as? SidebarViewController }

    @objc func openPDFFile(_ sender: Any?) { openPDF() }
    @objc func toggleSidebarPane(_ sender: Any?) { sidebarItem.animator().isCollapsed.toggle() }
    @objc func toggleInspectorPane(_ sender: Any?) { toggleInspector() }
    /// ⇧⌘W：关掉这一组的全部标签。先关别的、最后关自己：关的过程中组里选中的一直是自己，
    /// 不会一个个切过去（切过去就要把后台标签的界面和内容装出来，马上又关掉）。
    @objc func closeTabGroup(_ sender: Any?) {
        guard let win = window else { return }
        for w in (win.tabGroup?.windows ?? []).reversed() where w !== win { w.performClose(nil) }
        win.performClose(nil)
    }
    @objc func showQuickOpen(_ sender: Any?) { QuickOpenController.shared.toggle(for: self) }   // ⌘P（`QUICK-OPEN-PLAN.md`）
    @objc func createMarkdownNote(_ sender: Any?) { newMarkdownNote() }
    @objc func createNoteFolder(_ sender: Any?) { newNoteFolder() }
    @objc func renameCurrentNote(_ sender: Any?) {
        guard let ref = tabs.tab.noteRef else { NSSound.beep(); return }
        sidebarVC?.promptRenameNote(ref)
    }
    @objc func createBoard(_ sender: Any?) { presentNewBoard() }
    @objc func importNotesFolder(_ sender: Any?) { importMarkdownFolder() }
    @objc func referenceNotesFolder(_ sender: Any?) { referenceMarkdownFolder() }
    @objc func importWebPageFolder(_ sender: Any?) { importWebFolder(replacing: nil) }
    @objc func showRecentlyDeleted(_ sender: Any?) { sidebarVC?.presentTrash() }
    @objc func showWorkspaceBackups(_ sender: Any?) { sidebarVC?.presentBackups() }
    /// ⌘F：让工具栏的搜索框进入编辑态。
    @objc func beginReaderSearch(_ sender: Any?) { searchItem?.beginSearchInteraction() }
    @objc func toggleSearchResultsList(_ sender: Any?) { readerPane?.toggleSearchResultsList() }
    /// 侧栏收着就先展开，再定位到本标签显示的那一行。
    @objc func revealInSidebar(_ sender: Any?) {
        sidebarItem.isCollapsed = false
        DispatchQueue.main.async { [weak self] in self?.sidebarVC?.revealActiveRow() }   // 展开后下一拍再滚过去
    }
    @objc func toggleReferenceWindow(_ sender: Any?) { toggleReference() }
    @objc func zoomInReader(_ sender: Any?) {
        if let iv = readerPane?.imageView { iv.zoom(factor: 1.25) } else { readerPane?.readerView?.commandZoom(factor: 1.25) }
    }
    @objc func zoomOutReader(_ sender: Any?) {
        if let iv = readerPane?.imageView { iv.zoom(factor: 1 / 1.25) } else { readerPane?.readerView?.commandZoom(factor: 1 / 1.25) }
    }
    /// 图片标签里 = 缩到整张放得下。
    @objc func zoomReaderToFitWidth(_ sender: Any?) {
        if let iv = readerPane?.imageView { iv.zoomToFit() } else { readerPane?.readerView?.commandZoomFit() }
    }
    @objc func addBookmarkHere(_ sender: Any?) { if session.documentId != nil { session.beginBookmarkAtCurrent() } }
    /// 返回 / 前进（2026-11-13 起跨标签的历史，`TabsModel+Navigation`）：网页标签里先走网页自己的历史。
    @objc func navigateBack(_ sender: Any?) { readerPane?.navigate(back: true) }
    @objc func navigateForward(_ sender: Any?) { readerPane?.navigate(back: false) }
    @objc func toggleJumpHistoryPanel(_ sender: Any?) { jumpPanel.toggle() }
    @objc func goToPage(_ sender: Any?) { readerPane?.promptGotoPage() }
    @objc func toggleCanvasMode(_ sender: Any?) { tabs.tab.toggleCanvasMode() }
    @objc func toggleScanAlign(_ sender: Any?) { tabs.tab.toggleScanAlign() }
    /// 扫描页增强：写偏好，各阅读区自己听到后换图。
    @objc func toggleScanEnhance(_ sender: Any?) {
        guard session.pdf != nil else { return }
        ScanEnhance.toggle(session.contentHash)
    }
    /// Agent 面板（`ACP-AGENT-PLAN.md`）：本窗口 Inspector 的「Agent」页开 ⇄ 收。
    @objc func toggleAgentPanel(_ sender: Any?) { toggleAgentTab() }

    /// 新建画板笔记：先弹一张选模式的表（无限画布 / 分页 + 页面大小 / 背景 / 页数，`BOARD-NOTE-PLAN.md §9.4`）。
    func presentNewBoard() {
        guard let win = window, win.attachedSheet == nil else { return }
        let vc = NewBoardSheetController()
        let sheet = NSWindow(contentViewController: vc)
        vc.onCancel = { [weak win, weak sheet] in if let sheet { win?.endSheet(sheet) } }
        vc.onCreate = { [weak self, weak win, weak sheet] spec in
            if let sheet { win?.endSheet(sheet) }
            do { try self?.tabs.newBoard(spec: spec) } catch { Alerts.report(error, in: win) }
        }
        win.beginSheet(sheet)
    }

    func toggleInspector() { setInspector(open: inspectorItem.isCollapsed) }

    /// 开合 Inspector（工具栏 / 菜单 / Agent 开关都走这里）。它是**真分栏**（不叠在阅读区上，Xcode 同款，
    /// 用户 2026-09-20 定）：开合时内容格外框跟着变窄 / 变宽，阅读区照常跟着布局，不需要我们自己驱动。
    /// 🔕 「跟着 Inspector 加宽窗口」那套 2026-09-20 按用户要求关掉，代码保留待以后做成设置开关，
    ///    见 `widenWindowWithInspector`。关着时窗口尺寸完全不动，Inspector 直接挤开内容。
    func setInspector(open: Bool) {
        guard open == inspectorItem.isCollapsed, let win = window else { return }
        if open {
            widenWindowForInspector(win)
            inspectorItem.animator().isCollapsed = false
            chrome.inspectorOpen = true
        } else {
            let widened = widenedForInspector
            widenedForInspector = nil
            chrome.inspectorOpen = false
            NSAnimationContext.runAnimationGroup { _ in
                inspectorItem.animator().isCollapsed = true
            } completionHandler: { [weak win] in
                MainActor.assumeIsolated {
                    // 用户在开着期间拖过 / 挪过窗口就不动它
                    guard let win, let w = widened, win.frame == w.frame else { return }
                    var f = win.frame
                    f.size.width -= w.by
                    win.setFrame(f, display: true, animate: true)
                }
            }
        }
        refreshToolbarStates()
    }

    /// 开合 Inspector 时是否连带改窗口宽度。暂时关闭（2026-09-20 用户定），以后接到设置项上即可恢复。
    private static let widenWindowWithInspector = false

    private func widenWindowForInspector(_ win: NSWindow) {
        guard Self.widenWindowWithInspector else { return }
        guard !win.styleMask.contains(.fullScreen), let visible = (win.screen ?? NSScreen.main)?.visibleFrame else { return }
        // 要让出的宽度 = Inspector 上次的宽度（收着时视图仍保留上次的尺寸）
        let want = max(inspectorVC.view.frame.width, inspectorItem.minimumThickness)
        let by = min(want, visible.maxX - win.frame.maxX)
        guard by >= 20 else { return }   // 右边几乎没空地：直接挤开内容
        var f = win.frame
        f.size.width += by
        win.setFrame(f, display: true, animate: true)
        widenedForInspector = (by, win.frame)
    }

    /// Agent 开关 / 框选截图投给 Agent：Inspector 切到「Agent」页并打开。
    func showAgentTab() {
        inspectorVC.show(tab: .agent)
        setInspector(open: true)
    }

    /// 工具栏 Agent 开关与菜单：已经开着且在 Agent 页 → 收起；否则切过去。
    func toggleAgentTab() {
        if !inspectorItem.isCollapsed && inspectorVC.currentTab == .agent { setInspector(open: false) } else { showAgentTab() }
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
        AIPanelDock.shared.setHost(window)
        if AIPanelModel.shared.mode == .inline {
            AIPanelModel.shared.setActiveHost(.inline(session.windowID))
        }
    }

    func windowDidResignKey(_ notification: Notification) { chrome.isKeyWindow = false }

    /// 关窗结清。次序与迁移前的 `ContentView.onDisappear` **完全一致**（那套次序有讲究，
    /// 全在 `DocTabModel.close()` 里写着）——只是触发点从 SwiftUI 的生命周期换成了
    /// AppKit 的 `windowWillClose`，而后者每扇窗口只发一次、就是关闭那一刻。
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
        logFrame("结清（关窗/退出）")
        frameSaveWork?.cancel()
        saveFrame()          // ⌘Q 不发 `windowWillClose`，最后这一下尺寸靠这里落下来
        refWindow.close()
        dismissRefWindow()   // 订阅要下一拍才跑，关窗/退出等不起，这里直接关
        dismissNoteWindows() // 先存再关（退出时 `willTerminate` 也会补存，这里不依赖它）
        AIPanelModel.shared.releaseHost(.inline(session.windowID))
        AIPanelModel.shared.forgetInline(session.windowID)
        // 这个工作区的最后一个标签也关了：Agent 对话才一并结束
        if workspace.readers.unregister(self) { AgentPanelModel.shared.workspaceClosed(workspace) }
        tabs.closeWindow()
        WorkspaceRegistry.shared.closeRootWindow(windowId)
        AppDelegate.shared?.forget(self)
    }

    // MARK: - 初始内容

    /// 本窗口开哪篇。工作区归属在建窗前就定好了，这里只管选文档：
    /// `launchDocId` 指定了就用它，否则恢复该工作区的「上次打开集」（每个工作区只做一次）。
    private func decideInitialContent(launchDocId: String? = nil) {
        guard !didChooseInitialDoc else { return }
        didChooseInitialDoc = true
        if let id = launchDocId { _ = tabs.open(id); return }
        guard let folder = workspace.folder else { return }
        guard WorkspaceRegistry.shared.claimRestore(folder) else {
            wsLog("decideInitialContent：本工作区已恢复过，留空窗口")
            return
        }
        wsTime("恢复标签(读库+开 PDF)") { tabs.restoreTabs() }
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

    // MARK: - Markdown 笔记（v15，`MARKDOWN-NOTES-PLAN.md`）

    /// 新建一篇空笔记并在当前窗口打开。
    func newMarkdownNote() {
        guard let ref = workspace.createNote(title: L("Untitled Note")) else {
            if let e = workspace.lastError { presentError(e) }
            return
        }
        tabs.openMarkdown(ref)
    }

    /// 「文件 › 新建笔记文件夹…」：在内建 `Notes/` 根目录建一个空文件夹（子目录里建、引用目录里建走侧栏右键）。
    /// 内建源一篇笔记都没有时侧栏不列那一段，右键无处可点——第一个文件夹靠这一项建。
    func newNoteFolder() {
        guard let win = window else { return }
        let a = NSAlert()
        a.messageText = L("New Folder")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = L("Folder name")
        field.stringValue = L("Untitled Folder")
        a.accessoryView = field
        a.addButton(withTitle: L("OK"))
        a.addButton(withTitle: L("Cancel"))
        a.window.initialFirstResponder = field
        a.beginSheetModal(for: win) { [weak self] resp in
            guard let self, resp == .alertFirstButtonReturn else { return }
            if self.workspace.createNoteFolder(named: field.stringValue) == nil, let e = self.workspace.lastError {
                self.presentError(e)
            }
        }
    }

    /// 引用一个**外部**笔记目录：不复制，直接在那儿读写（2026-09-20 用户要的「引用模式」）。
    func referenceMarkdownFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = L("Reference")
        panel.message = L("Choose a notes folder to edit in place. UniReader does not copy or move it.")
        guard panel.runModal() == .OK, let dir = panel.url else { return }
        guard workspace.addReferencedNotesFolder(dir) != nil else {
            presentError(L("That folder is already inside this workspace."))
            return
        }
    }

    /// 把一个现有笔记目录搬进工作区（**复制**，原目录一个字节不动）。
    ///
    /// 同步跑（要读一遍全部 md + 复制附件），跑完弹一张报告：导进来几篇 / 几张图 /
    /// 改写了几条链接 / 哪些没解析出来。**静默跳过是绝对不行的**（同离线镜像那条规矩）。
    func importMarkdownFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = L("Import")
        panel.message = L("Choose a folder of Markdown notes (an Obsidian vault or a folder inside one).")
        guard panel.runModal() == .OK, let dir = panel.url else { return }
        do {
            let report = try workspace.importMarkdown(from: dir)
            Self.presentImportReport(report)
        } catch {
            presentError(error.localizedDescription)
        }
    }

    /// 导入报告（「导入笔记目录…」与侧栏「转为导入」共用）。`converted`：引用转导入时，引用取消了没有（nil = 普通导入）。
    static func presentImportReport(_ r: WorkspaceManager.MarkdownImportReport, converted: Bool? = nil) {
        let a = NSAlert()
        if r.isEmpty && converted != true {
            a.messageText = L("No notes found")
            a.informativeText = L("That folder has no Markdown files in it.")
        } else {
            a.messageText = String(format: L("Imported %d notes"), r.notes)
            var lines = [String(format: L("Copied into Notes/%@ — %d files in all, nothing was changed."),
                                r.folderName, r.files)]
            if r.merged {
                lines.append(String(format: L("Merged into the existing folder Notes/%@: %d files were already the same, %d were replaced (the old copies are in the Trash)."),
                                    r.folderName, r.unchanged, r.replaced.count))
                if !r.replaced.isEmpty { lines.append(r.replaced.prefix(8).joined(separator: "、")) }
            }
            if r.externalImages > 0 {
                lines.append(String(format: L("%d images from elsewhere in the vault were copied along, keeping their paths."),
                                    r.externalImages))
            }
            if !r.missingImages.isEmpty {
                lines.append(String(format: L("%d images could not be found: %@"),
                                    r.missingImages.count, r.missingImages.prefix(8).joined(separator: "、")))
            }
            if !r.unresolved.isEmpty {
                lines.append(String(format: L("%d [[links]] point at notes that are not here: %@"),
                                    r.unresolved.count, r.unresolved.prefix(8).joined(separator: "、")))
            }
            for f in r.failed.prefix(8) { lines.append("⚠︎ \(f.path) — \(f.reason)") }
            if converted == true {
                lines.append(L("The reference was removed; the original folder was not touched."))
            } else if converted == false {
                lines.append(L("Some files could not be copied, so the folder is still referenced. Fix the problem and try again."))
            }
            a.informativeText = lines.joined(separator: "\n")
        }
        a.addButton(withTitle: L("OK"))
        a.runModal()
    }

    func presentError(_ text: String) {
        let a = NSAlert()
        a.messageText = L("Could not complete that")
        a.informativeText = text
        a.addButton(withTitle: L("OK"))
        a.runModal()
    }

    /// 导入一批 PDF（打开面板 / 拖拽都走这里）：逐个算 hash 入库，选中最后一个。
    func ingest(urls: [URL]) {
        let pdfs = urls.filter { $0.pathExtension.lowercased() == "pdf" }
        guard !pdfs.isEmpty else { return }
        tabs.tab.isHashing = true
        Task { [weak self] in
            guard let self else { return }
            var lastId: String?
            var failures: [String] = []
            for url in pdfs {
                do { lastId = try await self.workspace.importPDF(at: url).document.id }   // 与 MCP import_pdf 同一条路
                catch { failures.append(error.localizedDescription) }
            }
            self.tabs.tab.isHashing = false
            if let lastId { _ = self.tabs.open(lastId) }
            if !failures.isEmpty { Alerts.report(message: failures.joined(separator: "\n"), in: self.window) }
        }
    }

    /// 打开一个**已存在**的工作区包（`.unrd`）：只认真实工作区，不接受普通/空文件夹，
    /// 也不允许现场新建（那是 `createNewWorkspace()` 的职责）。
    /// 面板在 `WorkspacePanels`（与启动页共用）。
    func chooseWorkspace() { WorkspacePanels.chooseExisting() }

    /// 新建工作区：选位置 + 起名，创建全新 `.unrd` 包并开一扇窗（见 `WorkspacePanels.createNew`）。
    func createNewWorkspace() { WorkspacePanels.createNew() }

    /// 「最近工作区」里的一项：已不存在或已不是真实工作区 → 提示 + 自动移除。
    func openRecentWorkspace(_ url: URL) {
        do {
            try WorkspaceManager.validate(url)
        } catch {
            WorkspaceRegistry.shared.removeRecent(url)
            WorkspaceRegistry.shared.missingRecentName = WorkspaceManager.defaultWorkspaceName(for: url)
            return
        }
        routeToWorkspace(url, strict: false)   // 刚验过，不必再验一遍
    }

    private func routeToWorkspace(_ url: URL, strict: Bool) {
        do { try WorkspaceRegistry.shared.route(to: url, strict: strict) }
        catch { present(error.localizedDescription) }
    }

    /// 选文件（面板留在窗口层），改库 + 重载交给标签自己（`DocTabModel.relocate`）。
    func relocate(_ doc: LibDocument) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = String(format: L("Choose the file for “%@”."), doc.title)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        tabs.tab.relocate(doc, url: url)
    }

    private func present(_ message: String) {
        let a = NSAlert()
        a.messageText = L("Workspace Error")
        a.informativeText = message
        a.addButton(withTitle: L("OK"))
        if let window { a.beginSheetModal(for: window) } else { a.runModal() }
    }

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
        static let consult = NSToolbarItem.Identifier("aux.consult")
        static let search = NSToolbarItem.Identifier("search")
        static let inspector = NSToolbarItem.Identifier("inspector")
    }

    private func makeToolbar() -> NSToolbar {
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
    private func adoptNewToolbarItems() {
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
        // Agent / 咨询 AI 两枚（2026-09-19 加）：接在平板 / 参考窗后面；两枚都被拖走了就放到弹性空白前
        for id in [ToolID.agent, ToolID.consult] where !adopted.contains(id.rawValue) {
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
         ToolID.agent, ToolID.consult,
         .flexibleSpace, ToolID.search, .inspectorTrackingSeparator, ToolID.inspector]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, ToolID.addPDF, ToolID.workspace, .sidebarTrackingSeparator,
         .space, .flexibleSpace,
         ToolID.zoom,
         ToolID.contents, ToolID.jumpBack, ToolID.jumpHistory,
         ToolID.ocr, ToolID.canvas, ToolID.night,
         ToolID.reference, ToolID.tablet, ToolID.agent, ToolID.consult,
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
        case ToolID.consult:
            return toggleButton(id, L("AI Panel"), "bubble.left.and.text.bubble.right", #selector(toggleConsultPanel))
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
        let it = NSToolbarItem(itemIdentifier: id)
        it.label = label
        it.paletteLabel = label
        it.toolTip = label
        it.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        it.target = self
        it.action = sel
        it.isBordered = true
        return it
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
        let it = NSToolbarItem(itemIdentifier: id)
        let btn = NSButton(frame: NSRect(x: 0, y: 0, width: 34, height: 26))
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        btn.imagePosition = .imageOnly
        btn.bezelStyle = .texturedRounded
        btn.setButtonType(.pushOnPushOff)
        btn.target = self
        btn.action = sel
        it.view = btn
        it.label = label
        it.paletteLabel = label
        it.toolTip = label
        return it
    }

    /// 把开关型按钮的按下态刷成当前状态。挂在几条现成的信号上：标签/会话的任何变化
    /// （`tabs.objectWillChange`，画板模式就在里面）、参考窗开合、以及 `UserDefaults`
    /// （夜间模式是 `@AppStorage`，内容层和菜单都可能改它）。
    ///
    /// 🔴 **每一处都只在值真变了时才写**（2026-09-19 用户报：内置面板滑入结束时整排工具栏按钮闪）。
    /// 这个函数跟着会话的每次变化跑（翻页 / 缩放 / 适配宽度），而给工具栏 item 换图标、改 `isHidden`、
    /// 改启用状态，哪怕是同一个值也可能让工具栏重排一遍。图标尤其如此：每次 `NSImage(systemSymbolName:)`
    /// 都是新对象，系统没法知道它和原来那张一样。真写了就记一行日志（`[TB]`），再闪时对照时间点看是不是这里。
    private func refreshToolbarStates() {
        guard let items = window?.toolbar?.items else { return }
        let night = UserDefaults.standard.bool(forKey: "nightMode")
        // 缩放组：group 走不走 `validateToolbarItem` 不好赌，这里显式推一次（两边同一个条件）。
        if let g = zoomItem {
            let on = session.pdf != nil
            if g.isEnabled != on {
                wsLog("[TB] 缩放组 isEnabled → \(on)")
                g.isEnabled = on
            }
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
                    wsLog("[TB] 夜间按钮图标 → \(symbol)")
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
                    wsLog("[TB] Agent 按钮 isHidden → \(!p.enabled)")
                    it.isHidden = !p.enabled
                }
                setState(btn, inspectorItem?.isCollapsed == false && inspectorVC?.currentTab == .agent)
            case ToolID.consult:
                let p = AIPanelModel.shared
                if it.isHidden == p.enabled {
                    wsLog("[TB] AI 按钮 isHidden → \(!p.enabled)")
                    it.isHidden = !p.enabled
                }
                setState(btn, p.mode == .inline ? p.isInlineOpen(tabs.windowID) : AIPanelWindowController.isShown)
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
            wsLog("[TB] 工作区按钮图标 → \(wsSymbol)")
            workspaceSymbol = wsSymbol
            item.image = NSImage(systemSymbolName: wsSymbol, accessibilityDescription: nil)
        }
    }
    /// 上面两枚按钮此刻挂着的图标名（判断「真变了没有」用；新建的 `NSImage` 之间没法比）。
    private var nightSymbol: String?
    private var workspaceSymbol: String?

    /// 要弹面板的三枚（目录 / OCR / 平板）得自带一个 `NSButton` 当 view —— `NSPopover` 必须锚在
    /// 一个真实的 view 上，而标准 `NSToolbarItem` 不把它内部那个按钮交出来。
    /// ⚠️ 外观因此可能与相邻的标准 item 略有出入（Tahoe 的玻璃胶囊怎么处理带 view 的 item，
    /// 只能真机看）；若不一致，退路是把这三个面板改成浮在阅读区上的层（同跳转历史窗）。
    private func popoverButton(_ id: NSToolbarItem.Identifier, _ label: String,
                               _ symbol: String, _ sel: Selector) -> NSToolbarItem {
        let it = NSToolbarItem(itemIdentifier: id)
        let btn = NSButton(frame: NSRect(x: 0, y: 0, width: 34, height: 26))
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        btn.imagePosition = .imageOnly
        btn.bezelStyle = .texturedRounded
        btn.isBordered = true
        btn.target = self
        btn.action = sel
        it.view = btn
        it.label = label
        it.paletteLabel = label
        it.toolTip = label
        return it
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


    /// 咨询 AI 开关（网页 AI 停用期间按钮藏着，见 `AIPanelModel.available`）。

    @objc private func toggleConsultPanel() {
        let p = AIPanelModel.shared
        if p.mode == .inline {
            p.setActiveHost(.inline(tabs.windowID))
            p.toggleInline(tabs.windowID)
        } else {
            AIPanelWindowController.toggle()
        }
        refreshToolbarStates()
    }

    @objc private func toggleNight() {
        let d = UserDefaults.standard
        d.set(!d.bool(forKey: "nightMode"), forKey: "nightMode")   // 与内容层的 @AppStorage 同一个键
    }

    @objc private func toggleReference() {
        if refWindow.isOpen { refWindow.close() }
        else { refWindow.open(preferring: tabs.tab.docID, workspace: workspace) }
    }

    /// 参考窗独立窗口的开合（见 `observeToolbarStates` 里那条订阅）。
    private func syncRefWindow(open: Bool, mode: RefWindowMode) {
        guard open, mode == .window else { dismissRefWindow(); return }
        if refWindowController == nil {
            refWindowController = RefWindowController(
                model: refWindow, workspace: workspace, app: app,
                currentDocID: { [weak self] in self?.tabs.tab.docID },
                onGotoMain: { [weak self] page in self?.session.jump(page: page, frac: 0, kind: .list) })
        }
        refWindowController?.show(attachedTo: window)
    }

    // MARK: 笔记小窗

    /// 把一篇笔记开成小窗。这篇已经有小窗了就把那扇提到前面（按笔记绑定，一篇一扇）。
    func openNoteWindow(_ ref: NoteRef) {
        if let hit = noteWindows.first(where: { $0.ref == ref }) {
            hit.show(attachedTo: window)
            return
        }
        let c = NoteWindowController(ref: ref, workspace: workspace)
        c.canSwitch = { [weak self, weak c] target in
            guard let self, let other = self.noteWindows.first(where: { $0 !== c && $0.ref == target }) else { return true }
            other.show(attachedTo: self.window)
            return false
        }
        c.onOpenInTab = { [weak self] ref in
            guard let self else { return }
            self.tabs.openMarkdown(ref)
            self.window?.makeKeyAndOrderFront(nil)
        }
        c.onClose = { [weak self] c in self?.noteWindows.removeAll { $0 === c } }
        noteWindows.append(c)
        workspace.noteWasOpened(ref)
        c.show(attachedTo: window)
    }

    /// 一篇 md 笔记改名 / 挪了目录（侧栏「重命名…」、MCP `rename_markdown`）：这个工作区**所有**窗口里开着它的
    /// 编辑器、标签、小窗都跟到新位置。编辑器原地换（光标 / 滚动 / 撤销都在），不重建。
    /// 🔴 必须在 `refreshNotes()` 之后**同步**调：标签与小窗是在下一拍（`$noteTrees` 经 `receive(on: .main)`）才去查
    /// 「这篇还在不在」的，赶在那之前换好，它们就不会把自己关掉。
    static func noteMoved(from old: NoteRef, to new: NoteRef, in workspace: WorkspaceManager) {
        guard old != new else { return }
        MarkdownDocView.noteMoved(from: old, to: new, in: workspace)
        for c in workspace.readers.all {
            c.tabs.noteMoved(from: old, to: new)
            for w in c.noteWindows where w.ref == old { w.noteMoved(to: new) }
        }
    }

    private func dismissNoteWindows() {
        let all = noteWindows
        noteWindows = []
        for c in all { c.dismiss() }
    }

    private func dismissRefWindow() {
        guard let c = refWindowController else { return }
        refWindowController = nil
        c.dismiss()
    }

    @objc private func searchChanged(_ sender: NSSearchField) {
        readerPane?.setSearchQuery(sender.stringValue)
    }

    // MARK: 工作区菜单
    //
    // 迁移前这是 `SidebarView` 里一条 SwiftUI `.toolbar`（装进 hosting controller 后整块失效）。
    // 「打开 / 新建 / 最近」窗口层自己就能做；「重命名 / 离线副本 / 同步」要弹的是侧栏那边的
    // sheet，发通知过去（见 `SidebarView` 里接住的那四条）。

    private func workspaceMenu() -> NSMenu {
        let m = NSMenu()
        m.delegate = self
        m.identifier = NSUserInterfaceItemIdentifier("workspace")
        buildWorkspaceMenu(m)
        return m
    }

    private func buildWorkspaceMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        // 启动页（本机最近的 + 各台服务器上的工作区），同「文件 › 工作区…」⇧⌘O
        add(menu, L("Workspaces…"), #selector(menuShowWorkspaces), symbol: "square.grid.2x2")
        menu.addItem(.separator())
        add(menu, L("Open Workspace…"), #selector(menuOpenWorkspace), symbol: "folder")
        add(menu, L("New Workspace…"), #selector(menuNewWorkspace), symbol: "folder.badge.plus")
        add(menu, L("Rename Workspace…"), #selector(menuRenameWorkspace), symbol: "pencil")
        add(menu, L("Open from Server…"), #selector(menuOpenFromServer), symbol: "server.rack")
        menu.addItem(.separator())
        // 服务器工作区（`SERVER-MODE-PLAN.md`）：本机缓存本身就是离线副本，不再给「保留离线副本」；
        // 打开 / 关闭时自动同步，开着时只推不拉，这里给一个立即推送的入口和一行状态。
        // 镜像与源盘互斥：镜像不能再做镜像，源盘也没有「同步回去」这回事——
        // 两个入口只出现一个，不给用户做无效选择的机会（沿用迁移前的判断）。
        if workspace.isServerWorkspace {
            menu.addItem(.sectionHeader(title: serverStatusLine))
            add(menu, L("Upload Changes Now"), #selector(menuPushNow), symbol: "arrow.up.circle")
            // 删得太多停下来了：在这里确认；同步时自动处理掉的冲突：在这里看
            if ServerSyncCoordinator.shared.pendingDeletes(of: workspace.folder) != nil {
                add(menu, L("Review Deletions…"), #selector(menuReviewDeletes), symbol: "exclamationmark.triangle")
            }
            let conflicts = ServerSyncCoordinator.shared.conflicts(of: workspace.folder).count
            if conflicts > 0 {
                add(menu, String(format: L("Sync Conflicts (%d)…"), conflicts), #selector(menuShowConflicts),
                    symbol: "arrow.triangle.branch")
            }
            // 就地变成缓存的原件（如移动硬盘上的）可以变回本地；App 缓存目录里的不给（变回了也还藏在 App 的数据目录里）
            if let folder = workspace.folder, !ServerSyncCoordinator.isInCachesFolder(folder) {
                add(menu, L("Convert to Local Workspace…"), #selector(menuConvertToLocal), symbol: "folder")
            }
            // 另存成一份独立的本地工作区（含全部 PDF、换新身份），这里的服务器工作区不动（§13.15）
            add(menu, L("Download as Local Workspace…"), #selector(menuDownloadAsLocal), symbol: "square.and.arrow.down")
        } else if workspace.isMirror {
            add(menu, L("Sync to Source…"), #selector(menuSyncToSource),
                symbol: "arrow.triangle.2.circlepath")
        } else {
            // 「保留离线副本」是**状态**不是动作：勾上 = 这个工作区我要能离线用。
            let keep = add(menu, L("Keep Offline Copy"), #selector(menuToggleOfflineCopy),
                           symbol: "externaldrive.badge.timemachine")
            keep.state = keptOffline ? .on : .off
            if keptOffline { menu.addItem(.sectionHeader(title: lastSyncedLine)) }
            add(menu, L("Upload to Server…"), #selector(menuUploadToServer), symbol: "icloud.and.arrow.up")
        }
        let recents = WorkspaceRegistry.shared.recents
        if !recents.isEmpty {
            menu.addItem(.separator())
            // 侧栏只留「快速切过去」；移除/清空统一在「文件 → 最近打开」。
            menu.addItem(.sectionHeader(title: L("Recent Workspaces")))
            for r in recents {
                let it = NSMenuItem(title: r.name, action: #selector(menuOpenRecent(_:)), keyEquivalent: "")
                it.target = self
                it.representedObject = WorkspaceRegistry.resolveOrSource(r).path
                // 换图标就够了，不加字：一眼看出「点它现在是离线读」
                it.image = NSImage(systemSymbolName: WorkspaceRegistry.opensOffline(r)
                                   ? "externaldrive.badge.timemachine" : "folder",
                                   accessibilityDescription: nil)
                menu.addItem(it)
            }
        }
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ sel: Selector, symbol: String? = nil) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: sel, keyEquivalent: "")
        it.target = self
        if let symbol { it.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        menu.addItem(it)
        return it
    }

    /// 这个工作区当下**确实**有一份可用的离线副本（记录挂着、文件也还在）。
    private var keptOffline: Bool {
        guard let folder = workspace.folder else { return false }
        return WorkspaceRegistry.shared.mirrorPath(forSource: folder, id: workspace.workspaceId) != nil
    }

    /// 借出记录就在源库自己的 meta 里，读它不额外开连接。
    private var lastSyncedLine: String {
        guard let at = workspace.checkouts.first?.lastSyncedAt, let d = ISO.date(at) else {
            return L("Never synced back")
        }
        return String(format: L("Last synced %@"), d.formatted(date: .abbreviated, time: .shortened))
    }

    /// 服务器工作区的那一行状态（菜单打开时现算）。
    private var serverStatusLine: String {
        let host = workspace.serverURL.flatMap { URL(string: $0)?.host } ?? ""
        switch ServerSyncCoordinator.shared.status(of: workspace.folder) {
        case .synced(let d)?:
            return String(format: L("Server %@ · synced %@"), host, d.formatted(date: .omitted, time: .shortened))
        case .syncing?: return String(format: L("Server %@ · syncing…"), host)
        case .offline?: return String(format: L("Server %@ · offline, using the local copy"), host)
        case .failed(let m)?: return String(format: L("Server %@ · sync failed: %@"), host, m)
        case .noAccount?: return L("Not signed in to this server (Settings › Servers)")
        case .needsConfirm(let n)?: return String(format: L("Server %@ · paused: %d deletions need your OK"), host, n)
        case nil: return String(format: L("Server %@"), host)
        }
    }

    @objc private func menuOpenFromServer() {
        window?.contentViewController?.presentAsSheet(OpenFromServerController())
    }
    @objc private func menuUploadToServer() {
        window?.contentViewController?.presentAsSheet(UploadToServerController(workspace: workspace))
    }
    @objc private func menuPushNow() {
        let ws = workspace
        Task { await ServerSyncCoordinator.shared.push(ws) }
    }

    /// 同步卡在「删得太多要确认」时直接弹确认框（原先只在工作区菜单里多一项「检查删除…」，用户发现不了，
    /// 同步一直卡着）。`pendingDeletes` 在 `status` 之前写好，`receive(on:)` 异步一拍后读得到。
    private func observeDeletePrompt() {
        ServerSyncCoordinator.shared.$status
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, let win = self.window, win.isVisible, win.attachedSheet == nil,
                      let x = ServerSyncCoordinator.shared.claimDeletePrompt(of: self.workspace.folder) else { return }
                self.presentDeleteReview(x, in: win)
            }
            .store(in: &bag)
    }

    /// 「删得太多先问」：说清这次要从服务器删掉多少、各是什么，确认了才推。
    @objc private func menuReviewDeletes() {
        guard let win = window, let x = ServerSyncCoordinator.shared.pendingDeletes(of: workspace.folder) else { return }
        presentDeleteReview(x, in: win)
    }

    private func presentDeleteReview(_ x: SyncDeleteGuard.Excess, in win: NSWindow) {
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = String(format: L("Delete %d items from the server?"), x.total)
        let lines = x.byTable.prefix(6).map { "\(ServerSyncCoordinator.tableName($0.table)) × \($0.count)" }
        a.informativeText = L("These were deleted on this Mac. Uploading will delete them on the server and on your other devices too. Nothing has been uploaded yet.")
            + "\n\n" + lines.joined(separator: "\n")
        a.addButton(withTitle: L("Delete on Server"))
        a.addButton(withTitle: L("Not Now"))
        a.buttons.first?.hasDestructiveAction = true
        let ws = workspace
        a.beginSheetModal(for: win) { resp in
            if resp == .alertFirstButtonReturn { ServerSyncCoordinator.shared.confirmDeletes(ws) }
        }
    }

    /// 同步冲突报告：两边改了同一处时已经按规则自动处理了，这里列出来让用户知道（新的在上）。
    @objc private func menuShowConflicts() {
        guard let win = window else { return }
        let list = ServerSyncCoordinator.shared.conflicts(of: workspace.folder)
        guard !list.isEmpty else { return }
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 440, height: 220))
        text.isEditable = false
        text.drawsBackground = false
        text.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        text.textColor = .labelColor
        text.string = list.reversed().map { "\($0.at.formatted(date: .omitted, time: .shortened))  \($0.text)" }
            .joined(separator: "\n")
        let scroll = NSScrollView(frame: text.frame)
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.documentView = text
        let a = NSAlert()
        a.messageText = String(format: L("%d sync conflicts were resolved automatically"), list.count)
        a.informativeText = L("The same item was changed on two devices. The newer change was kept (for an edit against a delete, the edit). Nothing needs to be done unless something looks wrong.")
        a.accessoryView = scroll
        a.addButton(withTitle: L("OK"))
        a.addButton(withTitle: L("Clear List"))
        let folder = workspace.folder
        a.beginSheetModal(for: win) { resp in
            if resp == .alertSecondButtonReturn { ServerSyncCoordinator.shared.clearConflicts(of: folder) }
        }
    }
    /// 「变回本地工作区…」：确认后停同步、去掉库里记的服务器（服务器上那份不动）。
    /// 本机没有文件的书列出来：变回之后不会再从服务器下载（原本就缺文件的旧版本也在其中，所以只提示、不拦）。
    @objc private func menuConvertToLocal() {
        guard let win = window else { return }
        let ws = workspace
        let missing = ws.documents.filter { !ws.hasLocalFile($0.id) }.map(\.title)
        let a = NSAlert()
        a.messageText = String(format: L("Convert “%@” to a local workspace?"), ws.name.isEmpty ? L("Workspace") : ws.name)
        var text = L("It will stop syncing with the server. The copy on the server isn’t touched; changes you make here from now on stay on this Mac.")
        if !missing.isEmpty {
            let names = missing.prefix(8).joined(separator: "、") + (missing.count > 8 ? "…" : "")
            text += "\n\n" + String(format: L("%d PDFs aren’t on this Mac and won’t be downloaded from the server afterwards: %@"),
                                    missing.count, names)
        }
        a.informativeText = text
        a.addButton(withTitle: L("Convert to Local Workspace"))
        a.addButton(withTitle: L("Cancel"))
        a.beginSheetModal(for: win) { [weak self] resp in
            guard resp == .alertFirstButtonReturn else { return }
            Task { @MainActor in
                do {
                    try await ServerSyncCoordinator.shared.detach(ws)
                    self?.refreshToolbarStates()    // 工具栏的工作区图标不跟工作区的变化刷，这里推一次
                } catch {
                    self?.presentError(error.localizedDescription)
                }
            }
        }
    }

    /// 「下载为本地工作区…」：先选保存位置（默认名「<名字>（本地）」），再在面板里做（`DownloadAsLocalController`）。
    @objc private func menuDownloadAsLocal() {
        guard let win = window else { return }
        let ws = workspace
        let panel = NSSavePanel()
        panel.allowedContentTypes = [WorkspacePanels.workspaceType]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = String(format: L("%@ (Local)"), ws.name.isEmpty ? L("Workspace") : ws.name)
        panel.prompt = L("Save")
        panel.message = L("Choose where to save the local workspace. It gets every PDF, note and image, and doesn’t sync with the server.")
        panel.beginSheetModal(for: win) { [weak self] resp in
            guard resp == .OK, let url = panel.url, let self else { return }
            // 选到了已有的工作区：不覆盖（保存面板问过「替换」也不行，那是一整库笔记）
            if WorkspaceManager.hasLibrary(url) {
                self.presentError(ServerExport.Failure.destinationIsWorkspace.localizedDescription)
                return
            }
            DispatchQueue.main.async {
                self.window?.contentViewController?.presentAsSheet(DownloadAsLocalController(workspace: ws, destination: url))
            }
        }
    }

    /// 这扇窗口眼下显示着这本书吗（标签、参考窗）。「移除本机文件」前要问（`ServerSyncCoordinator.removeLocalFile`）。
    func isShowing(documentId: String) -> Bool {
        tabs.tab.docID == documentId || (refWindow.docID == documentId && refWindow.pdf != nil)
    }

    @objc private func addPDF() { openPDF() }
    @objc private func menuShowWorkspaces() { WorkspacesWindowController.show() }
    @objc private func menuOpenWorkspace() { chooseWorkspace() }
    @objc private func menuNewWorkspace() { createNewWorkspace() }
    // 工具栏里的工作区菜单是本窗口的：直接交给本窗口的侧栏（原先发广播、各窗口问「我是不是 key」）
    @objc private func menuRenameWorkspace() { sidebarVC?.renameWorkspace() }
    @objc private func menuSyncToSource() { sidebarVC?.presentSync(.fromMirror, switchTo: nil) }
    @objc private func menuToggleOfflineCopy() {
        if keptOffline { sidebarVC?.confirmDropMirror() } else { sidebarVC?.presentMakeMirror() }
    }
    @objc private func menuOpenRecent(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        openRecentWorkspace(URL(fileURLWithPath: path))
    }

    // MARK: 弹出面板

    @objc private func showContents(_ sender: NSButton) {
        if tabs.tab.noteRef != nil {
            let vc = NoteTOCPanelController(tabs: tabs, workspace: workspace)
            vc.onPicked = { [weak self] in self?.popover?.performClose(nil) }
            present(vc, from: sender)
            return
        }
        let vc = TOCPanelController(tabs: tabs)
        vc.onPicked = { [weak self] in self?.popover?.performClose(nil) }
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
        if let p = popover, p.isShown {
            p.performClose(nil)
            popover = nil
            return
        }
        let p = NSPopover()
        p.contentViewController = vc
        p.behavior = .transient
        popover = p
        // 尺寸显式给死：尺寸不定的 popover 定位起来就是「跑偏」。面板在 `viewDidLoad` 里按内容算好
        // `preferredContentSize`（之后内容变高变矮，弹出框跟着它变）。
        _ = vc.view
        p.contentSize = vc.preferredContentSize != .zero ? vc.preferredContentSize : vc.view.fittingSize
        let inWindow = view.superview?.convert(view.frame, to: nil) ?? .zero
        wsLog("popover 锚点：bounds=\(view.bounds) 窗口内=\(inWindow)"
              + " 翻转=\(view.isFlipped) 尺寸=\(p.contentSize)"
              + " 屏幕高=\(view.window?.screen?.frame.height ?? -1)"
              + " 窗口frame=\(view.window?.frame ?? .zero)")
        // 🔴 **`.maxY` 才是这里的「按钮下方」**：`NSToolbarItemViewer` 里那个 `NSButton`
        // 是**翻转坐标系**（2026-09-01 日志实测 `翻转=true`），翻转视图里 maxY 是视觉下边。
        // 别照搬「非翻转时 minY 在下」的直觉——工具栏这一层恰恰相反。
        p.show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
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

extension ReaderWindowController: NSMenuDelegate {
    /// 工作区菜单**展开前**重建：离线副本的开关状态、最近列表都可能在两次点击之间变了。
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu.identifier?.rawValue == "workspace" else { return }
        buildWorkspaceMenu(menu)
    }
}

/// 阅读窗口：上屏前一刻的钩子（`NATIVE-TABS-PLAN.md §10`）。切标签不靠它（那是 `ReaderTabGroups` 观察系统标签组），
/// 只兜「后台标签没被选中就直接上屏」：界面还没建就先建。`order(_:relativeTo:)` 是所有上屏方式的必经之处。
final class ReaderNSWindow: NSWindow {
    var beforeOrderIn: (() -> Void)?

    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        // 不看 `isVisible`：没选中的标签窗口一直算可见（`NSWindow.isSelectedTab`）。钩子自己幂等
        if place != .out { beforeOrderIn?() }
        super.order(place, relativeTo: otherWin)
    }
}

// MARK: - 菜单项的可用与勾选（响应者链上的菜单项由 key 窗口这一扇判断，`NATIVE-TABS-PLAN.md §10.3`）

extension ReaderWindowController: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let s = session
        switch menuItem.action {
        case #selector(toggleSidebarPane(_:)):
            menuItem.title = chromeRealized && !sidebarItem.isCollapsed ? L("Hide Sidebar") : L("Show Sidebar")
            return true
        case #selector(toggleInspectorPane(_:)):
            menuItem.title = chromeRealized && !inspectorItem.isCollapsed ? L("Hide Inspector") : L("Show Inspector")
            return true
        case #selector(toggleScanAlign(_:)):
            menuItem.state = s.scanAlign != nil ? .on : .off   // 勾 = 当前文档开着对齐；没开文档时灰掉
            return s.pdf != nil
        case #selector(toggleScanEnhance(_:)):
            menuItem.state = ScanEnhance.isOn(s.contentHash) ? .on : .off
            return s.pdf != nil && !s.contentHash.isEmpty
        case #selector(toggleCanvasMode(_:)):
            menuItem.state = s.canvasMode ? .on : .off
            return s.pdf != nil   // 画板模式只对 PDF 有意义
        case #selector(goToPage(_:)), #selector(addBookmarkHere(_:)):
            return s.pdf != nil   // 空标签 / Markdown 笔记没有「第几页」可言
        case #selector(zoomInReader(_:)), #selector(zoomOutReader(_:)), #selector(zoomReaderToFitWidth(_:)):
            return readerPane?.readerView != nil || readerPane?.imageView != nil
        case #selector(renameCurrentNote(_:)):
            return tabs.tab.noteRef != nil
        case #selector(toggleAgentPanel(_:)):
            menuItem.state = chromeRealized && !inspectorItem.isCollapsed && inspectorVC.currentTab == .agent ? .on : .off
            return AgentPanelModel.shared.enabled
        case #selector(toggleReferenceWindow(_:)):
            menuItem.state = refWindow.isOpen ? .on : .off
            return true
        default:
            return true
        }
    }
}

#if DEBUG
// MARK: - 自测用的访问口（`Sources/SelfTest/`，只在 Debug 包里有）
extension ReaderWindowController {
    var selfTestReaderView: ReaderView? { readerPane?.readerView }
    var selfTestInspector: InspectorViewController { inspectorVC }
    var selfTestInspectorCollapsed: Bool { inspectorItem.isCollapsed }
    var selfTestSidebar: SidebarViewController? { sidebarVC }
}
#endif
