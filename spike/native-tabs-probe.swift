// 系统窗口标签的事件次序探针（`NATIVE-TABS-PLAN.md §10`）。
//
//   swift spike/native-tabs-probe.swift
//
// 建三扇同一 tabbingIdentifier 的窗口（摆在屏幕外），依次做：改 tabGroup.selectedWindow / makeKeyAndOrderFront /
// selectNextTab（最接近用户点标签）/ 关掉选中的那个 / 移到新窗口 / 合并全部窗口，
// 每一步打出 makeKey、order、成为 key、遮挡状态变化、selectedWindow 的 KVO（含 old / new / prior）各自的先后，
// 以及每扇窗口的 isVisible / occlusionState。会把本进程切到前台约两秒。
import AppKit

var seq = 0
func log(_ s: String) { seq += 1; print(String(format: "%03d ", seq) + s) }

final class ProbeWindow: NSWindow {
    var name = ""
    override func makeKey() { log("\(name) makeKey"); super.makeKey() }
    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        log("\(name) order(\(place.rawValue)) isVisible=\(isVisible)")
        super.order(place, relativeTo: otherWin)
    }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

func name(_ w: NSWindow?) -> String { (w as? ProbeWindow)?.name ?? (w == nil ? "nil" : "?") }

final class Probe: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var wins: [ProbeWindow] = []
    var obs: [NSKeyValueObservation] = []
    var observedGroups: Set<ObjectIdentifier> = []

    func make(_ n: String) -> ProbeWindow {
        let w = ProbeWindow(contentRect: NSRect(x: -30000, y: 200, width: 500, height: 300),
                            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.name = n
        w.title = n
        w.tabbingMode = .preferred
        w.tabbingIdentifier = "probe"
        w.isReleasedWhenClosed = false
        w.delegate = self
        let nc = NotificationCenter.default
        nc.addObserver(forName: NSWindow.didBecomeKeyNotification, object: w, queue: nil) { _ in log("\(n) didBecomeKey") }
        nc.addObserver(forName: NSWindow.didResignKeyNotification, object: w, queue: nil) { _ in log("\(n) didResignKey") }
        nc.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: nil) { _ in
            log("\(n) occlusion → visible=\(w.occlusionState.contains(.visible))")
        }
        return w
    }

    func watch(_ g: NSWindowTabGroup?) {
        guard let g, !observedGroups.contains(ObjectIdentifier(g)) else { return }
        observedGroups.insert(ObjectIdentifier(g))
        let gid = String(UInt(bitPattern: ObjectIdentifier(g).hashValue) % 10000)
        obs.append(g.observe(\.selectedWindow, options: [.old, .new, .prior]) { _, ch in
            if ch.isPrior { log("KVO[g\(gid)] selectedWindow 将变 old=\(name(ch.oldValue ?? nil))") }
            else { log("KVO[g\(gid)] selectedWindow 已变 \(name(ch.oldValue ?? nil)) → \(name(ch.newValue ?? nil))") }
        })
        obs.append(g.observe(\.windows, options: [.new]) { g, _ in
            log("KVO[g\(gid)] windows = \(g.windows.map(name))")
        })
    }

    func state(_ tag: String) {
        log("—— 状态 \(tag)")
        for w in wins {
            let g = w.tabGroup.map { String(UInt(bitPattern: ObjectIdentifier($0).hashValue) % 10000) } ?? "-"
            log("   \(w.name): isVisible=\(w.isVisible) occVisible=\(w.occlusionState.contains(.visible)) key=\(w.isKeyWindow) group=g\(g) selected=\(name(w.tabGroup?.selectedWindow))")
        }
    }

    func windowWillClose(_ n: Notification) {
        let w = n.object as! ProbeWindow
        log("\(w.name) windowWillClose；此刻 group.windows=\(w.tabGroup?.windows.map(name) ?? []) selected=\(name(w.tabGroup?.selectedWindow))")
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.activate(ignoringOtherApps: true)
        let a = make("A"), b = make("B"), c = make("C")
        wins = [a, b, c]
        a.makeKeyAndOrderFront(nil)
        a.addTabbedWindow(b, ordered: .above)
        b.addTabbedWindow(c, ordered: .above)
        watch(a.tabGroup)
        var steps: [(String, () -> Void)] = [
            ("初始", {}),
            ("tabGroup.selectedWindow = C", { a.tabGroup?.selectedWindow = c }),
            ("A.makeKeyAndOrderFront", { a.makeKeyAndOrderFront(nil) }),
            ("selectNextTab（A → B，同用户点标签 / ⌃Tab）", { NSApp.activate(ignoringOtherApps: true); a.selectNextTab(nil) }),
            ("关掉选中的那个（performClose）", { (a.tabGroup?.selectedWindow as? ProbeWindow)?.performClose(nil) }),
            ("C.moveTabToNewWindow", { c.makeKeyAndOrderFront(nil); c.moveTabToNewWindow(nil) }),
            ("观察新组", { self.watch(c.tabGroup) }),
            ("C.mergeAllWindows", { c.mergeAllWindows(nil) }),
            ("观察合并后的组", { self.watch(c.tabGroup) }),
        ]
        func next() {
            guard !steps.isEmpty else { NSApp.terminate(nil); return }
            let (t, f) = steps.removeFirst()
            log("==== \(t)")
            f()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.state(t); next() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { next() }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let probe = Probe()
app.delegate = probe
app.run()
