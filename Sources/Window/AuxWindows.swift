import AppKit
import SwiftUI
import UniCore

/// 设置窗（⌘,）：一扇普通窗口，**全 app 只有一扇**（再按 ⌘, 是把它调到前面）。
@MainActor
final class SettingsWindowController: NSWindowController {
    private static var shared: SettingsWindowController?

    static func show() {
        if let c = shared, c.window != nil {
            c.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        guard let app = AppDelegate.shared?.appModel else { return }
        let c = SettingsWindowController(app: app)
        shared = c
        // 上次的大小/位置有记录就用它，没有（首次）才居中。
        if c.window?.setFrameUsingName(Self.frameName) != true { c.window?.center() }
        c.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private static let frameName = "SettingsWindow"

    /// 打开设置窗并切到某一页（例：没连服务器时「从服务器打开」面板上的「打开设置…」）。
    static func show(tab: SettingsTab) {
        show()
        guard let tabs = shared?.window?.contentViewController as? NSTabViewController,
              let i = SettingsTab.allCases.firstIndex(of: tab) else { return }
        tabs.selectedTabViewItemIndex = i
    }

    init(app: AppModel) {
        let win = NSWindow(contentViewController: SettingsTabController(app: app))
        win.title = L("Settings")   // 选中标签后换成标签名（系统设置窗的惯例），见 `SettingsTabController`
        win.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        win.toolbarStyle = .preference   // 设置窗那种：标题一行、图标 + 文字的标签一行
        win.setContentSize(NSSize(width: 680, height: 560))
        win.contentMinSize = NSSize(width: 560, height: 440)
        win.setFrameAutosaveName(Self.frameName)
        win.isReleasedWhenClosed = false
        super.init(window: win)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }
}

/// 设置窗的分页壳：`NSTabViewController` 的 `.toolbar` 样式——标签（图标 + 文字）住在标题栏里，
/// 与系统各 app 的设置窗同款；每页内容是 SwiftUI 表单（`SettingsView(tab:)`，2026-09-19 用户定：设置页用 SwiftUI——
/// 简单表单正是它的长处，AppKit 的 `NSGridView` 版排出来变形）。
/// 分页壳不用 SwiftUI `TabView`：装进普通 `NSWindow` 后它把标签条画在标题栏**下面**、自带一层
/// 更浅的底色 + 分隔线，跟标题栏两种灰叠在一起像错位（2026-09-10 用户截图）。
@MainActor
final class SettingsTabController: NSTabViewController {
    init(app: AppModel) {
        super.init(nibName: nil, bundle: nil)
        tabStyle = .toolbar
        for t in SettingsTab.allCases {
            let page = NSHostingController(rootView: SettingsView(tab: t).environmentObject(app))
            // 不让 SwiftUI 内容的尺寸变成约束：初始大小 / 最小值 / 可缩放全由窗口管。默认的
            // `.standardBounds` 会把「理想尺寸」也做成约束——各页内容高矮不一，切一下标签窗口就跳一下。
            page.sizingOptions = []
            // 🔴 **必须给子控制器设 `title`**：`.toolbar` 样式下切标签后 AppKit 会（晚一拍、异步地）
            // 把窗口标题改成选中子控制器的 `title`——没设就显示成「Untitled」（2026-09-10 用户报）。
            page.title = t.title
            let item = NSTabViewItem(viewController: page)
            item.label = t.title
            item.image = NSImage(systemSymbolName: t.symbol, accessibilityDescription: t.title)
            addTabViewItem(item)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    /// 首次显示时 AppKit 不会主动同步标题（只在切标签时改），所以初始那一下要自己写；
    /// 之后切标签由 AppKit 按子控制器的 `title` 更新。
    override func viewWillAppear() {
        super.viewWillAppear()
        guard tabViewItems.indices.contains(selectedTabViewItemIndex) else { return }
        view.window?.title = tabViewItems[selectedTabViewItemIndex].label
    }
}
