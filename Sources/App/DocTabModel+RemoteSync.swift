import Combine
import Foundation
import PDFKit
import UniCore
import UniStore
import UniSync

// MARK: - 服务器同步：开着的文档接收别的设备的改动（`SERVER-MODE-PLAN.md §6`，S4）

extension DocTabModel {

    /// 同步已经把别的设备的改动写进库（`SyncClient.applyPulled`）之后调：这篇开着的文档里受影响的几类，重新从库装载。
    ///
    /// 各类标注走 `AnnotationTrack.reloadIfClean`：**对账集先于列表赋值**——快照先换成库里的新样子，再给列表赋值，
    /// 紧随其后的对账订阅比出来就没有差异，不会把刚拉下来的东西写回去或当成「被擦除」去删库。
    /// 只处理这一篇自己的行；没变的类不动（不白白触发界面重绘）；正在编辑、还没对账完的类（内存 ≠ 已落库快照）这一轮跳过，
    /// 本机正在改的优先，别的类不受影响。阅读进度、窗口位置一概不碰——**不把正在读的人拽走**。
    func applyRemote(_ rows: [SyncWire.PulledRow]) {
        guard let docId = session.documentId, noteRef == nil else { return }
        var known = RemoteNoteChanges.Known()
        known.text = Set(session.persistedTextNotes.saved.keys)
        known.highlight = Set(session.persistedHighlights.saved.keys)
        known.image = Set(session.persistedImageNotes.saved.keys)
        known.bookmark = Set(session.persistedBookmarks.saved.keys)
        known.strokes = Set(session.persistedStrokes.saved.keys)
        known.layers = Set(session.persistedInkLayers.saved.keys)
        known.customTOC = Set(session.customTOC.map(\.id))
        known.review = Set(session.reviewMarks.map(\.id))
        let changes = RemoteNoteChanges.classify(rows, documentId: docId, known: known)
        let kinds = changes.kinds

        if kinds.contains(.text) { AnnotationTracks.textNotes.reloadIfClean(session, from: workspace, documentId: docId) }
        if kinds.contains(.highlight) { AnnotationTracks.highlights.reloadIfClean(session, from: workspace, documentId: docId) }
        if kinds.contains(.image) { AnnotationTracks.imageNotes.reloadIfClean(session, from: workspace, documentId: docId) }
        if kinds.contains(.bookmark) { AnnotationTracks.bookmarks.reloadIfClean(session, from: workspace, documentId: docId) }
        if kinds.contains(.layers) {
            let active = session.activeLayerID
            if AnnotationTracks.inkLayers.reloadIfClean(session, from: workspace, documentId: docId) {
                session.activeLayerID = session.inkLayers.contains { $0.id == active } ? active : session.inkLayers.first?.id
            }
        }
        if kinds.contains(.noteTypes) {
            let types = workspace.noteTypes()
            if types != session.noteTypes { session.noteTypes = types }
        }
        if kinds.contains(.customTOC) { loadCustomTOC(documentId: docId) }
        if kinds.contains(.review) { loadReviewMarks(documentId: docId) }   // 整个工作区的回顾列表由 `applyRemoteRows` 发通知刷
        if !changes.inkPages.isEmpty || !changes.inkDeletes.isEmpty {
            applyRemoteInk(documentId: docId, pages: changes.inkPages, deletes: changes.inkDeletes)
        }
    }

    /// 笔迹是按页窗口装载的（`session.strokes` 只是已装载页）：只重读**已装载**的、被改到的页，
    /// 其余页留在库里（滚到时照常装）。内存里这些页上已经按值落库的笔画用库里的新值换掉，
    /// 还没落库的（刚画的）原样留在后面——后画的在上。
    private func applyRemoteInk(documentId id: String, pages: Set<Int>, deletes: Set<UUID>) {
        guard let store = workspace.store else { return }
        // 被删的笔画所在的页也要处理
        var touched = pages
        for s in session.strokes where deletes.contains(s.id) { touched.insert(s.page) }
        touched.formIntersection(session.inkLoadedPages)
        guard !touched.isEmpty || !deletes.isEmpty else { return }

        var fresh: [InkStroke] = []
        for p in touched {
            let rows = (try? store.inkRows(documentId: id, kind: InkStroke.noteKind, pages: p...p)) ?? []
            fresh += rows.compactMap(InkStroke.init(row:))
        }
        let clean = session.strokes.filter { touched.contains($0.page) && session.persistedStrokes[$0.id] == $0 }
        let cleanIDs = Set(clean.map(\.id))
        let rest = session.strokes.filter { !cleanIDs.contains($0.id) && !deletes.contains($0.id) }
        for sid in cleanIDs.union(deletes) { session.persistedStrokes[sid] = nil }
        let (merged, added) = InkWindow.merge(existing: rest, loaded: fresh, pages: touched)
        for s in added { session.persistedStrokes[s.id] = s }
        guard merged != session.strokes else { return }
        session.strokes = merged   // 平板那份是「Mac 当前窗口」（PROTOCOL.md §4.2）：订阅里整替一次
    }
}
