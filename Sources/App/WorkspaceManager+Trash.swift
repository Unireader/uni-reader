import Foundation
import UniCore
import UniStore

/// 回收站的**执行层**（方案 `BACKUP-PLAN.md §2`）。
///
/// 存储层（`TrashStore`）只认识行，模型层（`Trash`）只认识文件；这里把两边接起来：
/// 删除前先归档、恢复时判断要不要并入、到期清理、以及「哪些图片被回收站护着」。
///
/// 🔴 **归档 → 删除，顺序不许反。** 先删再存，中间任何一步失败就等于数据已经没了，
/// 而这个功能存在的全部意义就是「那一下手滑还有救」。
///
/// 归档那两个入口做成 `Trash` 上的静态函数而不是 `WorkspaceManager` 的方法：图层面板
/// （`LayerManagerNSView`）手上只有 `DocSession`，拿不到 manager，而 `LibraryStore`
/// 自己知道 `workspaceFolder` —— 一份实现两边用，好过为了够得着而把 manager 传进笔架。
extension Trash {

    // MARK: - 归档（写快照 + manifest）

    /// 把一篇文档归档进回收站。成功返回条目目录。**调用方随后才可以删库行。**
    @discardableResult
    static func archiveDocument(store: LibraryStore, documentId: String, title: String) -> URL? {
        let workspace = store.workspaceFolder
        guard let dir = makeDir(in: workspace, title: title) else { return nil }
        do {
            let a = try store.archiveDocument(id: documentId,
                                              to: dir.appendingPathComponent(snapshotName).path)
            var m = Manifest()
            m.kind = .document
            m.title = title
            m.documentId = documentId
            m.documentTitle = title
            m.pageCount = a.pageCount
            m.counts = a.counts
            m.images = a.images
            m.contentHashes = a.contentHashes
            try encode(m).write(to: dir.appendingPathComponent(manifestName))
            DiagLog.ws("[TRASH] 已移入回收站：\(title)（\(m.counts.total) 条）")
            return dir
        } catch {
            try? FileManager.default.removeItem(at: dir)
            DiagLog.ws("[TRASH] ⚠️ 归档失败，删除已放弃：\(title) — \(error)")
            return nil
        }
    }

    /// 把一个笔迹图层连同它那些笔画归档。笔画本身由调用方随后照常删。
    @discardableResult
    static func archiveInkLayer(store: LibraryStore, documentId: String, documentTitle: String,
                                layerId: UUID, layerName: String, isDefaultLayer: Bool) -> URL? {
        let workspace = store.workspaceFolder
        guard let dir = makeDir(in: workspace, title: layerName) else { return nil }
        do {
            let a = try store.archiveInkLayer(documentId: documentId, layerId: layerId.uuidString,
                                              isDefaultLayer: isDefaultLayer,
                                              to: dir.appendingPathComponent(snapshotName).path)
            var m = Manifest()
            m.kind = .inkLayer
            m.title = layerName
            m.documentId = documentId
            m.documentTitle = documentTitle
            m.layerId = layerId.uuidString
            m.counts = a.counts
            m.images = a.images
            try encode(m).write(to: dir.appendingPathComponent(manifestName))
            DiagLog.ws("[TRASH] 图层已移入回收站：\(layerName)（《\(documentTitle)》\(a.counts.ink) 笔）")
            return dir
        } catch {
            try? FileManager.default.removeItem(at: dir)
            DiagLog.ws("[TRASH] ⚠️ 图层归档失败，删除已放弃：\(layerName) — \(error)")
            return nil
        }
    }

    /// 把一份网页归档（那一行 + 页面存的数据）。**调用方随后才可以删库行。**
    @discardableResult
    static func archiveWebDoc(store: LibraryStore, webId: String, title: String) -> URL? {
        let workspace = store.workspaceFolder
        guard let dir = makeDir(in: workspace, title: title) else { return nil }
        do {
            let a = try store.archiveWebDoc(id: webId, to: dir.appendingPathComponent(snapshotName).path)
            guard a.counts.webDoc == 1 else {
                throw NSError(domain: "UniReader", code: 1, userInfo: [NSLocalizedDescriptionKey: "web page row not found"])
            }
            var m = Manifest()
            m.kind = .webDoc
            m.title = title
            m.counts = a.counts
            m.webFiles = a.webFiles
            try encode(m).write(to: dir.appendingPathComponent(manifestName))
            DiagLog.ws("[TRASH] 网页已移入回收站：\(title)")
            return dir
        } catch {
            try? FileManager.default.removeItem(at: dir)
            DiagLog.ws("[TRASH] ⚠️ 网页归档失败，删除已放弃：\(title) — \(error)")
            return nil
        }
    }

    /// 把一篇画板笔记归档（那一行 + 上面的笔迹与图）。**调用方随后才可以删库行。**
    @discardableResult
    static func archiveBoard(store: LibraryStore, boardId: UUID, title: String) -> URL? {
        let workspace = store.workspaceFolder
        guard let dir = makeDir(in: workspace, title: title) else { return nil }
        do {
            let a = try store.archiveBoard(id: boardId.uuidString, to: dir.appendingPathComponent(snapshotName).path)
            var m = Manifest()
            m.kind = .board
            m.title = title
            m.counts = a.counts
            m.images = a.images
            try encode(m).write(to: dir.appendingPathComponent(manifestName))
            DiagLog.ws("[TRASH] 画板已移入回收站：\(title)（\(m.counts.total) 条）")
            return dir
        } catch {
            try? FileManager.default.removeItem(at: dir)
            DiagLog.ws("[TRASH] ⚠️ 画板归档失败，删除已放弃：\(title) — \(error)")
            return nil
        }
    }

    /// 把一篇文档里的几条批注（`note` 行，按 id）归档（MCP `delete_annotations`）。**调用方随后才可以删。**
    /// 归档到的条数对不上 `ids`（库里少了）也算失败——那几条删了就找不回来。
    @discardableResult
    static func archiveNotes(store: LibraryStore, documentId: String, documentTitle: String,
                             ids: [UUID], title: String) -> URL? {
        let workspace = store.workspaceFolder
        guard let dir = makeDir(in: workspace, title: title) else { return nil }
        do {
            let a = try store.archiveNotes(documentId: documentId, ids: ids.map(\.uuidString),
                                           to: dir.appendingPathComponent(snapshotName).path)
            guard a.counts.total == ids.count else {
                throw NSError(domain: "UniReader", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "archived \(a.counts.total) of \(ids.count) rows"])
            }
            var m = Manifest()
            m.kind = .annotations
            m.title = title
            m.documentId = documentId
            m.documentTitle = documentTitle
            m.counts = a.counts
            m.images = a.images
            try encode(m).write(to: dir.appendingPathComponent(manifestName))
            DiagLog.ws("[TRASH] 批注已移入回收站：\(title)（《\(documentTitle)》\(ids.count) 条）")
            return dir
        } catch {
            try? FileManager.default.removeItem(at: dir)
            DiagLog.ws("[TRASH] ⚠️ 批注归档失败，删除已放弃：\(title) — \(error)")
            return nil
        }
    }

    /// 把几道习题（连同作答记录）归档。**调用方随后才可以删。** 归档到的题数对不上 `ids` 同样算失败。
    @discardableResult
    static func archiveExercises(store: LibraryStore, ids: [String], documentTitle: String, title: String) -> URL? {
        let workspace = store.workspaceFolder
        guard let dir = makeDir(in: workspace, title: title) else { return nil }
        do {
            let a = try store.archiveExercises(ids: ids, to: dir.appendingPathComponent(snapshotName).path)
            guard a.counts.exercise == ids.count else {
                throw NSError(domain: "UniReader", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "archived \(a.counts.exercise) of \(ids.count) exercises"])
            }
            var m = Manifest()
            m.kind = .exercises
            m.title = title
            m.documentTitle = documentTitle
            m.counts = a.counts
            try encode(m).write(to: dir.appendingPathComponent(manifestName))
            DiagLog.ws("[TRASH] 习题已移入回收站：\(title)（\(ids.count) 道）")
            return dir
        } catch {
            try? FileManager.default.removeItem(at: dir)
            DiagLog.ws("[TRASH] ⚠️ 习题归档失败，删除已放弃：\(title) — \(error)")
            return nil
        }
    }

    /// 清除做题记录前的归档（`EXERCISE-PLAN.md §31`）：几道题 + 它们在 App 里做的作答。条目种类沿用「习题」
    /// （安卓模式1 的回收站也认得），恢复 = 作答放回去，题目还在就不动。**调用方随后才可以删。**
    @discardableResult
    static func archiveExerciseAttempts(store: LibraryStore, ids: [String], documentTitle: String, title: String) -> URL? {
        let workspace = store.workspaceFolder
        guard let dir = makeDir(in: workspace, title: title) else { return nil }
        do {
            let a = try store.archiveExerciseAttempts(ids: ids, to: dir.appendingPathComponent(snapshotName).path)
            guard a.counts.exercise == ids.count else {
                throw NSError(domain: "UniReader", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "archived \(a.counts.exercise) of \(ids.count) exercises"])
            }
            var m = Manifest()
            m.kind = .exercises
            m.title = title
            m.documentTitle = documentTitle
            m.counts = a.counts
            try encode(m).write(to: dir.appendingPathComponent(manifestName))
            DiagLog.ws("[TRASH] 做题记录已移入回收站：\(title)（\(ids.count) 道）")
            return dir
        } catch {
            try? FileManager.default.removeItem(at: dir)
            DiagLog.ws("[TRASH] ⚠️ 做题记录归档失败，清除已放弃：\(title) — \(error)")
            return nil
        }
    }

    /// 把几份 Agent 上下文归档（`ACP-AGENT-PLAN.md §12`）。**调用方随后才可以删。** 归档到的份数对不上 `ids` 同样算失败。
    @discardableResult
    static func archiveAgentContexts(store: LibraryStore, ids: [String], title: String) -> URL? {
        let workspace = store.workspaceFolder
        guard let dir = makeDir(in: workspace, title: title) else { return nil }
        do {
            let a = try store.archiveAgentContexts(ids: ids, to: dir.appendingPathComponent(snapshotName).path)
            guard a.counts.agentContext == ids.count else {
                throw NSError(domain: "UniReader", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "archived \(a.counts.agentContext) of \(ids.count) agent contexts"])
            }
            var m = Manifest()
            m.kind = .agentContexts
            m.title = title
            m.counts = a.counts
            try encode(m).write(to: dir.appendingPathComponent(manifestName))
            DiagLog.ws("[TRASH] Agent 上下文已移入回收站：\(title)（\(ids.count) 份）")
            return dir
        } catch {
            try? FileManager.default.removeItem(at: dir)
            DiagLog.ws("[TRASH] ⚠️ Agent 上下文归档失败，删除已放弃：\(title) — \(error)")
            return nil
        }
    }

    /// 把几条 Agent 记忆归档（`ACP-AGENT-PLAN.md §21`）。**调用方随后才可以删。** 归档到的条数对不上 `ids` 同样算失败。
    @discardableResult
    static func archiveAgentMemories(store: LibraryStore, ids: [String], title: String) -> URL? {
        let workspace = store.workspaceFolder
        guard let dir = makeDir(in: workspace, title: title) else { return nil }
        do {
            let a = try store.archiveAgentMemories(ids: ids, to: dir.appendingPathComponent(snapshotName).path)
            guard a.counts.agentMemory == ids.count else {
                throw NSError(domain: "UniReader", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "archived \(a.counts.agentMemory) of \(ids.count) agent memories"])
            }
            var m = Manifest()
            m.kind = .agentMemories
            m.title = title
            m.counts = a.counts
            try encode(m).write(to: dir.appendingPathComponent(manifestName))
            DiagLog.ws("[TRASH] Agent 记忆已移入回收站：\(title)（\(ids.count) 条）")
            return dir
        } catch {
            try? FileManager.default.removeItem(at: dir)
            DiagLog.ws("[TRASH] ⚠️ Agent 记忆归档失败，删除已放弃：\(title) — \(error)")
            return nil
        }
    }

    /// 把几份日程计划（连同名下的事项）和几件事项归档（`SCHEDULE-PLAN.md §5`）。**调用方随后才可以删。**
    /// 归档到的计划数对不上同样算失败（事项数不好核：计划名下有几件由库说了算）。
    @discardableResult
    static func archiveSchedule(store: LibraryStore, planIds: [String], itemIds: [String], title: String) -> URL? {
        let workspace = store.workspaceFolder
        guard let dir = makeDir(in: workspace, title: title) else { return nil }
        do {
            let a = try store.archiveSchedule(planIds: planIds, itemIds: itemIds,
                                              to: dir.appendingPathComponent(snapshotName).path)
            guard a.counts.schedulePlan == planIds.count, a.counts.scheduleItem >= itemIds.count else {
                throw NSError(domain: "UniReader", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "archived \(a.counts.schedulePlan) of \(planIds.count) plans, "
                        + "\(a.counts.scheduleItem) items for \(itemIds.count) requested"])
            }
            var m = Manifest()
            m.kind = .schedule
            m.title = title
            m.counts = a.counts
            try encode(m).write(to: dir.appendingPathComponent(manifestName))
            DiagLog.ws("[TRASH] 日程已移入回收站：\(title)（计划 \(planIds.count) 份、事项 \(a.counts.scheduleItem) 件）")
            return dir
        } catch {
            try? FileManager.default.removeItem(at: dir)
            DiagLog.ws("[TRASH] ⚠️ 日程归档失败，删除已放弃：\(title) — \(error)")
            return nil
        }
    }

    /// 建一个空的条目目录（名字不撞）。
    private static func makeDir(in workspace: URL, title: String) -> URL? {
        let fm = FileManager.default
        let root = folder(in: workspace)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        let existing = Set((try? fm.contentsOfDirectory(atPath: root.path)) ?? [])
        let dir = root.appendingPathComponent(directoryName(at: .now, title: title, existing: existing),
                                              isDirectory: true)
        do { try fm.createDirectory(at: dir, withIntermediateDirectories: false) } catch { return nil }
        return dir
    }
}

extension WorkspaceManager {

    // MARK: - 读

    var trashEntries: [Trash.Entry] {
        guard let folder else { return [] }
        return Trash.scan(in: folder)
    }

    /// 回收站保留期（本机设置，跨工作区共用）。
    static let trashRetentionKey = "trashRetentionDays"
    static let trashRetentionDefault = Trash.Retention.days30
    static var trashRetention: Trash.Retention {
        get {
            let raw = UserDefaults.standard.object(forKey: trashRetentionKey) as? Int
            return raw.flatMap(Trash.Retention.init(rawValue:)) ?? trashRetentionDefault
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: trashRetentionKey) }
    }

    /// 正被回收站条目引用着的图片本体（方案 §2.6 的护身符）。
    ///
    /// 图片走「没人引用 → 打 `orphaned_at` → 30 天后真删」，而文档一删，它引用的图立刻变成孤儿
    /// 并开始计时。保留期若设成 90 天 / 永不，图片会先一步被清掉，再恢复就只剩一个空框。
    var trashHeldImages: Set<String> {
        Set(trashEntries.flatMap(\.manifest.images))
    }

    /// 回收站里的网页还用着的文件（清理 `Web/` 时护住，同 `trashHeldImages`）。
    var trashHeldWebFiles: Set<String> {
        Set(trashEntries.flatMap { $0.manifest.webFiles ?? [] })
    }

    /// 删除确认框里那句「2616 笔笔迹、12 条笔记、30 处高亮」。一条 GROUP BY，不读 payload。
    /// 一条都没有 → 空串（调用方不显示这一行）。
    func deletionSummary(documentId: String) -> String {
        guard let store, let counts = try? store.noteKindCounts(documentId: documentId) else { return "" }
        var parts: [String] = []
        func add(_ kind: Int, _ fmt: String) {
            if let n = counts[kind], n > 0 { parts.append(String(format: L(fmt), n)) }
        }
        add(2, "%d stroke(s)")
        add(0, "%d note(s)")
        add(3, "%d highlight(s)")
        add(5, "%d bookmark(s)")
        add(6, "%d image note(s)")
        add(4, "%d scratch stroke(s)")
        // 习题不在这一句里：删 PDF 不删题（`EXERCISE-PLAN.md §33`），确认框另有一行说明
        guard !parts.isEmpty else { return "" }
        let title = document(id: documentId)?.title ?? ""
        return title.isEmpty ? parts.joined(separator: "、")
                             : String(format: L("“%@”: %@"), title, parts.joined(separator: "、"))
    }

    // MARK: - 写：删除（归档 → 真删）

    /// 侧栏「删除」走的那条路：**先归档，成功了才删**。归档失败 → 一行都不删，抛 `.archiveFailed`。
    func trashDocument(id: String) throws {
        let store = try openStore()
        let title = document(id: id)?.title ?? id
        guard Trash.archiveDocument(store: store, documentId: id, title: title) != nil else {
            throw WorkspaceError.archiveFailed(title: title)
        }
        // 删 PDF 不删题（`EXERCISE-PLAN.md §33`）：它的题先解除关联（进一个以书名命名的分组），再删文档——
        // 不然外键把题和作答一起级联删掉。放在归档之后：归档失败时什么都没动；解除关联没做成也不删文档。
        try detachExercises(documentId: id)
        delete(documentId: id)
    }

    /// 删画板笔记：同样**先归档，成功了才删**（`board_item` 随外键级联删掉），再对账图片引用。
    func trashBoard(id: UUID) throws {
        let store = try openStore()
        let title = board(id: id)?.displayName ?? L("Untitled Board")
        guard Trash.archiveBoard(store: store, boardId: id, title: title) != nil else {
            throw WorkspaceError.archiveFailed(title: title)
        }
        let shas = Set(boardContents(id: id, pages: boardPages(id: id)).images.map(\.image))
        try store.deleteBoard(id: id.uuidString)
        if !shas.isEmpty { try? store.reconcileImageOrphans(only: shas) }   // 对账没做成：下次打开工作区再对（不影响删除本身）
        refreshBoards()
    }

    // MARK: - 写：恢复

    /// 恢复前探路：这条条目恢复时会**并入**哪篇现有文档（方案 §2.5 情形 B）。
    /// nil = 照常整份放回去。
    func trashMergeTarget(_ entry: Trash.Entry) -> LibDocument? {
        guard let store, entry.manifest.kind == .document,
              let id = try? store.trashMergeTarget(snapshot: entry.snapshotURL.path) else { return nil }
        return document(id: id)
    }

    /// 恢复一条条目。成功后删掉条目目录并刷新。
    func restoreFromTrash(_ entry: Trash.Entry) throws {
        let store = try openStore()
        do {
            // 图层级条目的 document_id 在快照行里已经是对的，不需要改写；
            // 文档级条目才可能要并入（那份 PDF 被重新导入过）。
            let remap = entry.manifest.kind == .document
                ? try store.trashMergeTarget(snapshot: entry.snapshotURL.path)
                : nil
            let n = try store.restoreTrash(snapshot: entry.snapshotURL.path, remapDocumentId: remap)
            DiagLog.ws("[TRASH] 已恢复 \(entry.manifest.title)：\(n) 行\(remap.map { "（并入 \($0)）" } ?? "")")
        } catch {
            DiagLog.ws("[TRASH] ⚠️ 恢复失败：\(entry.manifest.title) — \(error)")
            throw error
        }
        try? FileManager.default.removeItem(at: entry.url)
        refresh()
        reconcileAndPurgeImages()   // 图片的待删除标记要跟着摘掉
        if entry.manifest.kind == .agentContexts { agentContextsChanged() }
        if entry.manifest.kind == .agentMemories { agentMemoriesChanged() }
        if entry.manifest.kind == .schedule { scheduleChanged() }
        if entry.manifest.kind == .webDoc { refreshWebDocs() }
        if entry.manifest.kind == .annotations {
            NotificationCenter.default.post(name: Trash.annotationsRestored, object: self,
                                            userInfo: ["documentId": entry.manifest.documentId])
            if entry.manifest.counts.review > 0 { postReviewsChanged([entry.manifest.documentId]) }
        }
        if entry.manifest.kind == .document { postReviewsChanged([]) }   // 整篇放回：它的回顾点也回来了
    }

    // MARK: - 写：彻底删除 / 清空 / 到期清理

    /// 彻底删除一条（不可撤销——回收站自己没有回收站）。
    func purgeTrash(_ entry: Trash.Entry) throws {
        try FileManager.default.removeItem(at: entry.url)
        reconcileAndPurgeImages()   // 护身符没了，被它护着的图片回到正常计时
    }

    /// 清空回收站。返回清掉几条。
    @discardableResult
    func emptyTrash() -> Int {
        var n = 0
        for e in trashEntries where (try? FileManager.default.removeItem(at: e.url)) != nil { n += 1 }
        if n > 0 { reconcileAndPurgeImages() }
        return n
    }

    /// 到期自动清理（打开工作区时跑一次）。`forever` 什么都不做。
    @discardableResult
    func purgeExpiredTrash(now: Date = .now) -> Int {
        let gone = Trash.expired(trashEntries, retention: Self.trashRetention, now: now)
        var n = 0
        for e in gone where (try? FileManager.default.removeItem(at: e.url)) != nil { n += 1 }
        if n > 0 { DiagLog.ws("[TRASH] 清理到期条目 \(n) 条") }
        return n
    }
}

// MARK: - 列表上的字（Mac 的回收站窗与 iOS 的「最近删除」同一份）

extension WorkspaceManager {
    /// 选中那条的详情：里面有什么，以及恢复时会不会**并入**现有的某篇（方案 §2.5 情形 B）。
    func trashDetail(_ e: Trash.Entry) -> String {
        var parts: [String] = []
        let c = e.manifest.counts
        func add(_ n: Int, _ fmt: String) { if n > 0 { parts.append(String(format: L(fmt), n)) } }
        add(c.ink, "%d stroke(s)")
        add(c.text, "%d note(s)")
        add(c.highlight, "%d highlight(s)")
        add(c.bookmark, "%d bookmark(s)")
        add(c.image, "%d image note(s)")
        add(c.scratchInk, "%d scratch stroke(s)")
        add(c.tocEntry, "%d contents entry(s)")
        add(c.review, "%d review point(s)")
        var s = parts.isEmpty ? L("Nothing inside.") : parts.joined(separator: "、")
        if let target = trashMergeTarget(e) {
            s += "\n" + String(format: L("“%@” was imported again — putting this back will merge the notes into that document."), target.title)
        }
        return s
    }
}

extension Trash.Entry {
    /// 图层 / 批注 / 习题这类附在书上的，后面带上书名。
    var listTitle: String {
        [.inkLayer, .annotations, .exercises].contains(manifest.kind) && !manifest.documentTitle.isEmpty
            ? "\(manifest.title) — \(manifest.documentTitle)" : manifest.title
    }
}

extension Trash.Kind {
    var title: String {
        switch self {
        case .document: L("Document")
        case .inkLayer: L("Ink Layer")
        case .board: L("Board")
        case .annotations: L("Annotations")
        case .exercises: L("Exercises")
        case .agentContexts: L("Agent Context")
        case .agentMemories: L("Agent Memory")
        case .schedule: L("Schedule")
        case .webDoc: L("Web Page")
        }
    }
}

extension Trash.Retention {
    /// 设置页与回收站窗的选项文字（同一份，WF 三·B10）。
    var title: String {
        switch self {
        case .days30: return L("Keep for 30 days")
        case .days90: return L("Keep for 90 days")
        case .forever: return L("Keep forever")
        }
    }
}
