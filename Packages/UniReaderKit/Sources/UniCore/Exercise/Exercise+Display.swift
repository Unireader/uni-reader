import Foundation
import UniStore

/// 习题给人看的文字：题型叫法、题号、页码、标签按钮、结果那行、复制出去的题目（清理方案 T13）。
/// 原来练习页、列表、复制、草稿纸、Agent 提及各写一份（WF 二·B.5-B.7），Agent 层还得借视图的静态方法。
extension ExerciseKind {
    /// 题型的叫法（练习页题头、复制题目、Agent `@` 提及）。
    public var title: String {
        switch self {
        case .single: L("Single choice")
        case .multiple: L("Multiple choice")
        case .fill: L("Fill in the blank")
        case .subjective: L("Subjective")
        }
    }

    /// 同上；阅读理解 / 完形填空的题按文章叫。
    public func title(passage: ExercisePassage.Kind?) -> String {
        switch passage {
        case .reading?: L("Reading Comprehension")
        case .cloze?: L("Cloze")
        case nil: title
        }
    }

    /// 列表「题型」那一列的短叫法（阅读理解 / 完形填空按文章叫）。
    public func shortTitle(passage: ExercisePassage.Kind?) -> String {
        switch passage {
        case .reading?: return L("Reading")
        case .cloze?: return L("Cloze")
        case nil: break
        }
        switch self {
        case .single: return L("Single")
        case .multiple: return L("Multiple")
        case .fill: return L("Fill-in")
        case .subjective: return L("Subjective")
        }
    }
}

extension Exercise {
    /// 题号：完形填空写第几空（「Blank 21」），否则题号（「No. 3」）；都没有 → nil。
    public var numberLabel: String? {
        if let b = payload.blank { return String(format: L("Blank %@"), b) }
        return number.isEmpty ? nil : String(format: L("No. %@"), number)
    }

    /// 指一道题时的叫法：题号，没有就写题型（让 Agent 批改、`@` 提及）。
    public var label: String { numberLabel ?? kind.title(passage: payload.passage?.kind) }

    /// 原题图印在哪几页：「Pages 5–6」/「Page 5」；跳过了起始页（§30）就从原题图真正开始的那页写起。没页码 → nil。
    public var pageLabel: String? {
        guard let p = firstPage else { return nil }
        if let q = lastPage, q > p { return String(format: L("Pages %d–%d"), p + 1, q + 1) }
        return String(format: L("Page %d"), p + 1)
    }

    /// 列表「页」那一列：「5–6」/「5」；没页码 → 空串。
    public var pageRange: String {
        guard let p = firstPage else { return "" }
        if let q = lastPage, q > p { return "\(p + 1)–\(q + 1)" }
        return String(p + 1)
    }

    /// 练习页顶上那行：第几题 · 题号 · 页码 · 题型 · 小节 · 章（章与小节同名就不重复）。
    public func headline(index: Int, count: Int) -> String {
        var meta = [String(format: L("Question %d of %d"), index + 1, count)]
        if let n = numberLabel { meta.append(n) }
        if let p = pageLabel { meta.append(p) }
        meta.append(kind.title(passage: payload.passage?.kind))
        if !section.isEmpty { meta.append(section) }
        if let c = chapter.last, c != section { meta.append(c) }
        return meta.joined(separator: " · ")
    }

    /// 标签按钮上的字：最多露出前两枚，其余写「+N」。
    public static func tagsTitle(_ tags: [String]) -> String {
        let shown = tags.prefix(2).joined(separator: " · ")
        return tags.count > 2 ? shown + " +\(tags.count - 2)" : shown
    }
}

extension ExerciseDeck.Answer {
    /// 结果那行。选择题：这一轮刚答的 / 上次作答 / 书上的作答各说各的；填空 / 主观题：谁判的、判成什么，
    /// 还没判的说清楚该怎么办，以前的作答前面标「上次 / 书上」。
    public func resultText(for e: Exercise) -> String {
        e.kind.isChoice ? choiceText(truth: e.payload.answer.joined()) : freeText(e)
    }

    /// 结果下面几行小字：做过几次、答案是 Agent 算的、书上写过的作答。
    public func remarks(for e: Exercise, stats stat: ExerciseAttemptStats?) -> [String] {
        var out: [String] = []
        if case .practiced(let at)? = earlier {
            let counts = String(format: L("%d tries, %d right"), stat?.attempts ?? 0, stat?.correct ?? 0)
            out.append(at.map { $0.formatted(date: .abbreviated, time: .shortened) + " · " + counts } ?? counts)
        }
        if e.answerFromAgent { out.append(L("The answer was worked out by the Agent and has not been checked against the book.")) }
        if earlier != .book, let m = stat?.markedAnswer {   // 显示的就是书上那条时，结果那行已经说了
            let verdict = stat?.markedCorrect.map { $0 ? L("right") : L("wrong") } ?? L("not judged")
            out.append(e.kind.isChoice ? String(format: L("In the book you chose %@ (%@)."), m, verdict)
                       : String(format: L("In the book you wrote: %@ (%@)."), ExerciseResponse.decode(e.kind, answer: m).summary(e.kind), verdict))
        }
        return out
    }

    private func choiceText(truth: String) -> String {
        let mine = Exercise.answerString(chosen)
        switch (earlier, correct) {
        case (nil, true?): return L("Correct")
        case (nil, false?): return String(format: L("Wrong. The answer is %@."), truth)
        case (nil, nil): return L("This question has no answer yet. Your choice was recorded.")
        case (.practiced?, true?): return String(format: L("Last time you chose %@. Correct."), mine)
        case (.practiced?, false?): return String(format: L("Last time you chose %@. Wrong. The answer is %@."), mine, truth)
        case (.practiced?, nil): return String(format: L("Last time you chose %@. This question has no answer yet."), mine)
        case (.book?, true?): return String(format: L("In the book you chose %@. Correct."), mine)
        case (.book?, false?): return String(format: L("In the book you chose %@. Wrong. The answer is %@."), mine, truth)
        case (.book?, nil): return String(format: L("In the book you chose %@. This question has no answer yet."), mine)
        }
    }

    private func freeText(_ e: Exercise) -> String {
        let verdict: String
        switch (correct, judgedBy) {
        case (nil, _):
            if !e.hasAnswer { verdict = L("This question has no reference answer yet. Mark it yourself, or ask the Agent to grade it.") }
            else if e.kind == .fill { verdict = L("Some blanks don’t match the reference answer (it may just be written differently). Compare and mark it yourself.") }
            else { verdict = L("Compare with the reference answer and mark it yourself.") }
        case (true?, ExerciseJudge.bySelf): verdict = L("You marked it right.")
        case (false?, ExerciseJudge.bySelf): verdict = L("You marked it wrong.")
        case (true?, ExerciseJudge.byAgent): verdict = L("The Agent marked it right.")
        case (false?, ExerciseJudge.byAgent): verdict = L("The Agent marked it wrong.")
        case (true?, _): verdict = L("Every blank matches the reference answer.")
        case (false?, _): verdict = L("Wrong")
        }
        switch earlier {
        case nil: return verdict
        case .practiced?: return String(format: L("Last time: %@"), verdict)
        case .book?: return String(format: L("In the book: %@"), verdict)
        }
    }

    /// 列表「我的作答」那一列：作答摘要 + 对错；填空 / 主观题还没判写「not marked」，只写在画板上的写「Handwritten」。
    public func listText(for e: Exercise) -> String {
        var mine = response.summary(e.kind)
        if mine.isEmpty, !e.kind.isChoice { mine = L("Handwritten") }   // 空的作答不收，那就是只写在画板上
        if !e.kind.isChoice, correct == nil { return String(format: L("%@ (%@)"), mine, L("not marked")) }
        return correct.map { String(format: L("%@ (%@)"), mine, $0 ? L("right") : L("wrong")) } ?? mine
    }
}

extension Exercise {
    /// 填空 / 主观题的参考答案排成 Markdown（填空一空一条，别的写法也列出来）；没有 = nil。
    public var referenceMarkdown: String? {
        switch kind {
        case .fill:
            guard hasAnswer else { return nil }
            return (0..<blankCount).map { i in
                let forms = acceptedForms(blank: i)
                var s = forms.first ?? ""
                if forms.count > 1 {
                    s = String(format: L("%@ (also accepted: %@)"), s, forms.dropFirst().joined(separator: " / "))
                }
                return "- " + String(format: L("Blank %d: %@"), i + 1, s)
            }.joined(separator: "\n")
        case .subjective: return referenceText
        default: return nil
        }
    }
}

/// 复制习题的文字（2026-11-25，`EXERCISE-PLAN.md §34`）：只复制题目（题干 + 选项），🔴 **不带答案和解析**
/// （用户同日改口「答案不要复制出来」）。写成 Markdown 原文（公式 `$…$` 原样留着），贴进笔记能直接渲染，贴进纯文本也看得懂：
///
///     No. 3 · Single choice
///
///     题干…
///     A. 选项
///     B. 选项
///
/// 几道题之间用 `---` 隔开；阅读理解 / 完形填空的文章只在同一篇的第一道题前面写一次（空号 `{{21}}` 写成 `(21)`）。
public enum ExerciseCopyText {
    public static func text(_ items: [Exercise]) -> String {
        var parts: [String] = []
        var lastPassage: String?
        for e in items {
            var s = ""
            if let p = e.payload.passage, let key = e.passageKey {
                if key != lastPassage { s += passageText(p) + "\n\n" }
                lastPassage = key
            } else {
                lastPassage = nil
            }
            s += question(e)
            parts.append(s)
        }
        // `---` 前后必须是空行：紧跟在一行字下面会被当成二级标题的下划线
        return parts.joined(separator: "\n\n---\n\n") + "\n"
    }

    /// 文章：标题 + 正文（完形填空的空 `{{21}}` 写成 `(21)`）。
    static func passageText(_ p: ExercisePassage) -> String {
        let ns = p.text as NSString
        let body = ExercisePassage.blankPattern.stringByReplacingMatches(
            in: p.text, range: NSRange(location: 0, length: ns.length), withTemplate: "($1)")
        guard let t = p.title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return body }
        return t + "\n\n" + body
    }

    /// 一道题：头一行同练习页顶上那行的写法（题号 · 题型），空一行，题干与选项。
    static func question(_ e: Exercise) -> String {
        let head = ([e.numberLabel].compactMap { $0 } + [e.kind.title(passage: e.payload.passage?.kind)]).joined(separator: " · ")
        var blocks = [head]
        var body: [String] = []
        let stem = e.payload.stem.trimmingCharacters(in: .whitespacesAndNewlines)
        if !stem.isEmpty { body.append(stem) }
        if e.kind.isChoice {
            body += e.payload.options.map { "\($0.key). " + $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        if !body.isEmpty { blocks.append(body.joined(separator: "\n")) }
        return blocks.joined(separator: "\n\n")
    }
}
