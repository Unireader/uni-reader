import Foundation
import Testing
@testable import UniCore
@testable import UniStore

/// 习题没交的作答存在本机（`ExerciseDraftStore`，`EXERCISE-PLAN.md §35`）。
/// 盯的事：空的不存、写盘与重开读回、停手才写盘、没草稿了删文件、文件坏了当没有、
/// 同一个工作区几组题共用一份、交卷 / 再做一次清掉那道题的草稿。
/// 不动静态的 `directory`（别的测试会并行跑），要落盘的直接给文件路径建实例。
@MainActor
@Suite struct ExerciseDraftStoreTests {
    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("exercise-drafts-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("ws.json")
    }

    @Test func emptyResponsesAreNotKept() {
        let s = ExerciseDraftStore(fileURL: nil)
        s["a"] = ExerciseResponse(text: "  \n ")
        s["b"] = ExerciseResponse(blanks: ["", " "])
        #expect(s["a"] == nil && s["b"] == nil && s.ids.isEmpty, "只有空白的不算草稿")
        s["c"] = ExerciseResponse(text: "设 $x=1$")
        #expect(s["c"]?.text == "设 $x=1$")
        s["c"] = ExerciseResponse()
        #expect(s["c"] == nil, "改成空的 = 删掉")
        s["d"] = ExerciseResponse(blanks: ["1/2", ""])
        #expect(s["d"]?.blanks == ["1/2", ""], "填空：有一空写了就整组留着（每空的位置不变）")
    }

    @Test func flushWritesAndANewInstanceReadsItBack() throws {
        let url = tempFile()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let s = ExerciseDraftStore(fileURL: url)
        s["q1"] = ExerciseResponse(text: "**反证法**：设 $\\sqrt2=\\frac{p}{q}$")
        s["q2"] = ExerciseResponse(blanks: ["2", "0.5"])
        #expect(!FileManager.default.fileExists(atPath: url.path), "停手之前不写盘")
        s.flush()
        #expect(FileManager.default.fileExists(atPath: url.path), "flush 立刻写")

        let reopened = ExerciseDraftStore(fileURL: url)   // 模拟退出重开
        #expect(reopened["q1"]?.text == "**反证法**：设 $\\sqrt2=\\frac{p}{q}$")
        #expect(reopened["q2"]?.blanks == ["2", "0.5"])
        #expect(reopened.ids == ["q1", "q2"])

        reopened["q1"] = nil
        reopened["q2"] = nil
        reopened.flush()
        #expect(!FileManager.default.fileExists(atPath: url.path), "没草稿了：文件删掉")
    }

    @Test func savesByItselfAfterTypingStops() async throws {
        let url = tempFile()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let s = ExerciseDraftStore(fileURL: url)
        s["q"] = ExerciseResponse(text: "写了一半")
        try await Task.sleep(for: .seconds(ExerciseDraftStore.saveDelay + 0.6))
        #expect(FileManager.default.fileExists(atPath: url.path), "停手 \(ExerciseDraftStore.saveDelay) 秒后自己写盘")
        #expect(ExerciseDraftStore(fileURL: url)["q"]?.text == "写了一半")
    }

    @Test func aDamagedFileMeansNoDrafts() throws {
        let url = tempFile()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{坏的".utf8).write(to: url)
        let s = ExerciseDraftStore(fileURL: url)
        #expect(s.ids.isEmpty, "读不出来就当没有草稿")
        s["q"] = ExerciseResponse(text: "x")
        s.flush()
        #expect(ExerciseDraftStore(fileURL: url)["q"]?.text == "x", "照常写得进去（整份换掉坏文件）")
    }

    @Test func fileNamesAreSafe() {
        #expect(ExerciseDraftStore.fileName(for: "3F2504E0-4F89-11D3-9A0C-0305E82C3301") == "3F2504E0-4F89-11D3-9A0C-0305E82C3301.json")
        let path = ExerciseDraftStore.fileName(for: "/Users/me/学习/408.unrd")
        #expect(!path.contains("/") && path.hasSuffix(".json"), "路径作身份时斜杠等换成 _：\(path)")
    }

    // MARK: - 和 ExerciseDeck 一起

    private func exercise(_ id: String, kind: ExerciseKind) throws -> Exercise {
        let p = ExercisePayload(stem: "题 \(id)", options: [], answer: ["参考答案"], answerSource: "book")
        let row = LibExercise(id: id, documentId: nil, page: nil, seq: 0, kind: kind.rawValue, number: id, section: "",
                              payload: try p.data(), starred: false, wrong: false, source: "t", createdAt: .now, updatedAt: .now)
        return try #require(Exercise(row: row))
    }

    @Test func decksOfOneWorkspaceShareDraftsAndSubmitClearsThem() throws {
        let ws = ExerciseDeckTests.FakeWorkspace()
        ws.all = [try exercise("s1", kind: .subjective), try exercise("s2", kind: .subjective)]
        defer { ExerciseDeck.forget(workspace: ws) }
        let all = ExerciseDeck.shared(scope: .all, workspace: ws)
        let starred = ExerciseDeck.shared(scope: .starred, workspace: ws)
        #expect(all !== starred)

        all.drafts["s1"] = ExerciseResponse(text: "在「全部」里写的")
        #expect(starred.drafts["s1"]?.text == "在「全部」里写的", "同一道题在别的组里看到同一份草稿")

        try all.submit(ExerciseResponse(text: "在「全部」里写的"), elapsedMs: 10, id: "s1")
        #expect(all.drafts["s1"] == nil && starred.drafts["s1"] == nil, "交卷后草稿清掉")

        all.drafts["s2"] = ExerciseResponse(text: "x")
        all.go(to: 1)
        all.retry()
        #expect(all.drafts["s2"] == nil, "再做一次：草稿清掉（同原来的内存版）")
    }
}
