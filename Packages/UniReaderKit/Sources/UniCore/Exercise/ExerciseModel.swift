import Foundation
import UniStore

/// 习题模型（`EXERCISE-PLAN.md`）：题型、payload 编解码、文章与高亮、原题框、`Exercise` 本身（判题、作答回看、续做位置）。
/// 同目录按职责分文件：作答 `ExerciseResponse`、导入 `ExerciseImport`、侧栏的数 `ExerciseSummary`、章节 `ExerciseChapter`、
/// 分组 `ExerciseGroupNode`、范围与筛选 `ExerciseScope`（清理方案 T13 拆，原来一个 `Exercise.swift` 1700 多行）。

/// 题型（`exercise.kind`）。2 留给以后的判断题；3 填空 / 4 主观题 2026-10-13 加（`EXERCISE-PLAN.md §11`）。
/// 不认识的值（以后的新题型）各端都跳过那一行，所以只许往后加。
public enum ExerciseKind: Int, CaseIterable {
    case single = 0
    case multiple = 1
    case fill = 3
    case subjective = 4

    /// MCP 里的写法（对模型最不容易写错的英文词）。
    public var wireName: String {
        switch self {
        case .single: return "single"
        case .multiple: return "multiple"
        case .fill: return "fill"
        case .subjective: return "subjective"
        }
    }
    public init?(wire: String) {
        switch wire.trimmingCharacters(in: .whitespaces).lowercased() {
        case "single": self = .single
        case "multiple": self = .multiple
        case "fill": self = .fill
        case "subjective": self = .subjective
        default: return nil
        }
    }

    /// 选择题（单选 / 多选）：点选项作答、程序判对错。
    public var isChoice: Bool { self == .single || self == .multiple }
}

/// 答案从哪来：书上印的，还是 Agent 自己解的（后者练习时要明说「未经核对」）。
public enum ExerciseAnswerSource: String {
    case book
    case agent
}

public struct ExerciseOption: Codable, Equatable {
    public var key: String
    public var text: String

    public init(key: String, text: String) {
        self.key = key
        self.text = text
    }
}

/// `exercise.payload` 的 JSON（键 snake_case；新键一律可选、`decodeIfPresent`，老行不迁移）。
public struct ExercisePayload: Codable, Equatable {
    public var stem: String
    public var options: [ExerciseOption]
    /// 答案（空 = 还没有）：选择题 = 正确选项的键；填空题 = 每空一个参考答案（按空的先后）；
    /// 主观题 = 恰一个元素，参考答案正文（Markdown + 公式）。
    public var answer: [String]
    /// `book` / `agent`；没有答案时为 nil。
    public var answerSource: String?
    public var explanation: String?
    /// 题目在页上的框 `[x, y, w, h]`（归一化 0~1、左上原点）。
    public var region: [Double]?
    /// 跨页的题：后面几页上各一个框（第 k 个 = `page + 1 + k` 页），同 `region` 的口径；nil = 不跨页。
    /// 只在有 `region` 时才有意义（`ExerciseRegion`，`EXERCISE-PLAN.md §26`）。老版本不认这个键 → 只显示第一段。
    public var nextRegions: [[Double]]?
    /// 这几页不进原题图（从 `page` 起的偏移：0 = 题目所在页，1 = 下一页…；升序、不重复、不能全跳过）。
    /// 用户 2026-11-14：「不支持只设置后面某一页」——题目记在第 N 页、要看的却只在第 N+1 页那块时用。
    /// 只在有 `region` 时才有意义；老版本不认这个键 → 照旧每页都显示（`EXERCISE-PLAN.md §30`）。
    public var skipPages: [Int]?
    /// 带图 / 表：练习时默认显示原题截图。
    public var figure: Bool
    /// 填空题有几个空（只有填空题有；没答案时靠它知道摆几个输入框）。
    public var blanks: Int?
    /// 填空题每空**另外**认可的写法（与 `answer` 等长；没有就不写这个键）。判题时参考答案和这些都算对。
    public var accept: [[String]]?
    /// 阅读理解 / 完形填空：这道题属于哪篇文章（同一篇的几道题各带一份相同的，`EXERCISE-PLAN.md §32`）。
    /// 老版本不认这个键 → 当普通题显示（看不到文章）。
    public var passage: ExercisePassage?
    /// 完形填空：这道题填文章里的哪一空（文章里写成 `{{21}}` 的那个 `21`）。只有完形填空有。
    public var blank: String?

    public init(stem: String, options: [ExerciseOption], answer: [String] = [], answerSource: String? = nil,
         explanation: String? = nil, region: [Double]? = nil, figure: Bool = false,
         blanks: Int? = nil, accept: [[String]]? = nil, nextRegions: [[Double]]? = nil, skipPages: [Int]? = nil) {
        self.stem = stem; self.options = options; self.answer = answer; self.answerSource = answerSource
        self.explanation = explanation; self.region = region; self.figure = figure
        self.blanks = blanks; self.accept = accept; self.nextRegions = nextRegions
        self.skipPages = region == nil ? nil : ExerciseRegion.cleanSkip(skipPages, pages: 1 + (nextRegions?.count ?? 0))
    }

    enum CodingKeys: String, CodingKey {
        case stem, options, answer, explanation, region, figure, blanks, accept
        case answerSource = "answer_source"
        case nextRegions = "next_regions"
        case skipPages = "skip_pages"
        case passage, blank
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        stem = try c.decodeIfPresent(String.self, forKey: .stem) ?? ""
        options = try c.decodeIfPresent([ExerciseOption].self, forKey: .options) ?? []
        answer = try c.decodeIfPresent([String].self, forKey: .answer) ?? []
        answerSource = try c.decodeIfPresent(String.self, forKey: .answerSource)
        explanation = try c.decodeIfPresent(String.self, forKey: .explanation)
        region = try c.decodeIfPresent([Double].self, forKey: .region)
        // 坏了 / 不合格就当不跨页（不连累整道题读不出来）
        nextRegions = ExerciseRegion.cleanNext((try? c.decodeIfPresent([[Double]].self, forKey: .nextRegions)) ?? nil)
        skipPages = region == nil ? nil
            : ExerciseRegion.cleanSkip((try? c.decodeIfPresent([Int].self, forKey: .skipPages)) ?? nil,
                                       pages: 1 + (nextRegions?.count ?? 0))
        figure = try c.decodeIfPresent(Bool.self, forKey: .figure) ?? false
        blanks = try c.decodeIfPresent(Int.self, forKey: .blanks)
        accept = try c.decodeIfPresent([[String]].self, forKey: .accept)
        // 文章坏了就当没有（不连累整道题读不出来）
        passage = (try? c.decodeIfPresent(ExercisePassage.self, forKey: .passage)) ?? nil
        blank = passage?.kind == .cloze ? (try? c.decodeIfPresent(String.self, forKey: .blank)) ?? nil : nil
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(stem, forKey: .stem)
        try c.encode(options, forKey: .options)
        try c.encode(answer, forKey: .answer)
        try c.encodeIfPresent(answerSource, forKey: .answerSource)
        try c.encodeIfPresent(explanation, forKey: .explanation)
        try c.encodeIfPresent(region, forKey: .region)
        if region != nil, let n = nextRegions, !n.isEmpty { try c.encode(n, forKey: .nextRegions) }
        if region != nil, let k = skipPages, !k.isEmpty { try c.encode(k, forKey: .skipPages) }
        if figure { try c.encode(true, forKey: .figure) }
        try c.encodeIfPresent(blanks, forKey: .blanks)
        if let accept, accept.contains(where: { !$0.isEmpty }) { try c.encode(accept, forKey: .accept) }
        try c.encodeIfPresent(passage, forKey: .passage)
        if passage?.kind == .cloze { try c.encodeIfPresent(blank, forKey: .blank) }
    }

    /// 编码失败（原题框里混进 NaN / 无穷这类 JSON 写不了的数）就抛错。🔴 别兜底成 `"{}"`：那会把整道题写空（清理方案 P0-33）。
    public func data() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try e.encode(self)
    }
}

/// 阅读理解 / 完形填空的文章（`EXERCISE-PLAN.md §32`）。同一篇的几道题各带一份相同的（`payload.passage`），
/// 按 `(document_id, id)` 认是不是同一篇；练习时文章在左、题目在右，同一篇的题之间翻页文章不动。
/// 完形填空的空在正文里写成 `{{21}}`（花括号里是书上印的空号），每空一道单选题（`payload.blank` 指向它）。
public struct ExercisePassage: Codable, Equatable {
    public enum Kind: String { case reading, cloze }
    /// Agent 给的名字（同一篇文档里认同一篇文章用），如 `"2019-text1"`。
    public var id: String
    /// `reading` / `cloze`（不认识的按 `reading`）。
    public var type: String
    public var title: String?
    /// 正文（Markdown；完形填空的空写成 `{{21}}`）。
    public var text: String

    public var kind: Kind { Kind(rawValue: type) ?? .reading }

    /// 正文里的空：`{{21}}`、`{{ 21 }}`（花括号里 1~8 个非空白字符）。
    static let blankPattern = try! NSRegularExpression(pattern: #"\{\{\s*([^{}\s]{1,8})\s*\}\}"#)

    /// 正文里出现的空号，按出现的先后（不去重）。
    var blankKeys: [String] {
        let ns = text as NSString
        return Self.blankPattern.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range(at: 1)) }
    }

    /// 显示用：空号的样子 `(21)`（括号里用窄的不换行空格，正文里不会撞上同样的字，高亮当前那一空靠它找）。
    public static func blankLabel(_ key: String) -> String { "(\u{202F}\(key)\u{202F})" }
    /// 点了空号的链接（`exblank:21`）。
    static let blankScheme = "exblank"

    /// 显示用的正文：每个 `{{21}}` 换成可点的空号；`filled` 里有的空号后面接上填的词（完形填空做过的空）。
    public func displayText(filled: [String: String] = [:]) -> String {
        guard kind == .cloze else { return text }
        let ns = text as NSString
        var out = ""
        var last = 0
        for m in Self.blankPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let key = ns.substring(with: m.range(at: 1))
            var label = Self.blankLabel(key)
            if let w = filled[key], !w.isEmpty {
                label += " " + w.replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
                    .replacingOccurrences(of: "\n", with: " ")
            }
            let target = key.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? key
            out += "[**\(label)**](\(Self.blankScheme):\(target))"
            last = NSMaxRange(m.range)
        }
        out += ns.substring(from: last)
        return out
    }

    /// 平板模式2 用（线格式只有题干一栏，`EXERCISE-PLAN.md §32.5`）：文章 + 分隔线 + 题干拼成一段，
    /// 完形填空的空号写成粗体 `(21)`，当前这一空再用 `==…==` 标出来。
    func inlined(into stem: String, current blank: String?) -> String {
        var body = text
        if kind == .cloze {
            let ns = text as NSString
            var out = ""
            var last = 0
            for m in Self.blankPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let key = ns.substring(with: m.range(at: 1))
                out += key == blank ? "==**(\(key))**==" : "**(\(key))**"
                last = NSMaxRange(m.range)
            }
            body = out + ns.substring(from: last)
        }
        let head = title.map { "**\($0)**\n\n" } ?? ""
        let tail = stem.trimmingCharacters(in: .whitespacesAndNewlines)
        return head + body + (tail.isEmpty ? "" : "\n\n---\n\n" + tail)
    }

    /// 点了的链接是不是空号，是哪一空。
    public static func blankKey(fromLink link: Any) -> String? {
        let s = (link as? URL)?.absoluteString ?? (link as? String) ?? ""
        let prefix = blankScheme + ":"
        guard s.hasPrefix(prefix) else { return nil }
        return String(s.dropFirst(prefix.count)).removingPercentEncoding
    }
}

/// 用户在题目上划的一处高亮（v27 `exercise.marks`，`EXERCISE-PLAN.md §32`）。判完才能划、才显示；
/// 「再做一次」时藏起来，这一次判完照旧显示。按**显示出来的文字**记：哪一块（`field`）、哪几个字（`text`）、
/// 是这一块里第几处同样的字（`nth`，0 起）——不记字符位置，题目重导后只要那几个字还在就还能找到。
public struct ExerciseMark: Codable, Equatable, Hashable {
    /// `stem` 题干 / `passage` 文章 / `option:A` 某个选项。
    public var field: String
    public var text: String
    public var nth: Int

    public static let stem = "stem"
    public static let passage = "passage"
    public static func option(_ key: String) -> String { "option:" + key }

    /// 至多存这么多处、每处这么长（再多就是误操作了）。
    static let maxCount = 200
    static let maxLength = 2000

    public static func decode(_ s: String) -> [ExerciseMark] {
        guard !s.isEmpty, let list = try? JSONDecoder().decode([ExerciseMark].self, from: Data(s.utf8)) else { return [] }
        return clean(list)
    }

    public static func encode(_ marks: [ExerciseMark]) -> String {
        let list = clean(marks)
        guard !list.isEmpty else { return "" }
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? e.encode(list)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    /// 去掉空的 / 太长的 / 重复的，留先写的；超过上限的丢掉后面的。
    public static func clean(_ marks: [ExerciseMark]) -> [ExerciseMark] {
        var seen = Set<ExerciseMark>()
        var out: [ExerciseMark] = []
        for m in marks where !m.field.isEmpty && !m.text.isEmpty && m.text.count <= maxLength && m.nth >= 0 {
            if seen.insert(m).inserted { out.append(m) }
            if out.count >= maxCount { break }
        }
        return out
    }

    /// `text` 在 `plain` 里第 `nth` 处的位置（UTF-16）；找不到 → nil。
    public static func locate(_ text: String, nth: Int, in plain: String) -> NSRange? {
        let ns = plain as NSString
        var from = 0
        var k = 0
        while from < ns.length {
            let r = ns.range(of: text, range: NSRange(location: from, length: ns.length - from))
            guard r.location != NSNotFound else { return nil }
            if k == nth { return r }
            k += 1
            from = r.location + 1
        }
        return nil
    }

    /// 在 `plain` 里 `range` 那一段记成一处高亮：数一数它前面有几处同样的字。
    public static func make(field: String, range: NSRange, in plain: String) -> ExerciseMark? {
        let ns = plain as NSString
        guard range.length > 0, NSMaxRange(range) <= ns.length else { return nil }
        let text = ns.substring(with: range)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        var nth = 0
        var from = 0
        while true {
            let r = ns.range(of: text, range: NSRange(location: from, length: ns.length - from))
            guard r.location != NSNotFound, r.location < range.location else { break }
            nth += 1
            from = r.location + 1
        }
        return ExerciseMark(field: field, text: text, nth: nth)
    }
}

/// 原题框的规则（`EXERCISE-PLAN.md §25 / §26`）：一个框 = `[x, y, w, h]`，归一化 0~1、左上原点、宽高 > 0。
/// 跨页的题在 `region`（起始页那一块）之外再带 `next_regions`：后面每页一个框，按页的先后，至多 `maxNextPages` 页。
public enum ExerciseRegion {
    /// 一道题最多往后接几页（连起始页共 4 页）。
    public static let maxNextPages = 3

    public static func isValid(_ r: [Double]) -> Bool {
        r.count == 4 && r.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 } && r[2] > 0 && r[3] > 0
    }

    /// 读库时用：截到第一个不合格的框之前、至多 `maxNextPages` 个；一个都不剩 → nil。
    static func cleanNext(_ n: [[Double]]?) -> [[Double]]? {
        guard let n else { return nil }
        var out: [[Double]] = []
        for r in n.prefix(maxNextPages) {
            guard isValid(r) else { break }
            out.append(r)
        }
        return out.isEmpty ? nil : out
    }

    /// `skip_pages` 规整：只留 0..<pages 里的、升序去重；全跳过了（一页都不剩）或一个不剩 → nil。
    public static func cleanSkip(_ k: [Int]?, pages: Int) -> [Int]? {
        guard let k else { return nil }
        let out = Array(Set(k.filter { $0 >= 0 && $0 < pages })).sorted()
        return out.isEmpty || out.count >= pages ? nil : out
    }

    /// 留四位小数（App 里拖出来的框，别存一长串）。
    public static func rounded(_ r: [Double]) -> [Double] { r.map { ($0 * 10_000).rounded() / 10_000 } }

    /// 后面几页越过了最后一页（`page` 0 起）。
    static func runsPastEnd(page: Int, next: [[Double]]?, pageCount: Int) -> Bool {
        page + (next?.count ?? 0) >= pageCount
    }

    /// 原题框一处校验（导入 / 改题 / App 里拖框都走这里，清理方案 T13；原来三处规则不一）：
    /// - `region`：`[x, y, w, h]`，0~1、宽高 > 0；
    /// - `next`（空数组 = 不跨页）：要有 `region`，至多 `maxNextPages` 个，每个同上；给了页码与页数时不能越过最后一页；
    /// - `skip`（空数组 = 每页都显示）：要有 `region`，偏移 0…后面几页的个数，不能全跳过；结果升序去重。
    /// 返回规整后的三样；不合规抛出一句英文原因（给模型看）。
    public static func validate(region: [Double]?, next: [[Double]]?, skip: [Int]?,
                                page: Int? = nil, pageCount: Int? = nil) throws(ExerciseImport.Rejected)
    -> (region: [Double]?, next: [[Double]]?, skip: [Int]?) {
        if let region, !isValid(region) {
            throw "region must be [x, y, w, h] with values 0–1 (top-left origin) and w, h > 0"
        }
        var n: [[Double]]?
        if let next, !next.isEmpty {
            guard region != nil else { throw "next_regions needs region: the box around the part of the question on its own page" }
            guard next.count <= maxNextPages else { throw "next_regions covers at most \(maxNextPages) following pages" }
            guard next.allSatisfy(isValid) else {
                throw "each box in next_regions must be [x, y, w, h] with values 0–1 (top-left origin) and w, h > 0"
            }
            if let page, let pageCount, pageCount > 0, runsPastEnd(page: page, next: next, pageCount: pageCount) {
                throw "next_regions runs past the last page (the document has \(pageCount) pages)"
            }
            n = next
        }
        var k: [Int]?
        if let skip, !skip.isEmpty {
            guard region != nil else { throw "skip_pages needs region" }
            let pages = 1 + (n?.count ?? 0)
            guard skip.allSatisfy({ $0 >= 0 && $0 < pages }) else {
                throw "skip_pages entries are offsets from page: 0 = the question's own page, 1…\(pages - 1) = the pages in next_regions"
            }
            guard Set(skip).count < pages else { throw "skip_pages cannot skip every page" }
            k = cleanSkip(skip, pages: pages)
        }
        return (region, n, k)
    }
}

/// 一道题（App 层）：库行 + 解码后的 payload。
public struct Exercise: Identifiable, Equatable {
    public var id: String
    public var documentId: String?
    /// 0 起。
    public var page: Int?
    public var seq: Int
    public var kind: ExerciseKind
    public var number: String
    public var section: String
    public var payload: ExercisePayload
    public var starred: Bool
    public var wrong: Bool
    public var source: String
    public var createdAt: Date
    public var updatedAt: Date
    /// 所属章节：目录里的路径（顶层 → 最深一级），空 = 没设（`EXERCISE-PLAN.md §2.3`）。
    public var chapter: [String]
    /// 用户给这道题写的笔记（Markdown + `$…$`），空 = 没写（v22，`EXERCISE-PLAN.md §12`）。
    public var note: String
    /// 题目标签（v24，自由添加：真题 / 模拟 …）；已规整（`ExerciseTag.clean`），空 = 没有。
    public var tags: [String]
    /// 用户划的高亮（v27，`EXERCISE-PLAN.md §32`）。
    public var marks: [ExerciseMark] = []

    /// 库行解码。payload 坏了 / 题型不认识（以后的新题型）→ nil，调用方跳过这一行。
    public init?(row: LibExercise) {
        guard let kind = ExerciseKind(rawValue: row.kind),
              let p = try? JSONDecoder().decode(ExercisePayload.self, from: row.payload) else { return nil }
        id = row.id; documentId = row.documentId; page = row.page; seq = row.seq
        self.kind = kind; number = row.number; section = row.section; payload = p
        starred = row.starred; wrong = row.wrong; source = row.source
        createdAt = row.createdAt; updatedAt = row.updatedAt
        chapter = row.chapter; note = row.note; tags = row.tags
        marks = ExerciseMark.decode(row.marks)
    }

    public func toRow() throws -> LibExercise {
        LibExercise(id: id, documentId: documentId, page: page, seq: seq, kind: kind.rawValue,
                    number: number, section: section, payload: try payload.data(),
                    starred: starred, wrong: wrong, source: source, createdAt: createdAt, updatedAt: updatedAt,
                    chapter: chapter, note: note, tags: tags, marks: ExerciseMark.encode(marks))
    }

    /// 看原题要渲的几段（`EXERCISE-PLAN.md §26`）：起始页那一块，跨页的题再接后面几页各一块，从上到下拼成一张图。
    /// 没有框 = 起始页整页一段（`region` 为 nil）。给了 `pageCount` 就去掉越过最后一页的。没页码 → 空。
    /// `skip_pages` 里的页不出（§30）；全被越界去掉时退回起始页那一块，总有一段。
    public func originalSlices(pageCount: Int? = nil) -> [(page: Int, region: [Double]?)] {
        guard let p = page else { return [] }
        guard let r = payload.region else { return [(p, nil)] }
        let skip = Set(payload.skipPages ?? [])
        var all: [(page: Int, region: [Double]?)] = [(p, r)]
        for (k, n) in (payload.nextRegions ?? []).enumerated() {
            let q = p + 1 + k
            if let c = pageCount, q >= c { break }
            all.append((q, n))
        }
        let out = all.enumerated().filter { !skip.contains($0.offset) }.map(\.element)
        return out.isEmpty ? [all[0]] : out
    }

    /// 原题图从第几页起（0 起；跳过了起始页时比 `page` 大）。
    public var firstPage: Int? { originalSlices().first?.page }
    /// 原题图印到第几页为止（0 起；不跨页 = `page`）。
    public var lastPage: Int? { originalSlices().last?.page }

    public var hasAnswer: Bool { payload.answer.contains { !$0.isEmpty } }
    public var answerFromAgent: Bool { hasAnswer && payload.answerSource == ExerciseAnswerSource.agent.rawValue }

    /// 判题：选中的键与答案**完全相同**才算对（多选少选、多选都算错）。没有答案 → nil（没法判）。
    /// 只管选择题；填空 / 主观题走 `autoJudge`。
    public func judge(_ chosen: Set<String>) -> Bool? {
        guard kind.isChoice, hasAnswer else { return nil }
        return chosen == Set(payload.answer)
    }

    /// 作答记录里存的那串：选中的键按字母序拼起来。
    public static func answerString(_ keys: Set<String>) -> String { keys.sorted().joined() }

    // MARK: 填空 / 主观题（`EXERCISE-PLAN.md §11`）

    /// 填空题有几个空（别的题型 0）。
    public var blankCount: Int { kind == .fill ? max(payload.blanks ?? 0, payload.answer.count) : 0 }

    /// 主观题的参考答案（没有 → nil）。
    public var referenceText: String? {
        guard kind == .subjective, let t = payload.answer.first, !t.isEmpty else { return nil }
        return t
    }

    /// 第 `i` 空认可的写法：参考答案 + `accept` 里的（原样，没规整）。
    public func acceptedForms(blank i: Int) -> [String] {
        var out: [String] = []
        if payload.answer.indices.contains(i) { out.append(payload.answer[i]) }
        if let a = payload.accept, a.indices.contains(i) { out += a[i] }
        return out.filter { !$0.isEmpty }
    }

    /// 填空每一空对不对得上参考答案（规整后一字不差，`normalizeBlank`）。没有答案的空 = false。
    public func blankMatches(_ blanks: [String]) -> [Bool] {
        (0..<blankCount).map { i in
            let mine = blanks.indices.contains(i) ? Self.normalizeBlank(blanks[i]) : ""
            return !mine.isEmpty && acceptedForms(blank: i).contains { Self.normalizeBlank($0) == mine }
        }
    }

    /// 程序判题（用户 2026-10-13 定）：选择题同 `judge`；填空题**每空都对得上才判对**，有对不上的（或写在画板上的）
    /// 交给人判——`1/2` 和 `0.5` 这类等价写法程序认不出，所以不直接判错；主观题一律 nil（自己判 / Agent 判）。
    public func autoJudge(_ r: ExerciseResponse) -> Bool? {
        switch kind {
        case .single, .multiple: return judge(r.keys)
        case .fill:
            guard hasAnswer, blankCount > 0 else { return nil }
            return blankMatches(r.blanks).allSatisfy { $0 } ? true : nil
        case .subjective: return nil
        }
    }

    /// 填空比对前的规整：全角转半角（NFKC）、去掉 `$` 和全部空白、几个只管排版的 LaTeX 写法、句末标点。
    /// 只做「肯定等价」的变换——宁可没认出来交给人判，也不能把错的判成对。
    static func normalizeBlank(_ s: String) -> String {
        var t = s.precomposedStringWithCompatibilityMapping
        for (a, b) in [("\\dfrac", "\\frac"), ("\\tfrac", "\\frac"), ("\\left", ""), ("\\right", ""),
                       ("\\,", ""), ("\\;", ""), ("\\!", ""), ("\\ ", ""), ("$", "")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        t = t.filter { !$0.isWhitespace }
        while let last = t.last, "。.，,；;".contains(last) { t.removeLast() }
        return t
    }

    /// 以前的作答从哪来。
    public enum Earlier: Equatable {
        /// 在 App 里练的最近一次（带时间）。
        case practiced(Date?)
        /// 书上的作答（高亮 / 手写认出来的）。
        case book
    }

    /// 以前做过的那次（练习页翻到做过的题直接显示它，用户 2026-10-11 定）：App 里练的最近一次优先，
    /// 没练过再拿书上的作答。对错按**现在的**答案现判——答案后来补上 / 改过，库里也已重判，
    /// 这里现判只是保证和选项旁的 ✓ ✗ 对得上。没做过 → nil。
    func earlierAnswer(_ s: ExerciseAttemptStats?) -> (chosen: Set<String>, correct: Bool?, from: Earlier)? {
        guard kind.isChoice else { return nil }
        func keys(_ raw: String?) -> Set<String>? {
            guard let raw, let k = ExerciseImport.parseAnswer(raw), !k.isEmpty else { return nil }
            return Set(k)
        }
        if let k = keys(s?.lastAnswer) { return (k, judge(k), .practiced(s?.lastAt)) }
        if let k = keys(s?.markedAnswer) { return (k, judge(k), .book) }
        return nil
    }

    /// 填空 / 主观题以前做过的那次（规则同 `earlierAnswer`：App 里练的最近一次优先，没有再拿书上的作答）。
    /// 对错**用库里记的**——自己判 / Agent 判的没法现算；程序判的那部分答案一改库里已重判（`rejudgeAttempts`）。
    /// 手写不在这里（统计里不带笔迹），显示时按 `attemptId` 另取。
    func earlierResponse(_ s: ExerciseAttemptStats?)
        -> (response: ExerciseResponse, correct: Bool?, judgedBy: String, attemptId: String, from: Earlier)? {
        guard !kind.isChoice, let s else { return nil }
        if let id = s.lastId, let raw = s.lastAnswer {
            return (ExerciseResponse.decode(kind, answer: raw), s.lastPracticedCorrect, s.lastJudgedBy, id, .practiced(s.lastAt))
        }
        if let id = s.markedId, let raw = s.markedAnswer {
            return (ExerciseResponse.decode(kind, answer: raw), s.markedCorrect, s.markedJudgedBy, id, .book)
        }
        return nil
    }

    /// 上一次的结果是错的（「重做上次做错的」挑的就是这些，用户 2026-10-27 定）：看的是练习页上显示的那次——
    /// App 里练的最近一次，没练过才看书上的作答（`earlierAnswer` / `earlierResponse`）。答对过、后来又做错的也算；
    /// 还没判的（等自己判 / Agent 判、题目没答案）不算错。
    func lastResultWrong(_ s: ExerciseAttemptStats?) -> Bool {
        progress(s) == .wrong
    }

    /// 从链接打开这道题时要不要「当没做过、重新来」（以前的作答先不显示；2026-12-12 用户定）：
    /// 链接里写了 `redo=1` / `redo=0` 就照办；没写 = 错题才重来（在错题本里，或最近一次做错了）。
    public func opensForRedo(_ s: ExerciseAttemptStats?, asked: Bool?) -> Bool {
        asked ?? (wrong || progress(s) == .wrong)
    }

    /// 第一次 / 最近一次作答（MCP `list_exercises`，2026-12-12 Agent 要一眼看出「先错后对」，原来得把全部作答拉下来自己比）。
    /// 第一次 = 书上的作答（有的话：那是在书上先做的；它的时间是导入那一刻，不能按时间排），否则 App 里最早的一次；
    /// 最近一次 = App 里最近的一次，没练过才是书上那条（同练习页「上次作答」）。只做过一次时两个是同一条。
    /// 对错：选择题按**现在的**答案现判（同 `earlierAnswer`，答案改过也对得上），别的用库里记的。`attempts` 老的在前。
    public func attemptEnds(_ attempts: [LibExerciseAttempt]) -> (first: AttemptEnd?, last: AttemptEnd?) {
        let book = attempts.first { $0.source == LibExerciseAttempt.markSource }
        let practice = attempts.filter { $0.source != LibExerciseAttempt.markSource }
        func end(_ a: LibExerciseAttempt?) -> AttemptEnd? {
            guard let a else { return nil }
            var correct = a.correct
            if kind.isChoice { correct = ExerciseImport.parseAnswer(a.answer).flatMap { $0.isEmpty ? nil : judge(Set($0)) } }
            return AttemptEnd(attempt: a, correct: correct, fromBook: a.source == LibExerciseAttempt.markSource)
        }
        return (end(book ?? practice.first), end(practice.last ?? book))
    }

    public struct AttemptEnd: Equatable {
        public var attempt: LibExerciseAttempt
        /// nil = 没法判 / 还没判。
        public var correct: Bool?
        public var fromBook: Bool
    }

    /// 这道题做过没有、做得怎样（关联页 / 笔记里习题链接前的图标，2026-12-12 用户要）。口径同练习页：
    /// 没做过 = 一次作答都没有（书上的作答也算做过，同「只看没做过」）；对错看练习页上显示的那次（`earlierAnswer` / `earlierResponse`）；
    /// 做过但没法判（还没自己判 / Agent 判、题目没答案）= 待判。`.wrong` 与 `lastResultWrong` 是同一件事。
    public func progress(_ s: ExerciseAttemptStats?) -> ExerciseProgress {
        let correct = kind.isChoice ? earlierAnswer(s)?.correct : earlierResponse(s)?.correct
        switch correct {
        case true?: return .right
        case false?: return .wrong
        case nil: return (s?.attempts ?? 0) == 0 ? .notDone : .ungraded
        }
    }

    /// 打开一组题时停在第几道（用户 2026-10-31 定「接着上次做的往下」，`EXERCISE-PLAN.md §13`）：
    /// 先找这一组里**在 App 里最近练过**的那道（`lastAt` 最大；书上的作答不算，它的时间是导入那一刻），
    /// 从它后面找第一道没做过的；后面都做过了，从头找第一道没做过的；全做过（或一道都没练过、也没有没做过的）→ 第 1 题。
    /// 「没做过」同顶栏「只看没做过」（`ExerciseFilter.unanswered`：一次作答都没有，书上的作答也算做过）。
    /// 两道题时间一样时取排在后面的那道。安卓 `Exercise.resumeIndex` 逐条照抄（两端同一个库得出同一道）。
    static func resumeIndex(_ items: [Exercise], stats: [String: ExerciseAttemptStats]) -> Int {
        func undone(_ i: Int) -> Bool { (stats[items[i].id]?.attempts ?? 0) == 0 }
        var last = -1
        var lastAt: Date?
        for (i, e) in items.enumerated() {
            guard let t = stats[e.id]?.lastAt else { continue }
            if lastAt.map({ t >= $0 }) ?? true { last = i; lastAt = t }
        }
        let start = last + 1
        if let i = (start..<items.count).first(where: undone) { return i }
        return (0..<start).first(where: undone) ?? 0
    }

    /// 列表里一行显示的题干：去掉换行、并掉连续空白（公式源码原样留着）。
    /// 完形填空的题通常没有题干：写成「(21) 选项 A / 选项 B …」。
    public var plainStem: String {
        let s = Self.collapse(payload.stem)
        guard s.isEmpty, let b = payload.blank else { return s }
        let opts = payload.options.map { Self.collapse($0.text) }.joined(separator: " / ")
        return "(\(b)) " + opts
    }

    /// 同一篇文章（阅读理解 / 完形填空）的认法：文档 + 文章 id。不属于文章 → nil。
    /// 不关联 PDF 的题按「分组 + 文章 id」认（§33）：两个分组里各有一篇 `p1` 不是同一篇。
    public var passageKey: String? {
        payload.passage.map { (documentId ?? ExerciseScope.looseId + (group ?? "")) + "|" + $0.id }
    }

    /// 这道题归在哪一行底下：那篇 PDF 的 id；不关联 PDF 的题 = `ExerciseScope.looseId`（§33）。
    public var ownerId: String { documentId ?? ExerciseScope.looseId }

    /// 不关联 PDF 的题所在的分组（= 章节路径第一级，§33）；关联着 PDF 的题 / 没分组 → nil。
    public var group: String? { documentId == nil ? chapter.first : nil }

    /// 对外（MCP）的章节路径：不关联 PDF 的题去掉第一级（那是分组名，另给）。
    public var chapterInGroup: [String] { documentId == nil ? Array(chapter.dropFirst()) : chapter }

    /// 不关联 PDF 的题的章节路径：分组名 + 分组里面的小节。没分组（空名字）= 空路径——小节挂不住，一并去掉。
    public static func loosePath(group: String, sub: [String]) -> [String] { group.isEmpty ? [] : [group] + sub }

    /// 解除与 PDF 的关联之后的样子（§33）：进分组 `group`（一般是书名），原来的章节接在分组名后面；
    /// 页码、原题框去掉。题目内容、收藏、错题、笔记、标签、高亮都不动。
    public func detached(group: String) -> Exercise {
        var e = self
        e.chapter = Self.loosePath(group: group, sub: chapter)
        e.documentId = nil
        e.page = nil
        e.payload = payload.detached()
        return e
    }

    /// 不关联 PDF 的题的练习顺序（§33）：按章节路径逐级比名字（同侧栏那棵树的顺序：没页码可排，按名字），
    /// 没分组的排最后；同一节里保持传进来的先后（库里按 `seq` → 建的时间）。
    public static func looseOrdered(_ list: [Exercise]) -> [Exercise] {
        func before(_ a: [String], _ b: [String]) -> Bool? {
            if a == b { return nil }
            if a.isEmpty != b.isEmpty { return b.isEmpty }
            for (x, y) in zip(a, b) where x != y { return x.localizedStandardCompare(y) == .orderedAscending }
            return a.count < b.count
        }
        return list.enumerated().sorted { a, b in
            before(a.element.chapter, b.element.chapter) ?? (a.offset < b.offset)
        }.map(\.element)
    }

    /// 只给一道题时打开哪一组（链接 / MCP `open_exercises`）：它那本书；不关联 PDF 的题 = 它那个分组（没分组的那一行）。
    public var homeScope: ExerciseScope {
        documentId.map { .document($0) } ?? .chapter(ExerciseScope.looseId, group.map { [$0] } ?? [])
    }

    public static func collapse(_ s: String) -> String {
        s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// 题干开头一小段（合成一行，超长加「…」）：链接到这道题的地方显示「题号 + 题干开头」（关联页、MCP `links`，2026-12-12）。
    public func stemPreview(_ length: Int = 30) -> String {
        let s = Self.collapse(payload.stem)
        return s.count > length ? String(s.prefix(length)) + "…" : s
    }
}

/// 一道题做过没有、做得怎样（`Exercise.progress`）。
public enum ExerciseProgress: Equatable, CaseIterable {
    case notDone, right, wrong, ungraded
}
