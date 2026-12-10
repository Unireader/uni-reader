import AppKit

/// 系统窗口标签组里「选中的那扇换了」（`NATIVE-TABS-PLAN.md §10`）：切标签、关掉选中的标签、新开并切过去都走这一条。
///
/// 观察每个标签组的 `NSWindowTabGroup.selectedWindow`（头文件写明 KVO compliant）。实测（`spike/native-tabs-probe.swift`）：
///  · 用户点标签 / ⌃Tab / 改 `selectedWindow` / `makeKeyAndOrderFront` 都在**同一轮事件里、窗口画出来之前**发出「旧 → 新」；
///  · 关掉选中的标签时，「被关的 → 相邻的」在被关那扇的 `windowWillClose` **之前**，它的界面还完整。
/// 所以新的那扇照旧的那扇摆侧栏 / Inspector 不会闪，也不用另存被关标签的快照。
///
/// 标签组是系统按需建的（`tabGroup` 惰性创建），窗口还会换组（移到新窗口 / 合并所有窗口 / 拖出去）：
/// 每扇阅读窗口建好就 `track` 一次；窗口离开某个组时（那个组的 `windows` 一定变），下一拍再查它现在在哪个组、补上观察。
@MainActor
final class ReaderTabGroups {
    static let shared = ReaderTabGroups()

    private struct Watch {
        weak var group: NSWindowTabGroup?
        var observations: [NSKeyValueObservation]
    }
    private var watches: [ObjectIdentifier: Watch] = [:]

    /// 这扇窗口现在所在的组纳入观察（重复调用无害）。
    func track(_ window: NSWindow) {
        guard let g = window.tabGroup else { return }
        let id = ObjectIdentifier(g)
        if let w = watches[id], w.group === g { return }
        let selection = g.observe(\.selectedWindow, options: [.old, .new]) { _, change in
            let old = change.oldValue ?? nil, new = change.newValue ?? nil
            MainActor.assumeIsolated { Self.shared.selectionChanged(from: old, to: new) }
        }
        let members = g.observe(\.windows, options: [.old, .new]) { group, change in
            let before = change.oldValue ?? [], after = change.newValue ?? []
            let left = before.filter { w in !after.contains { $0 === w } }
            let emptied = after.isEmpty
            MainActor.assumeIsolated { Self.shared.membersChanged(group, left: left, emptied: emptied) }
        }
        watches[id] = Watch(group: g, observations: [selection, members])
    }

    private func selectionChanged(from old: NSWindow?, to new: NSWindow?) {
        if let old, old !== new { AgentMentionPopup.hideAll(in: old) }   // 切走的那个标签上开着的候选列表收起
        guard let next = new?.windowController as? ReaderWindowController, old !== new else { return }
        next.tabWillShow(after: old?.windowController as? ReaderWindowController)
    }

    /// 有窗口离开了这个组（被关 / 移到新窗口 / 并进别的组）：下一拍再看它现在在哪个组（换组那一刻新组可能还没定下来）。
    /// 组空了就不再观察（地址会被新建的组复用，留着旧条目会挡住新组）。
    private func membersChanged(_ group: NSWindowTabGroup, left: [NSWindow], emptied: Bool) {
        if emptied {
            let id = ObjectIdentifier(group)
            watches[id]?.observations.forEach { $0.invalidate() }
            watches[id] = nil
        }
        guard !left.isEmpty else { return }
        DispatchQueue.main.async {
            for w in left where w.isVisible && w.windowController is ReaderWindowController { self.track(w) }
            self.watches = self.watches.filter { $0.value.group != nil }
        }
    }
}

extension NSWindow {
    /// 这扇窗口是不是它那组里正显示着的标签（不在标签组里的窗口算是）。
    /// 🔴 别用 `isVisible` 判断：没选中的标签窗口系统并不 order out（order out 会把它移出组），`isVisible` 仍是 true。
    var isSelectedTab: Bool { (tabGroup?.selectedWindow ?? self) === self }
}

extension NSView {
    /// 在它那组里正显示着的标签里。**还没放进窗口的算「在」**：建好就会显示出来，内容先备好（Agent 面板建的时候就刷一次）。
    /// Agent 面板的刷新与草稿同步共用这一份（原来一处 `?? true`、一处 `== true`，没进窗口时一个当看得见、一个当看不见，P0-29）。
    var isInFrontTab: Bool { window?.isSelectedTab ?? true }
}
