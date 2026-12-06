import XCTest
@testable import UniReader
import UniCore

/// 指到工作区里某处的链接只有一份拼法（`WorkspaceManager.deepLink`，清理方案 §2.3 第 2 条）：
/// 原来阅读区「复制链接」与笔记补全借 `MCPFacade.shared.link`，网页查询、Agent 上下文各自手拼路径和 id。
final class DeepLinkBuilderTests: XCTestCase {
    private var temp: TestWorkspaces!
    override func setUp() { super.setUp(); temp = MainActor.assumeIsolated { TestWorkspaces() } }
    override func tearDown() { MainActor.assumeIsolated { temp.cleanUp() }; super.tearDown() }

    @MainActor func testLinkCarriesTheWorkspaceAndRoundTrips() throws {
        let ws = try temp.make()
        let note = UUID()
        let link = ws.deepLink(doc: "DOC-1", page: 12, frac: 0.25, note: note)
        let back = try DeepLink.parse(link.url)
        XCTAssertEqual(back.workspacePath, ws.folder?.path, "带工作区路径")
        XCTAssertEqual(back.workspaceId, ws.store?.workspaceId, "带工作区 id（路径变了也认得出）")
        XCTAssertEqual(back.documentId, "DOC-1")
        XCTAssertEqual(back.page, 12, "页码对外 1 起，原样写进去")
        XCTAssertEqual(back.frac, 0.25)
        XCTAssertEqual(back.noteId, note)
        XCTAssertEqual(MCPFacade.shared.link(ws, doc: "DOC-1", page: 12, frac: 0.25, note: note), link.absoluteString,
                       "MCP 给出的链接与界面复制的是同一份")
        XCTAssertEqual(try DeepLink.parse(ws.deepLink(markdown: "notes:极限.md").url).markdownId, "notes:极限.md")
        XCTAssertEqual(try DeepLink.parse(ws.deepLink(exercise: "EX-9").url).exerciseId, "EX-9")
    }
}
