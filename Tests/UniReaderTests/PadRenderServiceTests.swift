import AppKit
import PDFKit
import XCTest
@testable import UniReader

/// 平板 / 参考窗取图的那一半（`PadRenderService`，清理方案 P0-9 从 `AppModel` 拆出来，好让 `AppModel` 整体标 `@MainActor`）：
/// 拆之后行为不变——跟随的那篇出页图且有缓存、没人看了就放掉、参考文档按库 id 出元信息与页图、图只认登记过的。
final class PadRenderServiceTests: XCTestCase {
    private var files: [URL] = []

    override func tearDown() {
        for f in files { try? FileManager.default.removeItem(at: f) }
        super.tearDown()
    }

    /// 一份 3 页的临时 PDF。
    private func makePDF() throws -> URL {
        let url = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("pad-render-\(UInt64.random(in: 0..<1_000_000_000)).pdf")
        try Fixtures.makeTextPDF(at: url, pages: 3)
        files.append(url)
        return url
    }

    private func key() -> String { "test-\(UInt64.random(in: 0..<1_000_000_000))" }   // 每次一个新身份：磁盘页图缓存不会串
    private func request(_ index: Int, doc: String = "") -> LANServer.PageImageRequest {
        .init(docId: doc, index: index, width: 480, format: .png)
    }
    private func isPNG(_ d: Data?) -> Bool { d.map { $0.starts(with: [0x89, 0x50, 0x4E, 0x47]) } ?? false }

    func testRendersTheFollowedDocumentAndCachesIt() throws {
        let svc = PadRenderService()
        let pdf = try XCTUnwrap(PDFDocument(url: try makePDF()))
        svc.setPad(pdf: pdf, key: key(), align: nil)
        let first = svc.renderPage(request(1))
        XCTAssertTrue(isPNG(first), "出了第 2 页的 PNG")
        XCTAssertEqual(svc.renderPage(request(1)), first, "再取一次：同一份（缓存）")
        XCTAssertNil(svc.renderPage(request(3)), "页码越界：没有图")
    }

    func testReleaseDropsTheCopyOnlyWhenNoSessionUsesIt() throws {
        let svc = PadRenderService()
        let k = key()
        svc.setPad(pdf: try XCTUnwrap(PDFDocument(url: try makePDF())), key: k, align: nil)
        svc.releaseIfUnused(inUse: [k])
        XCTAssertTrue(isPNG(svc.renderPage(request(0))), "还有会话在看这篇：副本留着")
        svc.releaseIfUnused(inUse: ["别的书"])
        XCTAssertNil(svc.renderPage(request(2)), "没人看了：副本放掉，没渲过的页取不到")
    }

    func testReferenceDocumentByLibraryID() throws {
        let svc = PadRenderService()
        let url = try makePDF()
        svc.setRefIndex(["d1": RefDocInfo(path: url.path, hash: key(), title: "参考书", pageCount: 3, readPage: 1, readFrac: 0.5)])
        let meta = try XCTUnwrap(svc.refDocMeta("d1"), "库里有这本：给元信息")
        let obj = try XCTUnwrap(try JSONSerialization.jsonObject(with: meta) as? [String: Any])
        XCTAssertEqual(obj["title"] as? String, "参考书")
        XCTAssertEqual(obj["pageCount"] as? Int, 3)
        XCTAssertEqual((obj["pages"] as? [[Double]])?.count, 3, "每页一个尺寸")
        XCTAssertEqual(obj["readPage"] as? Int, 1)
        XCTAssertTrue(isPNG(svc.renderPage(request(0, doc: "d1"))), "参考窗取别的书的页图")
        XCTAssertNil(svc.refDocMeta("没有这本"))
        XCTAssertNil(svc.renderPage(request(0, doc: "没有这本")))
    }

    func testImagesOnlyForRegisteredEntries() {
        let svc = PadRenderService()
        let a = URL(fileURLWithPath: "/tmp/a.png"), b = URL(fileURLWithPath: "/tmp/b.png")
        svc.setBoardImageFiles(["sha-a": a])
        svc.setNoteImageFiles(["sha-b": b])
        XCTAssertEqual(svc.imageFile(sha: "sha-a"), a, "画板上的图")
        XCTAssertEqual(svc.imageFile(sha: "sha-b"), b, "平板在看的笔记里的图")
        XCTAssertNil(svc.imageFile(sha: "../../etc/passwd"), "没登记的不给")
        XCTAssertNil(svc.exerciseImage(id: "没登记的题", pixelWidth: 480))
        svc.setBoardImageFiles([:])
        XCTAssertNil(svc.imageFile(sha: "sha-a"), "换了画板：旧的不再给")
    }
}
