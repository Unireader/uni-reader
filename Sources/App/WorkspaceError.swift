import Foundation
import UniCore

/// 工作区里一次写操作没做成的原因（清理方案 P0-7）：这几种的话是写给用户看的；库 / 文件系统的错误原样往上抛。
/// 会失败的操作一律 `throws`，由发起它的那扇窗口用 `Alerts.report` 告诉用户，MCP 把原因回给 Agent。
enum WorkspaceError: LocalizedError, Equatable {
    /// 先归档再删除（红线⑪）：归档没做成，所以什么都没删。
    case archiveFailed(title: String)
    /// 服务器镜像过来的笔记目录只读。
    case readOnlyMirror
    /// 输入不合格（名字为空、目录名不合法……），关联值就是给用户看的那句话。
    case invalid(String)

    var errorDescription: String? {
        switch self {
        case .archiveFailed(let title): return String(format: L("Could not archive “%@”, so nothing was deleted."), title)
        case .readOnlyMirror: return L("This folder is a read-only copy from the server. Edit it on a Mac that has the folder.")
        case .invalid(let message): return message
        }
    }
}
