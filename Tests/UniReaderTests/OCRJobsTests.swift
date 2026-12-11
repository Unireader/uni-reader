import AppKit
import PDFKit
import XCTest
@testable import UniCore
@testable import UniReader
import UniStore

/// 后台 OCR（`OCRJobs`，2026-12-11 用户要：「支持在后台 OCR，PDF 标签关闭任务还可以继续执行；右键加上 OCR 全部」）。
/// 识别引擎换成假的（`OCRJobs.recognizer`，不连真服务）；引擎设成「本机服务」只为 `OCRBackend.current.isReady`，测完还原。
/// - 书没开着也能整本识别，结果落库；
/// - 标签要的页在识别时把标签关了（`DocSession.teardown`），照样跑完、落库；
/// - 开着同一本书的标签：别处（右键 / Agent）识别完的页当场显示，OCR 自动打开；
/// - 库里已有的页跳过（不出图、不调接口）；
/// - 停止：排队的不跑、在跑的结果不要；工作区关库时全部停掉；
/// - 阅读区看到的页插到队首先跑；
/// - 右键菜单：没在跑 →「OCR 全部页」（没配引擎灰着），在跑 →「停止 OCR（已识别 n / 共 m 页）」。
@MainActor
final class OCRJobsTests: XCTestCase {
    private var spaces: TestWorkspaces!
    private var savedEngine: Any?
    private var savedRecognizer: ((CGImage, PaddleOCR.Config) async throws -> [TextRun])!
    private let gate = Gate()

    /// 假引擎的闸门：关着时识别卡在那里（模拟慢的网络请求），打开才返回。
    final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var isOpen = true
        private var count = 0
        var open: Bool {
            get { lock.lock(); defer { lock.unlock() }; return isOpen }
            set { lock.lock(); isOpen = newValue; lock.unlock() }
        }
        var calls: Int { lock.lock(); defer { lock.unlock() }; return count }
        func called() { lock.lock(); count += 1; lock.unlock() }
    }

    override func setUp() {
        super.setUp()
        savedEngine = UserDefaults.standard.object(forKey: PaddleOCR.engineKey)
        UserDefaults.standard.set(OCRBackend.local.rawValue, forKey: PaddleOCR.engineKey)
        savedRecognizer = OCRJobs.recognizer
        let gate = self.gate
        OCRJobs.recognizer = { img, _ in
            gate.called()
            while !gate.open { try await Task.sleep(nanoseconds: 10_000_000) }
            try Task.checkCancellation()
            return [TextRun(text: "识别出的字 \(img.width)", x: 0.1, y: 0.1, w: 0.5, h: 0.03)]
        }
    }

    override func tearDown() {
        gate.open = true
        OCRJobs.recognizer = savedRecognizer
        if let savedEngine { UserDefaults.standard.set(savedEngine, forKey: PaddleOCR.engineKey) }
        else { UserDefaults.standard.removeObject(forKey: PaddleOCR.engineKey) }
        MainActor.assumeIsolated { spaces?.cleanUp() }
        super.tearDown()
    }

    // MARK: - 工具

    /// 建一个工作区、导入一本 `pages` 页的 PDF（每页一行字）。
    private func makeBook(pages: Int) async throws -> (WorkspaceManager, LibDocument, String) {
        spaces = TestWorkspaces()
        let ws = try spaces.make()
        let url = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("ocr-\(UUID().uuidString).pdf")
        var box = CGRect(x: 0, y: 0, width: 300, height: 400)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        for i in 0..<pages {
            ctx.beginPDFPage(nil)
            let line = NSAttributedString(string: "第 \(i + 1) 页", attributes: [.font: NSFont.systemFont(ofSize: 24)])
            let tl = CTLineCreateWithAttributedString(line)
            ctx.textPosition = CGPoint(x: 40, y: 300)
            CTLineDraw(tl, ctx)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        let doc = try await ws.importPDF(at: url).document
        let hash = try XCTUnwrap(ws.openTarget(documentId: doc.id)?.hash)
        return (ws, doc, hash)
    }

    private func stored(_ ws: WorkspaceManager, _ hash: String) -> Int {
        (try? ws.store?.ocrPageCount(contentHash: hash, provider: OCRBackend.current.providerID)) ?? -1
    }

    private func spin(_ timeout: TimeInterval = 10, until cond: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while !cond(), Date() < end { try? await Task.sleep(nanoseconds: 20_000_000) }
        return cond()
    }

    /// 模拟一个开着这本书的标签（`DocTabModel.load` 里那几样）。
    private func openTab(_ ws: WorkspaceManager, _ doc: LibDocument, _ hash: String) throws -> DocSession {
        let s = DocSession()
        let target = try XCTUnwrap(ws.openTarget(documentId: doc.id))
        s.pdf = PDFDocument(url: URL(fileURLWithPath: target.path))
        s.documentId = doc.id
        s.contentHash = hash
        s.store = ws.store
        s.attachOCRJobs(ws.ocrJobs)
        s.reloadOCRState()
        return s
    }

    // MARK: - 用例

    func testRecognizesAWholeBookThatIsNotOpen() async throws {
        let (ws, doc, hash) = try await makeBook(pages: 4)
        var done: [Int] = []
        let sub = ws.ocrJobs.pageDone.sink { if $0.contentHash == hash { done.append($0.page) } }
        defer { sub.cancel() }
        XCTAssertTrue(ws.ocrJobs.enqueue(documentId: doc.id, pages: nil, front: false), "书没开着也能开始")
        XCTAssertEqual(ws.ocrJobs.progress(documentId: doc.id)?.total, 4)
        let ok1 = await spin { ws.ocrJobs.progress(documentId: doc.id) == nil }
        XCTAssertTrue(ok1, "跑完了")
        XCTAssertEqual(stored(ws, hash), 4, "四页都落库了")
        XCTAssertEqual(done.sorted(), [0, 1, 2, 3], "每页发一次结果")
    }

    func testKeepsRunningAfterTheTabCloses() async throws {
        let (ws, doc, hash) = try await makeBook(pages: 5)
        let tab = try openTab(ws, doc, hash)
        gate.open = false
        tab.ocrAllPages()
        let ok2 = await spin { self.gate.calls >= 1 }
        XCTAssertTrue(ok2, "开跑了")
        XCTAssertTrue(tab.ocrRunning, "标签上看得到在跑（\(tab.ocrPendingCount) 页没完）")
        tab.teardown()   // 关标签
        gate.open = true
        let ok3 = await spin { ws.ocrJobs.progress(documentId: doc.id) == nil }
        XCTAssertTrue(ok3, "标签关了照样跑完")
        XCTAssertEqual(stored(ws, hash), 5, "五页都落库了")
    }

    func testVisiblePagesOfATabAlsoKeepRunningAfterItCloses() async throws {
        let (ws, doc, hash) = try await makeBook(pages: 3)
        let tab = try openTab(ws, doc, hash)
        gate.open = false
        tab.setOCREnabled(true)
        tab.enqueueOCR([0, 1, 2])   // 阅读区看到的页
        let ok4 = await spin { ws.ocrJobs.progress(documentId: doc.id)?.pending == 3 }
        XCTAssertTrue(ok4, "交给后台了")
        tab.teardown()
        gate.open = true
        let ok5 = await spin { ws.ocrJobs.progress(documentId: doc.id) == nil }
        XCTAssertTrue(ok5)
        XCTAssertEqual(stored(ws, hash), 3, "看到的那几页关了标签也识别完、落库")
    }

    func testOpenTabShowsPagesRecognizedInTheBackground() async throws {
        let (ws, doc, hash) = try await makeBook(pages: 3)
        let tab = try openTab(ws, doc, hash)
        XCTAssertFalse(tab.ocrEnabled, "还没识别过：OCR 关着")
        ws.ocrJobs.enqueue(documentId: doc.id, pages: nil, front: false)   // 右键「OCR 全部页」/ Agent
        let ok6 = await spin { tab.ocrRuns.count == 3 }
        XCTAssertTrue(ok6, "开着的标签当场拿到文字层（\(tab.ocrRuns.count) 页）")
        XCTAssertTrue(tab.ocrEnabled, "OCR 自动打开")
        XCTAssertEqual(tab.ocrDoneCount, 3)
        XCTAssertFalse(tab.ocrRunning)
    }

    func testSkipsPagesAlreadyInTheLibrary() async throws {
        let (ws, doc, hash) = try await makeBook(pages: 4)
        let store = try XCTUnwrap(ws.store)
        let payload = try JSONEncoder().encode(OCRPagePayload(w: 100, h: 100, runs: [TextRun(text: "早先识别的", x: 0, y: 0, w: 1, h: 0.1)]))
        for p in [0, 1] {
            try store.upsertOCRPage(OCRPage(contentHash: hash, page: p, provider: OCRBackend.current.providerID, payload: payload, createdAt: Date()))
        }
        ws.ocrJobs.enqueue(documentId: doc.id, pages: nil, front: false)
        let ok7 = await spin { ws.ocrJobs.progress(documentId: doc.id) == nil }
        XCTAssertTrue(ok7)
        XCTAssertEqual(gate.calls, 2, "只识别库里没有的两页")
        XCTAssertEqual(stored(ws, hash), 4)
        let kept = try XCTUnwrap(try store.ocrPage(contentHash: hash, page: 0, provider: OCRBackend.current.providerID))
        XCTAssertEqual(try JSONDecoder().decode(OCRPagePayload.self, from: kept.payload).runs.first?.text, "早先识别的", "已有的不覆盖")
    }

    func testStopAndWorkspaceCloseStopEverything() async throws {
        let (ws, doc, hash) = try await makeBook(pages: 8)
        gate.open = false
        ws.ocrJobs.enqueue(documentId: doc.id, pages: nil, front: false)
        let ok8 = await spin { self.gate.calls >= 3 }
        XCTAssertTrue(ok8, "同时最多 3 页在跑")
        XCTAssertEqual(gate.calls, 3)
        ws.ocrJobs.cancel(documentId: doc.id)
        XCTAssertNil(ws.ocrJobs.progress(documentId: doc.id), "停了：没有在跑的")
        gate.open = true
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(stored(ws, hash), 0, "在跑的那几页结果不要")
        XCTAssertEqual(gate.calls, 3, "排队的不再跑")

        gate.open = false
        ws.ocrJobs.enqueue(documentId: doc.id, pages: nil, front: false)
        let ok9 = await spin { ws.ocrJobs.progress(documentId: doc.id)?.pending == 8 }
        XCTAssertTrue(ok9)
        ws.teardown()   // 工作区最后一扇窗关了：关库
        XCTAssertNil(ws.ocrJobs.progress(documentId: doc.id), "关库前全部停掉")
        gate.open = true
    }

    func testVisiblePagesJumpTheQueue() async throws {
        let (ws, doc, hash) = try await makeBook(pages: 8)
        gate.open = false
        ws.ocrJobs.enqueue(documentId: doc.id, pages: nil, front: false)
        let ok10 = await spin { self.gate.calls >= 3 }
        XCTAssertTrue(ok10)
        ws.ocrJobs.enqueue(documentId: doc.id, pages: [6], front: true)   // 阅读区翻到了第 7 页
        gate.open = true
        let ok11 = await spin { ws.ocrJobs.progress(documentId: doc.id) == nil }
        XCTAssertTrue(ok11)
        let order = ws.ocrJobs.selfTestStarted.filter { $0.0 == hash }.map(\.1)
        XCTAssertEqual(Array(order.prefix(4)), [0, 1, 2, 6], "腾出位置先跑插队的那页（开跑顺序 \(order)）")
        XCTAssertEqual(stored(ws, hash), 8)
    }

    func testMenuItems() async throws {
        let (ws, doc, _) = try await makeBook(pages: 4)
        func titles() -> [String] { OCRMenuItems.make(documentIds: [doc.id], in: ws) { nil }.map(\.title) }
        XCTAssertEqual(titles(), [L("OCR All Pages")], "没在跑：OCR 全部页")
        XCTAssertTrue(OCRMenuItems.make(documentIds: [doc.id], in: ws) { nil }.first?.isEnabled == true)

        gate.open = false
        OCRMenuItems.make(documentIds: [doc.id], in: ws) { nil }.first.map { NSApp.sendAction($0.action!, to: $0.target, from: $0) }
        let ok12 = await spin { self.gate.calls >= 1 }
        XCTAssertTrue(ok12, "点「OCR 全部页」开跑")
        XCTAssertEqual(titles(), [String(format: L("Stop OCR (%d of %d pages recognized)"), 0, 4)], "在跑：停止 OCR，带进度")
        OCRMenuItems.make(documentIds: [doc.id], in: ws) { nil }.first.map { NSApp.sendAction($0.action!, to: $0.target, from: $0) }
        XCTAssertNil(ws.ocrJobs.progress(documentId: doc.id), "点「停止 OCR」停了")
        gate.open = true

        UserDefaults.standard.set(OCRBackend.off.rawValue, forKey: PaddleOCR.engineKey)
        let off = OCRMenuItems.make(documentIds: [doc.id], in: ws) { nil }
        XCTAssertEqual(off.map(\.title), [L("OCR All Pages")])
        XCTAssertFalse(off[0].isEnabled, "没配引擎：灰着")
    }
}
