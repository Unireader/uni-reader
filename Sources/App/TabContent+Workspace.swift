import Foundation
import UniCore

extension WorkspaceManager {
    /// 这一处还开得出来吗（文档删了、笔记 / 画板 / 网页没了、图片文件不在了 → false）。
    /// 恢复标签组（`TabsModel.restoreTabs`）与前进 / 后退（`TabsModel.dropUnreachablePlaces`）共用；原来各写一份，
    /// 后退那份不查笔记和画板在不在（清理方案 65.1）。
    func canShow(_ content: TabContent) -> Bool {
        switch content {
        case .pdf(let id): return document(id: id) != nil
        case .markdown(let ref): return note(ref: ref) != nil
        case .board(let id): return boards.contains { $0.id == id }
        case .exercises(let scope): return scope.documentId.map { document(id: $0) != nil } ?? true
        case .schedule: return true
        case .web(let id): return webDoc(id: id) != nil
        case .image(let ref): return noteFileURL(ref).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        }
    }
}
