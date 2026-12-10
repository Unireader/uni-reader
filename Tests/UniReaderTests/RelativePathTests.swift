import XCTest
import UniStore
@testable import UniReader

/// 外置卷相对路径（`location.is_relative`，R-LIB-04）：与工作区同盘的外部文件存相对路径，整块盘换了挂载点（`/Volumes/A` → `/Volumes/B`）
/// 照样解析得到；工作区内副本同理；别的外部文件存绝对路径、原样返回。位置记录从临时库里真建（`LibraryStore.addLocation`）。
final class RelativePathTests: XCTestCase {
    private var temp: TestWorkspaces!
    override func setUp() { super.setUp(); temp = MainActor.assumeIsolated { TestWorkspaces() } }
    override func tearDown() { MainActor.assumeIsolated { temp.cleanUp() }; super.tearDown() }

    @MainActor func testRelativeAbsoluteAndInWorkspace() throws {
        let ws = try temp.make()
        let store = try XCTUnwrap(ws.store)
        let v = try store.findOrCreate(hash: "rel-\(UUID().uuidString)", title: "同济", pageCount: 1, path: "/Users/me/书.pdf").variant
        let volA = URL(fileURLWithPath: "/Volumes/盘A/资料/高数.unrd")
        let pdf = URL(fileURLWithPath: "/Volumes/盘A/书/高数/同济.pdf")
        let rel = try XCTUnwrap(WorkspaceManager.relativePath(from: volA, to: pdf))
        XCTAssertEqual(rel, "../../书/高数/同济.pdf")
        let relLoc = try store.addLocation(variantId: v.id, path: rel, inWorkspace: false, isRelative: true)
        XCTAssertEqual(WorkspaceManager.resolvedPath(relLoc, folder: volA), pdf.path)
        XCTAssertEqual(WorkspaceManager.resolvedPath(relLoc, folder: URL(fileURLWithPath: "/Volumes/盘B/资料/高数.unrd")),
                       "/Volumes/盘B/书/高数/同济.pdf", "整块盘换了挂载点：相对路径跟着工作区走")
        let inside = try store.addLocation(variantId: v.id, path: "PDFs/同济.pdf", inWorkspace: true)
        XCTAssertEqual(WorkspaceManager.resolvedPath(inside, folder: volA), "/Volumes/盘A/资料/高数.unrd/PDFs/同济.pdf")
        let abs = try store.addLocation(variantId: v.id, path: "/Users/me/别处.pdf", inWorkspace: false)
        XCTAssertEqual(WorkspaceManager.resolvedPath(abs, folder: volA), "/Users/me/别处.pdf", "别的盘上的文件存绝对路径、原样返回")
        XCTAssertEqual(WorkspaceManager.relativePath(from: URL(fileURLWithPath: "/Volumes/盘A/w.unrd"), to: URL(fileURLWithPath: "/Volumes/盘A/x.pdf")), "../x.pdf")
    }
}
