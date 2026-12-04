// 探针：「始终显示标签栏」在系统原生标签下的实际行为（2026-12-05，给设置项「始终显示标签栏」定方案用）。
//
// 跑法（Mac 上）：swiftc spike/tabbar-always-probe.swift -o build/dev/tabbar-always-probe && build/dev/tabbar-always-probe
// 每一步打印各窗口所在组的 `isTabBarVisible`，以及偏好设置里新出现的、带 TabBar 字样的键。
import AppKit

final class Probe: NSObject, NSApplicationDelegate {
    var wins: [NSWindow] = []
    var keysBefore = Set<String>()

    func make(_ title: String) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 300, y: 300, width: 600, height: 400),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        w.title = title
        w.tabbingMode = .preferred
        w.tabbingIdentifier = "probe.tabbar"
        w.isReleasedWhenClosed = false
        wins.append(w)
        return w
    }

    func state(_ step: String) {
        let s = wins.filter { $0.isVisible }.map { w in
            "\(w.title)[组\(w.tabGroup.map { String(UInt(bitPattern: ObjectIdentifier($0).hashValue) % 1000) } ?? "-") 标签数\(w.tabGroup?.windows.count ?? 0) 标签栏\(w.tabGroup?.isTabBarVisible == true ? "显示" : "隐藏")]"
        }
        print("【\(step)】 " + s.joined(separator: "  "))
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        keysBefore = Set(UserDefaults.standard.dictionaryRepresentation().keys)
        let a = make("A")
        a.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        let steps: [(String, () -> Void)] = [
            ("1 单窗口刚打开", {}),
            ("2 单窗口 toggleTabBar", { a.toggleTabBar(nil) }),
            ("3 加一个标签 B", { let b = self.make("B"); a.addTabbedWindow(b, ordered: .above); b.makeKeyAndOrderFront(nil) }),
            ("4 关掉 B（剩 A 一个）", { self.wins[1].close() }),
            ("5 新开独立窗口 C（不并进 A 的组）", {
                let c = self.make("C"); c.tabbingMode = .disallowed; c.makeKeyAndOrderFront(nil); c.tabbingMode = .preferred
            }),
            ("6 A 组加 D 再把 D 移到新窗口", {
                let d = self.make("D"); a.addTabbedWindow(d, ordered: .above); d.makeKeyAndOrderFront(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { d.moveTabToNewWindow(nil) }
            }),
            ("7 A 再 toggleTabBar（单窗口隐藏）", { a.toggleTabBar(nil) }),
            ("8 新开独立窗口 E", {
                let e = self.make("E"); e.tabbingMode = .disallowed; e.makeKeyAndOrderFront(nil); e.tabbingMode = .preferred
            }),
        ]
        func run(_ i: Int) {
            guard i < steps.count else {
                let after = Set(UserDefaults.standard.dictionaryRepresentation().keys)
                let added = after.subtracting(keysBefore).sorted()
                print("偏好设置新增的键：\(added)")
                for k in UserDefaults.standard.dictionaryRepresentation().keys where k.localizedCaseInsensitiveContains("tabbar") || k.localizedCaseInsensitiveContains("tabbing") {
                    print("  \(k) = \(UserDefaults.standard.object(forKey: k) ?? "nil")")
                }
                NSApp.terminate(nil)
                return
            }
            steps[i].1()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.state(steps[i].0); run(i + 1) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { run(0) }
    }
}

let app = NSApplication.shared
let probe = Probe()
app.delegate = probe
app.setActivationPolicy(.regular)
app.run()
