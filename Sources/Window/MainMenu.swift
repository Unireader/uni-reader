import AppKit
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
/// 剪贴板 / 撤销仍是「先响应者链，没人接再给阅读区」（见 `MenuActions`）；笔架、夜间、书写锁定这类全 App 一份的状态直接改。
@MainActor
enum MainMenu {

    /// `actions`：菜单动作的接收者，由 `AppDelegate` 建好传进来（带着 `AppModel`；原来是单例 + 隐式解包的 `app`，
    /// `install` 之前有菜单动作就崩，清理方案 P0-26）。
    static func install(actions a: MenuActions) {
        NSApp.mainMenu = build(actions: a)
        if shortcutsObserver == nil {
            shortcutsObserver = NotificationCenter.default.addObserver(
                forName: .shortcutsChanged, object: nil, queue: .main
            ) { _ in MainActor.assumeIsolated { applyShortcuts() } }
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
    private static var shortcutsObserver: Any?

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

    /// 剪贴板五项**不能只连响应者链**：阅读区是纯 SwiftUI、不在响应链上，系统的 Copy/Select All
    /// 永远是灰的。做法与迁移前一致——先 `sendAction` 试响应链（文本框、AI 面板的 WebView 都会接），
    /// 没人接才发通知给阅读区（`sendAction` 的返回值正好当分流开关，2026-08-26 那笔账）。
    private static func editMenu(_ a: MenuActions) -> NSMenuItem {
        let (item0, m) = container(L("Edit"))
        // 撤销/重做同样是「先响应者链、没人接才给阅读区」，只是判据反过来：焦点确实在文本框/网页里
        // 才让给系统（它们各有各的 undoManager），否则一律归阅读区的编辑撤销栈（`InkUndoStack`）。
        m.addItem(item(L("Undo"), #selector(MenuActions.undo(_:)), key: "z", target: a))
        m.addItem(item(L("Redo"), #selector(MenuActions.redo(_:)), key: "z",
                       mods: [.command, .shift], target: a))
        m.addItem(.separator())
        m.addItem(item(L("Cut"), #selector(MenuActions.cut(_:)), key: "x", target: a))
        m.addItem(item(L("Copy"), #selector(MenuActions.copy(_:)), key: "c", target: a))
        m.addItem(item(L("Paste"), #selector(MenuActions.paste(_:)), key: "v", target: a))
        m.addItem(item(L("Delete"), #selector(MenuActions.delete(_:)), target: a))
        m.addItem(item(L("Select All"), #selector(MenuActions.selectAll(_:)), key: "a",
                       target: a))
        m.addItem(.separator())
        m.addItem(send(L("Find…"), #selector(R.beginReaderSearch(_:)), key: "f"))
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
        if AIPanelModel.available {   // 网页 AI 停用期间不给入口（`AIPanelModel.available`）
            m.addItem(item(L("AI Panel"), #selector(MenuActions.aiPanel(_:)),
                           target: a, shortcut: .aiPanel))
        }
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

    @objc func aiPanel(_ sender: Any?) {
        // 内置模式下 ⌘⇧A 是展开/收起那块侧面板，而不是凭空开一扇窗（那扇窗此刻不该存在）。
        // 浮窗模式下是**显示/隐藏**（用户 2026-09-13）：隐藏只是把窗口撤下屏幕，网页与对话都还在，再按就回来。
        guard AIPanelModel.shared.enabled else { return }
        if AIPanelModel.shared.mode == .inline { AIPanelModel.shared.toggleInlineActive() }
        else { AIPanelWindowController.toggle() }
    }

    /// 书写锁定：设备级全局状态（平板上的笔），不用哪扇窗口认领。
    @objc func toggleWritingLock(_ sender: Any?) { app.writingLocked.toggle() }

    /// 夜间模式（`nightMode` 偏好）：各阅读区自己听偏好变化换图。
    @objc func toggleNightMode(_ sender: Any?) {
        let d = UserDefaults.standard
        d.set(!d.bool(forKey: "nightMode"), forKey: "nightMode")
    }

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

    // MARK: 剪贴板五项（先响应者链，没人接才给阅读区）
    //
    // 五项的对象在阅读区里都是**框选选中集**（笔迹 + 文字注解），见 `ReaderSurface+InkClip`；
    // ⌘C 例外，它先给选中集、没有选中集才退回「复制选中的文字」。

    @objc func cut(_ sender: Any?) { route(#selector(NSText.cut(_:)), to: .readerCut, sender: sender) }
    @objc func paste(_ sender: Any?) { route(#selector(NSText.paste(_:)), to: .readerPaste, sender: sender) }
    @objc func delete(_ sender: Any?) { route(#selector(NSText.delete(_:)), to: .readerDelete, sender: sender) }
    @objc func copy(_ sender: Any?) { route(#selector(NSText.copy(_:)), to: .readerCopy, sender: sender) }

    /// 先响应者链，没人接才把动作发给阅读区。
    /// 那行打点是给「⌘V 一点反应都没有」这种**静默失效**留的：第一眼要看的就是这次动作到底被谁吃了
    /// （默认关，`touch ~/Library/Logs/UniReader-pad.log` 开）。
    private func route(_ sel: Selector, to fallback: Notification.Name, sender: Any?) {
        let accepted = NSApp.sendAction(sel, to: nil, from: sender)
        PadLog.log("Edit 菜单 \(NSStringFromSelector(sel)) → \(accepted ? "响应者链" : "阅读区")")
        if !accepted { NotificationCenter.default.post(name: fallback, object: nil) }
    }

    // MARK: 撤销 / 重做

    /// 🔴 与上面五项**反着来**：先判焦点，而不是先 `sendAction`。
    /// `undo:` 会被响应者链上不少东西认领（文本框的字段编辑器、WKWebView），SwiftUI 还可能在窗口上
    /// 挂一个自己的 `UndoManager` —— 先发出去就等于把阅读区的撤销永远交出去了。焦点确实在能编辑
    /// 文本的地方才让给系统，其余一律路由给阅读区/草稿纸。
    @objc func undo(_ sender: Any?) { dispatchUndo(redo: false, sender: sender) }
    @objc func redo(_ sender: Any?) { dispatchUndo(redo: true, sender: sender) }

    private func dispatchUndo(redo: Bool, sender: Any?) {
        PadLog.log("Edit 菜单 \(redo ? "重做" : "撤销") → \(MenuActions.textEditingHasFocus ? "响应者链" : "阅读区")")
        if MenuActions.textEditingHasFocus {
            NSApp.sendAction(Selector(redo ? "redo:" : "undo:"), to: nil, from: sender)
            return
        }
        NotificationCenter.default.post(name: redo ? .readerRedo : .readerUndo, object: nil)
    }

    /// 焦点是不是落在「自己能撤销」的东西上：文本框的字段编辑器 / Markdown 编辑区（自带撤销栈，不是 `NSText`）/ 内置 AI 面板的网页。
    static var textEditingHasFocus: Bool {
        NSApp.keyWindow?.firstResponder is NSText || markdownEditorHasFocus() || aiWebInputHasFocus()
    }

    /// 当前 key 窗口那个标签的会话（撤销菜单项的可用性/标题要问它）。
    private var activeSession: DocSession? {
        app.sessions.first { $0.id == app.activeSessionID }
    }

    @objc func selectAll(_ sender: Any?) {
        if !NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: sender) {
            NotificationCenter.default.post(name: .readerSelectAll, object: nil)
        }
    }

    @objc func openRecentWorkspace(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        AppDelegate.deliverWorkspace(path)
    }

    @objc func clearRecents(_ sender: Any?) { WorkspaceRegistry.shared.clearRecents() }

    @objc func openWorkspaces(_ sender: Any?) { WorkspacesWindowController.show() }
}

/// 撤销/重做两项的可用性与标题（系统在菜单展开、以及按下快捷键前会调）。其余项一律放行。
/// 标题跟着栈顶那一步走（「撤销 移动」/「撤销 擦除」），与系统 App 的惯例一致。
extension MenuActions: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(undo(_:)): return validateUndoItem(menuItem, redo: false)
        case #selector(redo(_:)): return validateUndoItem(menuItem, redo: true)
        // 设置里关掉的 AI 功能：菜单项灰掉（快捷键随之失效）
        case #selector(aiPanel(_:)): return AIPanelModel.shared.enabled
        // 没有最近记录时灰掉（菜单开着自动启用，手动设 isEnabled 会被这里盖掉，原来永远可点，P0-26）
        case #selector(clearRecents(_:)): return !WorkspaceRegistry.shared.recents.isEmpty
        case #selector(toggleWritingLock(_:)):
            menuItem.state = app.writingLocked ? .on : .off
            return true
        case #selector(toggleNightMode(_:)):
            menuItem.state = UserDefaults.standard.bool(forKey: "nightMode") ? .on : .off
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

    private func validateUndoItem(_ item: NSMenuItem, redo: Bool) -> Bool {
        let base = redo ? L("Redo") : L("Undo")
        // 焦点在文本框/网页里：标题回到中性的那两个字，可用性交给系统（它自己知道有没有得撤）。
        guard !MenuActions.textEditingHasFocus else { item.title = base; return true }
        let stack = activeSession?.activeUndo
        let label = redo ? stack?.redoLabel : stack?.undoLabel
        item.title = label.map { "\(base) \(L($0))" } ?? base
        return label != nil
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
