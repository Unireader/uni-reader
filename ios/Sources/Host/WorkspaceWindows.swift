import Combine
import UIKit
import UniCore

/// 占着一个文档会话的界面：一本书（`ReaderViewController`）或一篇画板（`BoardViewController`）。
@MainActor
protocol DocScreen: UIViewController {
    var docTab: DocTabModel { get }
    /// 露过面没有（手机上「返回书库 = 合上」据此判断，刚推入时书库的出现通知不算返回）。
    var hasAppeared: Bool { get }
    func isShowing(documentId: String) -> Bool
    /// 把还在排队的落库补齐（退到后台时）。
    func settle()
    /// 先结清落库，再从工作区登记里摘掉。可以重复调。
    func close()
}

/// 这个工作区此刻开着的界面（Mac 上是一组窗口 / 标签）。
/// 共用代码只问两件事：有哪些文档会话开着（同步拉来的改动要送进去）、某本书是不是正显示着（正看的书不许移除本机文件）。
@MainActor
final class WorkspaceWindows {
    private final class Box { weak var screen: (any DocScreen)?; init(_ s: any DocScreen) { screen = s } }
    private var members: [Box] = []

    init(workspace: WorkspaceManager) {}

    var all: [any DocScreen] { members.compactMap(\.screen) }
    var tabs: [DocTabModel] { all.map(\.docTab) }

    func register(_ s: any DocScreen) {
        members.removeAll { $0.screen == nil || $0.screen === s }
        members.append(Box(s))
    }

    func unregister(_ s: any DocScreen) { members.removeAll { $0.screen == nil || $0.screen === s } }
}
