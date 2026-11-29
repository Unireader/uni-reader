// 系统给窗口标签自动加了哪些菜单项（`NATIVE-TABS-PLAN.md §10`）。
//
//   swift spike/native-tabs-menu-probe.swift
//
// 带参数 `mine`：「显示」菜单里先自己放上 toggleTabBar: / toggleTabOverview: 两项，对照系统还补不补。
// 建一套最小的主菜单（文件里放「关闭」performClose: ⌘W；显示里放 toggleToolbarShown:；窗口菜单设成 windowsMenu），
// 开两扇同组的标签窗口（摆在屏幕外），然后把每个菜单的全部项连同动作、快捷键打出来。会把本进程切到前台约一秒。
import AppKit

final class Probe: NSObject, NSApplicationDelegate {
    var wins: [NSWindow] = []
    func applicationDidFinishLaunching(_ n: Notification) {
        let main = NSMenu()
        func top(_ t: String) -> NSMenu { let i = NSMenuItem(title: t, action: nil, keyEquivalent: ""); let m = NSMenu(title: t); i.submenu = m; main.addItem(i); return m }
        _ = top("App")
        let file = top("File")
        file.addItem(NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        let view = top("View")
        view.addItem(NSMenuItem(title: "Show Toolbar", action: #selector(NSWindow.toggleToolbarShown(_:)), keyEquivalent: ""))
        // 自己先放上系统会补的那两项：看系统会不会再补一份（`NATIVE-TABS-PLAN.md §10.5`）
        if CommandLine.arguments.contains("mine") {
            view.addItem(NSMenuItem(title: "Show Tab Bar (mine)", action: #selector(NSWindow.toggleTabBar(_:)), keyEquivalent: ""))
            view.addItem(NSMenuItem(title: "Show All Tabs (mine)", action: #selector(NSWindow.toggleTabOverview(_:)), keyEquivalent: ""))
        }
        let window = top("Window")
        window.addItem(NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        window.addItem(NSMenuItem(title: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: ""))
        window.addItem(.separator())
        window.addItem(NSMenuItem(title: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: ""))
        NSApp.mainMenu = main
        NSApp.windowsMenu = window
        NSApp.activate(ignoringOtherApps: true)
        for i in 0..<2 {
            let w = NSWindow(contentRect: NSRect(x: -30000, y: 200, width: 400, height: 300),
                             styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            w.title = "W\(i)"; w.tabbingMode = .preferred; w.tabbingIdentifier = "probe"; w.isReleasedWhenClosed = false
            w.toolbar = NSToolbar(identifier: "t")
            wins.append(w)
        }
        wins[0].makeKeyAndOrderFront(nil)
        wins[0].addTabbedWindow(wins[1], ordered: .above)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            for top in main.items {
                guard let m = top.submenu else { continue }
                // 菜单真正弹出前系统才往里补标签相关的项：照弹出时的流程叫一遍菜单的委托
                m.delegate?.menuNeedsUpdate?(m)
                m.delegate?.menuWillOpen?(m)
                NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: m)
                m.update()
                print("(delegate: \(m.delegate.map { String(describing: type(of: $0)) } ?? "nil"))")
                print("[\(m.title)]")
                for it in m.items {
                    if it.isSeparatorItem { print("   ----"); continue }
                    let mods = it.keyEquivalentModifierMask
                    let k = (mods.contains(.control) ? "⌃" : "") + (mods.contains(.option) ? "⌥" : "") + (mods.contains(.shift) ? "⇧" : "") + (mods.contains(.command) ? "⌘" : "") + it.keyEquivalent.replacingOccurrences(of: "\t", with: "Tab")
                    print("   \(it.title)  action=\(it.action.map(NSStringFromSelector) ?? "-")  key=\(it.keyEquivalent.isEmpty ? "-" : k)  hidden=\(it.isHidden)")
                }
            }
            NSApp.terminate(nil)
        }
    }
}
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let probe = Probe()
app.delegate = probe
app.run()
