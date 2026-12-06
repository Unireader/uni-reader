import XCTest
@testable import UniReader
import UniStore

/// 图层行的 id 不是合法 UUID：原来 `?? UUID()` 每次打开换一个新 id，对账把它当新图层写一行，坏行永远删不掉（清理方案 P0-18）。现在跳过不读。
final class BadInkLayerIdTests: XCTestCase {
    private var temp: TestWorkspaces!
    override func setUp() { super.setUp(); temp = MainActor.assumeIsolated { TestWorkspaces() } }
    override func tearDown() { MainActor.assumeIsolated { temp.cleanUp() }; super.tearDown() }

    @MainActor func testALayerWithABadIdIsSkipped() throws {
        let ws = try temp.make()
        let store = try XCTUnwrap(ws.store)
        let doc = try store.findOrCreate(hash: "h-layer", title: "书", pageCount: 3, path: "a.pdf").document
        let good = UUID()
        try store.upsertInkLayer(LibInkLayer(id: good.uuidString, documentId: doc.id, name: "好的", colorKey: "blue", sortOrder: 0, visible: true, createdAt: Date()))
        try store.upsertInkLayer(LibInkLayer(id: "坏的图层", documentId: doc.id, name: "坏的", colorKey: "red", sortOrder: 1, visible: true, createdAt: Date()))
        XCTAssertEqual(ws.inkLayers(documentId: doc.id).map(\.id), [good], "坏 id 那行跳过，不造新 id")
        XCTAssertEqual(ws.inkLayers(documentId: doc.id).map(\.id), [good], "再读一次还是同样的（原来每次读出一个新 id）")
    }
}
