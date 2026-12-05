import AppKit
import UniCore

extension AppDelegate {
    /// 把日程显示出来（MCP `open_schedule`、菜单「日程」，`SCHEDULE-PLAN.md §4`）：这个工作区眼下在用的那扇窗口
    /// （`WorkspaceWindows.preferred`），没有就开一扇；在里面打开日程标签，带上要去的地方。规矩同 `showExercises`。
    @discardableResult
    func showSchedule(focus: ScheduleFocus?, in ws: WorkspaceManager, activate: Bool) throws -> (ReaderWindowController, DocTabModel) {
        let c: ReaderWindowController
        if let k = ws.readers.preferred { c = k }
        else { c = try makeReaderWindow(workspacePath: ws.folder?.path, docId: nil, activate: activate) }
        let tab = c.tabs.openSchedule(focus: focus)
        let owner = controller(owning: tab) ?? c   // 可能开在 / 早在组里另一扇窗口（同 `showExercises`）
        if activate {
            NSApp.activate(ignoringOtherApps: true)
            owner.window?.makeKeyAndOrderFront(nil)
        }
        return (owner, tab)
    }
}
