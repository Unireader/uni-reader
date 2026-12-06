import CoreGraphics
import Foundation
import Testing
@testable import UniCore
import UniStore

/// 旧版网页 AI 写下的会话绑定（note kind=1）还读得出来（清理方案第 57 项：网页 AI 删了，库里的数据留着、MCP 照读）。
/// payload 是旧版 `AIThread.toNote` 写出来的原样（含现在不再读的 `contexts` / `last_opened_at`）。
/// （接替 `spike/ai-thread-store-test.swift` 里还有意义的两块：kind=1 回读、kind 隔离与损坏容错。）
@Suite struct AIThreadTests {
    private static let oldPayload = #"""
    {"provider":"deepseek","url":"https:\/\/chat.deepseek.com\/a\/chat\/s\/66ecab55-6b60-4b56-8e92-39cb9e95c0e5",
     "title":"泰勒展开为什么要在 0 附近","state":1,
     "contexts":[{"kind":"region","page":11,"rect":[0.1,0.2,0.3,0.4],"sent_at":"2026-09-10T08:00:00Z"},
                 {"kind":"quote","page":12,"text":"原文","sent_at":"2026-09-10T08:01:00Z"}],
     "last_opened_at":"2026-09-11T09:00:00Z"}
    """#

    private func note(kind: Int = NoteKind.aiThread, id: String = "5B0F3C1E-7D44-4A43-9B3A-2D1C0E9F8A11",
                      payload: String = Self.oldPayload) -> LibNote {
        LibNote(id: id, documentId: "doc", kind: kind, page: 11, anchor: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4),
                payload: Data(payload.utf8), createdAt: Date(timeIntervalSince1970: 1_000), updatedAt: Date(timeIntervalSince1970: 2_000))
    }

    @Test func readsWhatTheOldPanelWrote() throws {
        let t = try #require(AIThread(note: note()))
        #expect(t.id.uuidString == "5B0F3C1E-7D44-4A43-9B3A-2D1C0E9F8A11")
        #expect(t.page == 11)
        #expect(t.anchor == CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4))
        #expect(t.provider == "deepseek")
        #expect(t.url == "https://chat.deepseek.com/a/chat/s/66ecab55-6b60-4b56-8e92-39cb9e95c0e5")
        #expect(t.title == "泰勒展开为什么要在 0 附近")
        #expect(t.state == .suspect)
        #expect(t.createdAt == Date(timeIntervalSince1970: 1_000))
    }

    @Test func otherKindsAndBrokenRowsAreNotThreads() {
        #expect(AIThread(note: note(kind: NoteKind.text)) == nil, "kind 不是 1 不认")
        #expect(AIThread(note: note(id: "不是 UUID")) == nil, "id 不是 UUID")
        #expect(AIThread(note: note(payload: "{")) == nil, "payload 坏了")
        #expect(AIThread(note: note(payload: #"{"provider":"x","url":"u","title":"t","state":9}"#))?.state == .ok, "认不出的状态当作正常")
    }
}
