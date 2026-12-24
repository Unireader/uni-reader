import Foundation
import UniStore

/// 平板习题列表里一道题的样子（`exDeck.list` 的一项，`PROTOCOL.md §4.9`，安卓 `ExerciseWire.kt` 照着解）：
/// 字段名与取值是**跨端契约**——`flags` 各位、`shown` 1/2/3、`correct` 0/1/2、填空 / 主观题不发答案与作答。
/// 原来写在 `AppModel.pushExerciseDeck` 里（清理方案 T13 / AS F16 抽出来测）。
public enum ExerciseWire {
    /// `flags` 的各位。
    public static let starred = 1, wrong = 2, figure = 4, hasOriginal = 8, agentAnswer = 16

    /// 对错：0 = 没判，1 = 对，2 = 错。
    public static func code(_ c: Bool?) -> Int { c.map { $0 ? 1 : 2 } ?? 0 }

    /// - `shown`：该显示的作答（同 Mac 练习页 `ExerciseDeck.answer(for:)`）；填空 / 主观题平板本轮不能作答，调用方传 nil。
    /// - `stats`：作答统计（做过几次、对几次、书上的作答）。
    public static func entry(_ e: Exercise, shown a: ExerciseDeck.Answer?, stats st: ExerciseAttemptStats?,
                             hasOriginal: Bool) -> [String: Any] {
        let choice = e.kind.isChoice
        var flags = 0
        if e.starred { flags |= starred }
        if e.wrong { flags |= wrong }
        if e.payload.figure { flags |= figure }
        if hasOriginal { flags |= Self.hasOriginal }
        if e.answerFromAgent { flags |= agentAnswer }
        var shownCode = 0, lastAt = 0.0
        if let a {
            switch a.earlier {
            case nil: shownCode = 1
            case .practiced(let at)?: shownCode = 2; lastAt = (at?.timeIntervalSince1970 ?? 0) * 1000
            case .book?: shownCode = 3
            }
        }
        return [
            "id": e.id, "number": e.number, "page": e.page.map { $0 + 1 } ?? 0, "kind": e.kind.rawValue,
            "flags": flags, "chapter": ExerciseChapter.display(e.chapter), "section": e.section,
            // 阅读理解 / 完形填空：线格式没有文章一栏，拼进题干（`EXERCISE-PLAN.md §32.5`）
            "stem": e.payload.passage.map { $0.inlined(into: e.payload.stem, current: e.payload.blank) } ?? e.payload.stem,
            "options": e.payload.options.map { ["key": $0.key, "text": $0.text] },
            "answer": choice ? e.payload.answer.joined() : "", "explanation": choice ? e.payload.explanation ?? "" : "",
            "shown": shownCode, "chosen": a.map { Exercise.answerString($0.chosen) } ?? "", "correct": code(a?.correct),
            "lastAt": lastAt, "tries": st?.attempts ?? 0, "rights": st?.correct ?? 0,
            "marked": choice ? st?.markedAnswer ?? "" : "",
            "markedCorrect": !choice || st?.markedAnswer == nil ? 0 : code(st?.markedCorrect),
        ]
    }

    /// 收到的一道题（iOS 输入板用）：翻回共用的模型，题头、结果那几行字就能和本机练习同一份。
    public struct Item {
        public var exercise: Exercise
        /// 现在该显示的作答；nil = 等着作答。
        public var answer: ExerciseDeck.Answer?
        public var stats: ExerciseAttemptStats
        /// 能看原题、能到原页。
        public var hasOriginal: Bool
    }

    /// `entry` 的反向。题型不认识（以后的新题型）→ nil，跳过这一道。
    public static func parse(_ d: [String: Any]) -> Item? {
        func int(_ k: String) -> Int { (d[k] as? NSNumber)?.intValue ?? 0 }
        func str(_ k: String) -> String { d[k] as? String ?? "" }
        func verdict(_ k: String) -> Bool? { [1: true, 2: false][int(k)] }
        let flags = int("flags"), chapter = str("chapter")
        func has(_ bit: Int) -> Bool { flags & bit != 0 }
        let options = (d["options"] as? [[String: Any]] ?? []).map { ExerciseOption(key: $0["key"] as? String ?? "", text: $0["text"] as? String ?? "") }
        let source: ExerciseAnswerSource = has(agentAnswer) ? .agent : .book
        let p = ExercisePayload(stem: str("stem"), options: options, answer: str("answer").map(String.init), answerSource: source.rawValue,
                                explanation: str("explanation"), figure: has(figure))
        guard let data = try? p.data(), let e = Exercise(row: LibExercise(
            id: str("id"), page: int("page") > 0 ? int("page") - 1 : nil, seq: 0, kind: int("kind"), number: str("number"), section: str("section"),
            payload: data, starred: has(starred), wrong: has(wrong), source: "", createdAt: .distantPast, updatedAt: .distantPast,
            chapter: chapter.isEmpty ? [] : [chapter])) else { return nil }
        var answer: ExerciseDeck.Answer?
        if int("shown") > 0 {
            let at = (d["lastAt"] as? NSNumber)?.doubleValue ?? 0
            answer = .init(response: ExerciseResponse(keys: Set(str("chosen").map(String.init))), correct: verdict("correct"),
                           earlier: int("shown") == 2 ? .practiced(at > 0 ? Date(timeIntervalSince1970: at / 1000) : nil) : int("shown") == 3 ? .book : nil)
        }
        var st = ExerciseAttemptStats()
        st.attempts = int("tries")
        st.correct = int("rights")
        st.markedAnswer = str("marked").isEmpty ? nil : str("marked")
        st.markedCorrect = verdict("markedCorrect")
        return Item(exercise: e, answer: answer, stats: st, hasOriginal: has(hasOriginal))
    }
}
