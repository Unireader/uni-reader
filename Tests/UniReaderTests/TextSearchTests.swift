import AppKit
import CoreText
import PDFKit
import XCTest
@testable import UniReader
import UniCore
import UniStore

/// ⌘F 全文搜索（`TextSearch`）：摘要拼接、OCR 全书缓存（跨行 / 一行多处 / 折大小写 / 只读一次库 / 刚识别的页）、
/// 水印过滤、PDF 自带文字层与 OCR 合并、作废。
/// （由 `spike/text-search-test.swift` 迁来，2026-12-06，清理方案第 49 项：原来用一整套替身——假 `LibraryStore` / `PageGeometry` /
/// `TextMatch` / `ScanAlignTable`，现在全用真的，OCR 缓存写进真的工作区库，「只读一次库」改由计数探针数。）
final class TextSearchTests: XCTestCase {
    private var temp: TestWorkspaces!
    override func setUp() {
        super.setUp()
        temp = MainActor.assumeIsolated { TestWorkspaces() }
        Probe.enabled = true
    }
    override func tearDown() {
        Probe.enabled = false
        _ = Probe.take()
        MainActor.assumeIsolated { temp.cleanUp() }
        super.tearDown()
    }

    @MainActor func testTextSearch() async throws {
        var pass = 0
        func check(_ c: Bool, _ m: @autoclosure () -> String, file: StaticString = #filePath, line: UInt = #line) {
            if c { pass += 1 }
            XCTAssertTrue(c, m(), file: file, line: line)
        }
        let store = try XCTUnwrap(try temp.make().store)
        func putOCR(_ pages: [Int: [TextRun]], hash: String) throws {
            for (page, runs) in pages {
                let data = try JSONEncoder().encode(OCRPagePayload(w: 1000, h: 1400, runs: runs))
                try store.upsertOCRPage(OCRPage(contentHash: hash, page: page, provider: "p", payload: data, createdAt: .now))
            }
        }
        func run(_ t: String, y: Double, x: Double = 0.1, w: Double = 0.7) -> TextRun { TextRun(text: t, x: x, y: y, w: w, h: 0.014) }
        func hitText(_ m: TextMatch) -> String { (m.snippet as NSString).substring(with: m.snippetHit) }

        /// 造一份有文字层的 PDF：每页若干行（CoreText 画，PDFKit 认得出字）。
        func makePDF(_ pages: [[String]]) -> URL {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("text-search-test-\(UUID().uuidString).pdf")
            var box = CGRect(x: 0, y: 0, width: 400, height: 560)
            let ctx = CGContext(url as CFURL, mediaBox: &box, nil)!
            let font = CTFontCreateWithName("PingFang SC" as CFString, 14, nil)
            for lines in pages {
                ctx.beginPDFPage(nil)
                for (i, l) in lines.enumerated() {
                    let line = CTLineCreateWithAttributedString(NSAttributedString(string: l, attributes: [.font: font]))
                    ctx.textPosition = CGPoint(x: 30, y: 520 - CGFloat(i) * 24)
                    CTLineDraw(line, ctx)
                }
                ctx.endPDFPage()
            }
            ctx.closePDF()
            return url
        }

        func search(_ corpus: TextSearch.Corpus, _ q: String, store: LibraryStore?, loaded: [Int: [TextRun]] = [:],
                    ignoreWM: Bool = true) async -> [TextMatch] {
            let ocr = TextSearch.OCRInput(store: store, provider: "p", loaded: loaded, profile: OCRWatermark.Profile(),
                                          ignoreWatermark: ignoreWM)
            return await corpus.search(TextSearch.Request(query: q, align: nil, ocr: ocr), token: TextSearch.Token()) ?? []
        }

        // ---- 摘要拼接 ----
        // ── 摘要拼接（collapse / assemble）
        check(TextSearch.collapse("操作系\n统") == "操作系统", "汉字之间的换行直接接上")
        check(TextSearch.collapse("the\n  quick") == "the quick", "西文换行压成一个空格")
        check(TextSearch.collapse("  前后空白  ") == "前后空白", "没有邻居的两头空白剪掉")
        let (s1, r1) = TextSearch.assemble([("我们说 ", 0), ("操作\n系统", 0), (" 是", 0)], leadingCut: true, trailingCut: false)
        check(s1 == "…我们说操作系统是", "原生三段：前后接缝按汉字规则，前面截断补省略号（实际 \(s1)）")
        check((s1 as NSString).substring(with: r1) == "操作系统", "命中位置对得上（含省略号偏移）")
        let (s2, r2) = TextSearch.assemble([("see the ", 0), ("Kernel", 0), (" docs", 0)], leadingCut: false, trailingCut: true)
        check(s2 == "see the Kernel docs…" && (s2 as NSString).substring(with: r2) == "Kernel", "西文空格保留（实际 \(s2)）")

        // ---- OCR：全书缓存 + 跨行 + 一行多处 ----
        // ── OCR 层
        var bookPages: [Int: [TextRun]] = [:]
        bookPages[0] = [run("操作系", y: 0.10), run("统是计算机系统中最基本的系统软件", y: 0.12)]
        bookPages[1] = [run("The CPU executes instructions; cpu time", y: 0.20)]
        bookPages[2] = [run("操 作 系统 概论", y: 0.30)]
        for p in 3..<40 { bookPages[p] = [run("无关正文第\(p)页", y: 0.5)] }
        bookPages[300] = [run("第 300 页也有操作系统", y: 0.40)]   // 远处的页（阅读区从没加载过）
        try putOCR(bookPages, hash: "h")
        _ = Probe.take()
        let emptyPDF = makePDF([["blank"]])
        let corpus = TextSearch.Corpus(pdf: PDFDocument(url: emptyPDF)!, contentHash: "h")
        var m = await search(corpus, "操作系统", store: store, loaded: [0: bookPages[0]!])
        check(m.map(\.page) == [0, 2, 300], "库里全书都搜到（含内存里没有的第 2、300 页），实际 \(m.map(\.page))")
        if let a = m.first {
            check(a.rects.count == 2, "跨行断开的「操作系|统」命中，框分两行")
            check(hitText(a) == "操作系统", "摘要里命中段 = 操作系统（实际 \(hitText(a))）")
            check(a.snippet.hasPrefix("操作系统是计算机"), "摘要从页首开始、带后文（实际 \(a.snippet)）")
        }
        if let p2 = m.first(where: { $0.page == 2 }) {
            check(hitText(p2) == "操作系统", "OCR 在汉字间插的空格不影响命中，摘要里也去掉（实际 \(hitText(p2))）")
        }
        m = await search(corpus, "系统", store: store)
        check(m.filter { $0.page == 0 }.count == 3, "一行里多处都算（第 0 页 3 处，实际 \(m.filter { $0.page == 0 }.count)）")
        m = await search(corpus, "cpu", store: store)
        check(m.filter { $0.page == 1 }.count == 2, "折大小写：CPU / cpu 都命中")
        let reads = Probe.take()["textSearch.ocrLoad"] ?? 0
        check(reads == 1, "全书 OCR 只读一次库（实际 \(reads) 次）")

        // 内存里有、库里没有的页（刚识别完）也要搜
        m = await search(corpus, "新识别", store: store, loaded: [500: [run("刚刚新识别的一页", y: 0.1)]])
        check(m.map(\.page) == [500], "内存里新识别、库里还没有的页也搜到")

        // ---- 水印 ----
        // ── 水印过滤
        let wmCorpus = TextSearch.Corpus(pdf: PDFDocument(url: emptyPDF)!, contentHash: "w")
        // 正文行要占多数（水印判定相对页内行高中位数）
        try putOCR([0: (0..<8).map { run($0 == 0 ? "正文王道一行" : "正文第\($0)行", y: 0.1 + Double($0) * 0.03) } + [
                            TextRun(text: "王道计算机", x: 0.1, y: 0.4, w: 0.11, h: 0.10),
                            TextRun(text: "王道计算", x: 0.5, y: 0.4, w: 0.11, h: 0.10),
                            TextRun(text: "道计算机", x: 0.3, y: 0.7, w: 0.11, h: 0.10)]], hash: "w")
        m = await search(wmCorpus, "王道", store: store)
        check(m.count == 1, "滤掉水印块后只剩正文那处（实际 \(m.count)）")
        m = await search(wmCorpus, "王道", store: store, ignoreWM: false)
        check(m.count == 3, "关掉水印过滤 → 水印块也命中（实际 \(m.count)）")

        // ---- 原生文字层 + 合并 ----
        // ── PDF 自带文字层 + 与 OCR 合并
        let pdfURL = makePDF([["Kernel mode and user mode", "the kernel schedules"],
                              ["nothing here"],
                              ["A KERNEL panic"]])
        let nCorpus = TextSearch.Corpus(pdf: PDFDocument(url: pdfURL)!, contentHash: "n")
        m = await search(nCorpus, "kernel", store: nil)
        check(m.map(\.page) == [0, 0, 2], "没开 OCR 只搜原生：第 0 页两处 + 第 2 页一处（实际 \(m.map(\.page))）")
        check(m.allSatisfy { hitText($0).lowercased() == "kernel" }, "原生摘要里命中段 = 命中词（实际 \(m.map(hitText))）")
        check(m.first?.snippet.contains("mode") == true, "原生摘要带后文（实际 \(m.first?.snippet ?? "")）")
        try putOCR([0: [run("Kernel mode and user mode", y: 0.05)]], hash: "n")
        m = await search(nCorpus, "kernel", store: store)
        check(m.map(\.page) == [0, 2], "第 0 页有 OCR 命中就不再报原生的；第 2 页没 OCR 照报原生（实际 \(m.map(\.page))）")

        // ---- 作废 ----
        // ── 作废
        let t = TextSearch.Token()
        t.cancel()
        let r = await nCorpus.search(TextSearch.Request(query: "kernel", align: nil, ocr: nil), token: t)
        check(r == nil, "作废的搜索不出结果")

        try? FileManager.default.removeItem(at: emptyPDF)
        try? FileManager.default.removeItem(at: pdfURL)
        XCTAssertEqual(pass, 22, "跑到的断言条数与原 spike 一致")
    }
}
