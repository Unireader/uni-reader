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
            Task { [weak vc] in
                let r = await NoteRelink.run(ws, before: before, moved: [ref: new])
                guard !r.failed.isEmpty else { return }
                Alerts.tell(L("The links in these notes still point to the old name:") + "\n"
                            + r.failed.map { String(format: L("“%@”: %@"), $0.ref.title, $0.reason.localized) }.joined(separator: "\n"), in: vc)
            }
        } catch { Alerts.report(error, in: vc) }
    }
}
