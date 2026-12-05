import AppKit
import MarkdownEngineNative
import UniCore

/// 笔记里的 `[[…]]` 指向什么、`![[…]]` 附件是哪个文件。方案见 `MARKDOWN-NOTES-PLAN.md §3`。
/// Markdown 引擎（markdown-engine-native）排版时问 `wikiInfo`（在不在、显示什么、悬停提示），点链接时用 `linkID`
/// 换成各处打开用的 id，图片按 `fileURL` 找（`NoteMarkdownLinks.noteImages`）。
///
/// 🔴 **按名字解析，不写 id**（2026-09-20 用户定「不要改 `[[]]`」）：引擎只显示、不改正文；
/// `linkID` 给出的 `NoteRef.key`（`<源 id>:<相对路径>`）**只活在内存里**，永远不会落到文件上。
///
/// **一个工作区一个实例**（`WorkspaceManager.wiki`）：名字只在自己工作区里有意义，
/// 做成全局单例的话 A 工作区的 `[[极限]]` 会连到 B 工作区那篇同名的去。
///
/// 线程：引擎在主线程排版时同步调；索引快照可能从别处换，内部用锁护着（`@unchecked Sendable`）。
/// 快照由 `WorkspaceManager.refreshNotes()` 换；换了发 `.workspaceWikiIndexChanged`，开着的编辑区 / 气泡据此让引擎重问
/// （新导入一批笔记之后，原先的断链当场接上）。
final class WorkspaceWikiIndex: @unchecked Sendable {

    private let lock = NSLock()
    private var index = NoteIndex()

    init() {}

    private func changed() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            NotificationCenter.default.post(name: .workspaceWikiIndexChanged, object: self)
        }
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

// MARK: - 给引擎

extension WorkspaceWikiIndex {
    /// 引擎排版时问的：`[[目标]]`（别名已去掉，可带 `#小节`）在不在、显示什么、悬停提示。
    /// 解析不到 → 画成灰色断链（老文件里残留的 `[[名字|<uuid>]]` 也走这里，不报错）。
    func wikiInfo(for target: String) -> MDWikiInfo {
        switch self.target(for: target) {
        case .document(_, let p?)?:
            // 书页链接只显示页码（2026-11-16 用户定：`[[书名#page=152]]` 显示成 `p.152`，悬停看书名）；
            // 只改显示，正文原样，光标进链接照样露出原文（红线 9）。引擎只在没写别名时用这个显示文字。
            let book = target.components(separatedBy: "#").first ?? target
            return MDWikiInfo(exists: true, display: "p.\(p + 1)", tooltip: book + " · " + String(format: L("Page %d"), p + 1))
        case nil:
            return MDWikiInfo(exists: false)
        default:
            return MDWikiInfo(exists: true)
        }
    }

    /// 点了 `[[目标]]`：换成各处打开用的 id（笔记 = `NoteRef.key`；书 `pdf:<id>#-1`、书页 `pdf:<id>#<0 起页码>`、
    /// 批注 `pdf:<id>@<批注 id>`），由阅读窗格认（`onOpenNote`）。解析不到 = nil。
    func linkID(for target: String) -> String? {
        switch self.target(for: target) {
        case .note(let ref)?: return ref.key
        case .document(let d, let p?)?: return "pdf:\(d)#\(p)"
        case .document(let d, nil)?: return "pdf:\(d)#-1"
        case .annotation(let d, let a, _)?: return "pdf:\(d)@\(a)"
        case nil: return nil
        }
    }
}

/// 笔记里的图片与链接（编辑区、气泡共用）。
enum NoteMarkdownLinks {
    /// 笔记里的图片：先按笔记所在目录找（引擎包自带的规则：相对 `baseURL`、绝对路径、`file:` / `http(s):`），
    /// 找不到再用工作区附件的找法（`![[图.png]]`：先按相对路径、再按文件名全库找，同 Obsidian）。
    static func noteImages(engine: MDEngine, baseURL: URL?, wiki: WorkspaceWikiIndex?) -> MDImageLoader {
        let loader = MDImageLoader(engine: engine)
        loader.baseURL = baseURL
        loader.resolve = { [weak loader, weak wiki] source, _ in
            if let u = loader?.builtInResolve(source), !u.isFileURL || FileManager.default.fileExists(atPath: u.path) {
                return u
            }
            let name = (source.removingPercentEncoding ?? source).trimmingCharacters(in: .whitespaces)
            return wiki?.fileURL(for: name)
        }
        return loader
    }

    /// 笔记正文里点了链接（编辑区 ⌘ 点、只读处直接点）：
    ///  · `[[…]]` → 本工作区的笔记 / 书 / 书页 / 批注（`WorkspaceWikiIndex.linkID`），交给 `openNote`；
    ///  · 带 scheme 的地址（http、unireader://…）→ 交给系统（unireader:// 由本 App 自己接）；
    ///  · 相对路径（`[文字](某篇.md)`）→ 按笔记名试一次。
    /// 返回 true = 接手了；false = 让引擎包按默认处理（找不到就响一声）。
    static func openNoteLink(_ link: MDEngine.Link, wiki: WorkspaceWikiIndex?, openNote: (String) -> Void) -> Bool {
        switch link.kind {
        case .wiki:
            guard let id = wiki?.linkID(for: link.target) else { return false }
            openNote(id)
            return true
        case .url:
            if let url = URL(string: link.target), url.scheme != nil {
                NSWorkspace.shared.open(url)
                return true
            }
            var name = link.target.removingPercentEncoding ?? link.target
            if name.lowercased().hasSuffix(".md") { name.removeLast(3) }
            guard let id = wiki?.linkID(for: name) else { return false }
            openNote(id)
            return true
        }
    }
}

extension Notification.Name {
    /// `WorkspaceWikiIndex` 换了快照（object = 那个索引）。
    static let workspaceWikiIndexChanged = Notification.Name("UniReader.workspaceWikiIndexChanged")
}
