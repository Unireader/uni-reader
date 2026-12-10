import Combine
import Foundation
import Testing
@testable import UniCore
@testable import UniStore

/// 一组题的练习状态（`ExerciseDeck`，清理方案 §2.3 第 5 条挪进 `UniCore` 后补的模块测试）：对工作区只认 `ExerciseWorkspace`，这里给一份假的。
/// 覆盖：快照语义（出了范围的这一轮留着、真删的去掉、新进范围的接在末尾、重新进来才去掉出了范围的）、交卷记库与显示、
/// 记库失败不当作答过、筛选与 Agent 带到某一道、再做一次 / 清掉记录、工作区关掉放掉这几份。
@MainActor
@Suite struct ExerciseDeckTests {
    /// 假工作区：题、范围、作答都在内存里。
    final class FakeWorkspace: ExerciseWorkspace {
        let exerciseDeckKey = "fake-" + UUID().uuidString
        var all: [Exercise] = []
        /// nil = 全部在范围里。
        var scopeIds: Set<String>?
        var stats: [String: ExerciseAttemptStats] = [:]
        var attempts: [LibExerciseAttempt] = []
        var failRecord = false
        struct Refused: Error {}
        let changed = PassthroughSubject<Void, Never>()
        var exerciseChanges: AnyPublisher<Void, Never> { changed.eraseToAnyPublisher() }

        func exerciseAttemptStats() -> [String: ExerciseAttemptStats] { stats }
        func exerciseAttemptStats(ids: [String]) -> [String: ExerciseAttemptStats] { stats.filter { ids.contains($0.key) } }
        func exercises(in scope: ExerciseScope) -> [Exercise] { all.filter { scopeIds?.contains($0.id) ?? true } }
        func exercise(id: String) -> Exercise? { all.first { $0.id == id } }
        func exerciseAttempt(id: String) -> LibExerciseAttempt? { attempts.first { $0.id == id } }
        func exerciseAttempts(ids: [String]) -> [LibExerciseAttempt] { attempts.filter { ids.contains($0.id) } }
        func recordExerciseAttempt(id: String, kind: ExerciseKind, response: ExerciseResponse, correct: Bool?,
                                   elapsedMs: Int) throws -> String {
            if failRecord { throw Refused() }
            let a = LibExerciseAttempt(id: UUID().uuidString, exerciseId: id, answer: response.answerString(kind),
                                       correct: correct, elapsedMs: elapsedMs, createdAt: .now)
            attempts.append(a)
            stats[id, default: ExerciseAttemptStats()].attempts += 1   // 库里的汇总（真库见 ExerciseTests「统计」）
            return a.id
        }
        func judgeExerciseAttempt(id: String, correct: Bool, by: String, feedback: String?) throws -> Bool {
            guard let i = attempts.firstIndex(where: { $0.id == id }) else { return false }
            attempts[i].correct = correct
            attempts[i].judgedBy = by
            return true
        }
    }

    private func exercise(_ id: String, kind: ExerciseKind = .single, answer: [String] = ["A"]) throws -> Exercise {
        let p = ExercisePayload(stem: "题 \(id)", options: [ExerciseOption(key: "A", text: "甲"), ExerciseOption(key: "B", text: "乙")],
                                answer: answer, answerSource: answer.isEmpty ? nil : "book")
        let row = LibExercise(id: id, documentId: nil, page: nil, seq: 0, kind: kind.rawValue, number: id, section: "",
                              payload: try p.data(), starred: false, wrong: false, source: "t", createdAt: .now, updatedAt: .now)
        return try #require(Exercise(row: row))
    }

    private func workspace(_ ids: [String]) throws -> FakeWorkspace {
        let ws = FakeWorkspace()
        ws.all = try ids.map { try exercise($0) }
        return ws
    }

    @Test func snapshotKeepsQuestionsThatLeftTheScopeUntilYouComeBack() throws {
        let ws = try workspace(["a", "b", "c"])
        defer { ExerciseDeck.forget(workspace: ws) }
        let deck = ExerciseDeck.shared(scope: .wrong, workspace: ws)
        #expect(deck.items.map(\.id) == ["a", "b", "c"])

        ws.scopeIds = ["a", "c"]                       // b 移出了错题本
        ws.all.append(try exercise("d")); ws.scopeIds?.insert("d")   // d 新进来
        deck.reload()
        #expect(deck.items.map(\.id) == ["a", "b", "c", "d"], "出了范围的这一轮留着，新进范围的接在末尾")

        ws.all.removeAll { $0.id == "c" }; ws.scopeIds?.remove("c")   // c 真删了
        deck.reload()
        #expect(deck.items.map(\.id) == ["a", "b", "d"], "真删的去掉")

        let again = ExerciseDeck.shared(scope: .wrong, workspace: ws, entering: true)
        #expect(again === deck, "同一个工作区同一个范围共用一份")
        #expect(again.items.map(\.id) == ["a", "d"], "重新进来：出了范围的这时才去掉")
    }

    @Test func submittingRecordsTheAttemptAndShowsTheResult() throws {
        let ws = try workspace(["a", "b"])
        defer { ExerciseDeck.forget(workspace: ws) }
        let deck = ExerciseDeck.shared(scope: .all, workspace: ws)
        let a = try #require(deck.current)
        #expect(try deck.submit(Set<String>(), elapsedMs: 10) == nil, "什么都没选：不收")
        #expect(ws.attempts.isEmpty)

        let answer = try #require(try deck.submit(["A"], elapsedMs: 1200))
        #expect(answer.correct == true, "有答案的选择题当场判")
        #expect(ws.attempts.count == 1 && ws.attempts[0].exerciseId == a.id, "记进了库")
        #expect(deck.answer(for: a)?.attemptId == ws.attempts[0].id)
        #expect(deck.stats[a.id]?.attempts == 1, "统计按库重读那一道")
        #expect(deck.sessionSummary.done == 1 && deck.sessionSummary.correct == 1)

        deck.go(to: 1)
        ws.failRecord = true
        let b = try #require(deck.current)
        #expect(throws: FakeWorkspace.Refused.self) { try deck.submit(["B"], elapsedMs: 5) }
        #expect(deck.answer(for: b) == nil, "没记进库：不当作答过（不然显示成做过、重开就没了）")
    }

    @Test func selfJudgingAFreeAnswerWritesTheVerdict() throws {
        let ws = FakeWorkspace()
        ws.all = [try exercise("q", kind: .subjective, answer: [])]
        defer { ExerciseDeck.forget(workspace: ws) }
        let deck = ExerciseDeck.shared(scope: .all, workspace: ws)
        let q = try #require(deck.current)
        let a = try #require(try deck.submit(ExerciseResponse(text: "证明略"), elapsedMs: 100))
        #expect(a.correct == nil, "主观题记成还没判")
        try deck.judge(q, correct: false)
        #expect(deck.answer(for: q)?.correct == false && deck.answer(for: q)?.judgedBy == ExerciseJudge.bySelf)
        #expect(ws.attempts.first?.correct == false, "判的结果写进了库")
    }

    @Test func filtersAndBringingTheUserToAQuestion() throws {
        let ws = try workspace(["a", "b", "c"])
        defer { ExerciseDeck.forget(workspace: ws) }
        var done = ExerciseAttemptStats()
        done.attempts = 1; done.correct = 1; done.lastCorrect = true; done.lastAnswer = "A"
        ws.stats = ["b": done]
        let deck = ExerciseDeck.shared(scope: .all, workspace: ws)
        deck.setFilter(.unanswered)
        #expect(deck.items.map(\.id) == ["a", "c"], "只看没做过：b 做过了")

        #expect(deck.present(exerciseId: "b", mode: .list, filter: nil, tag: nil), "要停的那道被筛选挡住：先去掉筛选再停过去")
        #expect(deck.filter == .all && deck.current?.id == "b" && deck.mode == .list)
        #expect(!deck.present(exerciseId: "zzz", mode: nil, filter: nil, tag: nil), "这一组里没有这道：停不到")
    }

    /// 「重做上次做错的」（`EXERCISE-PLAN.md §12.5` 清单 41、42，原写「待用户实测」）：只挑上次做错的、都等着重新作答、从第一道开始；
    /// 这一轮答对的照旧留在眼前，再挑一遍（关掉再开 / 开着时点「全部重做」都走 `startLastWrongRound`）就不在了。
    @Test func lastWrongRoundPicksOnlyLastWrongAndDropsWhatYouFixed() throws {
        let ws = try workspace(["a", "b", "c", "d"])
        defer { ExerciseDeck.forget(workspace: ws) }
        func stats(_ answer: String) -> ExerciseAttemptStats {
            var s = ExerciseAttemptStats()
            s.attempts = 1; s.lastAnswer = answer; s.lastAt = .now
            if answer == "A" { s.correct = 1; s.lastCorrect = true } else { s.wrong = 1; s.lastCorrect = false }
            return s
        }
        ws.stats = ["a": stats("B"), "b": stats("A"), "c": stats("B")]   // a、c 上次错；b 上次对；d 没做过
        let deck = ExerciseDeck.shared(scope: .all, workspace: ws)
        deck.go(to: 2)
        deck.setFilter(.lastWrong)
        #expect(deck.items.map(\.id) == ["a", "c"], "只剩上次做错的")
        #expect(deck.index == 0, "从第一道开始")
        #expect(deck.items.allSatisfy { deck.answer(for: $0) == nil }, "挑出来的都等着重新作答（以前的作答不显示）")
        #expect(deck.lastWrongCount == 2)

        _ = try deck.submit(["A"], elapsedMs: 10)                      // 第一道 a 这次答对
        #expect(deck.answer(for: deck.items[0])?.correct == true)
        ws.stats["a"] = stats("A")                                     // 库里最近一次变成对的
        deck.reload()
        #expect(deck.items.map(\.id) == ["a", "c"], "这一轮答对的照旧留在眼前，不会突然消失")

        deck.startLastWrongRound()                                     // 开着时点「全部重做」= 再挑一遍
        #expect(deck.items.map(\.id) == ["c"], "再挑一遍：答对的 a 不在了")
        #expect(deck.answer(for: deck.items[0]) == nil && deck.index == 0)

        deck.setFilter(.all)
        deck.setFilter(.lastWrong)                                     // 关掉再开同理
        #expect(deck.items.map(\.id) == ["c"])
    }

    @Test func redoAndClearedRecordsHideEarlierAnswers() throws {
        let ws = try workspace(["a"])
        defer { ExerciseDeck.forget(workspace: ws) }
        let deck = ExerciseDeck.shared(scope: .all, workspace: ws)
        let a = try #require(deck.current)
        try deck.submit(["B"], elapsedMs: 10)
        #expect(deck.answer(for: a)?.correct == false)
        deck.retry()
        #expect(deck.answer(for: a) == nil, "再做一次：这一轮的、以前的作答都先不显示")

        try deck.submit(["A"], elapsedMs: 10)
        ws.stats = [:]                                  // 记录在库里清掉了
        ws.attempts = []
        deck.reload()                                   // 库变了，题组自己刷（清记录不用调用方另外通知）
        #expect(deck.answer(for: a) == nil, "清掉记录：这一轮的作答也不再显示")
    }

    /// 点了「再做一次」、没再答就清了记录：不用再藏以前那次了，书上的作答还在的显示那条。
    @Test func clearedRecordsLiftTheRedoMark() throws {
        let ws = try workspace(["a"])
        defer { ExerciseDeck.forget(workspace: ws) }
        var st = ExerciseAttemptStats()
        st.attempts = 2; st.lastId = "x"; st.lastAnswer = "B"; st.lastCorrect = false
        st.markedAnswer = "A"; st.markedCorrect = true; st.markedId = "book"
        ws.stats = ["a": st]
        let deck = ExerciseDeck.shared(scope: .all, workspace: ws)
        let a = try #require(deck.current)
        deck.redo([a.id])
        #expect(deck.answer(for: a) == nil)
        st.attempts = 1; st.lastId = nil; st.lastAnswer = nil; st.lastCorrect = nil   // 在 App 里做的记录清掉了，书上的还在
        ws.stats = ["a": st]
        deck.reload()
        #expect(deck.answer(for: a)?.earlier == .book, "书上的作答显示回来")
    }

    /// 一次操作只发一次变化，来源照实给（标签视图不分来源一律重画，平板同步只看改了什么）。
    @Test func oneChangePerOperation() throws {
        let ws = try workspace(["a", "b", "c"])
        defer { ExerciseDeck.forget(workspace: ws) }
        let deck = ExerciseDeck.shared(scope: .all, workspace: ws)
        var got: [(ExerciseDeck.Origin, ExerciseDeck.Change)] = []
        let sub = deck.changes.sink { got.append(($0.origin, $0.change)) }
        defer { sub.cancel() }
        deck.go(to: 1, by: .pad)
        #expect(got.count == 1 && got[0].0 == .pad && got[0].1 == .index)
        deck.go(to: 1, by: .pad)
        #expect(got.count == 1, "没换题不发")
        got = []
        deck.present(exerciseId: "c", mode: .list, filter: .unanswered, tag: "")
        #expect(got.count == 1 && got[0].0 == .agent && got[0].1 == .content, "Agent 带过来：筛选、标签、停哪道、换列表并成一次")
        got = []
        deck.perform(by: .pad) {
            deck.redo(["a"], by: .mac)
            deck.go(to: 0, by: .mac)
        }
        #expect(got.count == 1 && got[0].0 == .pad && got[0].1 == .content, "perform 里的几步并成一次，来源按 perform 的")
        got = []
        deck.reload()                                     // 库变了时题组自己调（订 `exerciseChanges`，节流在主循环上，自测 `exercise` 覆盖）
        #expect(got.count == 1 && got[0].0 == .library)
    }

    @Test func closingTheWorkspaceLetsItsDecksGo() throws {
        let ws = try workspace(["a"])
        let before = ExerciseDeck.liveCount
        _ = ExerciseDeck.shared(scope: .all, workspace: ws)
        _ = ExerciseDeck.shared(scope: .wrong, workspace: ws)
        #expect(ExerciseDeck.liveCount == before + 2)
        ExerciseDeck.forget(workspace: ws)
        #expect(ExerciseDeck.liveCount == before, "这个工作区的那几份都放掉了")
    }
}
