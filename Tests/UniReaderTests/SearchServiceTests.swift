import XCTest
@testable import UniReader
import UniCore

/// 搜索索引的入口只有一处（`SearchService`，清理方案 §2.3 第 3 条）：原来「认 id + 开索引」在 9 处各写一遍，
/// 「抄来源清单 + 后台对账」在 ⌘P 与 `[[` 补全各写一遍，预热 / 重建 / 状态挂在 `MCPFacade` 上。
final class SearchServiceTests: XCTestCase {
    private var temp: TestWorkspaces!
    override func setUp() { super.setUp(); temp = MainActor.assumeIsolated { TestWorkspaces() } }
    override func tearDown() { MainActor.assumeIsolated { temp.cleanUp() }; super.tearDown() }

    @MainActor func testSameWorkspaceSameIndexAndBackgroundRefreshFindsANewNote() async throws {
        let ws = try temp.make()
        let ref = try ws.createNote(title: "洛必达")
        try ws.saveNoteBody(ref, text: "洛必达法则只对零比零或无穷比无穷的未定式成立")
        let first = try XCTUnwrap(SearchService.index(for: ws))
        XCTAssertTrue(try SearchService.openIndex(for: ws) === first, "同一个工作区共用一份索引")

        _ = SearchService.index(for: ws, refreshInBackground: true)
        var found = false
        for _ in 0..<50 where !found {
            try await Task.sleep(nanoseconds: 100_000_000)
            found = await !first.keyword("未定式", filter: .init(kinds: ["markdown"]), limit: 5).hits.isEmpty
        }
        XCTAssertTrue(found, "后台对过一遍账：刚存的笔记搜得到")
    }
}
