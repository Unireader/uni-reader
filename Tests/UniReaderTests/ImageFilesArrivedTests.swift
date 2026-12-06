import XCTest
@testable import UniReader
import UniStore

/// 服务器同步开着时补下载的图（清理方案 P0-34）：界面先前问过一次图片信息，那时文件还没到，缓存记下了「没有」；
/// 文件到了要清掉这条缓存，不然图一直显示缺失，直到下次打开工作区。
final class ImageFilesArrivedTests: XCTestCase {
    private var temp: TestWorkspaces!
    override func setUp() { super.setUp(); temp = MainActor.assumeIsolated { TestWorkspaces() } }
    override func tearDown() { MainActor.assumeIsolated { temp.cleanUp() }; super.tearDown() }

    @MainActor func testAnImageThatArrivesLaterIsFoundAfterTheArrivalIsAnnounced() throws {
        let ws = try temp.make()
        let store = try XCTUnwrap(ws.store)
        let folder = try XCTUnwrap(ws.folder)
        let sha = String(repeating: "ab", count: 32)
        // 同步先拉到了图片那一行，文件还没下载
        try store.insertImageIfAbsent(LibImage(sha256: sha, ext: "png", width: 40, height: 30, bytes: 10, createdAt: Date(), orphanedAt: nil))
        XCTAssertNil(ws.imageInfo(sha256: sha), "文件还没到：没有")
        // 补下载把文件写到位
        let url = ImageAssets.url(in: folder, sha256: sha, ext: "png")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("png".utf8).write(to: url)
        XCTAssertNil(ws.imageInfo(sha256: sha), "前提：之前那次「没有」被缓存着（每帧都问，所以要缓存）")
        ws.imageFilesArrived([sha])
        let info = try XCTUnwrap(ws.imageInfo(sha256: sha), "宣布到了之后取得到")
        XCTAssertEqual(info.url, url)
        XCTAssertEqual(info.size, CGSize(width: 40, height: 30))
    }
}
