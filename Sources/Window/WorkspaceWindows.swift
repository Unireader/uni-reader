import AppKit
import Combine
import UniCore

/// 一个工作区的全部阅读窗口（= 标签，`NATIVE-TABS-PLAN.md §10.3`），挂在 `WorkspaceManager.readers`。
///
/// 一个标签 = 一扇窗口之后，「这个工作区开着哪些标签」「眼下在用的是哪一个」「返回历史」这些工作区一级的事都收在这里，
/// 别在各处各写一份 `readerWindows.filter { $0.workspace === ws }` 和「key 的 → 第一扇」。
/// 同 `NSDocument` 管着它的几个 `NSWindowController`：工作区一级的变化在这里订阅一次，再分给各扇窗口。
///
/// 🔴 只记弱引用：窗口的强引用在 `AppDelegate.readerWindows`；窗口结清时自己 `unregister`。
@MainActor
final class WorkspaceWindows {
    private struct Member { weak var controller: ReaderWindowController? }
    private var members: [Member] = []
    private unowned let workspace: WorkspaceManager
    private weak var app: AppModel?
    private var bag = Set<AnyCancellable>()
    /// 后开、还没摆过书单的窗口（`register` 攒着，下一拍一起摆、平板只广播一遍）。
    private var pendingSnapshot: [Member] = []
    private lazy var snapshotRefresh = CoalescedRefresh { [weak self] in
        guard let self else { return }
        let list = self.pendingSnapshot.compactMap(\.controller)
        self.pendingSnapshot = []
        self.applyDocuments(to: list)
    }

    init(workspace: WorkspaceManager) { self.workspace = workspace }

    /// 开着的全部阅读窗口，按开窗先后。
    var all: [ReaderWindowController] { members.compactMap(\.controller) }

    // MARK: - 眼下在用的那扇

    /// 最近一次成为 key 的那扇（还开着）。切标签 = 窗口成为 key，所以它就是「眼下在用的标签」：
    /// Agent 取上下文、「返回」记离开的一处、`DocTabModel.isActive`（谁能抢平板跟随）都看它。
    private(set) weak var front: ReaderWindowController?

    /// 要在这个工作区里显示点什么时挑哪扇：眼下在用的那扇；关掉了就挑屏幕上最靠前的那扇。
    /// `AppDelegate.show`（链接 / MCP / 习题 / 日程都走它）用这一条，别各写各的。
    var preferred: ReaderWindowController? {
        if let f = front, members.contains(where: { $0.controller === f }) { return f }
        return Self.frontmost(all)
    }

    /// 按屏幕上的前后挑最靠前的一扇（没上屏的排最后）。
    static func frontmost(_ list: [ReaderWindowController]) -> ReaderWindowController? {
        if let k = list.first(where: { $0.window?.isKeyWindow == true }) { return k }
        let order = NSApp.orderedWindows
        return list.min { a, b in
            (a.window.flatMap { order.firstIndex(of: $0) } ?? .max) < (b.window.flatMap { order.firstIndex(of: $0) } ?? .max)
        }
    }

    /// 某扇窗口成了 key（`ReaderWindowController.windowDidBecomeKey`）：它成为眼下在用的标签。
    /// `recordHistory`：把上一个标签「离开的那一处」记进返回历史（回放历史途中 `noteLeaving` 自己不记）。
    /// 组里选中变化那一路走 `selectedInGroup`。
    func cameToFront(_ c: ReaderWindowController, recordHistory: Bool = true) {
        guard front !== c else { return }
        let prev = front
        front = c
        if recordHistory {
            prev?.tabs.noteLeaving()
            c.tabs.noteArrival()
        }
        prev?.tabs.tab.isActive = false
        c.tabs.tab.isActive = true
    }

    /// 某扇窗口在它那组里被选中（`tabWillShow`）：它成为眼下在用的标签；上一个标签「离开的那一处」下一拍再记进返回历史——
    /// 关掉选中的标签时「上一个」就是正在关的那扇，到下一拍它已注销（`unregister`），关掉的不进历史。
    /// 和 `windowDidBecomeKey` 谁先到都一样（日程清单 184，2026-12-10 用户定改）：key 先到的话历史在那里已记过、这里 `front` 已是它；
    /// 选中先到（或 App 不在前台、根本不发 didBecomeKey）就由这里记。回放历史途中切的标签不记。
    func selectedInGroup(_ c: ReaderWindowController) {
        guard front !== c else { return }
        let prev = front
        cameToFront(c, recordHistory: false)
        guard let prev, !isNavigating else { return }
        c.tabs.noteArrival()
        DispatchQueue.main.async { [weak self, weak prev] in
            guard let self, let prev, self.members.contains(where: { $0.controller === prev }) else { return }
            prev.tabs.noteLeaving()
        }
    }

    // MARK: - 组里的顺序

    /// 与 `tabs` 同工作区的全部标签：它所在的系统标签组按左右顺序在前，其余（同一工作区被拖成了另一组 / 独立窗口）按开窗先后接在后面。
    func peers(of tabs: TabsModel) -> [TabsModel] {
        let mine = all.map(\.tabs)
        guard let order = tabs.nsWindow?.tabGroup?.windows else { return mine.contains { $0 === tabs } ? mine : [tabs] + mine }
        var result: [TabsModel] = []
        for w in order { if let m = mine.first(where: { $0.nsWindow === w }) { result.append(m) } }
        for m in mine where !result.contains(where: { $0 === m }) { result.append(m) }
        return result.contains(where: { $0 === tabs }) ? result : [tabs] + result
    }

    /// 装着这个标签的那扇。
    func controller(owning tab: DocTabModel) -> ReaderWindowController? { all.first { $0.tabs.tab === tab } }

    /// 这个工作区开着的全部标签。
    var tabs: [DocTabModel] { all.map(\.tabs.tab) }

    // MARK: - 返回历史（工具栏「返回」/ ⌘[ ⌘]，`TabsModel+Navigation`）

    /// 同一工作区的全部标签共用一份：「回到上一处」可以切回另一个标签。
    var history = NavHistory<NavPlace>()
    /// 正在按历史回到某处（这一路上的切标签 / 跳页不记）。
    var isNavigating = false

    // MARK: - 登记

    /// 窗口建好就登记（先于建界面：建界面时可能就要查同组的窗口）。第一扇登记时开始订阅工作区一级的变化。
    func register(_ c: ReaderWindowController, app: AppModel) {
        guard !members.contains(where: { $0.controller === c }) else { return }
        members.removeAll { $0.controller == nil }
        members.append(Member(controller: c))
        self.app = app
        if bag.isEmpty {
            observeWorkspace()   // `$documents` 不带 dropFirst：订阅当场（下一拍）就替这第一扇摆一次
        } else {
            // 后开的窗口：订阅只在第一扇登记时建、之后书单没变就不再来，所以它那一次得自己补（同第一扇在订阅里收到的那次）；
            // 攒到下一拍一起摆（冷启动恢复 N 个标签时平板只广播一遍）
            pendingSnapshot.append(Member(controller: c))
            snapshotRefresh.request()
        }
    }

    /// 书单变了 / 窗口刚开：这几扇的标签按书单摆（被删的书退掉、某篇的习题标签跟着退），平板的书库与标签列表广播一遍
    /// （`docs` 每项带工作区名，客户端按它分组，那个名字就是刚摆进各会话的快照）。
    private func applyDocuments(to list: [ReaderWindowController]) {
        for c in list { c.workspaceDocumentsChanged(workspace.documents) }
        app?.broadcastLibrary()
        app?.broadcastDocs()
    }

    /// 窗口结清（`ReaderWindowController.shutdown`）。返回 true = 这个工作区的最后一扇也关了。
    @discardableResult
    func unregister(_ c: ReaderWindowController) -> Bool {
        members.removeAll { $0.controller == nil || $0.controller === c }
        // 关掉的标签不记成「离开的那一处」（同原来关标签不进历史）
        if front === c { front = nil }
        guard members.isEmpty else { return false }
        bag.removeAll()
        return true
    }

    /// 有一批等确认的删除、还没主动问过：在眼下在用的那扇弹确认框（同一批只弹一次，`claimDeletePrompt`；
    /// 那扇正挂着别的表 / 没上屏就先不认领，下次状态变了再问）。原先只在工作区菜单里有「检查删除…」，用户发现不了，同步一直卡着。
    func offerDeleteReview() {
        guard let c = preferred, let win = c.window, win.isVisible, win.attachedSheet == nil,
              let x = ServerSyncCoordinator.shared.claimDeletePrompt(of: workspace.folder) else { return }
        c.presentDeleteReview(x, in: win)
    }

    /// 工作区一级的变化只在这里订阅一次：各扇窗口自己的标签跟着摆，平板的书库 / 标签 / 画板列表只广播一遍
    /// （原先每扇窗口各订各的，开 N 个标签平板就收到 N 遍）。
    private func observeWorkspace() {
        // 插拔盘：书在不在这台电脑上的缓存重算一次（原来每扇窗口的侧栏各算一遍，开 N 个标签就查库 + stat N 遍）；
        // 各侧栏订的是结果（`localFileFlags`、`.documentMarksChanged` 重画书行与引用笔记目录的段头）
        NotificationCenter.default.publisher(for: .volumeDidMount)
            .merge(with: NotificationCenter.default.publisher(for: .volumeDidUnmount))
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let ws = self?.workspace else { return }
                ws.refreshLocalFileFlags()
                ws.emit(.documentMarksChanged)
            }
            .store(in: &bag)
        // 同步卡在「删得太多要确认」：只在这里订一次，弹在眼下在用的那扇（原来每扇窗口各订各的，靠先到先得认领，
        // 弹在哪扇看订阅先后，WC D5）。`pendingDeletes` 在 `status` 之前写好，`receive(on:)` 推一拍后读得到
        ServerSyncCoordinator.shared.$status
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.offerDeleteReview() }
            .store(in: &bag)
        // 画板笔记增删改名 → 标签标题 / 被删的标签 / 平板的画板列表跟着变
        workspace.$boards
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                for c in self.all { c.workspaceBoardsChanged() }
                self.app?.broadcastBoards()
                self.app?.broadcastDocs()   // 标签名可能刚改
            }
            .store(in: &bag)
        // 文档被删除 / 改名 → 标签与平板书库跟着变
        workspace.$documents
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.applyDocuments(to: self.all)
            }
            .store(in: &bag)
    }
}
