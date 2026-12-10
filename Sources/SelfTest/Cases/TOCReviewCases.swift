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
