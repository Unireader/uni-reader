import Combine
import Foundation
import UniCore

/// 这个工作区此刻开着的阅读界面（Mac 上是一组窗口 / 标签；iOS 上每个阅读界面一个）。
/// 共用代码只问两件事：有哪些文档会话开着（同步拉来的改动要送进去）、某本书是不是正显示着（正看的书不许移除本机文件）。
@MainActor
final class WorkspaceWindows {
    private final class Box { weak var reader: ReaderViewController?; init(_ r: ReaderViewController) { reader = r } }
    private var members: [Box] = []

    init(workspace: WorkspaceManager) {}

    var all: [ReaderViewController] { members.compactMap(\.reader) }
    var tabs: [DocTabModel] { all.map(\.docTab) }

    func register(_ r: ReaderViewController) {
        members.removeAll { $0.reader == nil || $0.reader === r }
        members.append(Box(r))
    }

    func unregister(_ r: ReaderViewController) { members.removeAll { $0.reader == nil || $0.reader === r } }
}
