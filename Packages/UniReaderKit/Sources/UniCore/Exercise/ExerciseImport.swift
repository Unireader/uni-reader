import Foundation
import UniStore

/// 导入 / 改题的校验、规整与去重（MCP `import_exercises` / `update_exercises`；原 `Exercise.swift`，清理方案 T13 拆）。

// MARK: - 导入（MCP `import_exercises` / `update_exercises`）

/// 一道待写入的题（已校验、已规整）。`page` 0 起。
public struct ExerciseDraft: Equatable {
    public var page: Int?
    public var seq: Int
    public var kind: ExerciseKind
    public var number: String
    public var section: String
    public var payload: ExercisePayload
    /// Agent 明确给的章节（nil = 没给：新题按目录自动定，已有的题沿用原来的）。
    public var chapter: [String]? = nil
    /// 按页码从 PDF 目录查出来的章节（MCP 层填，`ExerciseChapter.path`）。
    public var autoChapter: [String] = []
    /// 用户在文档上的作答（高亮 / 手写认出来的选项键，排好序）。nil = 没给；空 = 撤掉原来那条。只管选择题。
    public var userAnswer: [String]? = nil
    /// 填空 / 主观题书上的作答（Agent 转写的文字）。nil = 没给；`isEmpty` = 撤掉原来那条。
    var userResponse: ExerciseResponse? = nil
    /// Agent 给的标签（已规整）。nil = 没给，已有的题标签不动；给了 = 并进已有的标签（不会冲掉用户加的）。
    public var tags: [String]? = nil

    /// 书上的作答，统一成一份（nil = 没给；空 = 撤掉）。
    public var userMark: ExerciseResponse? {
        if kind.isChoice { return userAnswer.map { ExerciseResponse(keys: Set($0)) } }
        return userResponse
    }

    public init(
        page: Int? = nil,
        seq: Int,
        kind: ExerciseKind,
        number: String,
        section: String,
        payload: ExercisePayload,
        chapter: [String]? = nil,
        autoChapter: [String] = [],
        userAnswer: [String]? = nil,
        userResponse: ExerciseResponse? = nil,
        tags: [String]? = nil
    ) {
        self.page = page
        self.seq = seq
        self.kind = kind
        self.number = number
        self.section = section
        self.payload = payload
        self.chapter = chapter
        self.autoChapter = autoChapter
        self.userAnswer = userAnswer
        self.userResponse = userResponse
        self.tags = tags
    }
}

/// 导入的一道题的原始输入（MCP 那边从 JSON 里拆出来，什么都还没校验）。
public struct ExerciseInput {
    public var page: Int?              // 0 起（换算在 MCP 层做）
    public var type: String?
    public var number: String?
    public var section: String?
    public var stem: String?
    public var options: [(key: String?, text: String?)]
    public var answer: String?
    public var answerSource: String?
    public var explanation: String?
    public var region: [Double]?
    public var figure: Bool?
    public var chapter: [String]? = nil
    /// 跨页的题：后面几页上的框（`ExerciseRegion`）。nil / 空 = 不跨页。
    public var nextRegions: [[Double]]? = nil
    /// 不进原题图的页（偏移，0 = 起始页；`ExercisePayload.skipPages`）。nil / 空 = 每页都显示。
    public var skipPages: [Int]? = nil
    public var tags: [String]? = nil
    public var userAnswer: String? = nil
    /// 填空题的空：每空一个参考答案（可空）+ 另外认可的写法。nil = 没给。
    public var blanks: [(answer: String?, accept: [String])]? = nil
    /// 填空题书上的作答（每空一格）。nil = 没给；全空 = 撤掉。
    public var userBlanks: [String]? = nil
    /// 阅读理解 / 完形填空的文章（MCP 层按 `passage` 指的 id 从这一批的 `passages` 里取，已校验）。
    public var passage: ExercisePassage? = nil
    /// 完形填空：填哪一空（没给 = 用题号）。
    public var blank: String? = nil

    public init(
        page: Int? = nil,
        type: String? = nil,
        number: String? = nil,
        section: String? = nil,
        stem: String? = nil,
        options: [(key: String?, text: String?)],
        answer: String? = nil,
        answerSource: String? = nil,
        explanation: String? = nil,
        region: [Double]? = nil,
        figure: Bool? = nil,
        chapter: [String]? = nil,
        nextRegions: [[Double]]? = nil,
        skipPages: [Int]? = nil,
        tags: [String]? = nil,
        userAnswer: String? = nil,
        blanks: [(answer: String?, accept: [String])]? = nil,
        userBlanks: [String]? = nil,
        passage: ExercisePassage? = nil,
        blank: String? = nil
    ) {
        self.page = page
        self.type = type
        self.number = number
        self.section = section
        self.stem = stem
        self.options = options
        self.answer = answer
        self.answerSource = answerSource
        self.explanation = explanation
        self.region = region
        self.figure = figure
        self.chapter = chapter
        self.nextRegions = nextRegions
        self.skipPages = skipPages
        self.tags = tags
        self.userAnswer = userAnswer
        self.blanks = blanks
        self.userBlanks = userBlanks
        self.passage = passage
        self.blank = blank
    }
}

public enum ExerciseImport {
    /// 选项键允许的范围（A~H，最多 8 个选项）。
    static let maxOptions = 8
    /// 习题分组名最长多少个字（`EXERCISE-PLAN.md §33`；侧栏一行放得下的量级）。
    public static let maxGroupName = 80
    static let keyLetters = Array("ABCDEFGH").map(String.init)

    /// 把「A」「A.」「(A)」「a」这类写法规整成大写单字母；认不出 → nil。
    static func normalizeKey(_ raw: String) -> String? {
        let letters = raw.uppercased().filter { $0.isASCII && $0.isLetter }
        guard letters.count == 1, keyLetters.contains(String(letters)) else { return nil }
        return String(letters)
    }

    /// 「AC」「A,C」「A、C」「A C」→ ["A", "C"]（保序去重）。含选项键以外的字母 → nil。
    public static func parseAnswer(_ raw: String) -> [String]? {
        var out: [String] = []
        for ch in raw.uppercased() {
            if ch.isWhitespace || ",，、;；/".contains(ch) { continue }
            guard ch.isASCII, ch.isLetter, keyLetters.contains(String(ch)) else { return nil }
            if !out.contains(String(ch)) { out.append(String(ch)) }
        }
        return out
    }

    /// 一道题被退回的原因（一句英文，给模型看、让它改了重发）。能直接写字符串字面量 / 插值。
    public struct Rejected: Error, Equatable, ExpressibleByStringInterpolation {
        public let reason: String
        public init(stringLiteral value: String) { reason = value }
    }

    /// 填空题最多几个空。
    static let maxBlanks = 20

    /// 文章最长多少字、id 多长。
    static let maxPassageLength = 30_000
    static let maxPassageId = 64

    /// 校验一篇文章（`import_exercises` 的 `passages`、`update_exercises` 的 `passage`）。
    public static func validatePassage(id: String?, type: String?, title: String?, text: String?) -> Result<ExercisePassage, Rejected> {
        let pid = (id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pid.isEmpty else { return .failure("passage id is empty") }
        guard pid.count <= maxPassageId else { return .failure("passage id is longer than \(maxPassageId) characters") }
        let t = (type ?? "reading").trimmingCharacters(in: .whitespaces).lowercased()
        guard let kind = ExercisePassage.Kind(rawValue: t) else {
            return .failure("passage \(pid): type must be \"reading\" or \"cloze\"")
        }
        let body = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return .failure("passage \(pid) has no text") }
        guard body.count <= maxPassageLength else { return .failure("passage \(pid) is longer than \(maxPassageLength) characters") }
        let p = ExercisePassage(id: pid, type: kind.rawValue,
                                title: title.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 },
                                text: body)
        if kind == .cloze, p.blankKeys.isEmpty {
            return .failure("cloze passage \(pid) has no blanks; write each blank as {{21}} with its printed number")
        }
        return .success(p)
    }

    /// 校验并规整一道题。阅读理解 / 完形填空的题先核对文章与空号，题目本身照普通题校验（完形填空可以没有题干）。
    public static func validate(_ i: ExerciseInput, seq: Int) -> Result<ExerciseDraft, Rejected> {
        func trim(_ s: String?) -> String { (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        var blank: String?
        if let p = i.passage, p.kind == .cloze {
            let b = trim(i.blank).isEmpty ? trim(i.number) : trim(i.blank)
            guard !b.isEmpty else { return .failure("a cloze question needs its blank number (number or blank)") }
            guard p.blankKeys.contains(b) else {
                return .failure("blank \(b) is not in passage \(p.id); write it in the passage as {{\(b)}}")
            }
            blank = b
            if i.blanks != nil || ExerciseKind(wire: trim(i.type)).map({ !$0.isChoice }) == true {
                return .failure("a cloze question is a choice question; give its options")
            }
        } else if !trim(i.blank).isEmpty {
            return .failure("blank is only for questions of a cloze passage")
        }
        switch validateBody(i, seq: seq, allowEmptyStem: blank != nil) {
        case .failure(let why): return .failure(why)
        case .success(var d):
            if blank != nil, !d.kind.isChoice { return .failure("a cloze question is a choice question; give its options") }
            d.payload.passage = i.passage
            d.payload.blank = blank
            if d.number.isEmpty, let blank { d.number = blank }
            return .success(d)
        }
    }

    private static func validateBody(_ i: ExerciseInput, seq: Int, allowEmptyStem: Bool) -> Result<ExerciseDraft, Rejected> {
        let stem = (i.stem ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stem.isEmpty || allowEmptyStem else { return .failure("stem is empty") }
        let figure = i.figure ?? false
        // 题型：写了按写的；没写时给了空 → 填空，否则按选择题（由答案几个字母推单选 / 多选）
        var declared: ExerciseKind?
        if let t = i.type, !t.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let k = ExerciseKind(wire: t) else {
                return .failure("type must be \"single\", \"multiple\", \"fill\" or \"subjective\"")
            }
            declared = k
        } else if i.blanks != nil {
            declared = .fill
        }
        if let k = declared, !k.isChoice { return validateFree(i, kind: k, stem: stem, figure: figure, seq: seq) }
        if i.blanks != nil { return .failure("blanks are only for fill questions") }
        if i.userBlanks != nil { return .failure("user_blanks is only for fill questions") }
        guard i.options.count >= 2 else { return .failure("a choice question needs at least 2 options") }
        guard i.options.count <= maxOptions else { return .failure("at most \(maxOptions) options (A–H)") }
        var options: [ExerciseOption] = []
        for (n, o) in i.options.enumerated() {
            guard let key = normalizeKey(o.key ?? "") else {
                return .failure("option \(n + 1) has an invalid key '\(o.key ?? "")'; use a single letter A–H")
            }
            guard !options.contains(where: { $0.key == key }) else { return .failure("duplicate option key \(key)") }
            let text = (o.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            // 选项本身是图（函数图像那种）时文字可以空，但题必须标 figure，练习时才会把原题截图摆出来
            guard !text.isEmpty || figure else {
                return .failure("option \(key) has no text; if the options are pictures, set figure to true")
            }
            options.append(ExerciseOption(key: key, text: text))
        }
        var answer: [String] = []
        if let raw = i.answer, !raw.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let a = parseAnswer(raw), !a.isEmpty else {
                return .failure("answer '\(raw)' must be option letters such as \"B\" or \"AC\"")
            }
            let keys = Set(options.map(\.key))
            if let bad = a.first(where: { !keys.contains($0) }) {
                return .failure("answer key \(bad) is not one of the options")
            }
            answer = a.sorted()
        }
        let kind = declared ?? (answer.count > 1 ? .multiple : .single)
        if kind == .single && answer.count > 1 {
            return .failure("a single-choice question has exactly one answer; got \(answer.joined())")
        }
        let source: String?
        switch answerSource(i, hasAnswer: !answer.isEmpty) {
        case .failure(let why): return .failure(why)
        case .success(let s): source = s
        }
        let region: [Double]?
        switch validRegion(i.region) {
        case .failure(let why): return .failure(why)
        case .success(let r): region = r
        }
        let next: [[Double]]?
        switch validNext(i.nextRegions, region: region) {
        case .failure(let why): return .failure(why)
        case .success(let n): next = n
        }
        let skip: [Int]?
        switch validSkip(i.skipPages, region: region, next: next) {
        case .failure(let why): return .failure(why)
        case .success(let k): skip = k
        }
        // 书上的作答：只认得选项字母；单选题圈了两个也照收（那就是用户当时的作答，判错）
        var userAnswer: [String]?
        if let raw = i.userAnswer {
            if raw.trimmingCharacters(in: .whitespaces).isEmpty {
                userAnswer = []
            } else {
                guard let a = parseAnswer(raw), !a.isEmpty else {
                    return .failure("user_answer '\(raw)' must be option letters such as \"B\" or \"AC\"")
                }
                let keys = Set(options.map(\.key))
                if let bad = a.first(where: { !keys.contains($0) }) {
                    return .failure("user_answer key \(bad) is not one of the options")
                }
                userAnswer = a.sorted()
            }
        }
        let payload = ExercisePayload(stem: stem, options: options, answer: answer, answerSource: source,
                                      explanation: cleanExplanation(i.explanation), region: region, figure: figure,
                                      nextRegions: next, skipPages: skip)
        return .success(ExerciseDraft(page: i.page, seq: seq, kind: kind,
                                      number: (i.number ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                                      section: (i.section ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                                      payload: payload, chapter: i.chapter.map(ExerciseChapter.clean),
                                      userAnswer: userAnswer, tags: i.tags.map(ExerciseTag.clean)))
    }

    /// 填空 / 主观题（`EXERCISE-PLAN.md §11.1`）：没有选项。填空的参考答案在 `blanks[].answer`（要么每空都给、要么都不给），
    /// 主观题的参考答案在 `answer`（正文）。书上的作答：填空 `user_blanks`、主观题 `user_answer`（Agent 转写的文字）。
    private static func validateFree(_ i: ExerciseInput, kind: ExerciseKind, stem: String, figure: Bool,
                                     seq: Int) -> Result<ExerciseDraft, Rejected> {
        guard i.options.isEmpty else {
            return .failure("a \(kind.wireName) question has no options; leave options out")
        }
        func trim(_ s: String?) -> String { (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        var answer: [String] = []
        var blanks: Int?
        var accept: [[String]]?
        var user: ExerciseResponse?
        if kind == .fill {
            guard let list = i.blanks, !list.isEmpty else {
                return .failure("a fill question needs blanks: one entry per blank in order, e.g. [{\"answer\": \"2\"}, {\"answer\": \"$\\\\frac{1}{2}$\"}]; leave answer out if unknown")
            }
            guard list.count <= maxBlanks else { return .failure("at most \(maxBlanks) blanks") }
            guard trim(i.answer).isEmpty else {
                return .failure("for a fill question put each blank's answer in blanks[].answer, not in answer")
            }
            guard trim(i.userAnswer).isEmpty else {
                return .failure("for a fill question put what the user wrote in user_blanks (one string per blank)")
            }
            let given = list.map { trim($0.answer) }
            let known = given.filter { !$0.isEmpty }.count
            guard known == 0 || known == list.count else {
                return .failure("give an answer for every blank or for none (\(known) of \(list.count) given)")
            }
            blanks = list.count
            if known > 0 {
                answer = given
                let extra = zip(list, given).map { b, a in
                    b.accept.map { trim($0) }.filter { !$0.isEmpty && $0 != a }
                }
                accept = extra.contains { !$0.isEmpty } ? extra : nil
            } else if list.contains(where: { !$0.accept.isEmpty }) {
                return .failure("blanks[].accept needs blanks[].answer")
            }
            if let ub = i.userBlanks {
                let t = ub.map { trim($0) }
                if t.allSatisfy(\.isEmpty) {
                    user = ExerciseResponse()          // 全空 = 撤掉
                } else {
                    guard t.count == list.count else {
                        return .failure("user_blanks has \(t.count) entries but the question has \(list.count) blanks")
                    }
                    user = ExerciseResponse(blanks: t)
                }
            }
        } else {
            if i.blanks != nil { return .failure("blanks are only for fill questions") }
            if i.userBlanks != nil { return .failure("user_blanks is only for fill questions; use user_answer") }
            let a = trim(i.answer)
            if !a.isEmpty { answer = [a] }
            if let raw = i.userAnswer { user = ExerciseResponse(text: trim(raw)) }   // 空 = 撤掉
        }
        let source: String?
        switch answerSource(i, hasAnswer: !answer.isEmpty) {
        case .failure(let why): return .failure(why)
        case .success(let s): source = s
        }
        let region: [Double]?
        switch validRegion(i.region) {
        case .failure(let why): return .failure(why)
        case .success(let r): region = r
        }
        let next: [[Double]]?
        switch validNext(i.nextRegions, region: region) {
        case .failure(let why): return .failure(why)
        case .success(let n): next = n
        }
        let skip: [Int]?
        switch validSkip(i.skipPages, region: region, next: next) {
        case .failure(let why): return .failure(why)
        case .success(let k): skip = k
        }
        let payload = ExercisePayload(stem: stem, options: [], answer: answer, answerSource: source,
                                      explanation: cleanExplanation(i.explanation), region: region, figure: figure,
                                      blanks: blanks, accept: accept, nextRegions: next, skipPages: skip)
        return .success(ExerciseDraft(page: i.page, seq: seq, kind: kind, number: trim(i.number), section: trim(i.section),
                                      payload: payload, chapter: i.chapter.map(ExerciseChapter.clean),
                                      userResponse: user, tags: i.tags.map(ExerciseTag.clean)))
    }

    private static func answerSource(_ i: ExerciseInput, hasAnswer: Bool) -> Result<String?, Rejected> {
        guard hasAnswer else { return .success(nil) }
        guard let s = i.answerSource, let src = ExerciseAnswerSource(rawValue: s.lowercased()) else {
            return .failure("answer_source is required with answer: \"book\" if the answer is printed in the document, \"agent\" if you worked it out")
        }
        return .success(src.rawValue)
    }

    private static func validRegion(_ r: [Double]?) -> Result<[Double]?, Rejected> {
        guard let r else { return .success(nil) }
        guard ExerciseRegion.isValid(r) else {
            return .failure("region must be [x, y, w, h] with values 0–1 (top-left origin) and w, h > 0")
        }
        return .success(r)
    }

    /// 跨页的题后面几页的框（`EXERCISE-PLAN.md §26`）。空数组 = 不跨页。越没越过最后一页由调用方查（这里不知道页数）。
    private static func validNext(_ n: [[Double]]?, region: [Double]?) -> Result<[[Double]]?, Rejected> {
        guard let n, !n.isEmpty else { return .success(nil) }
        guard region != nil else {
            return .failure("next_regions needs region: the box around the part of the question on its own page")
        }
        guard n.count <= ExerciseRegion.maxNextPages else {
            return .failure("next_regions covers at most \(ExerciseRegion.maxNextPages) following pages")
        }
        guard n.allSatisfy(ExerciseRegion.isValid) else {
            return .failure("each box in next_regions must be [x, y, w, h] with values 0–1 (top-left origin) and w, h > 0")
        }
        return .success(n)
    }

    /// 不进原题图的页（§30）：偏移 0 = 起始页，至多到最后一个 `next_regions`；不能全跳过。空数组 = 每页都显示。
    private static func validSkip(_ k: [Int]?, region: [Double]?, next: [[Double]]?) -> Result<[Int]?, Rejected> {
        guard let k, !k.isEmpty else { return .success(nil) }
        guard region != nil else { return .failure("skip_pages needs region") }
        let pages = 1 + (next?.count ?? 0)
        guard k.allSatisfy({ $0 >= 0 && $0 < pages }) else {
            return .failure("skip_pages entries are offsets from page: 0 = the question's own page, 1…\(pages - 1) = the pages in next_regions")
        }
        guard Set(k).count < pages else { return .failure("skip_pages cannot skip every page") }
        return .success(ExerciseRegion.cleanSkip(k, pages: pages))
    }

    private static func cleanExplanation(_ s: String?) -> String? {
        let t = s?.trimmingCharacters(in: .whitespacesAndNewlines)
        return t?.isEmpty == false ? t : nil
    }

    /// `update_exercises` 的起点：把已有的一道题还原成输入，覆盖给出的字段后再整题走一遍 `validate`。
    public static func input(from e: Exercise) -> ExerciseInput {
        var i = ExerciseInput(page: e.page, type: e.kind.wireName, number: e.number, section: e.section,
                              stem: e.payload.stem, options: e.payload.options.map { (key: $0.key, text: $0.text) },
                              answer: e.kind.isChoice ? e.payload.answer.joined() : e.referenceText,
                              answerSource: e.payload.answerSource,
                              explanation: e.payload.explanation, region: e.payload.region, figure: e.payload.figure,
                              chapter: e.chapter)
        i.tags = e.tags
        i.nextRegions = e.payload.nextRegions
        i.skipPages = e.payload.skipPages
        if e.kind == .fill { i.blanks = blankInputs(of: e) }
        i.passage = e.payload.passage
        i.blank = e.payload.blank
        return i
    }

    /// 一道填空题现有的空，还原成输入的形状（参考答案 + 另外认可的写法）。
    public static func blankInputs(of e: Exercise) -> [(answer: String?, accept: [String])] {
        (0..<e.blankCount).map { k in
            (answer: e.payload.answer.indices.contains(k) ? e.payload.answer[k] : nil,
             accept: e.payload.accept.flatMap { $0.indices.contains(k) ? $0[k] : nil } ?? [])
        }
    }

    /// 题干规整（去掉全部空白）：没有题号时拿它认「同一道题」。
    static func normalizedStem(_ s: String) -> String { s.filter { !$0.isWhitespace } }

    /// 在同一篇同一页已有的题里找「同一道」（`EXERCISE-PLAN.md §2.1`）：
    /// 有题号 → 章节 + 题号相同；没题号 → 规整后的题干相同。
    public static func match(_ d: ExerciseDraft, in existing: [LibExercise]) -> LibExercise? {
        if !d.number.isEmpty {
            return existing.first { $0.number == d.number && $0.section == d.section }
        }
        let key = normalizedStem(d.payload.stem)
        return existing.first { row in
            row.number.isEmpty
                && (try? JSONDecoder().decode(ExercisePayload.self, from: row.payload))
                    .map { normalizedStem($0.stem) == key } == true
        }
    }
}
