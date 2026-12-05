import Foundation
import Testing
@testable import UniCore

/// 标签内容的种类（清理方案 P0-11 / T1）：`rawValue` 就是 MCP 的 `content_type`，对 Agent 是契约。
@Suite struct TabContentTests {
    @Test func kindsAreTheContentTypesAgentsSee() {
        #expect(TabContent.Kind.allCases.map(\.rawValue) == ["empty", "pdf", "markdown", "board", "exercises", "schedule", "web", "image"])
    }

    @Test func eachContentHasItsKind() {
        let ref = NoteRef(sourceID: "ws", relPath: "a.md")
        let cases: [(TabContent?, TabContent.Kind)] = [
            (nil, .empty), (.pdf(documentID: "D1"), .pdf), (.markdown(ref), .markdown), (.board(UUID()), .board),
            (.exercises(.all), .exercises), (.schedule, .schedule), (.web("W1"), .web), (.image(ref), .image),
        ]
        for (c, k) in cases { #expect(TabContent.kind(of: c) == k) }
        #expect(Set(cases.map(\.1)) == Set(TabContent.Kind.allCases), "每种都有一个例子")
    }
}
