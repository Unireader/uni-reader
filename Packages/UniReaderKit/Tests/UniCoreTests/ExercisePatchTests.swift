import Foundation
import Testing
@testable import UniCore
@testable import UniStore

/// 改题的合并规则（`ExercisePatch.apply`）与导入补章节（`ExerciseImport.assignChapters`）：清理方案 T8 / MS F8。
@Suite struct ExercisePatchTests {
    func ex(kind: ExerciseKind = .single, doc: String? = "d", chapter: [String] = ["第一章"], region: [Double]? = [0.1, 0.1, 0.5, 0.2],
            next: [[Double]]? = [[0, 0, 1, 0.3]]) throws -> Exercise {
        let p = ExercisePayload(stem: "题干", options: [.init(key: "A", text: "甲"), .init(key: "B", text: "乙")], answer: ["A"],
                                answerSource: "book", explanation: "解析", region: region, nextRegions: next)
        let row = LibExercise(id: "E1", documentId: doc, page: doc == nil ? nil : 4, seq: 0, kind: kind.rawValue, number: "1",
                              section: "", payload: try p.data(), starred: false, wrong: false, source: "t",
                              createdAt: .now, updatedAt: .now, chapter: chapter)
        return try #require(Exercise(row: row))
    }

    func reason(_ f: () throws -> Void) -> String? {
        do { try f(); return nil } catch let e as ExerciseImport.Rejected { return e.reason } catch { return "\(error)" }
    }

    @Test func changingKindKeepsOrDropsTheAnswer() throws {
        let e = try ex()
        let (multi, _) = try ExercisePatch(id: "E1", type: "multiple").apply(to: e, pageCount: 10)
        #expect(multi.kind == .multiple && multi.payload.answer == ["A"] && multi.payload.options.count == 2, "单选 ↔ 多选：答案、选项照用")
        let (fill, _) = try ExercisePatch(id: "E1", type: "fill", stem: "填 ___", blanks: [(answer: nil, accept: [])]).apply(to: e, pageCount: 10)
        #expect(fill.kind == .fill && fill.payload.options.isEmpty && fill.payload.answer.isEmpty && fill.payload.answerSource == nil,
                "选择 → 填空：选项、答案、来源都丢掉")
    }

    @Test func newAnswerNeedsItsOwnSource() throws {
        let e = try ex()
        #expect(reason { _ = try ExercisePatch(id: "E1", answer: "B").apply(to: e, pageCount: 10) }?.contains("answer_source is required") == true,
                "改了答案没给来源：旧的 book 不沿用（会把 Agent 解的答案冒充成书上印的），要求重新说")
        let (b, _) = try ExercisePatch(id: "E1", answer: "B", answerSource: "agent").apply(to: e, pageCount: 10)
        #expect(b.payload.answerSource == "agent")
        let (c, _) = try ExercisePatch(id: "E1", answerSource: "agent").apply(to: e, pageCount: 10)
        #expect(c.payload.answer == ["A"] && c.payload.answerSource == "agent", "只改来源")
    }

    @Test func clearingTheRegionClearsTheFollowingPages() throws {
        let e = try ex()
        let (n, _) = try ExercisePatch(id: "E1", region: []).apply(to: e, pageCount: 10)
        #expect(n.payload.region == nil && n.payload.nextRegions == nil, "region: [] 去框，后几页的框一起去掉")
        let (k, _) = try ExercisePatch(id: "E1", stem: "新题干").apply(to: e, pageCount: 10)
        #expect(k.payload.region == e.payload.region && k.payload.nextRegions == e.payload.nextRegions, "没提框就不动")
    }

    @Test func groupDetachesAPDFQuestion() throws {
        let e = try ex()
        let (n, _) = try ExercisePatch(id: "E1", group: "错题整理").apply(to: e, pageCount: 10)
        #expect(n.documentId == nil && n.page == nil && n.payload.region == nil, "解除关联：页码、框去掉")
        #expect(n.group == "错题整理" && n.chapterInGroup == ["第一章"], "原来的章节接在分组名后面")
        #expect(reason { _ = try ExercisePatch(id: "E1", group: " ").apply(to: e, pageCount: 10) }?.contains("group cannot be empty") == true)
        let loose = try ex(doc: nil, chapter: ["旧组", "小节"], region: nil, next: nil)
        let (m, _) = try ExercisePatch(id: "E1", group: "新组").apply(to: loose, pageCount: nil)
        #expect(m.group == "新组" && m.chapterInGroup == ["小节"], "不关联 PDF 的题：换组、小节照留")
    }

    @Test func chaptersFromTheTOC() throws {
        let toc = [ExerciseChapterNode(label: "第一章", page: 0, children: [ExerciseChapterNode(label: "1.2", page: 5)]),
                   ExerciseChapterNode(label: "第二章", page: 20)]
        func draft(_ page: Int?, chapter: [String]? = nil) -> Result<ExerciseDraft, ExerciseImport.Rejected> {
            .success(ExerciseDraft(page: page, seq: 0, kind: .single, number: "1", section: "",
                                   payload: ExercisePayload(stem: "s", options: [], answer: []), chapter: chapter))
        }
        let items = [draft(6), draft(22), draft(3, chapter: ["自己的"]), draft(nil), .failure("坏的")]
        let (r, flat) = ExerciseImport.assignChapters(items, toc: toc, existing: [], mode: nil)
        let auto = r.map { (try? $0.get())?.autoChapter }
        #expect(!flat && auto[0] == ["第一章", "1.2"] && auto[1] == ["第二章"], "按页码查目录")
        #expect(auto[2] == [] && auto[3] == [] && auto[4] == nil, "自己写了章节的、没页码的、退回的不动")
        // 这本书已经不分章节：不补，除非明说 toc
        let existing: [(page: Int?, chapter: [String])] = [(page: 6, chapter: [])]
        let (r2, flat2) = ExerciseImport.assignChapters(items, toc: toc, existing: existing, mode: nil)
        #expect(flat2 && (try? r2[0].get())?.autoChapter == [])
        let (r3, flat3) = ExerciseImport.assignChapters(items, toc: toc, existing: existing, mode: .toc)
        #expect(!flat3 && (try? r3[0].get())?.autoChapter == ["第一章", "1.2"])
        let (_, flat4) = ExerciseImport.assignChapters(items, toc: toc, existing: [], mode: .flat)
        #expect(!flat4, "明说不分：不补，也不算「因书不分而没补」")
    }
}
