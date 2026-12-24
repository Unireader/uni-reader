import Combine
import Foundation
import PDFKit
#if os(macOS)
import AppKit
#else
import UIKit   // iOS 版也编这个文件（docs/IOS-PLAN.md §3）
#endif
import UniCore
import UniStore
import UniSyncClient

/// 书库里的文档：增删改名、分组、手动排序、扫描页对齐、阅读进度、拷进 / 移出工作区、重定位与合并、访达与 Inspector 用的文件信息（清理方案 T18 从 WorkspaceManager 拆出）。
extension WorkspaceManager {
    // MARK: - 文档

    /// 导入一个 PDF（已算好 hash）。按 hash 找到或新建逻辑文档；返回它。
    func ingest(path: String, hash: String, title: String, pageCount: Int) throws -> LibDocument {
        let store = try openStore()
        let stored = externalStorage(for: path)
        let res = try store.findOrCreate(hash: hash, title: title, pageCount: pageCount, path: stored.path, isRelative: stored.isRelative)
        reloadDocumentList()
        return res.document
    }

    /// 导入一个 PDF 文件：后台算 hash → `ingest`。**同一文件已在库里就是同一篇**（按 hash 去重，不重复插行）。
    /// 打开面板 / 拖拽 / MCP `import_pdf` 三处共用；返回 `(文档, 是否新建)`。大文件算 hash 要几秒，调用方等着。
    func importPDF(at url: URL) async throws -> (document: LibDocument, isNew: Bool) {
        // 算 hash 与数页数（要解析整份 PDF）都在后台做
        let (hash, pageCount) = await Task.detached(priority: .userInitiated) {
            ((try? FileHashCache.shared.sha256(of: url)) ?? "", PDFDocument(url: url)?.pageCount ?? 0)
        }.value
        guard !hash.isEmpty, pageCount > 0 else {
            throw WorkspaceError.invalid(String(format: L("Could not read “%@” as a PDF."), url.lastPathComponent))
        }
        let existed = try openStore().variant(hash: hash) != nil
        let doc = try ingest(path: url.path, hash: hash, title: url.deletingPathExtension().lastPathComponent, pageCount: pageCount)
        // 服务器工作区加书一律拷进工作区（同离线副本 §7 的规则）：外部路径是本机事实，PDF 得在工作区里才传得上服务器
#if os(iOS)
        // iOS 只在选取文件的那一下读得到沙盒外的文件：一律拷进来，再去掉那条以后打不开的外部路径
        try copyToWorkspace(documentId: doc.id)
        for l in locations(documentId: doc.id) where !l.inWorkspace { try openStore().removeLocation(id: l.id) }
#else
        if isServerWorkspace { try copyToWorkspace(documentId: doc.id) }
#endif
        return (doc, !existed)
    }

    /// 🔴 **硬删，不经回收站。** 界面上的删除一律走 `trashDocument(id:)`（`BACKUP-PLAN.md §2.4`：
    /// 先归档、成功了才删）——这里只是那条路的最后一步。别从别处直接调它，
    /// 调了就等于把「那一下手滑还有救」这件事在那条路上取消掉。
    func delete(documentId: String) { try? store?.deleteDocument(id: documentId); refresh() }
    func rename(documentId: String, title: String) { try? store?.rename(documentId: documentId, title: title); reloadDocumentList() }
    func document(id: String) -> LibDocument? { documents.first { $0.id == id } }

    // MARK: - 分组（v11：工作区内一级分组）

    /// 当前存在的分组名（按名字排序；未分组不在内）。从 documents 派生，不单独存。
    var groups: [String] {
        Array(Set(documents.map(\.group).filter { !$0.isEmpty })).sorted()
    }
    /// 移动文档到分组（空串 = 未分组）。
    func setGroup(documentId: String, group: String) {
        setGroup(ids: [documentId], group: group)
    }
    /// 批量移动（侧栏多选/拖拽）；一次 refresh。
    func setGroup(ids: some Collection<String>, group: String) {
        let g = group.trimmingCharacters(in: .whitespacesAndNewlines)
        for id in ids { try? store?.setGroup(documentId: id, group: g) }
        reloadDocumentList()
    }
    // MARK: - 手动排序（侧栏拖拽，2026-09-03）

    /// 把整份书库按给定顺序落位（`orderedIds` = 侧栏当前**全部**文档的目标顺序）。
    /// 一次写全表而不是只写挪动的那几行：`sort_order` 是全局位次，只改一行会与别人撞号；
    /// 顺带把没排过（0）的也钉住，免得它以后再被 `last_opened_at` 那半条排序规则甩到别处。
    func reorderDocuments(_ orderedIds: [String]) throws {
        let store = try openStore()
        defer { reloadDocumentList() }   // 中途失败也按库里实际的顺序重排（侧栏不停在拖出来的样子）
        for (i, id) in orderedIds.enumerated() { try store.setSortOrder(documentId: id, order: i + 1) }
    }

    /// 整组改名；空串 = 解散该组（文档回未分组）。
    func renameGroup(from: String, to: String) {
        let t = to.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !from.isEmpty, t != from else { return }
        try? store?.renameGroup(from: from, to: t)
        reloadDocumentList()
    }

    /// location 的实际绝对路径：工作区内副本 / 与工作区同盘的外部文件都存相对路径（随文件夹或整块
    /// 移动硬盘一起移动仍有效）；其余外部文件存绝对路径。
    func resolvedPath(_ loc: LibLocation) -> String { Self.resolvedPath(loc, folder: folder) }

    /// 同上，工作区文件夹由调用方给（任意线程可调）。
    nonisolated static func resolvedPath(_ loc: LibLocation, folder: URL?) -> String {
        guard (loc.inWorkspace || loc.isRelative), let folder else { return loc.path }
        return folder.appendingPathComponent(loc.path).standardizedFileURL.path
    }

    /// 文档的文件下落（**只探测、不写库**——`openTarget` 会刷 lastOpened，这里不用它）：
    /// 工作区里的副本优先，第一个在盘上的位置；都不在 → 第一个位置（`exists` 为假）。
    func fileInfo(documentId: String) -> DocumentFileInfo {
        Self.fileInfo(store: store, folder: folder, documentId: documentId)
    }

    /// 同上，不碰工作区实例（任意线程可调）：搜索索引在自己的线程上用（`SearchPDFFileLookup`）。
    nonisolated static func fileInfo(store: LibraryStore?, folder: URL?, documentId: String) -> DocumentFileInfo {
        var locs = (try? store?.locations(documentId: documentId)) ?? []
        locs.sort { $0.inWorkspace && !$1.inWorkspace }
        let hit = locs.first { FileManager.default.fileExists(atPath: resolvedPath($0, folder: folder)) }
        guard let l = hit ?? locs.first else { return DocumentFileInfo(path: nil, exists: false, inWorkspace: false, hash: "") }
        let hash = (try? store?.variant(id: l.variantId))??.contentHash ?? ""
        return DocumentFileInfo(path: resolvedPath(l, folder: folder), exists: hit != nil, inWorkspace: l.inWorkspace, hash: hash)
    }

    /// 外部（非拷入工作区）文件入库前的路径归一化：与工作区文件夹同属一块**可移动卷**（移动硬盘等）
    /// 时改存相对路径——换电脑/换挂载点（如 `/Volumes/MyDrive` 变 `/Volumes/MyDrive 1`）仍能解析；
    /// 系统内置盘挂载点稳定，绝对路径已够可靠，故不处理（避免「只挪工作区文件夹不挪源文件」时反而失效）。
    private func externalStorage(for absolutePath: String) -> (path: String, isRelative: Bool) {
        guard let folder else { return (absolutePath, false) }
        let fileURL = URL(fileURLWithPath: absolutePath)
        guard Self.sharedRemovableVolume(folder, fileURL),
              let rel = Self.relativePath(from: folder, to: fileURL) else { return (absolutePath, false) }
        return (rel, true)
    }

    /// 两个路径是否同属一块可移动/外置卷（非系统内置盘）。
    private static func sharedRemovableVolume(_ a: URL, _ b: URL) -> Bool {
        guard let ra = try? a.resourceValues(forKeys: [.volumeURLKey, .volumeIsInternalKey]),
              let rb = try? b.resourceValues(forKeys: [.volumeURLKey]),
              let volA = ra.allValues[.volumeURLKey] as? URL,
              let volB = rb.allValues[.volumeURLKey] as? URL, volA == volB else { return false }
        return (ra.allValues[.volumeIsInternalKey] as? Bool) == false
    }

    /// 从 base（工作区文件夹）指向 target（外部文件）的相对路径，可含 `..`。两者须为绝对路径。
    static func relativePath(from base: URL, to target: URL) -> String? {
        let baseComps = base.standardizedFileURL.pathComponents
        let targetComps = target.standardizedFileURL.pathComponents
        guard baseComps.first == "/", targetComps.first == "/" else { return nil }
        var shared = 0
        let n = min(baseComps.count, targetComps.count)
        while shared < n && baseComps[shared] == targetComps[shared] { shared += 1 }
        let combined = Array(repeating: "..", count: baseComps.count - shared) + targetComps[shared...]
        return combined.isEmpty ? nil : combined.joined(separator: "/")
    }

    /// 打开某逻辑文档：跨其所有版本探测第一个仍存在的物理文件（**优先工作区内副本**），
    /// 返回 (绝对路径, 该版本 hash)。全部失效 → nil（上层提示重定位）。
    func openTarget(documentId: String) -> (path: String, hash: String)? {
        guard let store else { return nil }
        var locs = (try? store.locations(documentId: documentId)) ?? []
        locs.sort { $0.inWorkspace && !$1.inWorkspace }   // 工作区副本优先
        for l in locs {
            let abs = resolvedPath(l)
            if FileManager.default.fileExists(atPath: abs) {
                let lid = l.id
                bookkeep { try? $0.setLocationValidity(id: lid, isValid: true); try? $0.updateLastOpened(documentId: documentId) }
                let hash = (try? store.variant(id: l.variantId))?.contentHash ?? ""
                return (abs, hash)
            }
            let lid = l.id
            bookkeep { try? $0.setLocationValidity(id: lid, isValid: false) }
        }
        return nil
    }

    /// 参考窗（`/page.png?d=` 与 `/docmeta?d=`）要的**纯查询**索引：库文档 id → 路径/哈希/标题/进度。
    ///
    /// 🔴 **不能用 `openTarget`**：那个会写库（`updateLastOpened` / `setLocationValidity`），
    /// 对整个书库批量调用等于每次同步都把「最近打开」全刷一遍。这里只读，文件在不在留给
    /// 渲染时 `PDFDocument(url:)` 失败去报 404。
    ///
    /// 调用方是主线程（`WorkspaceManager` 是 `@MainActor`，而服务 queue 够不着它）；平时取 `cachedRefDocIndex`。
    func refDocIndex() -> [String: RefDocInfo] {
        guard let store else { return [:] }
        // 开着扫描页对齐的那几份一次取齐（参考窗出图 / 页尺寸都要按对齐后的页面来，见 `RefDocInfo.align`）
        var aligns: [String: PageAlignRow] = [:]
        for r in (try? store.enabledPageAligns()) ?? [] { aligns[r.contentHash] = r }
        var out: [String: RefDocInfo] = [:]
        for d in documents {
            var locs = (try? store.locations(documentId: d.id)) ?? []
            locs.sort { $0.inWorkspace && !$1.inWorkspace }   // 工作区副本优先（同 openTarget）
            guard let loc = locs.first else { continue }
            let variant = try? store.variant(id: loc.variantId)
            let hash = variant?.contentHash ?? ""
            let align = aligns[hash].flatMap { Self.activeTable($0) }
            out[d.id] = RefDocInfo(path: resolvedPath(loc), hash: hash, title: d.title,
                                   pageCount: d.pageCount, readPage: d.readPage, readFrac: d.readFrac,
                                   align: align)
        }
        return out
    }

    // MARK: - 扫描页对齐（page_align，v14，`SCAN-ALIGN-PLAN.md`）

    /// 某份内容**正在生效**的对齐参数：开着、格式认得、页数与这份 PDF 对得上才返回，否则 nil（按没开处理）。
    func scanAlign(contentHash: String, pageCount: Int) -> ScanAlignTable? {
        guard !contentHash.isEmpty, let row = try? store?.pageAlign(contentHash: contentHash),
              row.pageCount == pageCount else { return nil }
        return Self.activeTable(row)
    }

    /// 这份内容有没有测过（开关关着也算）、测过的页数对不对得上。
    func hasScanAlignParams(contentHash: String, pageCount: Int) -> Bool {
        guard let row = try? store?.pageAlign(contentHash: contentHash) else { return false }
        return row.pageCount == pageCount && ScanAlignTable.decode(row.payload, pageCount: pageCount) != nil
    }

    /// 测完落库并打开。
    func saveScanAlign(contentHash: String, table: ScanAlignTable) {
        let now = Date()
        try? store?.upsertPageAlign(PageAlignRow(contentHash: contentHash, enabled: true, pageCount: table.pageCount,
                                                 payload: table.payload, createdAt: now, updatedAt: now))
    }

    /// 只切开关（参数不动）。
    func setScanAlignEnabled(contentHash: String, on: Bool) {
        try? store?.setPageAlignEnabled(contentHash: contentHash, on: on)
    }

    /// 切对齐时清掉这份内容的 OCR 结果：行框是按切换前的页面坐标存的，留着就和新页面错位。
    func deleteOCR(contentHash: String) {
        try? store?.deleteOCRPages(contentHash: contentHash)
    }

    /// 切换前弹窗要的两个数：挂在页面坐标上的批注条数、已识别的 OCR 页数。
    func scanAlignImpact(documentId: String, contentHash: String) -> (notes: Int, ocrPages: Int) {
        let notes = (try? store?.pageAnchoredNoteCount(documentId: documentId)) ?? 0
        let ocr = (try? store?.ocrPageCount(contentHash: contentHash, provider: OCRBackend.current.providerID)) ?? 0
        return (notes, ocr)
    }

    static func activeTable(_ row: PageAlignRow) -> ScanAlignTable? {
        guard row.enabled else { return nil }
        return ScanAlignTable.decode(row.payload, pageCount: row.pageCount)
    }

    // MARK: - 阅读进度

    /// 保存进度（不 refresh，避免列表抖动；下次打开从 store 读最新）。含缩放倍率 + 横向比例。
    /// 后台写（见 `bookkeeping`）；同一文档的写 FIFO，后写的赢。
    func saveProgress(documentId: String, page: Int, frac: Double, zoom: Double, hfrac: Double) {
        guard store != nil else { return }
        pendingProgressDocs[documentId, default: 0] += 1
        let queuedAt = CFAbsoluteTimeGetCurrent()
        bookkeep {
            do {
                try $0.updateProgress(documentId: documentId, page: page, frac: frac, zoom: zoom, hfrac: hfrac)
                DiagLog.progress("落库 \(DiagLog.pos(page, frac)) "
                    + String(format: "zoom=%.3f hfrac=%.3f 排队 %.0fms ", zoom, hfrac,
                             (CFAbsoluteTimeGetCurrent() - queuedAt) * 1000)
                    + String(documentId.prefix(8)))
            } catch {
                DiagLog.progress("落库失败 \(DiagLog.pos(page, frac)) \(String(documentId.prefix(8))) — \(error)")
            }
        }
        bookkeeping.async { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let n = self.pendingProgressDocs[documentId], n > 1 { self.pendingProgressDocs[documentId] = n - 1 }
                else { self.pendingProgressDocs.removeValue(forKey: documentId) }
            }
        }
    }
    /// 读取最新进度（直接查库，绕过可能过时的 documents 缓存）。含缩放倍率 + 横向比例 + 画板模式。
    /// 这篇还有进度写在后台排队（关标签又立刻重开）就先排空，别读到旧值。
    func progress(documentId: String) -> (page: Int, frac: Double, zoom: Double, hfrac: Double, canvas: Bool) {
        let waited = pendingProgressDocs[documentId] != nil
        if waited { flushBookkeeping() }
        if let d = try? store?.document(id: documentId) {
            DiagLog.progress("读库 \(DiagLog.pos(d.readPage, d.readFrac)) "
                + String(format: "zoom=%.3f hfrac=%.3f ", d.readZoom, d.readHFrac)
                + "\(waited ? "（先排空了后台写）" : "")\(DiagLog.doc(documentId, d.title))")
            return (d.readPage, d.readFrac, d.readZoom, d.readHFrac, d.canvasMode)
        }
        DiagLog.progress("读库 查不到这篇 \(String(documentId.prefix(8))) → 退回 p1 顶端")
        return (0, 0, 1, 0, false)
    }

    /// 画板模式开关（v12，逐文档）。切换即时落库——它不像滚动位置那样每帧都变，没有节流的必要。
    func setCanvasMode(documentId: String, on: Bool) {
        try? store?.setCanvasMode(documentId: documentId, on: on)
    }

    // MARK: - 复制进/移出工作区

    func isInWorkspace(_ documentId: String) -> Bool {
        guard let store else { return false }
        return !((try? store.inWorkspaceLocations(documentId: documentId)) ?? []).isEmpty
    }

    /// 把该文档当前可用的文件复制进工作区 `PDFs/`，加一条工作区内 location（相对路径）。已经在工作区里就什么都不做。
    func copyToWorkspace(documentId: String) throws {
        let store = try openStore()
        guard let folder else { throw SQLiteError.closed }
        if isInWorkspace(documentId) { return }
        guard let target = openTarget(documentId: documentId), let v = try store.variant(hash: target.hash) else {
            throw WorkspaceError.invalid(L("This PDF can’t be found on this Mac."))
        }
        let pdfDir = folder.appendingPathComponent("PDFs", isDirectory: true)
        try FileManager.default.createDirectory(at: pdfDir, withIntermediateDirectories: true)
        let rel = "PDFs/\(UUID().uuidString).pdf"
        try FileManager.default.copyItem(at: URL(fileURLWithPath: target.path), to: folder.appendingPathComponent(rel))
        try store.addLocation(variantId: v.id, path: rel, inWorkspace: true)
        reloadDocumentList()
    }

    /// 删除单个 location 记录（Inspector「文件」列表的 × 用）。若是工作区内副本，一并删物理文件。
    /// **调用方须保证该文档至少保留一个 location**（不在此强制，便于 UI 决定）。
    func deleteLocation(_ loc: LibLocation) {
        guard let store else { return }
        if loc.inWorkspace, let folder {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(loc.path))
        }
        try? store.removeLocation(id: loc.id)
        reloadDocumentList()
    }

    /// 从工作区移出：删掉工作区内副本文件与对应 location（保留外部路径）。
    func removeFromWorkspace(documentId: String) {
        guard let store, let folder else { return }
        for l in (try? store.inWorkspaceLocations(documentId: documentId)) ?? [] {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(l.path))
            try? store.removeLocation(id: l.id)
        }
        reloadDocumentList()
    }

    // MARK: - 重定位 / 合并

    /// 重新关联失效文档到用户新选的文件（已算好 hash）。hash 命中已有版本 → 加路径；否则 → 作为该文档新版本。
    func relocate(documentId: String, path: String, hash: String, pageCount: Int) {
        guard let store, !hash.isEmpty else { return }
        let stored = externalStorage(for: path)
        if let v = try? store.variant(hash: hash) {
            _ = try? store.addLocation(variantId: v.id, path: stored.path, inWorkspace: false, isRelative: stored.isRelative)
        } else {
            _ = try? store.addVariant(documentId: documentId, hash: hash, pageCount: pageCount, path: stored.path, isRelative: stored.isRelative)
        }
        reloadDocumentList()
    }

    /// 「关联为同一文档」：把 source 并入 target（多 hash 合并）。
    func mergeDocuments(sourceId: String, intoTargetId targetId: String) {
        _ = try? store?.mergeDocument(sourceId: sourceId, intoTargetId: targetId)
        refresh()
    }

    /// 打开工作区时那次一次性补救（`LibraryStore.dropSupersededVariants`）做过没有。本机私有，不同步。
    static let variantRepairKey = "variant_repair_20261102"

    /// 同路径内容变化（原地覆盖了 PDF）后的关联修正：把指向 absolutePath 的 location 记录从旧版本
    /// 摘除（**只删记录、不删物理文件**），再把该路径挂到实际内容 hash 对应的版本（已有版本加路径，
    /// 否则新建版本）。保留原 location 的 inWorkspace/相对路径标志——不修正的话，旧记录仍指旧 hash，
    /// 每次打开都会重复触发「内容已变化」提示。
    ///
    /// 2026-11-02 起顺带收尾旧版本（用户报：服务器工作区里给 PDF 加了目录、关联为新版本后，别的设备与网页还是旧文件）：
    /// 页数没变 → OCR / 扫描页对齐 / 页高抄到新哈希下；旧版本本机再没有路径指向它 → 删掉那一行
    /// （`LibraryStore.deleteVariantIfUnused` 有为什么）。新版本照常随下一次推送把文件传上服务器。
    func rekeyLocation(documentId: String, absolutePath: String, newHash: String, pageCount: Int) {
        guard let store, !newHash.isEmpty else { return }
        let matches = ((try? store.locations(documentId: documentId)) ?? []).filter { resolvedPath($0) == absolutePath }
        guard let first = matches.first else { return }
        let oldVariants = Set(matches.map(\.variantId)).compactMap { try? store.variant(id: $0) }
        for l in matches { try? store.removeLocation(id: l.id) }
        let newVariant: LibVariant?
        if let v = try? store.variant(hash: newHash) {
            _ = try? store.addLocation(variantId: v.id, path: first.path,
                                       inWorkspace: first.inWorkspace, isRelative: first.isRelative)
            newVariant = v
        } else {
            newVariant = try? store.addVariant(documentId: documentId, hash: newHash, pageCount: pageCount,
                                               path: first.path, inWorkspace: first.inWorkspace, isRelative: first.isRelative)
        }
        // 新内容恰好是另一篇文档的某个版本：路径挂过去了，这篇的旧版本不动（别把这篇删成没有版本）
        if let nv = newVariant, nv.documentId == documentId {
            for old in oldVariants where old.id != nv.id {
                if pageCount > 0, old.pageCount == pageCount {
                    try? store.copyContentCaches(from: old.contentHash, to: newHash)
                }
                if (try? store.deleteVariantIfUnused(id: old.id)) == true {
                    DiagLog.ws("[VARIANT] 关联为新版本：删掉被取代的旧版本 \(old.contentHash.prefix(8)) → \(newHash.prefix(8))")
                }
            }
            if pageCount > 0 { try? store.setPageCount(documentId: documentId, pageCount: pageCount) }
        }
        reloadDocumentList()
    }

    // MARK: - 访达 / inspector 数据

    /// 当前可用文件的绝对路径（**只探测、不更新 lastOpened**，供 reveal / inspector 用）。
    func currentFilePath(documentId: String) -> String? {
        guard let store else { return nil }
        var locs = (try? store.locations(documentId: documentId)) ?? []
        locs.sort { $0.inWorkspace && !$1.inWorkspace }
        for l in locs {
            let abs = resolvedPath(l)
            if FileManager.default.fileExists(atPath: abs) { return abs }
        }
        return nil
    }

#if os(macOS)
    /// 在访达中打开该文档正在使用的文件所在文件夹并选中它。
    func revealInFinder(documentId: String) {
        guard let p = currentFilePath(documentId: documentId) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)])
    }

    /// 在访达中打开当前工作区所在目录（选中 .unrd 包本身）。
    func revealWorkspaceInFinder() {
        guard let folder else { return }
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }
#endif

    func variants(documentId: String) -> [LibVariant] { (try? store?.variants(documentId: documentId)) ?? [] }
    func locations(documentId: String) -> [LibLocation] { (try? store?.locations(documentId: documentId)) ?? [] }
    func notes(documentId: String) -> [LibNote] { (try? store?.notes(documentId: documentId)) ?? [] }
}
