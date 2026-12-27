import UIKit
import UniCore

/// 开着的笔记编辑器（共用代码按 Mac 那边的名字 `MarkdownDocView` 问）：哪几篇有没存的字、某一篇开在哪。
@MainActor
enum MarkdownDocView {
    private static let all = NSHashTable<MarkdownNoteViewController>.weakObjects()

    static func register(_ v: MarkdownNoteViewController) { all.add(v) }

    /// 有没存盘的输入的那几篇：服务器同步这一轮绕开它们。
    static func unsavedRefs(of ws: WorkspaceManager) -> [NoteRef] {
        all.allObjects.filter { $0.workspace === ws && $0.hasUnsaved }.map(\.ref)
    }

    static func editors(showing ref: NoteRef, in ws: WorkspaceManager) -> [MarkdownNoteViewController] {
        all.allObjects.filter { $0.isViewLoaded && $0.ref == ref && $0.workspace === ws }
    }

    static func flushEditors(showing ref: NoteRef, in ws: WorkspaceManager) { for e in editors(showing: ref, in: ws) { e.flush() } }

    static func flushAll(in ws: WorkspaceManager) { for e in all.allObjects where e.workspace === ws { e.flush() } }

    /// 界面上改名：开着的先存 → 改文件名 → 开着的跟过去 → 别的笔记里指向旧名字的 `[[…]]` 联动改（红线 9 例外一，`NoteRelink`）。
    static func rename(_ ref: NoteRef, to name: String, in ws: WorkspaceManager, from vc: UIViewController?) {
        flushEditors(showing: ref, in: ws)
        let before = ws.wiki.snapshot()
        do {
            let new = try ws.renameNote(ref, to: name)
            guard new != ref else { return }
            for e in editors(showing: ref, in: ws) { e.moved(to: new) }
            relink(ws, before, [ref: new], from: vc)
        } catch { Alerts.report(error, in: vc) }
    }

    /// 挪到同一个笔记源的另一个目录（"" = 最外层）。开着的先存、再跟过去，别处写了路径的链接跟着改。
    static func move(_ ref: NoteRef, to folder: String, in ws: WorkspaceManager, from vc: UIViewController?) {
        guard folder != ref.folder else { return }
        let target = [folder, (ref.relPath as NSString).lastPathComponent].filter { !$0.isEmpty }.joined(separator: "/").lowercased()
        if ws.allNotes.contains(where: { $0.ref.sourceID == ref.sourceID && $0.ref.relPath.lowercased() == target }) {
            return Alerts.tell(L("A note with that name already exists in this folder."), in: vc)
        }
        flushEditors(showing: ref, in: ws)
        let before = ws.wiki.snapshot()
        do {
            let new = try ws.moveNote(ref, title: nil, folder: folder)
            for e in editors(showing: ref, in: ws) { e.moved(to: new) }
            relink(ws, before, [ref: new], from: vc)
        } catch { Alerts.report(error, in: vc) }
    }

    /// 笔记目录改名（`name`）/ 挪到别的目录里（`parent`，"" = 最外层）：里面的笔记、附件、子目录整个跟着。
    static func moveFolder(_ path: String, source: String, name: String? = nil, parent: String? = nil, in ws: WorkspaceManager, from vc: UIViewController?) {
        let old = path as NSString, to = [parent ?? old.deletingLastPathComponent, name ?? old.lastPathComponent].filter { !$0.isEmpty }.joined(separator: "/")
        guard to != path else { return }
        if to.lowercased() != path.lowercased(), let root = ws.noteSource(id: source).flatMap({ ws.noteRootURL($0) }),
           FileManager.default.fileExists(atPath: root.appendingPathComponent(to).path) {
            return Alerts.tell(L("A folder with that name already exists there."), in: vc)
        }
        for n in ws.allNotes where n.ref.sourceID == source && n.ref.relPath.hasPrefix(path + "/") { flushEditors(showing: n.ref, in: ws) }
        let before = ws.wiki.snapshot()
        do {
            let r = try ws.moveNoteFolder(sourceID: source, folder: path, name: name, parent: parent)
            for m in r.moves { for e in editors(showing: m.from, in: ws) { e.moved(to: m.to) } }
            relink(ws, before, Dictionary(r.moves.map { ($0.from, $0.to) }) { a, _ in a }, from: vc)
        } catch { Alerts.report(error, in: vc) }
    }

    /// 别的笔记里指向旧位置的 `[[…]]` 联动改（红线 9 例外一）；没改成的列出来。
    private static func relink(_ ws: WorkspaceManager, _ before: NoteIndex, _ moved: [NoteRef: NoteRef], from vc: UIViewController?) {
        Task { [weak vc] in
            let r = await NoteRelink.run(ws, before: before, moved: moved)
            guard !r.failed.isEmpty else { return }
            Alerts.tell(L("The links in these notes still point to the old name:") + "\n"
                        + r.failed.map { String(format: L("“%@”: %@"), $0.ref.title, $0.reason.localized) }.joined(separator: "\n"), in: vc)
        }
    }
}
