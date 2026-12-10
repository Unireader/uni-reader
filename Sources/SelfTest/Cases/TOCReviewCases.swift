#if DEBUG
import AppKit
import UniCore

/// 自建目录（`TOC-REVIEW-PLAN.md §5.1` 第 1、2 条，原写「待用户实测」；分拣见 `records/MANUAL-CHECKS-TRIAGE.md`）：
/// 加目录项、改名、升降级、删除后在「最近删除」放回，开着的那篇目录跟着变；「显示 PDF 自带目录」来回切。
/// 升降级 / 删除走 Inspector 与右键共用的 `TOCReviewActions`，加项 / 改名走问话框确认后存库那一步。
@MainActor
enum TOCReviewCases {
    static func customTOC(_ x: SelfTestContext) async throws {
        let ws = x.ws, s = x.s, docId = x.docId
        let had = ws.customTOC(documentId: docId)
        defer { try? ws.replaceCustomTOC(documentId: docId, items: had); s.tocShowsPDF = false }
        func flat(_ es: [TOCEntry], _ depth: Int = 0) -> [(String, Int)] { es.flatMap { [($0.label, depth)] + flat($0.children, depth + 1) } }
        func shown() -> [(String, Int)] { flat(s.toc) }
        func shape() -> String { shown().map { "\($0.0)@\($0.1)" }.joined(separator: " ") }

        // 加三项（问话框确认后的那一步）：第一章、1.1、第二章
        try ws.replaceCustomTOC(documentId: docId, items: [])
        let a = CustomTOCItem(page: 1, frac: 0, level: 0, title: "第一章", seq: 0)
        let b = CustomTOCItem(page: 2, frac: 0.3, level: 1, title: "1.1 节", seq: 1)
        let c = CustomTOCItem(page: 5, frac: 0, level: 0, title: "第二章", seq: 2)
        for it in [a, b, c] { try ws.saveCustomTOCItem(documentId: docId, it) }
        _ = await x.wait(2) { s.customTOC.count == 3 }
        x.check(shape() == "第一章@0 1.1 节@1 第二章@0" && s.tocIsCustom, "加了三项：开着的那篇目录显示自建的、层级对（\(shape())）")

        // 改名（问话框确认后的那一步）、降级 / 升级（Inspector 与右键共用的动作）
        var renamed = b; renamed.title = "1.1 极限"; renamed.updatedAt = .now
        try ws.saveCustomTOCItem(documentId: docId, renamed)
        _ = await x.wait(2) { s.customTOC.contains { $0.title == "1.1 极限" } }
        TOCReviewActions.shiftTOCEntry(s, ws, id: c.id, delta: 1, window: nil)
        _ = await x.wait(2) { shape() == "第一章@0 1.1 极限@1 第二章@1" }
        x.check(shape() == "第一章@0 1.1 极限@1 第二章@1", "改名、第二章降一级：成了第一章底下（\(shape())）")
        TOCReviewActions.shiftTOCEntry(s, ws, id: c.id, delta: -1, window: nil)
        TOCReviewActions.shiftTOCEntry(s, ws, id: a.id, delta: -1, window: nil)
        _ = await x.wait(2) { shape() == "第一章@0 1.1 极限@1 第二章@0" }
        x.check(shape() == "第一章@0 1.1 极限@1 第二章@0", "升回一级；第一级再升不动（\(shape())）")

        // 删除 → 最近删除放回
        let trash0 = Set(ws.trashEntries.map(\.id))
        TOCReviewActions.deleteTOCEntry(s, ws, id: b.id, window: nil)
        _ = await x.wait(2) { s.customTOC.count == 2 }
        x.check(shape() == "第一章@0 第二章@0", "删掉 1.1：目录里没了（\(shape())）")
        guard let entry = ws.trashEntries.first(where: { !trash0.contains($0.id) }) else { throw SelfTestFailure("最近删除里没有这一项") }
        try ws.restoreFromTrash(entry)
        _ = await x.wait(2) { s.customTOC.count == 3 }
        x.check(shape() == "第一章@0 1.1 极限@1 第二章@0", "从最近删除放回：回到原处（\(shape())）")

        // 第 2 条：切「显示 PDF 自带目录」再切回
        s.tocShowsPDF = true
        s.applyTOC()
        x.check(!s.tocIsCustom && s.toc.count == s.pdfTOC.count, "切到 PDF 自带目录：显示的是自带的（\(s.toc.count) 项）")
        s.tocShowsPDF = false
        s.applyTOC()
        x.check(shape() == "第一章@0 1.1 极限@1 第二章@0", "切回：自建的原样还在")
    }
}
#endif

#if DEBUG
/// 回顾点（`TOC-REVIEW-PLAN.md §5.1` 第 4 条，原写「待用户实测」）：同一标签加几个 → 开着的那篇页边有它们；「看完」后期号后推；
/// Inspector 回顾分区按标签 / 期号 / 全工作区筛出的条目对；点别的书的条目 → 那本书开出来、停在那一页。
@MainActor
enum ReviewCases {
    static func reviews(_ x: SelfTestContext) async throws {
        let ws = x.ws, s = x.s, ins = x.c.selfTestInspector, tag = "自测回顾" + String(UUID().uuidString.prefix(4))
        let dir = x.out.appendingPathComponent("data/reviews", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let other = dir.appendingPathComponent("回顾另一本-\(UUID().uuidString.prefix(4)).pdf")
        try Fixtures.makeTextPDF(at: other, pages: 20)
        let otherDoc = try await ws.importPDF(at: other).document
        let marks = [3, 7, 11].map { ReviewMark(documentId: x.docId, page: $0, frac: 0.2, tag: tag) }
        let far = ReviewMark(documentId: otherDoc.id, page: 12, frac: 0.5, tag: tag, period: 2)
        try ws.saveReviewMarks(marks + [far])
        let filter0 = InspectorViewController.reviewFilter, step0 = ReviewMark.advanceStep
        let initial = Set((AppDelegate.shared?.readerWindowControllers ?? []).map(ObjectIdentifier.init))
        defer {
            InspectorViewController.reviewFilter = filter0
            ReviewMark.advanceStep = step0
            _ = try? ws.deleteReviewMarks(marks + [far])
            for c in AppDelegate.shared?.readerWindowControllers ?? [] where !initial.contains(ObjectIdentifier(c)) { x.dismiss(c) }
            x.c.tabs.focusWindow()
        }
        _ = await x.wait(2) { s.reviewMarks.filter { $0.tag == tag }.count == 3 }
        x.check(s.reviewMarks.filter { $0.tag == tag }.map(\.page).sorted() == [3, 7, 11], "同一标签加三个：开着的那篇页边有它们")

        ReviewMark.advanceStep = 3
        TOCReviewActions.advanceReview(marks[0], ws, window: nil)
        _ = await x.wait(2) { s.reviewMarks.first { $0.id == marks[0].id }?.period == 4 }
        x.check(s.reviewMarks.first { $0.id == marks[0].id }?.period == 4, "「看完」：期号 1 → 4（后推 3 期）")

        func shown(_ f: ReviewFilter) -> [ReviewMark] {
            InspectorViewController.reviewFilter = f
            ins.allReviewsCache = nil
            return ins.reviewSource().filter(f.matches)
        }
        x.check(shown(ReviewFilter(tag: tag)).count == 3, "筛选：当前文档 + 这个标签 → 3 条")
        x.check(shown(ReviewFilter(wholeWorkspace: true, tag: tag)).count == 4, "筛选：全工作区 + 这个标签 → 4 条（含另一本）")
        x.check(Set(shown(ReviewFilter(wholeWorkspace: true, tag: tag, period: 2)).map(\.id)) == [far.id], "筛选：第 2 期 → 只有另一本那条")

        ins.selfTestOpenReview(far)
        _ = await x.wait(4) { ws.readers.all.contains { $0.tabs.tab.docID == otherDoc.id && $0.tabs.tab.session.currentPageIndex == 12 } }
        x.check(ws.readers.all.contains { $0.tabs.tab.docID == otherDoc.id && $0.tabs.tab.session.currentPageIndex == 12 },
                "点另一本的条目：那本书开出来、停在第 13 页")
    }
}
#endif
