import Foundation
import Testing
@testable import UniCore
@testable import UniStore

/// 习题给人看的文字（`Exercise+Display`，清理方案 T13 / WF 二·F.2、F.3）：原来练习页、列表、复制、草稿纸、Agent 各写一份。
/// 测试里 `L()` 取不到本地化表，返回的就是英文键——断言按英文写。
@Suite struct ExerciseDisplayTests {
    func ex(kind: ExerciseKind = .single, number: String = "", section: String = "", chapter: [String] = [],
            page: Int? = 4, answer: [String] = ["B"], region: [Double]? = nil, next: [[Double]]? = nil,
            passage: ExercisePassage? = nil, blank: String? = nil, stem: String = "题干",
            options: [ExerciseOption]? = nil, tags: [String] = []) throws -> Exercise {
        var p = ExercisePayload(stem: stem, options: options ?? (kind.isChoice ? [ExerciseOption(key: "A", text: "甲"), ExerciseOption(key: "B", text: "乙")] : []),
                                answer: answer, answerSource: answer.isEmpty ? nil : "book", region: region,
                                blanks: kind == .fill ? max(1, answer.count) : nil, nextRegions: next)
        p.passage = passage
        p.blank = blank
        let row = LibExercise(id: UUID().uuidString, documentId: "d", page: page, seq: 0, kind: kind.rawValue,
                              number: number, section: section, payload: try p.data(), starred: false, wrong: false,
                              source: "t", createdAt: .now, updatedAt: .now, chapter: chapter, tags: tags)
        return try #require(Exercise(row: row))
    }

    @Test func labelsAndPages() throws {
        let box: [Double] = [0, 0, 1, 0.5]
        let a = try ex(number: "3", section: "习题一", chapter: ["第一章", "习题一"], region: box, next: [box])
        #expect(a.numberLabel == "No. 3" && a.label == "No. 3")
        #expect(a.pageLabel == "Pages 5–6" && a.pageRange == "5–6")
        #expect(a.headline(index: 0, count: 9) == "Question 1 of 9 · No. 3 · Pages 5–6 · Single choice · 习题一")   // 章与小节同名不重复
        let b = try ex(kind: .subjective, chapter: ["第二章"], answer: [])
        #expect(b.numberLabel == nil && b.label == "Subjective" && b.pageLabel == "Page 5" && b.pageRange == "5")
        #expect(b.headline(index: 2, count: 3) == "Question 3 of 3 · Page 5 · Subjective · 第二章")
        #expect(try ex(page: nil).pageLabel == nil && (try ex(page: nil)).pageRange == "")
        // 完形填空写第几空、不写题号，题型按文章叫
        let cloze = ExercisePassage(id: "p", type: "cloze", title: nil, text: "The {{21}} cat.")
        let c = try ex(number: "21", passage: cloze, blank: "21")
        #expect(c.numberLabel == "Blank 21" && c.kind.title(passage: .cloze) == "Cloze")
        #expect(ExerciseKind.single.shortTitle(passage: nil) == "Single" && ExerciseKind.fill.shortTitle(passage: .reading) == "Reading")
        #expect(Exercise.tagsTitle(["真题"]) == "真题")
        #expect(Exercise.tagsTitle(["真题", "模拟", "易错", "难"]) == "真题 · 模拟 +2")
    }

    @Test func choiceResultSentences() throws {
        let e = try ex(answer: ["B"])
        func text(_ earlier: Exercise.Earlier?, _ correct: Bool?) -> String {
            ExerciseDeck.Answer(response: ExerciseResponse(keys: ["A"]), correct: correct, earlier: earlier).resultText(for: e)
        }
        #expect(text(nil, true) == "Correct")
        #expect(text(nil, false) == "Wrong. The answer is B.")
        #expect(text(nil, nil) == "This question has no answer yet. Your choice was recorded.")
        #expect(text(.practiced(nil), true) == "Last time you chose A. Correct.")
        #expect(text(.practiced(nil), false) == "Last time you chose A. Wrong. The answer is B.")
        #expect(text(.practiced(nil), nil) == "Last time you chose A. This question has no answer yet.")
        #expect(text(.book, true) == "In the book you chose A. Correct.")
        #expect(text(.book, false) == "In the book you chose A. Wrong. The answer is B.")
        #expect(text(.book, nil) == "In the book you chose A. This question has no answer yet.")
    }

    @Test func freeResultSentences() throws {
        let fill = try ex(kind: .fill, answer: ["2"]), subj = try ex(kind: .subjective, answer: []), subjRef = try ex(kind: .subjective, answer: ["参考"])
        func a(_ correct: Bool?, by: String = "", earlier: Exercise.Earlier? = nil) -> ExerciseDeck.Answer {
            ExerciseDeck.Answer(response: ExerciseResponse(blanks: ["3"]), correct: correct, earlier: earlier, judgedBy: by)
        }
        #expect(a(nil).resultText(for: subj).hasPrefix("This question has no reference answer yet."))
        #expect(a(nil).resultText(for: fill).hasPrefix("Some blanks don’t match"))
        #expect(a(nil).resultText(for: subjRef) == "Compare with the reference answer and mark it yourself.")
        #expect(a(true, by: ExerciseJudge.bySelf).resultText(for: fill) == "You marked it right.")
        #expect(a(false, by: ExerciseJudge.byAgent).resultText(for: fill) == "The Agent marked it wrong.")
        #expect(a(true).resultText(for: fill) == "Every blank matches the reference answer.")
        #expect(a(false, by: ExerciseJudge.bySelf, earlier: .book).resultText(for: fill) == "In the book: You marked it wrong.")
        #expect(a(true, earlier: .practiced(nil)).resultText(for: fill) == "Last time: Every blank matches the reference answer.")
        // 列表那一列
        #expect(a(nil).listText(for: fill) == "3 (not marked)")
        #expect(a(true).listText(for: fill) == "3 (right)")
        #expect(ExerciseDeck.Answer(response: ExerciseResponse(), correct: nil).listText(for: subj) == "Handwritten (not marked)")
        #expect(ExerciseDeck.Answer(response: ExerciseResponse(keys: ["A", "B"]), correct: false).listText(for: try ex(kind: .multiple, answer: ["A"])) == "AB (wrong)")
        #expect(ExerciseDeck.Answer(response: ExerciseResponse(keys: ["A"]), correct: nil).listText(for: try ex(answer: [])) == "A")
    }

    /// 复制出去的题目：不带答案和解析；同一篇文章只写一次；空号写成 (21)；题之间 `---` 前后空行。
    @Test func copyText() throws {
        let a = try ex(number: "1", stem: "1+1=?")
        #expect(ExerciseCopyText.text([a]) == "No. 1 · Single choice\n\n1+1=?\nA. 甲\nB. 乙\n")
        let reading = ExercisePassage(id: "r", type: "reading", title: "Passage A", text: "Once upon a time.")
        let r1 = try ex(number: "2", passage: reading, stem: "Q1"), r2 = try ex(number: "3", passage: reading, stem: "Q2")
        let t = ExerciseCopyText.text([r1, r2])
        #expect(t.components(separatedBy: "Once upon a time.").count == 2, "文章只写一次")
        #expect(t.hasPrefix("Passage A\n\nOnce upon a time.\n\nNo. 2 · Reading Comprehension\n\nQ1"))
        #expect(t.contains("\n\n---\n\nNo. 3 · Reading Comprehension"))
        let cloze = ExercisePassage(id: "c", type: "cloze", title: nil, text: "The {{21}} sat.")
        let c = try ex(number: "21", passage: cloze, blank: "21", stem: "")
        #expect(ExerciseCopyText.text([c]) == "The (21) sat.\n\nBlank 21 · Cloze\n\nA. 甲\nB. 乙\n")
        let subj = try ex(kind: .subjective, answer: ["秘密的答案"], stem: "证明")
        #expect(!ExerciseCopyText.text([subj]).contains("秘密的答案"), "不带答案")
    }
}
