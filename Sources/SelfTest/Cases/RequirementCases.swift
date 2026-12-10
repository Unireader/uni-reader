#if DEBUG
import AppKit
import CryptoKit
import UniCore
import UniStore

/// `REQUIREMENTS.md §9` 里原先没有任何验证、成本低的几条（清理方案第 82 项）。
@MainActor
enum RequirementCases {

    /// R-NOTE-01：不改 PDF 原文——写文字注解、高亮、书签、笔迹之后，PDF 文件的字节与修改时间一点不变。
    static func pdfUntouched(_ x: SelfTestContext) async throws {
        guard let path = x.ws.openTarget(documentId: x.docId)?.path else { throw SelfTestFailure("自测那本书没有文件路径") }
        func fingerprint() throws -> (String, Date?) {
            let data = try Data(contentsOf: URL(fileURLWithPath: path))
            let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            let mtime = try FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date
            return (sha, mtime)
        }
        let (sha0, mtime0) = try fingerprint()
        let s = x.s
        let ink0 = x.inkSnapshot()
        let note = TextNote(page: 0, anchor: CGRect(x: 0.3, y: 0.3, width: 0.1, height: 0.02), quote: "", text: "自测-不改原文", rects: [])
        let hl = Highlight(page: 0, anchor: CGRect(x: 0.1, y: 0.6, width: 0.3, height: 0.02), quote: "自测",
                           rects: [CGRect(x: 0.1, y: 0.6, width: 0.3, height: 0.02)], color: Highlight.palette[0].color)
        s.textNotes.append(note)
        s.addHighlights([hl])
        let bm = s.addBookmark(page: 0, frac: 0.4, title: "自测-不改原文")
        defer {
            s.textNotes.removeAll { $0.id == note.id }
            s.highlights.removeAll { $0.id == hl.id }
            if let bm { s.deleteBookmark(id: bm.id) }
            x.pdfTab.flushPersist()
        }
        await x.drawStrokes(count: 1)
        x.pdfTab.flushPersist()
        await x.waitInkPersisted()
        x.ws.flushBookkeeping()
        await x.removeInk(addedSince: ink0)
        let (sha1, mtime1) = try fingerprint()
        x.check(sha1 == sha0, "写了注解 / 高亮 / 书签 / 笔迹，PDF 内容一字节没变（\(sha0.prefix(8)) → \(sha1.prefix(8))）")
        x.check(mtime1 == mtime0, "PDF 的修改时间没变")
    }

    /// R-READ-01：阅读进度——停在某页某处，换走再换回来，回到同一页（库里记的页与页内比例也对）。
    static func readingProgress(_ x: SelfTestContext) async throws {
        let tab = x.pdfTab, s = x.s
        guard let store = x.ws.store else { throw SelfTestFailure("库没开") }
        if tab.docID != x.docId { tab.select(x.docId) }
        let pages = s.pdf?.pageCount ?? 0
        guard pages >= 3 else { throw SelfTestFailure("自测那本书不到 3 页") }
        let target = 2
        guard await x.goto(page: target) else { throw SelfTestFailure("跳不到第 \(target + 1) 页") }
        tab.saveProgress(why: "自测")
        x.ws.flushBookkeeping()
        let saved = x.ws.progress(documentId: x.docId)
        x.check(saved.page == target, "库里记的进度页 = 第 \(target + 1) 页（记的是 \(saved.page + 1)）")

        let other = try store.findOrCreate(hash: "selftest-progress-\(UUID().uuidString)", title: "自测-进度-别的书", pageCount: 3,
                                           path: "/nonexistent/selftest-progress.pdf").document
        x.ws.reloadDocumentList()
        tab.select(other.id)
        await x.sleep(0.3)
        tab.select(x.docId)
        let back = await x.wait(5) { s.pdf != nil && s.currentPageIndex == target }
        x.check(back, "换走再换回来：回到第 \(target + 1) 页（眼下第 \(s.currentPageIndex + 1) 页）")
        _ = await x.goto(page: 0)
        tab.saveProgress(why: "自测收尾")
    }
}
#endif
