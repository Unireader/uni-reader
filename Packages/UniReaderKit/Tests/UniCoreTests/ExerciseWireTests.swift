import Foundation
import Testing
@testable import UniCore
@testable import UniStore

/// 平板习题列表的一项（`ExerciseWire.entry`，`PROTOCOL.md §4.9`，跨端契约，清理方案 T13 / AS F16）。
@Suite struct ExerciseWireTests {
    func ex(kind: ExerciseKind = .single, starred: Bool = false, wrong: Bool = false, figure: Bool = false,
            answer: [String] = ["A"], source: String? = "book", explanation: String? = "解析") throws -> Exercise {
        let p = ExercisePayload(stem: "s", options: kind.isChoice ? [.init(key: "A", text: "甲"), .init(key: "B", text: "乙")] : [],
                                answer: answer, answerSource: source, explanation: explanation, figure: figure,
                                blanks: kind == .fill ? 1 : nil)
        let row = LibExercise(id: "e1", documentId: "d", page: 4, seq: 0, kind: kind.rawValue, number: "3", section: "习题",
                              payload: try p.data(), starred: starred, wrong: wrong, source: "t", createdAt: .now, updatedAt: .now,
                              chapter: ["第一章", "1.1"])
        return try #require(Exercise(row: row))
    }

    @Test func flagsShownAndCorrect() throws {
        let e = try ex(starred: true, wrong: true, figure: true, source: "agent")
        var st = ExerciseAttemptStats()
        st.attempts = 3; st.correct = 1; st.markedAnswer = "B"; st.markedCorrect = false
        let at = Date(timeIntervalSince1970: 1000)
        let d = ExerciseWire.entry(e, shown: ExerciseDeck.Answer(response: ExerciseResponse(keys: ["B", "A"]), correct: false,
                                                                 earlier: .practiced(at)),
                                   stats: st, hasOriginal: true)
        #expect(d["flags"] as? Int == 1 | 2 | 4 | 8 | 16)
        #expect(d["page"] as? Int == 5 && d["kind"] as? Int == ExerciseKind.single.rawValue && d["number"] as? String == "3")
        #expect(d["shown"] as? Int == 2 && d["lastAt"] as? Double == 1_000_000)
        #expect(d["chosen"] as? String == "AB" && d["correct"] as? Int == 2)
        #expect(d["tries"] as? Int == 3 && d["rights"] as? Int == 1)
        #expect(d["marked"] as? String == "B" && d["markedCorrect"] as? Int == 2)
        #expect(d["answer"] as? String == "A" && d["explanation"] as? String == "解析")
        #expect(d["chapter"] as? String == ExerciseChapter.display(["第一章", "1.1"]))
        // 这一轮答的 / 书上的 / 没显示
        let now = ExerciseWire.entry(e, shown: ExerciseDeck.Answer(response: ExerciseResponse(keys: ["A"]), correct: true),
                                     stats: nil, hasOriginal: false)
        #expect(now["shown"] as? Int == 1 && now["correct"] as? Int == 1 && (now["flags"] as? Int ?? 0) & 8 == 0)
        let book = ExerciseWire.entry(e, shown: ExerciseDeck.Answer(response: ExerciseResponse(keys: ["A"]), correct: nil, earlier: .book),
                                      stats: nil, hasOriginal: false)
        #expect(book["shown"] as? Int == 3 && book["correct"] as? Int == 0 && book["markedCorrect"] as? Int == 0)
        let none = ExerciseWire.entry(e, shown: nil, stats: nil, hasOriginal: false)
        #expect(none["shown"] as? Int == 0 && none["chosen"] as? String == "")
    }

    /// 填空 / 主观题平板本轮不能作答：答案、解析、书上的作答一概不发。
    @Test func freeQuestionsSendNoAnswers() throws {
        let e = try ex(kind: .fill, answer: ["42"])
        var st = ExerciseAttemptStats()
        st.markedAnswer = "41"; st.markedCorrect = false
        let d = ExerciseWire.entry(e, shown: nil, stats: st, hasOriginal: true)
        #expect(d["answer"] as? String == "" && d["explanation"] as? String == "")
        #expect(d["marked"] as? String == "" && d["markedCorrect"] as? Int == 0)
        #expect((d["options"] as? [[String: String]])?.isEmpty == true)
    }
}
