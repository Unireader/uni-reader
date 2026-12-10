import Combine
import Foundation
import PDFKit
import AppKit
import UniCore
import UniStore
import UniSyncClient

/// 批注类数据的读写：手写笔迹、草稿纸、笔迹图层、笔记类型、文字注解、高亮、书签、图片笔记、旧版 AI 会话绑定（清理方案 T18 从 WorkspaceManager 拆出）。
extension WorkspaceManager {
    // MARK: - 手写笔迹持久化（note kind=2；挂逻辑文档，全版本共用）

    // 开文档读笔迹**不经这里**：`DocTabModel.loadInk` 直接拿 `store` 到后台线程调
    // `LibraryStore.inkRows` + `InkStroke.decodeAll`（本类是 @MainActor，读几千行不该占主线程）。

    /// 笔迹（页内 / 草稿纸）的增删一个事务写：收一笔、擦掉一笔是一条，框选移动 / 擦除 / 粘贴一次几十上百条（`LibraryStore.writeNotesBatch`）。
    /// 空笔画跳过（不落库）。返回没写成的笔画 id → 原因（单条被拒）；整批没写成就抛出（调用方都留着下次再写，清理方案 P0-3）。
    func saveInkBatch(documentId: String, upserts: [InkStroke], deletes: [UUID]) throws -> [UUID: Error] {
        let failed = try openStore().writeNotesBatch(upserts: upserts.compactMap { $0.toStoreNote(documentId: documentId) },
                                                     deleteIds: deletes.map(\.uuidString))
        return Self.byUUID(failed)
    }

    /// 库里的 id 串 → 模型的 UUID（解不出的丢掉：模型里的条目 id 都是 UUID）。
    static func byUUID(_ failed: [String: Error]) -> [UUID: Error] {
        Dictionary(failed.compactMap { k, v in UUID(uuidString: k).map { ($0, v) } }, uniquingKeysWith: { a, _ in a })
    }


    // MARK: - 草稿纸持久化（scratch_pad 表 + note kind=4，v8；挂逻辑文档，全版本共用）

    /// 读取某文档的全部草稿纸（按创建序）。
    func scratchPads(documentId: String) -> [ScratchPad] {
        ((try? store?.scratchPads(documentId: documentId)) ?? []).compactMap { row in
            guard let p = ScratchPad(row: row) else { DiagLog.ws("[DATA] ⚠️ 草稿纸行的 id 不是 UUID，跳过：\(row.id)"); return nil }
            return p
        }
    }

    /// 落库/更新一张草稿纸（新建/改名/改底色）。
    func saveScratchPad(documentId: String, _ pad: ScratchPad) throws {
        try openStore().upsertScratchPad(pad.toRow(documentId: documentId))
    }

    /// 删除一张草稿纸（纸上的笔迹由调用方同时从 `scratchStrokes` 移除，走对账删除）。
    func deleteScratchPad(id: UUID) throws {
        try openStore().deleteScratchPad(id: id.uuidString)
    }

    /// 读取某文档全部草稿纸上的笔迹（含所有纸；点集是画布坐标）。用 `saveInkBatch` 写。
    func scratchStrokes(documentId: String) -> [InkStroke] {
        ((try? store?.inkRows(documentId: documentId, kind: InkStroke.scratchNoteKind)) ?? [])
            .compactMap(InkStroke.init(row:))
    }

    // MARK: - 笔迹图层持久化（ink_layer 表，v7；挂逻辑文档，全版本共用）

    /// 读取某文档已落库的全部图层（按 sortOrder），用于重开恢复。
    func inkLayers(documentId: String) -> [InkLayer] {
        // id 坏了的跳过并记日志：别拿新 UUID 顶上——每次打开换一个新 id，对账把它当新图层写一行，坏行永远删不掉（清理方案 P0-18）
        ((try? store?.inkLayers(documentId: documentId)) ?? []).compactMap { row in
            guard let id = UUID(uuidString: row.id) else { DiagLog.ws("[DATA] ⚠️ 图层行的 id 不是 UUID，跳过：\(row.id)"); return nil }
            return InkLayer(id: id, name: row.name, colorKey: row.colorKey, sortOrder: row.sortOrder, visible: row.visible)
        }
    }

    /// 落库/更新一个图层（新建/改名/改色/改可见性/重排序时调用）。
    func saveInkLayer(documentId: String, _ layer: InkLayer) throws {
        try openStore().upsertInkLayer(LibInkLayer(id: layer.id.uuidString, documentId: documentId,
                                                   name: layer.name, colorKey: layer.colorKey,
                                                   sortOrder: layer.sortOrder, visible: layer.visible,
                                                   createdAt: .now))
    }

    /// 删除一个图层（连同其笔迹一起清除时，调用方需先自行删掉引用它的 strokes）。
    func deleteInkLayer(id: UUID, documentId: String) throws {
        try openStore().deleteInkLayer(id: id.uuidString, documentId: documentId)
    }

    // MARK: - 笔记类型持久化（工作区级，meta key=note_types，JSON 数组；通用不落库）

    /// 读取工作区自定义笔记类型（损坏/缺失 → 空数组；「通用」内置兜底不在其中）。
    func noteTypes() -> [NoteType] {
        guard let s = store?.meta("note_types"), let data = s.data(using: .utf8),
              let arr = try? JSONDecoder().decode([NoteType].self, from: data) else { return [] }
        return arr.filter { $0.id != NoteType.generalID }
    }

    /// 整体重写工作区自定义笔记类型（管理面板增删改后调用；自动剔除误混入的通用）。
    func saveNoteTypes(_ types: [NoteType]) {
        let filtered = types.filter { $0.id != NoteType.generalID }
        guard let data = try? JSONEncoder().encode(filtered),
              let s = String(data: data, encoding: .utf8) else { return }
        try? store?.setMeta("note_types", s)
    }

    // MARK: - 文字注解持久化（note kind=0；挂逻辑文档，全版本共用）

    /// 读取某文档已落库的全部文字注解（按页 / 页内位置序），用于重开恢复。
    func textNotes(documentId: String) -> [TextNote] {
        ((try? store?.notes(documentId: documentId, kind: TextNote.noteKind)) ?? [])
            .compactMap(TextNote.init(note:))
            .sorted { $0.page != $1.page ? $0.page < $1.page : $0.anchor.minY < $1.anchor.minY }
    }

    /// 落库/更新一条文字注解（新建或编辑时调用）。
    func saveTextNote(documentId: String, _ note: TextNote) throws {
        let store = try openStore()
        guard let n = note.toNote(documentId: documentId) else { return }
        try store.upsertNote(n)
    }

    /// 删除一条文字注解（note.id == TextNote.id）。
    func deleteTextNote(id: UUID) throws {
        try openStore().deleteNote(id: id.uuidString)
    }

    // MARK: - 文字高亮持久化（note kind=3；挂逻辑文档，全版本共用）

    /// 读取某文档已落库的全部高亮（按页 / 页内位置序），用于重开恢复。
    func highlights(documentId: String) -> [Highlight] {
        ((try? store?.notes(documentId: documentId, kind: Highlight.noteKind)) ?? [])
            .compactMap(Highlight.init(note:))
            .sorted { $0.page != $1.page ? $0.page < $1.page : $0.anchor.minY < $1.anchor.minY }
    }

    /// 落库/更新一条高亮（新建或改色时调用）。
    func saveHighlight(documentId: String, _ h: Highlight) throws {
        let store = try openStore()
        guard let n = h.toNote(documentId: documentId) else { return }
        try store.upsertNote(n)
    }

    /// 删除一条高亮（note.id == Highlight.id）。
    func deleteHighlight(id: UUID) throws {
        try openStore().deleteNote(id: id.uuidString)
    }

    // MARK: - 书签持久化（note kind=5；挂逻辑文档，全版本共用。`REQUIREMENTS.md §1.9`）

    /// 读取某文档已落库的全部书签，**按 `Bookmark.before` 排好**（页 → 页内位置 → 建立时刻）。
    /// 目录合并算法与三端显示都指望这个有序不变量，排序口径只在这里和 `sortBookmarks` 两处。
    func bookmarks(documentId: String) -> [Bookmark] {
        ((try? store?.notes(documentId: documentId, kind: Bookmark.noteKind)) ?? [])
            .compactMap(Bookmark.init(note:))
            .sorted(by: Bookmark.before)
    }

    /// 落库/更新一条书签（新建或改名时调用）。
    func saveBookmark(documentId: String, _ b: Bookmark) throws {
        let store = try openStore()
        guard let n = b.toNote(documentId: documentId) else { return }
        try store.upsertNote(n)
    }

    /// 删除一条书签（note.id == Bookmark.id）。
    func deleteBookmark(id: UUID) throws {
        try openStore().deleteNote(id: id.uuidString)
    }

    // MARK: - 图片笔记（note kind=6）+ 图片本体（image 表 / Images/，`IMAGE-NOTE-PLAN.md`）

    /// 读取某文档已落库的全部图片笔记（按页 / 页内位置序），用于重开恢复。
    func imageNotes(documentId: String) -> [ImageNote] {
        ((try? store?.notes(documentId: documentId, kind: ImageNote.noteKind)) ?? [])
            .compactMap(ImageNote.init(note:))
            .sorted { $0.page != $1.page ? $0.page < $1.page : $0.anchor.minY < $1.anchor.minY }
    }

    /// 落库/更新一条图片笔记。写完对账它指向的那张图：撤销删除把笔记加回来 = 引用回来，
    /// 那张图得当场脱离待删除（方案 §3 触发时机 ③）。
    /// 图片引用对账失败不算这条没写成：打开工作区时会整体再对一遍（`reconcileAndPurgeImages`）。
    func saveImageNote(documentId: String, _ n: ImageNote) throws {
        let store = try openStore()
        guard let row = n.toNote(documentId: documentId) else { return }
        try store.upsertNote(row)
        try? store.reconcileImageOrphans(only: [n.image])
    }

    /// 删除一条图片笔记，并对账它指向的那张图（最后一条引用没了 → 进待删除；对账失败同上）。
    func deleteImageNote(id: UUID, image sha: String) throws {
        let store = try openStore()
        try store.deleteNote(id: id.uuidString)
        try? store.reconcileImageOrphans(only: [sha])
    }

    /// 把一张整理好的图存进工作区（文件 + 行；同图幂等）。
    /// 调用方拿到后再建笔记引用它；此刻它还没有引用，但**不标待删除**——下一次对账（笔记落库时）
    /// 会看到引用。要是调用方建笔记失败了，它就会在下次打开工作区时被标上，30 天后清掉。
    @discardableResult
    func storeImage(_ p: ImageAssets.Prepared) throws -> LibImage {
        let store = try openStore()
        guard let folder else { throw SQLiteError.closed }
        try ImageAssets.write(p, in: folder)
        let im = LibImage(sha256: p.sha256, ext: p.ext, width: p.width, height: p.height,
                          bytes: p.data.count, createdAt: .now, orphanedAt: nil)
        try store.insertImageIfAbsent(im)
        imageInfoCache.removeValue(forKey: p.sha256)   // 之前可能缓存过「没有」
        return try store.image(sha256: p.sha256) ?? im
    }

    func image(sha256: String) -> LibImage? {
        (try? store?.image(sha256: sha256)) ?? nil
    }

    /// 一张图在页面上要用的两样东西：文件路径 + 像素尺寸（气泡按尺寸先占好位，不等解码）。
    /// 行不在或文件不在 → nil（镜像上没带这张图 / 已被清理）。
    /// **带缓存**：页元胞每帧都会问，一帧一次 SQL + 一次 stat 不行。存图/清理/对账时整个清掉。
    func imageInfo(sha256: String) -> (url: URL, size: CGSize)? {
        if let hit = imageInfoCache[sha256] { return hit }
        guard let folder else { return nil }
        var out: (url: URL, size: CGSize)?
        if let im = image(sha256: sha256) {
            let u = ImageAssets.url(in: folder, sha256: im.sha256, ext: im.ext)
            if FileManager.default.fileExists(atPath: u.path) {
                out = (u, CGSize(width: im.width, height: im.height))
            }
        }
        imageInfoCache[sha256] = out
        return out
    }

    /// 图片文件刚到（服务器同步开着时补下载的）：清掉这几张缓存的「没有」，开着的标签里用到它们的图片笔记 / 画板图片重新取（清理方案 P0-34）。
    func imageFilesArrived(_ shas: [String]) {
        guard !shas.isEmpty else { return }
        for s in shas { imageInfoCache.removeValue(forKey: s) }
        let set = Set(shas)
        for tab in openTabs { tab.session.imageFilesArrived(set) }
    }

    func imageStats() -> (total: Int, orphaned: Int, bytes: Int64) {
        store?.imageStats() ?? (0, 0, 0)
    }

    /// 对账全部图片的待删除状态，再清掉到期的（打开工作区时跑一次；镜像合并后也跑）。
    func reconcileAndPurgeImages() {
        guard let store else { return }
        imageInfoCache = [:]
        try? store.reconcileImageOrphans()
        purgeImages(before: Date().addingTimeInterval(-LibraryStore.imagePurgeAfter))
        purgeWebFiles()   // 网页文件：没有网页、也没有回收站条目用着的删掉（`WEB-DOC-PLAN.md §6`）
    }

    /// 设置页「立即清理」：待删除的全部现在就删，不等 30 天。返回删了几张。
    @discardableResult
    func purgeImagesNow() -> Int {
        guard store != nil else { return 0 }
        try? store?.reconcileImageOrphans()
        return purgeImages(before: .distantFuture)
    }

    /// 删 `orphaned_at < before` 的图：先删文件再删行（反过来若中途失败会留一个没有行的文件，永远没人管）。
    ///
    /// 🔴 **回收站护着的图一张都不删**（`BACKUP-PLAN.md §2.6`）：文档一进回收站，它引用的图立刻
    /// 变成孤儿并开始那 30 天的计时；保留期若设成 90 天 / 永不，图片会先一步被清掉，
    /// 再恢复就只剩一个空框。护身符 = 各条目 manifest 里的 `images`，条目一消失护身符也跟着消失。
    @discardableResult
    private func purgeImages(before: Date) -> Int {
        guard let store, let folder else { return 0 }
        var n = 0
        let held = trashHeldImages
        for im in (try? store.purgeableImages(before: before)) ?? [] where !held.contains(im.sha256) {
            ImageAssets.remove(in: folder, sha256: im.sha256, ext: im.ext)
            try? store.deleteImage(sha256: im.sha256)
            imageInfoCache.removeValue(forKey: im.sha256)
            n += 1
        }
        if n > 0 { DiagLog.ws("[IMAGE] 清理待删除图片 \(n) 张") }
        return n
    }

    // MARK: - AI 会话绑定（note kind=1，旧版网页 AI 写的，只读：MCP `list_annotations` 用，见 `AIThread`）

    /// 某文档已落库的全部 AI 会话绑定（按页、再按建立先后）。
    func aiThreads(documentId: String) -> [AIThread] {
        ((try? store?.notes(documentId: documentId, kind: AIThread.noteKind)) ?? [])
            .compactMap(AIThread.init(note:))
            .sorted { $0.page != $1.page ? $0.page < $1.page : $0.createdAt < $1.createdAt }
    }
}
