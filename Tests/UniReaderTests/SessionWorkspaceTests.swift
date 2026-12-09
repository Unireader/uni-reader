import XCTest
@testable import UniReader
import UniCore
import UniStore

/// 会话直接持工作区（清理方案 66.6 / `app-session.md` D14）：原来由标签在「换文档 / 书库变了」时把书库、画板、参考索引拷成快照，
/// 漏拷一次平板看到的就是旧的。现在会话读的就是工作区；参考索引由工作区缓存、书库变了自己重建。
final class SessionWorkspaceTests: XCTestCase {
    private var temp: TestWorkspaces!

    override func setUp() {
        super.setUp()
        temp = MainActor.assumeIsolated { TestWorkspaces() }
    }

    override func tearDown() {
        MainActor.assumeIsolated { temp.cleanUp() }
        super.tearDown()
    }

    @MainActor func testSessionReadsTheWorkspaceLive() throws {
        let ws = try temp.make()
        let store = try XCTUnwrap(ws.store)
        let a = try store.findOrCreate(hash: "h-sw-a", title: "甲", pageCount: 3, path: "a.pdf").document
        ws.refresh()
        let s = DocSession()
        XCTAssertTrue(s.libraryDocs.isEmpty && s.workspaceFolder == nil, "没接工作区：空")
        s.workspace = ws
        XCTAssertEqual(s.workspaceFolder, ws.folder)
        XCTAssertEqual(s.workspaceName, ws.name)
        XCTAssertEqual(s.libraryDocs.map(\.id), [a.id])
        XCTAssertNotNil(s.libraryRefIndex[a.id], "参考索引里有这本")

        // 书库变了：会话看到的跟着变，参考索引自己重建（原来要标签记得调 syncWorkspaceSnapshot）
        let b = try store.findOrCreate(hash: "h-sw-b", title: "乙", pageCount: 5, path: "b.pdf").document
        ws.refresh()
        XCTAssertEqual(Set(s.libraryDocs.map(\.id)), [a.id, b.id])
        XCTAssertEqual(s.libraryRefIndex[b.id]?.pageCount, 5, "新加的那本进了参考索引")

        let board = try ws.createBoard(title: "画板")
        XCTAssertTrue(s.workspaceBoards.contains { $0.id == board.id }, "画板列表也是现读的")
    }
}
