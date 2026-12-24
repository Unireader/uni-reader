import Foundation
import UniCore

/// 删掉的笔记：iOS 没有系统废纸篓可用，删笔记是挪进笔记目录下的 `.trash`（`WorkspaceManager.deleteNote`；同步时别的设备删掉的
/// 也挪到那里，外面多一层日期目录）。这里把它们列出来、放回去。
extension WorkspaceManager {
    struct TrashedNote: Equatable {
        var url: URL
        /// 放回哪里（相对笔记目录）。本机删的不记得原来在哪一层，放回最外层。
        var relPath: String
        var deletedAt: Date
        var title: String { url.deletingPathExtension().lastPathComponent }
    }

    func trashedNotes() -> [TrashedNote] {
        let fm = FileManager.default
        guard let bin = try? noteRoot(NoteRoot.workspaceID).appendingPathComponent(".trash", isDirectory: true).resolvingSymlinksInPath(),
              let all = fm.enumerator(at: bin, includingPropertiesForKeys: [.contentModificationDateKey, .addedToDirectoryDateKey, .isRegularFileKey]) else { return [] }
        return all.compactMap { $0 as? URL }.compactMap { u -> TrashedNote? in
            guard u.pathExtension.lowercased() == "md", let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .addedToDirectoryDateKey, .isRegularFileKey]),
                  v.isRegularFile == true else { return nil }
            var parts = Array(u.resolvingSymlinksInPath().pathComponents.dropFirst(bin.pathComponents.count))
            if parts.count > 1 { parts.removeFirst() }   // 日期那一层
            return TrashedNote(url: u, relPath: parts.joined(separator: "/"), deletedAt: v.addedToDirectoryDate ?? v.contentModificationDate ?? .distantPast)
        }.sorted { $0.deletedAt > $1.deletedAt }
    }

    /// 放回去；那里已经有同名的就加「 2」「 3」。
    func restore(_ n: TrashedNote) throws {
        let fm = FileManager.default, want = try noteRoot(NoteRoot.workspaceID).appendingPathComponent(n.relPath)
        try fm.createDirectory(at: want.deletingLastPathComponent(), withIntermediateDirectories: true)
        var to = want, i = 2
        while fm.fileExists(atPath: to.path) {
            to = want.deletingLastPathComponent().appendingPathComponent("\(n.title) \(i).\(want.pathExtension)")
            i += 1
        }
        try fm.moveItem(at: n.url, to: to)
        refreshNotes()
    }
}
