import AppKit
import UniCore

/// 「数据升级」（工作区菜单里的一项，2026-12-12 用户定）：把这个工作区里的旧数据改成新写法，**用户点了、确认了才做**。
/// 第一项是笔记里的习题长链接改短（`ExerciseLinkUpgrade`）；以后别的升级也加在 `steps` 里（用户原话「以后可能还有其他的，都放里面」）。
/// 🔴 改笔记正文是红线 ⑨ 的例外（AGENTS.md 已登记）：只在这里、由用户从菜单手动触发；只改该改的那一段，别的字不动。
///
/// 每一项先「看一遍有多少要改」（`scan`，不写），用户确认后再「改」（`apply`）。写笔记同改名联动（`NoteRelink`）那条路：
/// 读盘放到主线程外；要改的那几篇回到主线程按**此刻的正文**（开着的编辑器里没存的输入算数）再算一遍、写盘、推回编辑器。
/// 跳过写不了的源：服务器镜像（只读）、不在这台电脑上的引用目录。
@MainActor
enum DataUpgrade {

    struct Step {
        /// 菜单弹窗里列的一行：「习题链接改成短写法」。
        let title: String
        /// 有多少要改（一项一个数，如链接条数）与在几篇里。
        let scan: (WorkspaceManager) async -> Count
        let apply: (WorkspaceManager) async -> Outcome
    }

    struct Count: Equatable {
        var items = 0
        var notes = 0
    }

    struct Outcome {
        var done = Count()
        /// 没改成的：笔记名与原因。
        var failed: [(title: String, reason: String)] = []
    }

    static let steps: [Step] = [exerciseLinks]

    // MARK: 习题长链接改短

    static let exerciseLinks = Step(
        title: L("Shorten exercise links in notes"),
        scan: { ws in await scanNotes(ws, rewrite: exerciseLinkRewriter(ws)) },
        apply: { ws in await applyNotes(ws, rewrite: exerciseLinkRewriter(ws)) })

    /// 一段正文 → 改好的正文与改了几处（没有要改的 → nil）。工作区 UUID 平时用到才建，这里要写进链接、当场补。
    static func exerciseLinkRewriter(_ ws: WorkspaceManager) -> (@Sendable (String) -> (text: String, count: Int)?)? {
        guard let wsid = ws.store?.workspaceId ?? (try? ws.store?.ensureWorkspaceId()), !wsid.isEmpty else { return nil }
        let ids = ExerciseLinkUpgrade.shortIds(ws.exercises(in: .all).map(\.id))
        guard !ids.isEmpty else { return nil }
        return { ExerciseLinkUpgrade.rewrite($0, workspaceId: wsid, shortIds: ids) }
    }

    // MARK: 笔记类升级的通用两步

    /// 可写的笔记文件（同 `NoteRelink`：服务器镜像、不在这台电脑上的引用目录跳过）。
    private static func writableNotes(_ ws: WorkspaceManager) -> [(ref: NoteRef, url: URL)] {
        var writable: [String: Bool] = [:]
        func canWrite(_ id: String) -> Bool {
            if let b = writable[id] { return b }
            let b = (try? ws.agentWritableRoot(id, verb: "changed")) != nil
            writable[id] = b
            return b
        }
        return ws.allNotes.compactMap { n in
            guard canWrite(n.ref.sourceID), let u = ws.noteURL(n.ref) else { return nil }
            return (n.ref, u)
        }
    }

    /// 要改的那几篇：盘上的（主线程外读）+ 开着、有没存输入的（盘上的旧版本里可能还没有）。
    private static func candidates(_ ws: WorkspaceManager, rewrite: @escaping @Sendable (String) -> (text: String, count: Int)?) async -> [NoteRef] {
        let files = writableNotes(ws)
        let onDisk: [NoteRef] = await Task.detached(priority: .userInitiated) {
            files.compactMap { f in MarkdownImport.readText(f.url).flatMap(rewrite) != nil ? f.ref : nil }
        }.value
        let writableIds = Set(files.map(\.ref))
        var seen = Set<NoteRef>()
        return (onDisk + MarkdownDocView.unsavedRefs(of: ws).filter { writableIds.contains($0) }).filter { seen.insert($0).inserted }
    }

    /// 此刻的正文：开着的编辑器里的（几个编辑器各有不同的未存输入 → nil，不碰），否则盘上的。
    private static func currentText(_ ref: NoteRef, _ ws: WorkspaceManager) -> (text: String?, editors: [MarkdownDocView], conflict: Bool) {
        let editors = MarkdownDocView.editors(showing: ref, in: ws)
        let texts = Set(editors.map(\.currentText))
        if texts.count > 1 { return (nil, editors, true) }
        return (texts.first ?? ws.noteBody(ref), editors, false)
    }

    static func scanNotes(_ ws: WorkspaceManager, rewrite: (@Sendable (String) -> (text: String, count: Int)?)?) async -> Count {
        guard let rewrite else { return Count() }
        var c = Count()
        for ref in await candidates(ws, rewrite: rewrite) {
            guard let n = currentText(ref, ws).text.flatMap(rewrite)?.count else { continue }
            c.items += n
            c.notes += 1
        }
        return c
    }

    static func applyNotes(_ ws: WorkspaceManager, rewrite: (@Sendable (String) -> (text: String, count: Int)?)?) async -> Outcome {
        guard let rewrite else { return Outcome() }
        var o = Outcome()
        for ref in await candidates(ws, rewrite: rewrite) {
            let cur = currentText(ref, ws)
            if cur.conflict {
                o.failed.append((ref.title, L("It is open in several editors with different unsaved changes.")))
                continue
            }
            guard let r = cur.text.flatMap(rewrite) else { continue }
            do { try ws.saveNoteBody(ref, text: r.text) } catch {
                o.failed.append((ref.title, error.localizedDescription))
                continue
            }
            for e in cur.editors { e.applySavedText(r.text) }
            o.done.items += r.count
            o.done.notes += 1
        }
        if o.done.notes > 0 { DiagLog.ws("[数据升级] \(ws.name)：\(o.done.notes) 篇里改了 \(o.done.items) 处") }
        return o
    }

    // MARK: 菜单

    /// 工作区菜单「数据升级…」：先看一遍每一项有多少要改 → 列出来让用户确认 → 改 → 报结果（没改成的列出来）。
    static func run(_ ws: WorkspaceManager, window: NSWindow?) {
        Task { @MainActor in
            var pending: [(step: Step, count: Count)] = []
            for s in steps {
                let c = await s.scan(ws)
                if c.items > 0 { pending.append((s, c)) }
            }
            guard !pending.isEmpty else {
                let a = NSAlert()
                a.messageText = L("Upgrade Data")
                a.informativeText = L("Everything in this workspace is up to date.")
                a.addButton(withTitle: L("OK"))
                Alerts.present(a, in: window)
                return
            }
            let lines = pending.map { line($0.step.title, $0.count) }
            Alerts.confirm(L("Upgrade Data"), message: lines.joined(separator: "\n") + "\n\n" + L("Only these parts change; the rest of each note stays as written."),
                           confirm: L("Upgrade"), in: window) {
                Task { @MainActor in
                    var done: [String] = [], failed: [String] = []
                    for (s, _) in pending {
                        let o = await s.apply(ws)
                        if o.done.items > 0 { done.append(line(s.title, o.done)) }
                        failed += o.failed.map { String(format: L("“%@”: %@"), $0.title, $0.reason) }
                    }
                    if !failed.isEmpty {
                        Alerts.report(message: (done + [L("Not changed:")] + failed).joined(separator: "\n"), in: window)
                        return
                    }
                    let a = NSAlert()
                    a.messageText = L("Data upgraded")
                    a.informativeText = done.joined(separator: "\n")
                    a.addButton(withTitle: L("OK"))
                    Alerts.present(a, in: window)
                }
            }
        }
    }

    /// 「习题链接改成短写法：12 篇笔记里 87 处」。
    static func line(_ title: String, _ c: Count) -> String {
        String(format: L("%@: %d in %d notes"), title, c.items, c.notes)
    }
}
