#if DEBUG
import AppKit
import UniCore

/// 侧栏 ⌘ 单击（「同目录共用一个标签」那条，已完成事项见 `history/2026-12.md`，原写「待用户实测」；分拣见 `records/MANUAL-CHECKS-TRIAGE.md`）：
/// ⌘ 单击一篇笔记不是「加进多选」，而是只选它、另开一个独立标签（共用的那个标签内容不变）。
/// ⌘ 单击合成后投进事件队列，由系统照常派给侧栏。Shift 连选没测：App 不在前台时没成为 key 的窗口上普通 / Shift 单击
/// 只用来激活窗口、不往下派，测试窗口又不当 key（`AppFront`）。
@MainActor
enum SidebarClickCases {
    static func commandClick(_ x: SelfTestContext) async throws {
        guard let delegate = AppDelegate.shared, let sb = x.c.selfTestSidebar, let win = x.c.window else { throw SelfTestFailure("侧栏 / 窗口不在") }
        let ws = x.ws, tag = String(UUID().uuidString.prefix(4))
        let notes = try (0..<2).map { try ws.createNote(title: "自测单击\(tag)-\($0)") }
        defer { for r in notes { if let u = ws.noteURL(r) { try? FileManager.default.trashItem(at: u, resultingItemURL: nil) } }; ws.refreshNotes() }
        let initial = Set(delegate.readerWindowControllers.map(ObjectIdentifier.init))
        defer {
            for c in delegate.readerWindowControllers where !initial.contains(ObjectIdentifier(c)) { x.dismiss(c) }
            if x.c.tabs.tab.docID != x.docId { x.c.tabs.tab.select(x.docId) }
            x.c.tabs.focusWindow()
        }
        await x.sleep(0.5)
        let outline = sb.outline
        func row(_ ref: NoteRef) -> Int {
            (0..<outline.numberOfRows).first { (outline.item(atRow: $0) as? SidebarNode)?.note?.ref == ref } ?? -1
        }
        func click(_ r: Int) async {
            let rect = outline.rect(ofRow: r)
            let p = outline.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let e = NSEvent.mouseEvent(with: t, location: p, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: win.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                    NSApp.postEvent(e, atStart: false)
                }
            }
            await x.sleep(0.6)
        }
        let rows = notes.map(row)
        guard rows.allSatisfy({ $0 >= 0 }) else { throw SelfTestFailure("笔记行没在侧栏里（展开着吗）：\(rows)") }

        // 第一篇开在共用的标签里（同侧栏普通单击那条路），并在侧栏上选中它
        _ = x.c.tabs.openMarkdownShared(notes[0])
        await x.sleep(0.3)
        let shared = x.ws.readers.all.first { $0.tabs.tab.noteRef == notes[0] }
        outline.selectRowIndexes(IndexSet(integer: rows[0]), byExtendingSelection: false)
        let windows0 = delegate.readerWindowControllers.count
        // ⌘ 单击第二篇：只选它、另开独立标签，共用的那个还是第一篇
        await click(rows[1])
        x.check(outline.selectedRowIndexes == IndexSet(integer: rows[1]), "⌘ 单击：只选这一行，不是加进多选（\(Array(outline.selectedRowIndexes))）")
        x.check(delegate.readerWindowControllers.count == windows0 + 1 && x.ws.readers.all.contains { $0.tabs.tab.noteRef == notes[1] },
                "⌘ 单击：另开了一个标签显示第二篇")
        x.check(shared != nil && shared?.tabs.tab.noteRef == notes[0], "共用的那个标签还是第一篇")
    }
}
#endif
