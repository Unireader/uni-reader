import AppKit
import Combine
import UniCore

/// 主菜单（代码构建）。原先是 SwiftUI 的 `.commands { }`，迁移后由这里全权负责
/// （方案 `archive/APPKIT-WINDOW-PLAN.md` §3）。
///
/// **窗口里的命令走响应者链**（`NATIVE-TABS-PLAN.md §10.3`，2026-11-29）：菜单项 `target = nil`，
/// 系统把动作发给 key 窗口那条链——阅读窗口的动作方法挂在 `ReaderWindowController`（它再转给窗格 / 侧栏），
/// 可用与勾选由它的 `validateMenuItem` 定；没有阅读窗口在前面时这些项自动变灰。
/// 原先是通知广播给所有窗口、各自判断「我是不是 key」：开 N 个标签就 N 份订阅，还出过「⌘W 连锁关掉整组」。
/// 标签相关的项用系统动作（`performClose:` / `selectNextTab:` / `toggleTabOverview:` …），系统见到就会补齐
/// 「关闭窗口 ⇧⌘W」「关闭其他标签页」这些（`spike/native-tabs-menu-probe.swift`）。
/// 编辑七项也走响应者链（`editMenu`，落点见 `EditSurface`）；笔架、夜间、书写锁定这类全 App 一份的状态直接改。
@MainActor
enum MainMenu {

    /// `actions`：菜单动作的接收者，由 `AppDelegate` 建好传进来（带着 `AppModel`；原来是单例 + 隐式解包的 `app`，
    /// `install` 之前有菜单动作就崩，清理方案 P0-26）。
    static func install(actions a: MenuActions) {
        fixedShortcuts = []
        NSApp.mainMenu = build(actions: a)
        if shortcutsObserver == nil {
            shortcutsObserver = Shortcuts.shared.changed.sink { applyShortcuts() }
        }
    }

    /// 建一份主菜单并套上当前快捷键（不装到 App 上；界面测试 `MainMenuTests` 离屏检查它）。
    static func build(actions a: MenuActions) -> NSMenu {
        let main = NSMenu()
        main.addItem(appMenu(a))
        main.addItem(fileMenu(a))
        main.addItem(editMenu(a))
        main.addItem(viewMenu(a))
        main.addItem(aiMenu(a))
        main.addItem(windowMenu(a))
        main.addItem(helpMenu(a))
        applyShortcuts()
        return main
    }

    // MARK: 可改的快捷键

    /// 可改快捷键的菜单项，按动作登记；设置页改了就地重设 key equivalent，菜单不重建。
    private static var bound: [ShortcutAction: NSMenuItem] = [:]
    /// 菜单里写死的快捷键（基础命令，不进映射表）：装配菜单时顺手登记，`Shortcuts.reserved` 由它生成
    /// （清理方案 T9 / AL B25：原来另抄一份，菜单改了那边不跟着变）。
    private(set) static var fixedShortcuts: [(combo: KeyCombo, name: String)] = []
    private static var shortcutsObserver: AnyCancellable?

    /// 把映射表里的当前值写到各菜单项上（用户清掉的 → 没有快捷键）。
    static func applyShortcuts() {
        for (action, it) in bound {
            if let c = Shortcuts.shared.combo(for: action) {
                it.keyEquivalent = c.menuKeyEquivalent
                it.keyEquivalentModifierMask = c.mods
            } else {
                it.keyEquivalent = ""
                it.keyEquivalentModifierMask = []
            }
        }
    }

    // MARK: 构件

    /// 容器项（顶层每一项都是「一个带 submenu 的空 item」，AppKit 的规矩）。
    private static func container(_ title: String) -> (NSMenuItem, NSMenu) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: title)
        item.submenu = menu
        return (item, menu)
    }

    /// 普通项。`sel` 为 nil = 灰项；`target` 为 nil 时走响应者链（系统动作就靠这个）。
    /// `key`/`mods` 是**固定**快捷键（基础命令）；可改的传 `shortcut:`，值由 `applyShortcuts` 按映射表填。
    private static func item(_ title: String, _ sel: Selector?, key: String = "",
                             mods: NSEvent.ModifierFlags = .command,
                             target: AnyObject? = nil, tag: Int = 0,
                             represented: Any? = nil, shortcut: ShortcutAction? = nil) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        it.keyEquivalentModifierMask = mods
        it.target = target
        it.tag = tag
        it.representedObject = represented
        if let shortcut { bound[shortcut] = it }
        else if !key.isEmpty { fixedShortcuts.append((KeyCombo(menuKey: key, mods), title)) }
        return it
    }

    /// 发给 key 窗口那条响应者链的项（`target = nil`）——菜单里绝大多数都是这种。
    private static func send(_ title: String, _ sel: Selector,
                             key: String = "", mods: NSEvent.ModifierFlags = .command,
                             shortcut: ShortcutAction? = nil) -> NSMenuItem {
        item(title, sel, key: key, mods: mods, shortcut: shortcut)
    }

    private typealias R = ReaderWindowController

    // MARK: 各菜单

    private static func appMenu(_ a: MenuActions) -> NSMenuItem {
        let (item0, m) = container("UniReader")
        m.addItem(item(L("About UniReader"), #selector(NSApplication.orderFrontStandardAboutPanel(_:))))
        m.addItem(.separator())
        m.addItem(item(L("Check for Updates…"), #selector(MenuActions.checkForUpdates(_:)),
                       target: a))
        m.addItem(.separator())
        m.addItem(item(L("Settings…"), #selector(MenuActions.openSettings(_:)), key: ",",
                       target: a))
        m.addItem(.separator())
        let services = NSMenu(title: L("Services"))
        let servicesItem = NSMenuItem(title: L("Services"), action: nil, keyEquivalent: "")
        servicesItem.submenu = services
        NSApp.servicesMenu = services
        m.addItem(servicesItem)
        m.addItem(.separator())
        m.addItem(item(L("Hide UniReader"), #selector(NSApplication.hide(_:)), key: "h"))
        m.addItem(item(L("Hide Others"), #selector(NSApplication.hideOtherApplications(_:)),
                       key: "h", mods: [.command, .option]))
        m.addItem(item(L("Show All"), #selector(NSApplication.unhideAllApplications(_:))))
        m.addItem(.separator())
        m.addItem(item(L("Quit UniReader"), #selector(NSApplication.terminate(_:)), key: "q"))
        return item0
    }

    private static func fileMenu(_ a: MenuActions) -> NSMenuItem {
        let (item0, m) = container(L("File"))
        // ⌘N / ⌘T 同一个动作（用户 2026-11-28：「这两个作用应该是一样的」）：系统标签栏「+」也是 `newWindowForTab:`
        m.addItem(send(L("New Window"), #selector(NSResponder.newWindowForTab(_:)), key: "n"))
        m.addItem(send(L("Open PDF…"), #selector(R.openPDFFile(_:)), key: "o"))
        m.addItem(send(L("Quick Open…"), #selector(R.showQuickOpen(_:)), shortcut: .quickOpen))
        m.addItem(send(L("New Tab"), #selector(NSResponder.newWindowForTab(_:)), key: "t"))
        m.addItem(.separator())
        m.addItem(send(L("New Markdown Note"), #selector(R.createMarkdownNote(_:)), key: "n", mods: [.command, .shift]))
        m.addItem(send(L("New Notes Folder…"), #selector(R.createNoteFolder(_:))))
        // 笔记标签顶上的标题区 2026-11-28 去掉了（名字进工具栏），点标题改名换成这一项（侧栏右键「重命名…」照旧）
        m.addItem(send(L("Rename Note…"), #selector(R.renameCurrentNote(_:))))
        m.addItem(send(L("New Board…"), #selector(R.createBoard(_:)), key: "n", mods: [.command, .control]))
        m.addItem(send(L("Import Notes Folder…"), #selector(R.importNotesFolder(_:))))
        m.addItem(send(L("Reference Notes Folder…"), #selector(R.referenceNotesFolder(_:))))
        m.addItem(send(L("Import Web Page Folder…"), #selector(R.importWebPageFolder(_:))))
        m.addItem(.separator())
        // 最近打开：内容随 registry 变，交给 delegate 在展开前重建（见 `RecentMenuDelegate`）。
        let recent = NSMenuItem(title: L("Open Recent"), action: nil, keyEquivalent: "")
        let recentMenu = NSMenu(title: L("Open Recent"))
        recentMenu.delegate = a.recentDelegate
        recent.submenu = recentMenu
        m.addItem(recent)
        // 启动页：本机最近的 + 各台服务器上的工作区（`WorkspacesWindowController`）
        m.addItem(item(L("Workspaces…"), #selector(MenuActions.openWorkspaces(_:)), key: "o",
                       mods: [.command, .shift], target: a))
        m.addItem(.separator())
        // 兜底那两套（`BACKUP-PLAN.md`）：误删找回来、库回到某个时间点。
        m.addItem(send(L("Recently Deleted…"), #selector(R.showRecentlyDeleted(_:))))
        m.addItem(send(L("Workspace Backups…"), #selector(R.showWorkspaceBackups(_:))))
        m.addItem(.separator())
        // 系统的关闭：key 窗口自己关（阅读窗口、笔记小窗、参考窗、设置窗都一样）；窗口有标签时系统会把它改叫「关闭标签页」。
        m.addItem(item(L("Close"), #selector(NSWindow.performClose(_:)), key: "w"))
        // 关掉整组标签（同 Safari / Finder 的 ⇧⌘W）。系统给标签补的同名项用的是没公开的动作，补不补也不稳定
        //（`spike/native-tabs-menu-probe.swift`），所以自己放一项、用公开 API 关
        m.addItem(send(L("Close Window"), #selector(R.closeTabGroup(_:)), key: "w", mods: [.command, .shift]))
        return item0
    }

    /// 编辑七项一律走响应者链（标准动作、`target = nil`，清理方案第 67 项）：文字框、网页、Markdown 编辑区当第一响应者时
    /// 它们自己接；焦点不在那些地方时，剪切等五项落到阅读窗口控制器、撤销 / 重做由阅读窗口自己接，都转给标签眼下显示的
    /// 阅读区 / 草稿纸（`EditSurface`）。
    private static func editMenu(_ a: MenuActions) -> NSMenuItem {
        let (item0, m) = container(L("Edit"))
        m.addItem(send(L("Undo"), #selector(ReaderNSWindow.undo(_:)), key: "z"))
        m.addItem(send(L("Redo"), #selector(ReaderNSWindow.redo(_:)), key: "z", mods: [.command, .shift]))
        m.addItem(.separator())
        m.addItem(send(L("Cut"), #selector(NSText.cut(_:)), key: "x"))
        m.addItem(send(L("Copy"), #selector(NSText.copy(_:)), key: "c"))
        m.addItem(send(L("Paste"), #selector(NSText.paste(_:)), key: "v"))
        m.addItem(send(L("Delete"), #selector(NSText.delete(_:))))
        m.addItem(send(L("Select All"), #selector(NSText.selectAll(_:)), key: "a"))
        m.addItem(.separator())
        m.addItem(send(L("Find…"), #selector(R.beginReaderSearch(_:)), key: "f"))
        m.addItem(send(L("Find Next"), #selector(R.findNextInReader(_:)), key: "g"))
        m.addItem(send(L("Find Previous"), #selector(R.findPreviousInReader(_:)), key: "g", mods: [.command, .shift]))
        m.addItem(send(L("Search Results List"), #selector(R.toggleSearchResultsList(_:)), key: "f", mods: [.command, .option]))
        return item0
    }

    private static func viewMenu(_ a: MenuActions) -> NSMenuItem {
        let (item0, m) = container(L("View"))
        // 这一整个菜单的快捷键都可改（默认值见 `ShortcutAction.defaultCombo`，设置 › 快捷键）。
        // 侧栏 / Inspector：动作挂在窗口控制器上（不用分栏控制器的 `toggleSidebar:`——焦点在窗口本身时分栏控制器不在响应者链上，
        // 菜单项会变灰），标题按开合换成「显示 / 隐藏…」（`ReaderWindowController.validateMenuItem`）
        m.addItem(send(L("Show Sidebar"), #selector(R.toggleSidebarPane(_:)), shortcut: .toggleSidebar))
        m.addItem(send(L("Reveal Current Tab in Sidebar"), #selector(R.revealInSidebar(_:)), shortcut: .revealInSidebar))
        m.addItem(send(L("Show Inspector"), #selector(R.toggleInspectorPane(_:)), shortcut: .toggleInspector))
        // 参考窗开关：阅读窗口是 key 时由它开合；参考窗自己是 key 时由它关自己（`RefWindowController` 也接这个动作）
        m.addItem(send(L("Reference Window"), #selector(R.toggleReferenceWindow(_:)), shortcut: .refWindow))
        m.addItem(.separator())
        m.addItem(send(L("Zoom In"), #selector(R.zoomInReader(_:)), shortcut: .zoomIn))
        m.addItem(send(L("Zoom Out"), #selector(R.zoomOutReader(_:)), shortcut: .zoomOut))
        m.addItem(send(L("Zoom to Fit Width"), #selector(R.zoomReaderToFitWidth(_:)), shortcut: .zoomFit))
        m.addItem(.separator())
        // 跳转历史（`JumpHistory`）：默认 ⌘[ / ⌘] 是浏览器/Xcode 的通用口径；
        // 浮窗开关默认 ⌥⌘J —— ⌥⌘H 是系统的「隐藏其他」，抢不得。
        // 书签：默认 ⌘D 在**当前阅读位置**加一枚（落点更精确的那条入口是阅读区右键「在此添加书签」）。
        m.addItem(send(L("Add Bookmark"), #selector(R.addBookmarkHere(_:)), shortcut: .addBookmark))
        m.addItem(.separator())
        // 不用 `goBack:` / `goForward:`：网页视图自己接这两个动作，网页历史走到头时菜单项就灰了，回不到窗口的历史
        m.addItem(send(L("Back to Previous Position"), #selector(R.navigateBack(_:)), shortcut: .jumpBack))
        m.addItem(send(L("Forward to Next Position"), #selector(R.navigateForward(_:)), shortcut: .jumpForward))
        m.addItem(send(L("Jump History"), #selector(R.toggleJumpHistoryPanel(_:)), shortcut: .jumpHistory))
        // 跳转到指定页：默认 ⌃G（用户 2026-09-21 指定）。⌘G 是系统的「查找下一个」口径，不占。
        m.addItem(send(L("Go to Page…"), #selector(R.goToPage(_:)), shortcut: .gotoPage))
        m.addItem(.separator())
        // 笔记里遮住的内容（`||答案||`、`> [!hide]`）：全部显示 / 全部遮住（2026-12-14 用户定；右键菜单里也有）
        m.addItem(send(L("Show All Hidden Content"), #selector(R.showAllHiddenContent(_:))))
        m.addItem(send(L("Hide All Hidden Content"), #selector(R.hideAllHiddenContent(_:))))
        m.addItem(.separator())
        // 标签栏：系统动作，标题由系统按状态换（显示 / 隐藏标签栏）
        m.addItem(item(L("Show Tab Bar"), #selector(NSWindow.toggleTabBar(_:))))
        m.addItem(item(L("Show All Tabs"), #selector(NSWindow.toggleTabOverview(_:)), key: "\\", mods: [.command, .shift]))
        m.addItem(item(L("Customize Toolbar…"), #selector(NSWindow.runToolbarCustomizationPalette(_:)), mods: []))
        m.addItem(.separator())
        // 笔架/模式（设备级全局状态，直接调 AppModel——与画布笔架、平板环形盘同一套 apply 路径）
        for i in 0..<4 {
            m.addItem(item(String(format: L("Pen Slot %d"), i + 1),
                           #selector(MenuActions.penSlot(_:)),
                           target: a, tag: i, shortcut: .penSlot(i)))
        }
        m.addItem(item(L("Eraser"), #selector(MenuActions.padMode(_:)),
                       target: a, represented: "erase", shortcut: .eraser))
        m.addItem(item(L("Page Turn"), #selector(MenuActions.padMode(_:)),
                       target: a, represented: "page", shortcut: .pageTurn))
        m.addItem(item(L("Write"), #selector(MenuActions.padMode(_:)),
                       target: a, represented: "note", shortcut: .write))
        m.addItem(item(L("Writing Lock"), #selector(MenuActions.toggleWritingLock(_:)),
                       target: a, shortcut: .writingLock))
        m.addItem(.separator())
        // 夜间：全 App 一份（`nightMode` 偏好），不用哪扇窗口认领
        m.addItem(item(L("Night Mode"), #selector(MenuActions.toggleNightMode(_:)),
                       target: a, shortcut: .nightMode))
        // 笔记阅读背景：全 App 一份（`MarkdownLook.readingTintKey` / `readingPatternKey`，同设置 › 阅读 › 笔记背景），
        // 用在整页笔记和笔记小窗；勾选状态见 `MenuActions.validateMenuItem`
        let (bgItem, bg) = container(L("Note Background"))
        bg.addItem(item(L("Paper Color"), #selector(MenuActions.toggleReadingTint(_:)), mods: [], target: a))
        bg.addItem(.separator())
        for p in MarkdownLook.ReadingPattern.allCases {
            bg.addItem(item(p.title, #selector(MenuActions.setReadingPattern(_:)), mods: [],
                            target: a, represented: p.rawValue))
        }
        m.addItem(bgItem)
        m.addItem(send(L("Canvas Mode"), #selector(R.toggleCanvasMode(_:)), shortcut: .canvasMode))
        // 扫描页对齐（`SCAN-ALIGN-PLAN.md`）：按文件记、不常切，不配默认快捷键。勾选状态见 `ReaderWindowController.validateMenuItem`。
        m.addItem(send(L("Align Scanned Pages"), #selector(R.toggleScanAlign(_:))))
        // 扫描页增强（`ScanEnhance`）：按文档记在本机，参数在设置 ›「阅读」
        m.addItem(send(L("Enhance Scanned Pages"), #selector(R.toggleScanEnhance(_:))))
        return item0
    }

    private static func aiMenu(_ a: MenuActions) -> NSMenuItem {
        let (item0, m) = container(L("AI"))
        m.addItem(send(L("Agent Panel"), #selector(R.toggleAgentPanel(_:)), shortcut: .agentPanel))
        m.addItem(.separator())
        // 框选截图工具（同笔架上那一格）：全 App 一份的指针工具
        m.addItem(item(L("Snip to AI"), #selector(MenuActions.toggleSnipTool(_:)),
                       target: a, shortcut: .snipToAI))
        return item0
    }

    private static func windowMenu(_ a: MenuActions) -> NSMenuItem {
        let (item0, m) = container(L("Window"))
        m.addItem(item(L("Minimize"), #selector(NSWindow.performMiniaturize(_:)), key: "m"))
        m.addItem(item(L("Zoom"), #selector(NSWindow.performZoom(_:))))
        m.addItem(.separator())
        // 标签：系统动作（一个标签 = 一扇窗口，`NATIVE-TABS-PLAN.md`）
        m.addItem(item(L("Show Previous Tab"), #selector(NSWindow.selectPreviousTab(_:)), key: "\t", mods: [.control, .shift]))
        m.addItem(item(L("Show Next Tab"), #selector(NSWindow.selectNextTab(_:)), key: "\t", mods: .control))
        m.addItem(item(L("Move Tab to New Window"), #selector(NSWindow.moveTabToNewWindow(_:))))
        m.addItem(item(L("Merge All Windows"), #selector(NSWindow.mergeAllWindows(_:))))
        m.addItem(.separator())
        m.addItem(item(L("Bring All to Front"), #selector(NSApplication.arrangeInFront(_:))))
        NSApp.windowsMenu = m   // 系统会把窗口列表自动续在后面
        return item0
    }

    /// 帮助：导出排查日志（`DiagnosticLogExport`，发布版也有：出了问题当场导出交回来）。
    private static func helpMenu(_ a: MenuActions) -> NSMenuItem {
        let (item0, m) = container(L("Help"))
        m.addItem(item(L("Export Diagnostic Log…"), #selector(MenuActions.exportDiagnosticLog(_:)),
                       target: a))
        NSApp.helpMenu = m
        return item0
    }
}

/// 菜单动作的接收者（`@objc` selector 得挂在一个对象上）。
@MainActor
final class MenuActions: NSObject {
    let app: AppModel
    /// 「最近打开」子菜单（展开前重建），它建的菜单项也以本对象为接收者。
    private(set) lazy var recentDelegate = RecentMenuDelegate(actions: self)

    init(app: AppModel) {
        self.app = app
        super.init()
    }

    @objc func openSettings(_ sender: Any?) { SettingsWindowController.show() }

    @objc func checkForUpdates(_ sender: Any?) { UpdaterService.shared.checkForUpdates() }

    /// 帮助 › 导出排查日志…
    @objc func exportDiagnosticLog(_ sender: Any?) { DiagnosticLogExport.run() }

    @objc func penSlot(_ sender: NSMenuItem) {
        guard app.pens.count > sender.tag else { return }
        app.applyPenSelection(index: sender.tag)
    }

    @objc func padMode(_ sender: NSMenuItem) {
        guard let mode = sender.representedObject as? String else { return }
        app.setPadMode(mode)
    }

    /// 书写锁定：设备级全局状态（平板上的笔），不用哪扇窗口认领。
    @objc func toggleWritingLock(_ sender: Any?) { app.writingLocked.toggle() }

    /// 夜间模式（`nightMode` 偏好）：各阅读区自己听偏好变化换图。
    @objc func toggleNightMode(_ sender: Any?) { NightMode.toggle() }

    /// 笔记背景：纸色开 ⇄ 关、换图案（`MarkdownLook`，各笔记编辑区听 UserDefaults 当场换）。
    @objc func toggleReadingTint(_ sender: Any?) {
        UserDefaults.standard.set(!MarkdownLook.readingTint, forKey: MarkdownLook.readingTintKey)
    }

    @objc func setReadingPattern(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }
        UserDefaults.standard.set(raw, forKey: MarkdownLook.readingPatternKey)
    }

    /// 框选截图工具开 ⇄ 关（同笔架上那一格，`PenRackNSView.togglePointer`）。
    @objc func toggleSnipTool(_ sender: Any?) {
        app.pointerTool = app.pointerTool == .snip ? .textSelect : .snip
    }

    @objc func openRecentWorkspace(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        AppDelegate.deliverWorkspace(path)
    }

    @objc func clearRecents(_ sender: Any?) { WorkspaceRegistry.shared.clearRecents() }

    @objc func openWorkspaces(_ sender: Any?) { WorkspacesWindowController.show() }
}

/// 本对象上几项的可用性与勾选（系统在菜单展开、以及按下快捷键前会调）。其余项一律放行。
extension MenuActions: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        // 没有最近记录时灰掉（菜单开着自动启用，手动设 isEnabled 会被这里盖掉，原来永远可点，P0-26）
        case #selector(clearRecents(_:)): return !WorkspaceRegistry.shared.recents.isEmpty
        case #selector(toggleWritingLock(_:)):
            menuItem.state = app.writingLocked ? .on : .off
            return true
        case #selector(toggleNightMode(_:)):
            menuItem.state = NightMode.isOn ? .on : .off
            return true
        case #selector(toggleReadingTint(_:)):
            menuItem.state = MarkdownLook.readingTint ? .on : .off
            return true
        case #selector(setReadingPattern(_:)):
            menuItem.state = (menuItem.representedObject as? String) == MarkdownLook.readingPattern.rawValue ? .on : .off
            return true
        case #selector(toggleSnipTool(_:)):
            menuItem.state = app.pointerTool == .snip ? .on : .off
            return true
        default: return true
        }
    }
}

/// 「最近打开」子菜单：**展开前重建**。
///
/// 迁移前这里是个 SwiftUI `View`（`OpenRecentMenu`），得靠 `@ObservedObject` 才能在 recents
/// 变化后重建菜单项；AppKit 这边直接在 `menuNeedsUpdate` 里现算，反而简单——菜单只有被打开的
/// 那一刻才需要正确。
@MainActor
final class RecentMenuDelegate: NSObject, NSMenuDelegate {
    private unowned let actions: MenuActions

    init(actions: MenuActions) {
        self.actions = actions
        super.init()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let registry = WorkspaceRegistry.shared
        for r in registry.recents {
            let it = NSMenuItem(title: r.name,
                                action: #selector(MenuActions.openRecentWorkspace(_:)), keyEquivalent: "")
            it.target = actions
            it.representedObject = WorkspaceRegistry.resolveOrSource(r).path
            it.image = NSImage(systemSymbolName: WorkspaceRegistry.opensOffline(r)
                               ? "externaldrive.badge.timemachine" : "folder",
                               accessibilityDescription: nil)
            menu.addItem(it)
        }
        if !registry.recents.isEmpty { menu.addItem(.separator()) }
        // 空列表时不隐藏而是灰掉：菜单能展开、用户看得见「确实空了」。
        let clear = NSMenuItem(title: L("Clear Recent"),
                               action: #selector(MenuActions.clearRecents(_:)), keyEquivalent: "")
        clear.target = actions   // 可不可点由 `MenuActions.validateMenuItem` 定（空列表灰掉，与系统 Clear Menu 一致）
        menu.addItem(clear)
    }
}
