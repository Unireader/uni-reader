import Foundation

/// MCP `update_exercises` 的一条与它的合并规则（清理方案 T8 / MS D9：原来写在 `MCPFacade.updateExercises` 里，
/// 业务规则在 MCP 层、模块测试只能照着手抄一遍）。
///
/// `update_exercises` 的一条：只有给了的字段才改（nil = 不动）。`answer` / `explanation` 给空串 = 清掉。
public struct ExercisePatch {
    public var id: String
    public var type: String?
    public var number: String?
    public var section: String?
    public var stem: String?
    public var options: [(key: String?, text: String?)]?
    public var answer: String?
    public var answerSource: String?
    public var explanation: String?
    /// 原题框（`[]` = 去掉框，看原题回到整页；`EXERCISE-PLAN.md §25`）。
    public var region: [Double]?
    public var figure: Bool?
    /// 章节路径（`[]` = 清掉）。
    public var chapter: [String]?
    /// 书上的作答（"" = 撤掉）。选择题是选项字母，主观题是转写的文字。
    public var userAnswer: String?
    /// 填空题的空（整组替换）。
    public var blanks: [(answer: String?, accept: [String])]? = nil
    /// 填空题书上的作答（全空 = 撤掉）。
    public var userBlanks: [String]? = nil
    /// 题目笔记（整段替换，"" = 删掉；v22，`EXERCISE-PLAN.md §12`）。用户状态，只在用户要求时写。
    public var note: String? = nil
    /// 收藏 / 取消收藏（`EXERCISE-PLAN.md §15`）。用户状态，只在用户要求时改。错题本不开放给 Agent（拍板 ③：只能用户手动移出）。
    public var starred: Bool? = nil
    /// 题目标签（v24）：整组替换，`[]` = 清掉。nil = 不动。
    public var tags: [String]? = nil
    /// 跨页的题后面几页的框（整组替换，`[]` = 不跨页了；`EXERCISE-PLAN.md §26`）。nil = 不动；去掉 `region` 时一并去掉。
    public var nextRegions: [[Double]]? = nil
    /// 不进原题图的页（偏移，整组替换，`[]` = 每页都显示；§30）。nil = 不动（改了 `next_regions` 时只留还在范围里的）。
    public var skipPages: [Int]? = nil
    /// 文章（`.some(nil)` = 拿出文章；nil = 不动；`EXERCISE-PLAN.md §32`）。改了正文 / 标题，同一篇文档里同一篇文章的题跟着改。
    public var passage: ExercisePassage?? = nil
    /// 完形填空：填哪一空。
    public var blank: String? = nil
    /// 分组（`EXERCISE-PLAN.md §33`）。不关联 PDF 的题 = 挪到这个分组（"" = 拿出分组）；
    /// 关联着 PDF 的题 = 解除关联、放进这个分组（不能是空串）。nil = 不动。
    public var group: String? = nil

    public init(id: String,
                type: String? = nil,
                number: String? = nil,
                section: String? = nil,
                stem: String? = nil,
                options: [(key: String?, text: String?)]? = nil,
                answer: String? = nil,
                answerSource: String? = nil,
                explanation: String? = nil,
                region: [Double]? = nil,
                figure: Bool? = nil,
                chapter: [String]? = nil,
                userAnswer: String? = nil,
                blanks: [(answer: String?, accept: [String])]? = nil,
                userBlanks: [String]? = nil,
                note: String? = nil,
                starred: Bool? = nil,
                tags: [String]? = nil,
                nextRegions: [[Double]]? = nil,
                skipPages: [Int]? = nil,
                passage: ExercisePassage?? = nil,
                blank: String? = nil,
                group: String? = nil) {
        self.id = id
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
        self.userAnswer = userAnswer
        self.blanks = blanks
        self.userBlanks = userBlanks
        self.note = note
        self.starred = starred
        self.tags = tags
        self.nextRegions = nextRegions
        self.skipPages = skipPages
        self.passage = passage
        self.blank = blank
        self.group = group
    }

    /// 把这条改动合到 `e` 上（再整道过一遍导入校验）：换了一类题（选择 ↔ 填空 ↔ 主观）没另给的选项 / 空 / 答案丢掉；
    /// 改答案而没给来源时来源清空；`region: []` 去框并连带去掉后几页的框；PDF 题给分组 = 解除关联、章节接在分组名后。
    /// 返回改好的题与书上的作答；不合格抛 `Rejected`（原因给 Agent 看）。
    public func apply(to e: Exercise, pageCount: Int?) throws(ExerciseImport.Rejected) -> (Exercise, ExerciseResponse?) {
        var i = ExerciseImport.input(from: e)
        if let v = chapter { i.chapter = v }
        i.userAnswer = userAnswer
        i.userBlanks = userBlanks
        if let v = type {
            i.type = v   // 不认识的题型交给 validate 退回
            // 换了一类题（选择 ↔ 填空 ↔ 主观）：原来的选项 / 空 / 答案都不适用了，没另给的就丢掉。
            // 单选 ↔ 多选是同一类，答案字母照用。
            func family(_ k: ExerciseKind) -> Int { k.isChoice ? 0 : k.rawValue }
            if let k = ExerciseKind(wire: v), family(k) != family(e.kind) {
                if options == nil { i.options = [] }
                if blanks == nil { i.blanks = nil }
                if answer == nil { i.answer = nil }
                if answer == nil, blanks == nil { i.answerSource = nil }
            }
        }
        if let v = number { i.number = v }
        if let v = section { i.section = v }
        if let v = stem { i.stem = v }
        if let v = options { i.options = v }
        if let v = region {
            i.region = v.isEmpty ? nil : v   // [] = 去掉框（同 chapter / tags 的 [] 清空）
            if v.isEmpty, nextRegions == nil { i.nextRegions = nil }   // 起始页的框没了，后面几页的也不留
        }
        if let v = nextRegions { i.nextRegions = v.isEmpty ? nil : v }
        if let v = skipPages {
            i.skipPages = v.isEmpty ? nil : v
        } else if i.region == nil {
            i.skipPages = nil
        } else if nextRegions != nil {
            i.skipPages = ExerciseRegion.cleanSkip(i.skipPages, pages: 1 + (i.nextRegions?.count ?? 0))
        }
        if let v = figure { i.figure = v }
        if let v = explanation { i.explanation = v }
        if let v = passage { i.passage = v; if v == nil { i.blank = nil } }
        if let v = blank { i.blank = v }
        if let b = blanks {
            i.blanks = b
            // 同 answer：换了空的答案就得重新说清来源
            i.answerSource = b.contains { !($0.answer ?? "").trimmingCharacters(in: .whitespaces).isEmpty } ? answerSource : nil
        }
        if let a = answer {
            i.answer = a
            // 换了答案就得重新说清来源：沿用旧的 `book` 会把 Agent 解出来的答案冒充成书上印的
            i.answerSource = a.trimmingCharacters(in: .whitespaces).isEmpty ? nil : answerSource
        } else if blanks == nil, let s = answerSource {
            i.answerSource = s
        }
        let d: ExerciseDraft
        switch ExerciseImport.validate(i, seq: e.seq, pageCount: pageCount) {
        case .failure(let why): throw why
        case .success(let v): d = v
        }
        var n = e
        n.kind = d.kind; n.number = d.number; n.section = d.section; n.payload = d.payload
        n.chapter = d.chapter ?? e.chapter
        // 分组（§33）：对外 `chapter` 是分组里面的小节，分组名另给；库里分组名是章节路径的第一级
        let sub = chapter.map(ExerciseChapter.clean)
        let g = group?.trimmingCharacters(in: .whitespacesAndNewlines)
        if e.documentId == nil {
            let name = g ?? e.group ?? ""
            n.chapter = Exercise.loosePath(group: name, sub: sub ?? e.chapterInGroup)
        } else if let g {
            // 关联着 PDF 的题给了分组 = 解除关联：页码、原题框去掉，原来的章节接在分组名后面
            guard !g.isEmpty else {
                throw "group cannot be empty for a question that belongs to a PDF"
            }
            var moved = n
            moved.chapter = sub ?? e.chapter
            n = moved.detached(group: g)
        }
        if let v = note { n.note = v.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let v = starred { n.starred = v }
        if let v = tags { n.tags = ExerciseTag.clean(v) }
        return (n, d.userMark)
    }
}
