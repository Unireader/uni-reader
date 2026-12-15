import AppKit
import UniCore

/// 「让某样东西在某个工作区里显示出来」（清理方案 65.4 / `app-session.md` B19）。🔴 **只有 `show` 这一份**：
/// MCP 的 `open_*`、`unireader://` 链接、习题「到原页」、检查器回顾点、快速打开都走它——两边的「找标签 / 挑窗口」规则一旦分叉，
/// Agent 开的和链接开的就会落在不同窗口。原来 PDF / 笔记 / 画板 / 网页 / 日程 / 习题各有一个变体，规则悄悄不同
/// （PDF 跨工作区找开着的标签、新开窗口不恢复标签组；日程 / 习题激活时才提到最前；调用方各自再写一遍激活）。
extension AppDelegate {

    /// - 窗口：给了 [window] 且是这个工作区的就用它；否则这个工作区眼下在用的那扇（`WorkspaceWindows.preferred`）；
    ///   都没有就新开一扇（照常恢复这个工作区的标签组，再开这一项）。
    /// - 标签：`TabsModel.open(_:)` 的规矩——这个工作区已有标签开着它就切过去，当前标签空着就地开，否则新开一个。
    /// - [activate]：把 App 叫到前台、装着它的那扇窗口提到最前（false = 只换标签内容，不抢前台）。
    /// 返回装着它的窗口（可能是组里另一扇）与标签。
    @discardableResult
    func show(_ content: TabContent, in ws: WorkspaceManager, window: ReaderWindowController? = nil,
              activate: Bool) throws -> (ReaderWindowController, DocTabModel) {
        let host = window.flatMap { $0.workspace === ws ? $0 : nil } ?? ws.readers.preferred
        let c = try host ?? makeReaderWindow(workspacePath: ws.folder?.path, docId: nil, activate: activate)
        let tab = c.tabs.open(content)
        let owner = controller(owning: tab) ?? c   // 可能开在 / 早在组里另一扇窗口：后面一律对它操作
        if activate {
            AppFront.activate()
            AppFront.show(owner.window)
        }
        return (owner, tab)
    }

    /// 打开日程并带上要去的地方（MCP `open_schedule`、菜单「日程」，`SCHEDULE-PLAN.md §4`）。
    @discardableResult
    func showSchedule(focus: ScheduleFocus?, in ws: WorkspaceManager, activate: Bool) throws -> (ReaderWindowController, DocTabModel) {
        let (c, tab) = try show(.schedule, in: ws, activate: activate)
        if let focus { tab.openSchedule(focus: focus) }   // 已经开着：放下去处、让日程页取走
        return (c, tab)
    }

    /// 打开一份网页，可停在其中某一页、页里某个锚点（MCP `open_web_page`）：去处交给装着它的标签（清理方案 67.3，原来先写进
    /// 「上次看到哪一页」的本机记忆给还没开的标签、再发工作区事件给开着的标签认领）。只给锚点 = 首页里的锚点。
    @discardableResult
    func showWebPage(_ id: String, path: String?, anchor: String? = nil, in ws: WorkspaceManager,
                     activate: Bool) throws -> (ReaderWindowController, DocTabModel) {
        let (c, tab) = try show(.web(id), in: ws, activate: activate)
        let target = WebTarget(path: path?.isEmpty == true ? nil : path, anchor: anchor?.isEmpty == true ? nil : anchor)
        if target.path != nil || target.anchor != nil { c.showWebTarget(target, webId: id, in: tab) }
        return (c, tab)
    }

    /// 打开一组题、可停在某一道上（Agent `open_exercises` 与 `unireader://open?ex=` 共用，`EXERCISE-PLAN.md §27`）。
    /// 先改好这一组的状态（`ExerciseDeck.present`）再开标签：标签视图已在就按 `.agent` 重画，刚建的直接读到新状态。
    /// 标签规则同侧栏（`TabsModel.openExercises`：默认一个公用习题标签，错题本一支另一个）。
    @discardableResult
    func showExercises(_ scope: ExerciseScope, at exerciseId: String?, mode: ExerciseDeck.Mode?,
                       filter: ExerciseFilter? = nil, tag: String? = nil, in ws: WorkspaceManager,
                       window: ReaderWindowController? = nil,
                       activate: Bool) throws -> (ReaderWindowController, DocTabModel, ExerciseDeck) {
        let deck = ExerciseDeck.shared(scope: scope, workspace: ws, entering: true)
        deck.present(exerciseId: exerciseId, mode: mode, filter: filter, tag: tag)
        let (c, tab) = try show(.exercises(scope), in: ws, window: window, activate: activate)
        return (c, tab, deck)
    }

    /// 习题的「到 PDF 原页」：显示文档走 `show`，再跳到题目所在那一页（有题目框就停在框的上沿）。
    /// Mac 练习页与平板（`exAct` 5）共用。拿不到 → nil（已响过一声）。
    @discardableResult
    func showExerciseSource(_ e: Exercise, in ws: WorkspaceManager) -> DocTabModel? {
        guard let docId = e.documentId, let page = e.page else { return nil }
        do {
            let (_, tab) = try show(.pdf(documentID: docId), in: ws, activate: true)
            let frac = e.payload.region.map { max(0, $0[1] - 0.02) } ?? 0
            tab.session.jump(page: page, frac: frac, kind: .list, label: L("Exercise"), origin: "exercise")
            return tab
        } catch {
            DiagLog.ws("[EX] 到原页失败：\(error)")
            NSSound.beep()
            return nil
        }
    }
}
