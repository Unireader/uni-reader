import Combine
import Foundation
import UniCore

/// 笔记里的 `[[…]]` 指向什么、`![[…]]` 附件是哪个文件。方案见 `MARKDOWN-NOTES-PLAN.md §3`。
/// Markdown 引擎（markdown-engine-native）排版时问 `wikiInfo`（在不在、显示什么、悬停提示），点链接时用 `target(for:)`
/// 解析成 `LinkTarget` 直接交给打开它的地方（`NoteMarkdownLinks.openNoteLink`），图片按 `fileURL` 找（`NoteMarkdownLinks.noteImages`）。
///
/// 🔴 **按名字解析，不写 id**（2026-09-20 用户定「不要改 `[[]]`」）：引擎只显示、不改正文；解析结果只活在内存里，永远不会落到文件上。
///
/// **一个工作区一个实例**（`WorkspaceManager.wiki`）：名字只在自己工作区里有意义，
/// 做成全局单例的话 A 工作区的 `[[极限]]` 会连到 B 工作区那篇同名的去。
///
/// 线程：引擎在主线程排版时同步调；索引快照可能从别处换，内部用锁护着（`@unchecked Sendable`）。
/// 快照由 `WorkspaceManager.refreshNotes()` 换；换了发 `changes`，开着的编辑区 / 气泡据此让引擎重问
/// （新导入一批笔记之后，原先的断链当场接上）。
final class WorkspaceWikiIndex: @unchecked Sendable {

    private let lock = NSLock()
    private var index = NoteIndex()

    init() {}

    /// 索引换了（在主线程发）：开着的编辑区 / 气泡让引擎重问 `[[…]]`。
    let changes = PassthroughSubject<Void, Never>()

    private func changed() {
        DispatchQueue.main.async { [weak self] in self?.changes.send() }
    }

    /// 换一份索引（`refreshNotes()` 重扫目录之后调）。
    func update(index: NoteIndex) {
        lock.lock()
        var index = index
        if !index.hasDocuments { index.copyDocuments(from: self.index) }   // 重扫笔记那份没带书单：沿用现有的
        self.index = index
        lock.unlock()
        changed()
    }

    /// 此刻这份索引的拷贝（值类型）。Agent 改名前后各留一份，拿来认「哪些 `[[…]]` 因此断了」（`NoteIndex.linksBroken`）。
    func snapshot() -> NoteIndex {
        lock.lock()
        defer { lock.unlock() }
        return index
    }

    /// 书库变了：换书单（`[[书名]]` / `[[书名#page=N]]`），让引擎重画链接样式。
    func updateDocuments(_ list: [(id: String, title: String)]) {
        lock.lock()
        index.setDocuments(list)
        lock.unlock()
        changed()
    }

    /// `[[…]]` 里写的那一串 → 笔记 / 书 / 书的某页（`NoteIndex.target(for:)`）。
    func target(for raw: String) -> LinkTarget? {
        lock.lock()
        defer { lock.unlock() }
        return index.target(for: raw)
    }

    /// `![[附件]]` 指到哪个文件（同 `image(for:)` 的找法；平板阅读 Markdown 笔记时登记图片用，`PROTOCOL.md §4.10`）。
    func fileURL(for name: String) -> URL? {
        lock.lock()
        defer { lock.unlock() }
        return index.file(for: name)
    }

    /// `[[名字]]` 指到哪篇（App 自己也用：导入报告要数「还有哪些名字解析不到」）。
    func note(for key: String) -> NoteRef? {
        lock.lock()
        defer { lock.unlock() }
        return index.note(for: key)
    }
}
