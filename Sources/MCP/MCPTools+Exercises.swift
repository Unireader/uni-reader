import Foundation
import UniCore

/// 批 4：习题（`EXERCISE-PLAN.md §3`）。`import_exercises` 的输入结构就是「固定的导入标准」，
/// 写给 Agent 的操作说明在 `skills/unireader-exercise-import/SKILL.md`。
/// 🔴 每个返回的键都要在 `outputSchema` 里声明（Kimi 严格校验，多一个键整次调用作废）。
extension MCPTools {

    static let maxImportExercises = 50

    /// 一道题在输出里的样子（`list_exercises` / `update_exercises` 共用）。
    static var exerciseOutputSchema: MCPObject { MCPSchema.object(exerciseOutputProperties) }

    static var exerciseOutputProperties: [String: MCPObject] {
        [
            "id": MCPSchema.string("exercise id"),
            "document_id": MCPSchema.string("source document (absent for a question that is not tied to a PDF)"),
            "group": MCPSchema.string("questions not tied to a PDF only: the group they are in (\"\" = none); chapter is then the path inside the group"),
            "page": MCPSchema.integer("source page, 1-based"),
            "last_page": MCPSchema.integer("for a question that runs onto the following pages: the last page it is printed on, 1-based"),
            "link": MCPSchema.string("unireader:// link to the source page in the PDF"),
            "exercise_link": MCPSchema.string("short unireader:// link that opens this question in UniReader's practice view (give it to the user to click; append &redo=1 to hide the earlier answer)"),
            "type": MCPSchema.enumeration(["single", "multiple", "fill", "subjective"],
                                          "single / multiple choice, fill in the blank, or subjective (free answer)"),
            "number": MCPSchema.string("question number as printed (may be empty)"),
            "section": MCPSchema.string("chapter / test name (may be empty)"),
            "stem": MCPSchema.string("question text (Markdown + $math$)"),
            "options": MCPSchema.array(of: MCPSchema.object([
                "key": MCPSchema.string("A–H"), "text": MCPSchema.string("option text")])),
            "answer": MCPSchema.string("choice: correct option letters, e.g. \"B\" or \"AC\"; subjective: the reference answer; fill: empty (see blanks); empty = no answer yet"),
            "blanks": MCPSchema.array(of: blankOutputSchema, "fill questions: the blanks in order, each with its reference answer"),
            "answer_source": MCPSchema.enumeration(["book", "agent"], "printed in the document, or worked out by an agent"),
            "explanation": MCPSchema.string("explanation"),
            "region": MCPSchema.array(of: MCPSchema.number("0…1"), "[x, y, w, h] of the question on its page"),
            "next_regions": MCPSchema.array(of: MCPSchema.array(of: MCPSchema.number("0…1")), "the question runs onto the following pages: one [x, y, w, h] box per following page, in page order (page + 1, page + 2, …)"),
            "skip_pages": MCPSchema.array(of: MCPSchema.integer("offset from page"), "pages left out of Original, as offsets from page (0 = the question's own page, 1 = the first page in next_regions, …); absent = every page shown"),
            "has_figure": MCPSchema.boolean("the question relies on a figure or table"),
            "chapter": MCPSchema.array(of: MCPSchema.string("level"), "chapter path, top level first (from the table of contents, or the user's own grouping); empty = none"),
            "user_answer": MCPSchema.string("what the user wrote in the document: option letters (choice) or the transcribed text (subjective)"),
            "user_blanks": MCPSchema.array(of: MCPSchema.string("one blank"), "fill questions: what the user wrote in the document, one string per blank"),
            "user_answer_correct": MCPSchema.boolean("whether that marked answer is right (absent when it is not judged yet)"),
            "starred": MCPSchema.boolean("starred by the user"),
            "in_mistakes": MCPSchema.boolean("in the user's mistake list"),
            "tags": MCPSchema.array(of: MCPSchema.string("tag"), "free-form tags on the question (e.g. 真题, 模拟)"),
            "passage": passageOutputSchema,
            "blank": MCPSchema.string("cloze questions: the blank in the passage this question fills ({{blank}} in the passage text)"),
            "marks": MCPSchema.array(of: MCPSchema.object([
                "field": MCPSchema.string("where: stem, passage, or option:A (an option)"),
                "text": MCPSchema.string("the highlighted words"),
            ]), "what the user highlighted on this question after answering it (absent when nothing)"),
            "note": MCPSchema.string("the user's own note on this question (Markdown + $math$); absent when there is none"),
            "attempts": MCPSchema.integer("times practiced"),
            "correct": MCPSchema.integer("times answered correctly"),
            "ungraded": MCPSchema.integer("attempts not judged yet (fill / subjective answers waiting for the user or an agent to grade; list them with list_exercise_attempts)"),
            "first_attempt": attemptEndSchema("the first answer: the one the user wrote in the document if any (done before practicing), else the earliest practice — with last_attempt it shows e.g. wrong first, right later"),
            "last_attempt": attemptEndSchema("the latest practice answer (the one in the document if never practiced); same as first_attempt when answered once"),
        ]
    }

    /// 第一次 / 最近一次作答（`list_exercises`，`Exercise.attemptEnds`）。
    static func attemptEndSchema(_ description: String) -> MCPObject {
        MCPSchema.object([
            "answer": MCPSchema.string("the answer given (fill: blanks joined with \" / \")"),
            "correct": MCPSchema.boolean("right or wrong (choice: judged against the current answer); absent = not judged / cannot be judged"),
            "at": MCPSchema.string("when, ISO 8601 (for an answer from the document: when it was imported)"),
            "source": MCPSchema.enumeration(["practice", "book"], "practiced in the app, or written in the document"),
        ], description: description)
    }

    /// `list_exercises` 每道题能点的字段（`fields`）。
    static var exerciseFields: [String] { Array(exerciseOutputProperties.keys) }

    /// 一组题（`MCPFacade.scopeDTO` 的输出，键一一对应）：`get_state` 的习题标签、`get_current_view` / `open_exercises` 的 `scope` 共用这一份
    /// （原来 `get_state` 另写了一份、漏了 `group`，不关联 PDF 的习题组一开着，严格校验的客户端整次调用失败，P0-11）。
    static func exerciseScopeSchema(_ description: String? = nil) -> MCPObject {
        MCPSchema.object([
            "list": MCPSchema.enumeration(["all", "mistakes", "starred"], "all questions, the mistakes (错题本) or the starred ones (收藏)"),
            "document_id": MCPSchema.string("only this book"),
            "group": MCPSchema.string("only this group of questions not tied to a PDF (\"\" = the ones in no group)"),
            "chapter": MCPSchema.array(of: MCPSchema.string("level"), "only this chapter and its sub-sections (inside the book or the group)"),
        ], description: description)
    }

    /// 习题标签此刻的样子（`get_current_view` 的 `exercises`、`open_exercises` 的返回，`EXERCISE-PLAN.md §27`）。
    static var exerciseTabProperties: [String: MCPObject] {
        let onScreen = MCPSchema.object([
            "answered": MCPSchema.boolean("an answer is showing for this question (given this round, or an earlier one the app shows)"),
            "answer": MCPSchema.string("the answer showing: option letters (choice) or the text (subjective)"),
            "blanks": MCPSchema.array(of: MCPSchema.string("one blank"), "fill questions: the answer showing, one string per blank"),
            "correct": MCPSchema.boolean("verdict on that answer (absent = not judged yet)"),
            "from": MCPSchema.enumeration(["this_round", "earlier_practice", "book"], "given in this practice round, an earlier practice, or recognized from the user's marks in the book"),
            "attempt_id": MCPSchema.string("that answer's attempt id (grade_exercise_attempts, render_exercise_answer, list_exercise_attempts)"),
            "judged_by": MCPSchema.string("who judged it: program, self or agent"),
            "draft": MCPSchema.string("subjective questions: what the user has typed but not submitted yet"),
            "draft_blanks": MCPSchema.array(of: MCPSchema.string("one blank"), "fill questions: typed but not submitted yet"),
        ])
        var current = exerciseOutputProperties
        current["on_screen"] = onScreen
        return [
            "group": MCPSchema.string("the group of questions open, as named in the sidebar"),
            "scope": exerciseScopeSchema(),
            "view": MCPSchema.enumeration(["practice", "list"], "one question at a time, or the list of them"),
            "filter": MCPSchema.enumeration(["all", "not_done", "last_wrong"], "all questions, only the ones not done yet, or only the ones wrong last time (a redo round)"),
            "tag": MCPSchema.string("only questions with this tag"),
            "count": MCPSchema.integer("questions in this view"),
            "position": MCPSchema.integer("which one is current, 1-based (0 = none)"),
            "done_this_round": MCPSchema.integer("answered in this practice round"),
            "right_this_round": MCPSchema.integer("answered right in this practice round"),
            "current": MCPSchema.object(current, description: "the current question, plus the answer showing for it (on_screen)"),
            "selected_ids": MCPSchema.array(of: MCPSchema.string("exercise id"), "list view: the questions the user selected"),
        ]
    }

    /// 一道题所属的文章（`list_exercises` 里只给 id / 题型 / 标题，正文在顶层 `passages`；当前这道题给全文）。
    static var passageOutputSchema: MCPObject {
        MCPSchema.object([
            "id": MCPSchema.string("passage id"),
            "type": MCPSchema.enumeration(["reading", "cloze"], "reading comprehension or cloze"),
            "title": MCPSchema.string("passage title (may be absent)"),
            "text": MCPSchema.string("passage text (cloze blanks written as {{21}}); in list_exercises the text is in passages instead"),
        ], description: "reading comprehension / cloze questions: the passage the question belongs to")
    }

    /// 阅读理解 / 完形填空的文章：`import_exercises` 的 `passages[]`、`update_exercises` 的 `passage`。
    static func passageInputSchema(_ description: String) -> MCPObject {
        MCPSchema.object([
            "id": MCPSchema.string("Your name for the passage, unique within the document (e.g. \"2019-text1\"); questions point to it with passage."),
            "type": MCPSchema.enumeration(["reading", "cloze"], "reading = reading comprehension (questions about the passage); cloze = the passage has numbered blanks and each blank is one choice question."),
            "title": MCPSchema.string("Title or heading as printed (e.g. \"Text 1\", \"Section A\"), optional."),
            "text": MCPSchema.string("The whole passage, transcribed exactly (Markdown; keep paragraphs as blank-line separated). Cloze: write each blank as {{n}} with the number printed in it, e.g. \"... a {{21}} of ...\"."),
        ], required: ["id", "text"], description: description)
    }

    private static func passageArg(_ v: Any?, at path: String) throws -> Result<ExercisePassage, ExerciseImport.Rejected>? {
        guard let v, !(v is NSNull) else { return nil }
        guard let d = v as? [String: Any] else { throw MCPInvalidParams("\(path) must be an object {id, type, title, text}") }
        return ExerciseImport.validatePassage(id: try stringField(d, "id", at: path), type: try stringField(d, "type", at: path),
                                              title: try stringField(d, "title", at: path), text: try stringField(d, "text", at: path))
    }

    static var blankOutputSchema: MCPObject {
        MCPSchema.object([
            "answer": MCPSchema.string("reference answer for this blank (empty = not known yet)"),
            "accept": MCPSchema.array(of: MCPSchema.string("form"), "other forms that also count as right"),
        ])
    }

    /// `blanks` 数组 `[{answer, accept}]` → 元组（类型不对就是 `MCPInvalidParams`）。
    private static func blanksArg(_ v: Any?, at path: String) throws -> [(answer: String?, accept: [String])]? {
        guard let v, !(v is NSNull) else { return nil }
        let bad = MCPInvalidParams("\(path).blanks must be an array of {answer, accept}, one per blank")
        guard let list = v as? [Any] else { throw bad }
        return try list.map { o in
            guard let d = o as? [String: Any] else { throw bad }
            let answer = try stringField(d, "answer", at: "\(path).blanks[]")
            var accept: [String] = []
            if let a = d["accept"], !(a is NSNull) {
                guard let arr = a as? [Any], arr.allSatisfy({ $0 is String }) else {
                    throw MCPInvalidParams("\(path).blanks[].accept must be an array of strings")
                }
                accept = arr.compactMap { $0 as? String }
            }
            return (answer: answer, accept: accept)
        }
    }

    // 下面几个读嵌套参数（`exercises[3].region` 这类）：一律交给 `MCPArgs` 的读取器，报错带路径、规则与顶层参数一样
    // （清理方案 T8 / MS B4：原来这里自己写了一套，`optionsArg` 遇到数字静默变 nil，P0-24 / G12）。
    static func field(_ v: Any?, _ name: String, at path: String) -> MCPArgs {
        MCPArgs(v.map { [name: $0] } ?? [:], path: path.isEmpty || path == "arguments" ? "" : path + ".")
    }

    private static func stringsArg(_ v: Any?, _ name: String, at path: String) throws -> [String]? {
        try field(v, name, at: path).strings(name)
    }

    /// 选项数组 `[{key, text}]` → 元组（类型不对就是 `MCPInvalidParams`）。
    private static func optionsArg(_ v: Any?, at path: String) throws -> [(key: String?, text: String?)]? {
        try field(v, "options", at: path).objects("options")?.map { o in (key: try o.string("key"), text: try o.string("text")) }
    }

    /// 章节路径（上级在前）。
    private static func chapterArg(_ v: Any?, at path: String) throws -> [String]? {
        try field(v, "chapter", at: path).strings("chapter")
    }

    /// 原题框 `[x, y, w, h]`：只查是四个数，合不合格（0…1、宽高）交给 `ExerciseRegion.validate`（`[]` = 去掉框，也要放行）。
    static func regionArg(_ v: Any?, at path: String) throws -> [Double]? {
        guard let v, !(v is NSNull) else { return nil }
        guard let list = v as? [Any] else { throw MCPInvalidParams("argument '\(path).region' must be [x, y, w, h]") }
        if list.isEmpty { return [] }
        return try field(v, "region", at: path).rect("region", unit: false)
    }

    /// `next_regions`：`[[x, y, w, h], …]`（跨页的题后面每页一个框，`EXERCISE-PLAN.md §26`）。框本身合不合格交给 `validate`。
    private static func nextRegionsArg(_ v: Any?, at path: String) throws -> [[Double]]? {
        guard let v, !(v is NSNull) else { return nil }
        guard let list = v as? [Any] else { throw MCPInvalidParams("argument '\(path).next_regions' must be an array of [x, y, w, h] boxes") }
        return try list.enumerated().map { i, b in
            try field(b, "next_regions[\(i)]", at: path).rect("next_regions[\(i)]", unit: false) ?? []
        }
    }

    /// `skip_pages`：整数数组（偏移，0 = 题目所在页，`EXERCISE-PLAN.md §30`）。范围交给 `validate`。
    private static func skipPagesArg(_ v: Any?, at path: String) throws -> [Int]? {
        guard let v, !(v is NSNull) else { return nil }
        guard let a = v as? [Any] else { throw MCPInvalidParams("argument '\(path).skip_pages' must be an array of whole numbers") }
        return try a.indices.map { i in
            try field(a[i], "skip_pages[\(i)]", at: path).int("skip_pages[\(i)]") ?? 0
        }
    }

    static func stringField(_ d: [String: Any], _ k: String, at path: String) throws -> String? {
        try field(d[k], k, at: path).string(k)
    }

    static func boolField(_ d: [String: Any], _ k: String, at path: String) throws -> Bool? {
        try d[k] == nil || d[k] is NSNull ? nil : field(d[k], k, at: path).bool(k, default: false)
    }

    /// `import_exercises` 里一道题的 schema。
    private static func importItemSchema() -> MCPObject {
        let option = MCPSchema.object([
            "key": MCPSchema.string("Option letter as printed: A, B, C … (A–H)"),
            "text": MCPSchema.string("Option text exactly as printed (Markdown + $math$). May be empty only when has_figure is true and the options are pictures."),
        ], required: ["key", "text"])
        let blank = MCPSchema.object([
            "answer": MCPSchema.string("Reference answer for this blank (Markdown + $math$). Omit for every blank when the answers are not known yet."),
            "accept": MCPSchema.array(of: MCPSchema.string("form"), "Other forms that also count as right, e.g. [\"0.5\"] for $\\frac{1}{2}$ (optional)"),
        ])
        return MCPSchema.object([
            "page": MCPSchema.integer("Page the question is printed on, 1-based. Required when importing from a PDF; leave it out with group.", min: 1),
            "number": MCPSchema.string("Question number exactly as printed (\"5\", \"例 3\"). Strongly recommended: re-importing the same number on the same page updates the question instead of adding a copy."),
            "section": MCPSchema.string("Chapter, exercise set or test name the question belongs to, as printed (optional)."),
            "type": MCPSchema.enumeration(["single", "multiple", "fill", "subjective"], "single / multiple choice; fill = fill in the blank (give blanks); subjective = calculation, proof, short answer or essay (free answer, the user marks it right or wrong against the reference answer). Omit for choice questions to infer from the answer (one letter = single)."),
            "stem": MCPSchema.string("The question text, transcribed exactly (no rewording). Keep the blanks of a fill question as printed (____ or （　）). \(MCPGuidance.math)"),
            "options": MCPSchema.array(of: option, "Choice questions only: 2–8 options in printed order. Leave out for fill and subjective questions."),
            "blanks": MCPSchema.array(of: blank, "Fill questions only: one entry per blank in reading order, e.g. [{\"answer\": \"2\"}, {\"answer\": \"$\\\\frac{1}{2}$\", \"accept\": [\"0.5\"]}]. Give an answer for every blank or for none ([{}, {}] when unknown)."),
            "answer": MCPSchema.string("Choice: correct option letters, e.g. \"B\" or \"AC\". Subjective: the reference answer / worked solution (Markdown + $math$). Not used for fill questions (use blanks). Omit when the answer is not known yet (fill it in later with update_exercises)."),
            "answer_source": MCPSchema.enumeration(["book", "agent"], "Required with an answer (or blanks with answers): \"book\" when the answer is printed in the document (after the question or in an answer key), \"agent\" when you worked it out yourself."),
            "explanation": MCPSchema.string("Explanation / solution (Markdown + $math$), from the document or your own (optional)."),
            "region": MCPSchema.array(of: MCPSchema.number("0…1"), "[x, y, w, h] box around the whole question on its page, normalized 0–1, top-left origin (as in render_page). Lets the user see the original question."),
            "next_regions": MCPSchema.array(of: MCPSchema.array(of: MCPSchema.number("0…1")), "Only for a question that runs onto the next page(s) — e.g. the stem starts at the bottom of its page and the options or the figure are at the top of the next: one [x, y, w, h] box per following page, in page order (page + 1, then page + 2 …, at most \(ExerciseRegion.maxNextPages)), same coordinates as region. region then covers only the part on the question's own page. Original shows the parts one above the other."),
            "has_figure": MCPSchema.boolean("True when the question depends on a figure, graph or table the text cannot carry; the original is then shown while practicing.", default: false),
            "chapter": MCPSchema.array(of: MCPSchema.string("level"), "Chapter path, top level first, any number of levels. When the book is grouped by the table of contents, omit it: UniReader looks up the page itself (unless the book is not grouped into chapters, see chapters); give it only when that would be wrong (e.g. exercises collected at the back of the book). When the user wants the questions grouped their own way — the headings printed on the pages, question groups such as [\"习题 2.3\", \"A 组\"], or however they say — give every question its full path (reuse the exact names of levels that already exist) and pass chapters \"none\". [] = no chapter."),
            "user_answer": MCPSchema.string("What the user already wrote for this question in the document. Choice: the option(s) marked — a highlight on an option (list_annotations) or a circled / written letter (render_page with include_marks) — e.g. \"B\". Subjective: their handwritten answer, transcribed. Saved as the user's earlier attempt; a choice answer is judged right away (a wrong one goes into the mistake list), a subjective one waits to be graded (grade_exercise_attempts). Omit when the user has not answered it."),
            "user_blanks": MCPSchema.array(of: MCPSchema.string("one blank"), "Fill questions only: what the user already wrote in the document, one string per blank (\"\" for a blank left empty)."),
            "tags": MCPSchema.array(of: MCPSchema.string("tag"), "Free-form tags for the question, e.g. [\"真题\", \"2023\"] — only when the user asks for tagging or the page itself says so (a section headed 历年真题). Added to the tags the question already has; never removes any."),
            "passage": MCPSchema.string("Reading comprehension / cloze: the id of the passage (in passages) this question belongs to. Its page is where the question itself is printed."),
            "blank": MCPSchema.string("Cloze only: which blank of the passage this question fills, as written in the passage ({{21}} → \"21\"). Defaults to number. A cloze question has options but may have an empty stem."),
        ])
    }

    static func importExercisesTool() -> MCPTool {
        let item = importItemSchema()
        return MCPTool(
            name: "import_exercises",
            title: "Import exercises",
            description: """
            Save exercises recognized in a PDF into the workspace so the user can practice them in UniReader \
            (练习 / 错题本 / 收藏 in the UI; the user may call this exercise library 习题册, 练习册 or 练习库): single / multiple choice, fill in the blank, and subjective questions \
            (calculation, proof, short answer — the user writes or hand-draws an answer and marks it against the reference \
            answer, or asks an agent to grade it). Look at the pages first (render_page for the image, read_pages for the text), \
            transcribe each question exactly, then call this with up to \(maxImportExercises) questions in reading order. \
            Each question is checked on its own: bad ones come back with a reason and the rest are saved. Importing the same \
            question again (same page + section + number, or the same text when there is no number) updates it and keeps \
            the user's stars, mistakes and practice history. \
            The first time you import into a book (list_exercises shows it has no questions yet), ask the user whether \
            to group its questions into chapters and pass the answer as chapters. \
            Questions that do not come from a PDF — ones you wrote, found elsewhere, or the user pasted — go into a named \
            group instead: pass group (and no document_id); they have no page and no original image. \
            Many questions already written to a JSON file: pass file (its absolute path) instead of exercises — the file holds \
            the exercises array, or an object with the same keys as this tool (exercises, passages, group, document_id, \
            chapters); there is no \(maxImportExercises)-question limit then (up to \(MCPImportFiles.maxExercisesPerFile) per file), \
            and the result still lists what happened to every question.
            """,
            inputSchema: MCPSchema.object(writeTargetProperties.merging([
                "exercises": MCPSchema.array(of: item, "Questions to save (1–\(maxImportExercises)). Give this or file."),
                "file": MCPSchema.string("Instead of exercises: absolute path of a local JSON file holding the questions — an array of exercises, or an object {exercises, passages?, group?, document_id?, chapters?} in the same format as this tool. Arguments given in this call win over the same keys in the file. No \(maxImportExercises)-question limit (at most \(MCPImportFiles.maxExercisesPerFile))."),
                "group": MCPSchema.string("Save the questions without a PDF, into the group with this name (shown in the sidebar next to the books; created if it does not exist — reuse the exact name of an existing group from list_exercises' groups to add to it). document_id is then not used; page, region, next_regions and has_figure are ignored (there is no page to show), chapter is a path inside the group, and chapters is not used. Importing the same question again (same group + section + number, or the same text) updates it. Ask the user for the group name when they did not say."),
                "passages": MCPSchema.array(of: passageInputSchema("A passage"), "Reading comprehension and cloze: the passages the questions in this call point to (each question gives passage = an id here). Send a passage again with every call that imports questions of it; re-sending one replaces its text in all its questions."),
                "chapters": MCPSchema.enumeration(["toc", "none"], "How the questions that carry no chapter of their own are grouped in the sidebar. The first time you import into a book (it has no questions yet), ask the user how to group them: \"toc\" = by the PDF's table of contents (UniReader looks up each page); their own way = give each question a chapter and pass \"none\"; not at all = \"none\" (the book stays one flat list). Omit it on later imports of a book grouped by the table of contents or not grouped: the book keeps the way it is (a book the user took the chapters off stays flat). A question's own chapter always wins."),
            ]) { a, _ in a }),
            outputSchema: MCPSchema.object([
                "document_id": MCPSchema.string("document (absent when saved into a group)"),
                "group": MCPSchema.string("the group the questions were saved into (only with group)"),
                "title": MCPSchema.string("document title, or the group name"),
                "created": MCPSchema.integer("new questions"), "updated": MCPSchema.integer("questions that already existed and were updated"),
                "rejected": MCPSchema.integer("questions not saved"),
                "results": MCPSchema.array(of: MCPSchema.object([
                    "index": MCPSchema.integer("position in the input, 0-based"),
                    "status": MCPSchema.enumeration(["created", "updated", "rejected"], "what happened"),
                    "id": MCPSchema.string("exercise id (not for rejected)"),
                    "number": MCPSchema.string("question number"),
                    "page": MCPSchema.integer("1-based"),
                    "reason": MCPSchema.string("why it was rejected"),
                ])),
            ]),
            tier: .write
        ) { ctx, args in
            let input = try exerciseImportArguments(args)
            let r = try await runExerciseImport(input.args, client: ctx.clientName)
            var lines = [exerciseImportSummary(r.result, intoGroup: r.group != nil)]
            if let file = input.file { lines[0] = "From \(file): " + lines[0] }
            for o in (r.result["results"] as? [MCPObject]) ?? [] where o["status"] as? String == "rejected" {
                lines.append("- #\(o["index"] ?? "") rejected: \(o["reason"] ?? "")")
            }
            if r.keptFlat {
                lines.append("This book is not grouped into chapters (the user took them off or chose no chapters), so these questions got none. Pass chapters: \"toc\" only if the user now asks for chapters.")
            }
            return MCPToolResult(text: lines.joined(separator: "\n"), structured: r.result)
        }
    }

    /// 一句话的导入结果（`import_exercises` / `import_materials` 共用）。
    static func exerciseImportSummary(_ r: MCPObject, intoGroup: Bool) -> String {
        "Saved exercises into \(intoGroup ? "the group " : "")“\(r["title"] ?? "")”: \(r["created"] ?? 0) new, \(r["updated"] ?? 0) updated, \(r["rejected"] ?? 0) rejected."
    }

    /// 入参：直接给的 `exercises`（每次最多 `maxImportExercises` 道），或 `file` = 本机 JSON 题库文件（`MCP-PLAN.md §41`，不受这个上限），
    /// 文件内容与调用参数合并成同一份入参，后面走同一条路。
    private static func exerciseImportArguments(_ args: MCPArgs) throws -> (args: MCPArgs, file: String?) {
        if let file = try args.string("file"), !file.trimmingCharacters(in: .whitespaces).isEmpty {
            guard args.raw["exercises"] == nil || args.raw["exercises"] is NSNull else {
                throw MCPInvalidParams("pass exercises or file, not both")
            }
            let url = try MCPImportFiles.resolve(file, base: nil, what: "file")
            let json = try MCPImportFiles.readJSON(url, what: "file")
            return (MCPArgs(try MCPImportFiles.exerciseArguments(fileJSON: json, call: args.raw, file: url.path)), url.path)
        }
        guard let list = args.raw["exercises"] as? [Any], !list.isEmpty else {
            throw MCPInvalidParams("argument 'exercises' must be a non-empty array (or pass file, a JSON file of exercises)")
        }
        guard list.count <= maxImportExercises else {
            throw MCPInvalidParams("at most \(maxImportExercises) exercises per call; split the rest into another call, or write them all to a JSON file and pass file")
        }
        return (args, nil)
    }

    /// 导入一批题（入参已合并好）：逐题校验、按目录补章节、写库。`group` = 写进了哪个分组（nil = 写进 PDF）。
    static func runExerciseImport(_ args: MCPArgs, client: String) async throws
        -> (result: MCPObject, keptFlat: Bool, group: String?) {
        let list = (args.raw["exercises"] as? [Any]) ?? []   // 每一项在下面逐条校验、坏的退回（不整批报错），所以这里只取原始数组
        let docId = try args.string("document_id"), wsPath = try args.string("workspace")
        let mode = try args.enumValue("chapters", ExerciseChapterMode.self)
        let passages = try importPassages(args)
        let group = try importGroup(args, documentId: docId)
        var target: MCPFacade.AnnotationTarget?
        if group == nil {
            target = try await MainActor.run { try MCPFacade.shared.annotationTarget(documentId: docId, workspacePath: wsPath) }
        }
        let t = target
        var items: [Result<ExerciseDraft, ExerciseImport.Rejected>] = []
        for (i, raw) in list.enumerated() {
            guard let d = raw as? [String: Any] else { throw MCPInvalidParams("exercises[\(i)] must be an object") }
            items.append(try importDraft(d, index: i, target: t, passages: passages))
        }
        let keptFlat: Bool
        (items, keptFlat) = await assignTOCChapters(items, target: t, mode: mode)
        let checked = items
        let sent = passages.values.compactMap { if case .success(let p) = $0 { p } else { nil } }
        let r = try await MainActor.run {
            if let t { return try MCPFacade.shared.importExercises(t, items: checked, client: client, passages: sent) }
            return try MCPFacade.shared.importExercises(group: group ?? "", workspacePath: wsPath, items: checked,
                                                        client: client, passages: sent)
        }
        return (r, keptFlat, group)
    }

    /// 文章（阅读理解 / 完形填空）：先逐篇校验，坏的那篇让指向它的题退回。键 = 文章 id。
    private static func importPassages(_ args: MCPArgs) throws -> [String: Result<ExercisePassage, ExerciseImport.Rejected>] {
        var passages: [String: Result<ExercisePassage, ExerciseImport.Rejected>] = [:]
        if let raw = args.raw["passages"], !(raw is NSNull) {
            guard let arr = raw as? [Any] else { throw MCPInvalidParams("passages must be an array of {id, type, title, text}") }
            for (k, o) in arr.enumerated() {
                guard let r = try passageArg(o, at: "passages[\(k)]") else { continue }
                let key = ((o as? [String: Any])?["id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard passages[key] == nil else { throw MCPInvalidParams("passages[\(k)]: passage id \(key) appears twice") }
                passages[key] = r
            }
        }
        return passages
    }

    /// 分组：给了 = 不关联 PDF 的题（`EXERCISE-PLAN.md §33`），没有文档、没有页码。
    private static func importGroup(_ args: MCPArgs, documentId docId: String?) throws -> String? {
        let group = try args.string("group")?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let group {
            guard !group.isEmpty else { throw MCPInvalidParams("group cannot be empty; give the group a name, or leave it out to import into a PDF") }
            guard group.count <= ExerciseImport.maxGroupName else { throw MCPInvalidParams("group name is too long (at most \(ExerciseImport.maxGroupName) characters)") }
            guard docId?.isEmpty != false else { throw MCPInvalidParams("pass document_id or group, not both") }
        }
        return group
    }

    /// 一道题读成草稿并校验；坏的（缺页码、指向不存在的文章……）退回原因，不整批报错。
    private static func importDraft(_ d: [String: Any], index i: Int, target t: MCPFacade.AnnotationTarget?,
                                    passages: [String: Result<ExercisePassage, ExerciseImport.Rejected>])
        throws -> Result<ExerciseDraft, ExerciseImport.Rejected> {
        let path = "exercises[\(i)]"
        var page: Int?
        if let t {
            do {
                guard let p = try MCPArgs(d).int("page") else {
                    return .failure("page is required")
                }
                page = try PageNo.index(p, pageCount: t.pageCount)
            } catch let e as MCPToolError {
                return .failure(ExerciseImport.Rejected(stringLiteral: e.message))
            }
        }
        var passage: ExercisePassage?
        if let pid = try stringField(d, "passage", at: path)?.trimmingCharacters(in: .whitespacesAndNewlines), !pid.isEmpty {
            switch passages[pid] {
            case nil: return .failure("passage \(pid) is not in passages")
            case .failure(let why)?: return .failure(why)
            case .success(let p)?: passage = p
            }
        }
        var input = ExerciseInput(
            page: page, type: try stringField(d, "type", at: path),
            number: try stringField(d, "number", at: path), section: try stringField(d, "section", at: path),
            stem: try stringField(d, "stem", at: path),
            options: try optionsArg(d["options"], at: path) ?? [],
            answer: try stringField(d, "answer", at: path),
            answerSource: try stringField(d, "answer_source", at: path),
            explanation: try stringField(d, "explanation", at: path),
            region: try regionArg(d["region"], at: path),
            figure: try boolField(d, "has_figure", at: path),
            chapter: try chapterArg(d["chapter"], at: path),
            nextRegions: try nextRegionsArg(d["next_regions"], at: path),
            tags: try stringsArg(d["tags"], "tags", at: path),
            userAnswer: try stringField(d, "user_answer", at: path),
            blanks: try blanksArg(d["blanks"], at: path),
            userBlanks: try stringsArg(d["user_blanks"], "user_blanks", at: path))
        input.passage = passage
        input.blank = try stringField(d, "blank", at: path)
        if t == nil {   // 不关联 PDF：没有页面可看，框和「带图」都不收（不然没有页码的框过不了校验）
            input.region = nil
            input.nextRegions = nil
            input.figure = false
        }
        // 给了页数顺带查跨页的题越没越过最后一页
        return ExerciseImport.validate(input, seq: i, pageCount: t?.pageCount)
    }

    /// 章节没给的按页码从 PDF 自带目录里查（`EXERCISE-PLAN.md §2.3`）；文件不在 / 没目录 → 不动。
    /// 不分章节的书（用户移除过分级 / 第一次导入时选了不分）保持不分，除非这次明说 `chapters: "toc"`（§14）；这种情况 `keptFlat` = true。
    private static func assignTOCChapters(_ items: [Result<ExerciseDraft, ExerciseImport.Rejected>],
                                          target t: MCPFacade.AnnotationTarget?, mode: ExerciseChapterMode?) async
        -> ([Result<ExerciseDraft, ExerciseImport.Rejected>], Bool) {
        guard mode != .flat, let t, let path = t.path,
              items.contains(where: { if case .success(let d) = $0 { d.chapter == nil } else { false } }) else { return (items, false) }
        let toc = (try? await DocReader.shared.withDocument(path: path) { ExerciseChapterNode.toc(of: $0) }) ?? []
        guard !toc.isEmpty else { return (items, false) }
        let existing = await MainActor.run {
            t.ws.exercises(in: .document(t.id)).map { (page: $0.page, chapter: $0.chapter) }
        }
        return ExerciseImport.assignChapters(items, toc: toc, existing: existing, mode: mode)
    }

    static func listExercisesTool() -> MCPTool {
        MCPTool(
            name: "list_exercises",
            title: "List exercises",
            description: "List the exercises saved in UniReader for a document (or the whole workspace with all_documents, or one group of questions not tied to a PDF with group), in practice order, with ids, question numbers, answers and the user's practice stats (times practiced, and the first and the latest answer with right / wrong). For a long list pass fields to get only what you need, e.g. [\"number\", \"answer\", \"first_attempt\", \"last_attempt\", \"tags\"]. Use it before update_exercises to match questions by number, e.g. when filling in answers from an answer key. With exercise_ids it returns just those questions (e.g. one the user referenced in the chat). groups in the result names the groups that exist.",
            inputSchema: MCPSchema.object(writeTargetProperties.merging([
                "exercise_ids": MCPSchema.array(of: MCPSchema.string("exercise id (full, or its first 8 characters)"), "Only these exercises, in this order; document_id, all_documents, pages, filter, chapter and tag are ignored"),
                "all_documents": MCPSchema.boolean("List every document in the workspace instead of one (questions not tied to a PDF included)", default: false),
                "group": MCPSchema.string("Only the questions not tied to a PDF that are in this group (a name from groups); \"\" = the ones in no group. document_id, all_documents and pages are then not used; chapter is a path inside the group."),
                "pages": MCPSchema.pageSpec,
                "filter": MCPSchema.enumeration(["all", "mistakes", "starred"], "Only the user's mistakes or starred ones", default: "all"),
                "chapter": MCPSchema.array(of: MCPSchema.string("level"), "Only this chapter and its sub-sections (path, top level first); [] = only questions with no chapter"),
                "tag": MCPSchema.string("Only questions carrying this tag (case-insensitive)"),
                "offset": MCPSchema.integer("Skip this many (paging)", min: 0),
                "limit": MCPSchema.integer("At most this many (default 50)", min: 1, max: 200),
                "fields": MCPFields.schema(exerciseFields, always: ["id"]),
            ]) { a, _ in a }),
            outputSchema: MCPSchema.object([
                "workspace": MCPSchema.string("workspace name"),
                "document_id": MCPSchema.string("document (single-document listing)"),
                "title": MCPSchema.string("document title (single-document listing), or the group's name"),
                "group": MCPSchema.string("the group listed (only with group)"),
                "groups": MCPSchema.array(of: MCPSchema.string("group name"), "every group of questions not tied to a PDF in this workspace"),
                "total": MCPSchema.integer("matching exercises in all"), "offset": MCPSchema.integer("offset used"),
                "exercises": MCPSchema.array(of: exerciseOutputSchema),
                "passages": MCPSchema.array(of: MCPSchema.object([
                    "document_id": MCPSchema.string("document"),
                    "group": MCPSchema.string("the group, for a passage of questions not tied to a PDF"),
                    "id": MCPSchema.string("passage id"),
                    "type": MCPSchema.enumeration(["reading", "cloze"], "reading comprehension or cloze"),
                    "title": MCPSchema.string("passage title (may be absent)"),
                    "text": MCPSchema.string("passage text (cloze blanks written as {{21}})"),
                ]), "full text of the passages the listed reading / cloze questions belong to"),
            ]),
            tier: .read
        ) { _, args in
            let docId = try args.string("document_id"), wsPath = try args.string("workspace")
            let all = try args.bool("all_documents", default: false)
            let pages = try args.pages("pages")
            let filter = try args.string("filter") ?? "all"
            guard ["all", "mistakes", "starred"].contains(filter) else { throw MCPInvalidParams("filter must be all, mistakes or starred") }
            let offset = max(0, try args.int("offset") ?? 0)
            let limit = try args.int("limit") ?? 50
            let chapter = try args.strings("chapter")
            let tag = try args.string("tag")
            let ids = try args.strings("exercise_ids")
            let group = try args.string("group")
            let fields = try MCPFields.read(args, known: exerciseFields)
            var r = try await MainActor.run {
                try MCPFacade.shared.listExercises(documentId: docId, workspacePath: wsPath, allDocuments: all,
                                                   pages: pages, filter: filter, chapter: chapter, tag: tag,
                                                   exerciseIds: ids, group: group, offset: offset, limit: limit)
            }
            if let fields {
                r["exercises"] = MCPFields.pick((r["exercises"] as? [MCPObject]) ?? [], fields, always: ["id"])
                // 只要了几个字段：阅读材料原文（可能很长）也只在点了题干时给
                if !fields.contains("stem") { r["passages"] = [] as [MCPObject] }
            }
            let list = (r["exercises"] as? [MCPObject]) ?? []
            var lines = ["\(r["total"] ?? 0) exercise(s)\(r["title"].map { " in “\($0)”" } ?? ""); showing \(list.count) from \(offset)."]
            for e in list {
                var ans = (e["answer"] as? String).flatMap { $0.isEmpty ? nil : Exercise.collapse($0) } ?? ""
                if let b = e["blanks"] as? [MCPObject] {
                    ans = b.map { ($0["answer"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "?" }.joined(separator: " / ")
                }
                if ans.isEmpty { ans = "—" }
                let src = (e["answer_source"] as? String).map { " (\($0))" } ?? ""
                let stem = Exercise.collapse(e["stem"] as? String ?? "")
                let open = (e["ungraded"] as? Int ?? 0) > 0 ? " · \(e["ungraded"] ?? 0) ungraded" : ""
                lines.append("- [\((e["id"] as? String ?? "").prefix(8))] p.\(e["page"] ?? "?") #\(e["number"] ?? "") \(e["type"] ?? "") · answer \(ans.prefix(40))\(src)\(open) · \(stem.prefix(60))")
            }
            return MCPToolResult(text: lines.joined(separator: "\n"), structured: r)
        }
    }

    static func updateExercisesTool() -> MCPTool {
        let patch = MCPSchema.object([
            "id": MCPSchema.string("Exercise id from list_exercises (full id or its first 8 characters)"),
            "answer": MCPSchema.string("Choice: correct option letters (\"B\", \"AC\"). Subjective: the reference answer. Empty string clears it. Fill questions use blanks."),
            "blanks": MCPSchema.array(of: MCPSchema.object([
                "answer": MCPSchema.string("reference answer for this blank"),
                "accept": MCPSchema.array(of: MCPSchema.string("form"), "other forms that also count as right"),
            ]), "Fill questions: replaces all blanks (one entry per blank, answers for all or none)"),
            "answer_source": MCPSchema.enumeration(["book", "agent"], "Required whenever answer or blank answers are set: \"book\" if printed in the document, \"agent\" if you worked it out"),
            "explanation": MCPSchema.string("Explanation (Markdown + $math$); empty string clears it"),
            "type": MCPSchema.enumeration(["single", "multiple", "fill", "subjective"], "Question type. Changing to fill / subjective drops the options; changing to a choice type needs options."),
            "number": MCPSchema.string("Question number as printed"),
            "section": MCPSchema.string("Chapter / test name"),
            "stem": MCPSchema.string("Question text. \(MCPGuidance.math)"),
            "options": MCPSchema.array(of: MCPSchema.object([
                "key": MCPSchema.string("A–H"), "text": MCPSchema.string("option text")], required: ["key", "text"]),
                "Replaces all options"),
            "region": MCPSchema.array(of: MCPSchema.number("0…1"), "[x, y, w, h] box around the whole question on its page, normalized 0–1, top-left origin (as in render_page); it is what the user sees under Original while practicing. [] removes it, so Original shows the whole page."),
            "next_regions": MCPSchema.array(of: MCPSchema.array(of: MCPSchema.number("0…1")), "For a question that runs onto the next page(s): one [x, y, w, h] box per following page, in page order (at most \(ExerciseRegion.maxNextPages)); needs region (the part on the question's own page). Replaces the earlier ones; [] = the question is on one page. Removing region ([]) removes these too."),
            "skip_pages": MCPSchema.array(of: MCPSchema.integer("offset from page", min: 0), "Pages to leave out of Original, as offsets from page: 0 = the question's own page, 1 = the first page in next_regions, and so on — e.g. the question is recorded on page 12 but what the user wants to see is only on page 13: next_regions [[…]] and skip_pages [0]. Cannot leave out every page. Replaces the earlier ones; [] = show every page. Changing next_regions keeps only the entries still in range; removing region removes these too."),
            "has_figure": MCPSchema.boolean("The question depends on a figure or table"),
            "chapter": MCPSchema.array(of: MCPSchema.string("level"), "Chapter path, top level first, any number of levels (e.g. to regroup questions the way the user asks); [] clears it. For a question not tied to a PDF it is the path inside its group."),
            "group": MCPSchema.string("Group of questions not tied to a PDF. On such a question: moves it to this group (created if new); \"\" takes it out of its group. On a question that belongs to a PDF: unlinks it from the PDF and puts it in this group — its page, region and original image are dropped and this cannot be undone, so do it only when the user asks."),
            "user_answer": MCPSchema.string("What the user wrote in the document: option letters (\"B\") for choice, transcribed text for subjective; replaces the earlier one; empty string removes it"),
            "user_blanks": MCPSchema.array(of: MCPSchema.string("one blank"), "Fill questions: what the user wrote in the document, one string per blank; replaces the earlier one; all empty removes it"),
            "note": MCPSchema.string("The user's own note on this question, shown under the explanation once they have answered it. Replaces the whole note; empty string removes it. Write it only when the user asks you to. \(MCPGuidance.math)"),
            "tags": MCPSchema.array(of: MCPSchema.string("tag"), "Free-form tags (e.g. 真题, 模拟). Replaces the whole set; [] removes them all. To add one, send the existing tags from list_exercises plus the new one."),
            "starred": MCPSchema.boolean("Star (收藏) the question (true) or take the star off (false); starred questions are listed under 收藏 in the app. Change it only when the user asks you to."),
            "passage": passageInputSchema("Reading comprehension / cloze: the passage this question belongs to (whole passage). Changing the text or title of a passage changes it in every question of that passage in the document. {} takes the question out of its passage."),
            "blank": MCPSchema.string("Cloze: which blank ({{n}} in the passage) this question fills"),
        ], required: ["id"])
        return MCPTool(
            name: "update_exercises",
            title: "Update exercises",
            description: "Change saved exercises by id — most often to fill in answers and explanations after finding the answer key, to set the chapter, to record the answer the user already wrote in the document (user_answer / user_blanks), or, when the user asks, to write their note on a question (note) or to star / unstar it (starred). Only the fields you pass change; the user's stars change only through starred, and their mistakes and practice history are kept. When the answer changes, the user's earlier attempts at that question are judged again where the app can judge them (a wrong one goes into the mistake list); attempts the user or an agent already graded keep their verdict. Every change is checked first; if any one is invalid, nothing is changed.",
            inputSchema: MCPSchema.object([
                "workspace": MCPSchema.string("Workspace (its .unrd path or its name), only when the ids could be in several open workspaces."),
                "updates": MCPSchema.array(of: patch, "Changes, one per exercise (at most \(maxImportExercises))"),
            ], required: ["updates"]),
            outputSchema: MCPSchema.object([
                "count": MCPSchema.integer("exercises changed"),
                "exercises": MCPSchema.array(of: exerciseOutputSchema),
            ]),
            tier: .write
        ) { _, args in
            guard let list = args.raw["updates"] as? [Any], !list.isEmpty else {
                throw MCPInvalidParams("updates must be a non-empty array")
            }
            guard list.count <= maxImportExercises else { throw MCPInvalidParams("at most \(maxImportExercises) updates per call") }
            let patches = try list.enumerated().map { i, raw -> ExercisePatch in
                let path = "updates[\(i)]"
                guard let d = raw as? [String: Any] else { throw MCPInvalidParams("\(path) must be an object") }
                guard let id = try stringField(d, "id", at: path), !id.isEmpty else { throw MCPInvalidParams("\(path).id is required") }
                return ExercisePatch(
                    id: id, type: try stringField(d, "type", at: path), number: try stringField(d, "number", at: path),
                    section: try stringField(d, "section", at: path), stem: try stringField(d, "stem", at: path),
                    options: try optionsArg(d["options"], at: path), answer: try stringField(d, "answer", at: path),
                    answerSource: try stringField(d, "answer_source", at: path),
                    explanation: try stringField(d, "explanation", at: path),
                    region: try regionArg(d["region"], at: path), figure: try boolField(d, "has_figure", at: path),
                    chapter: try chapterArg(d["chapter"], at: path), userAnswer: try stringField(d, "user_answer", at: path),
                    blanks: try blanksArg(d["blanks"], at: path),
                    userBlanks: try stringsArg(d["user_blanks"], "user_blanks", at: path),
                    note: try stringField(d, "note", at: path), starred: try boolField(d, "starred", at: path),
                    tags: try stringsArg(d["tags"], "tags", at: path),
                    nextRegions: try nextRegionsArg(d["next_regions"], at: path),
                    skipPages: try skipPagesArg(d["skip_pages"], at: path),
                    passage: try updatePassageArg(d["passage"], at: "\(path).passage"),
                    blank: try stringField(d, "blank", at: path),
                    group: try stringField(d, "group", at: path))
            }
            let wsPath = try args.string("workspace")
            let r = try await MainActor.run { try MCPFacade.shared.updateExercises(patches, workspacePath: wsPath) }
            return MCPToolResult(text: "Updated \(r["count"] ?? 0) exercise(s).", structured: r)
        }
    }

    /// `update_exercises` 的 `passage`：没给 = nil；`{}` = 拿出文章（`.some(nil)`）；坏的整次退回。
    private static func updatePassageArg(_ v: Any?, at path: String) throws -> ExercisePassage?? {
        guard let v, !(v is NSNull) else { return nil }
        if let d = v as? [String: Any], d.isEmpty { return .some(nil) }
        switch try passageArg(v, at: path) {
        case .success(let p)?: return .some(p)
        case .failure(let why)?: throw MCPInvalidParams("\(path): \(why.reason); nothing was changed")
        case nil: return nil
        }
    }

    static func deleteExercisesTool() -> MCPTool {
        MCPTool(
            name: "delete_exercises",
            title: "Delete exercises",
            description: "Delete saved exercises by id, together with their practice history. They go to UniReader's Recently Deleted as one item the user can put back; if any id is not found, nothing is deleted.",
            inputSchema: MCPSchema.object([
                "workspace": MCPSchema.string("Workspace (its .unrd path or its name), only when the ids could be in several open workspaces."),
                "ids": MCPSchema.array(of: MCPSchema.string("exercise id (full, or its first 8 characters)"), "Ids to delete (at most \(maxBatchIds))"),
            ], required: ["ids"]),
            outputSchema: MCPSchema.object([
                "count": MCPSchema.integer("how many were deleted"),
                "ids": MCPSchema.array(of: MCPSchema.string("full id")),
            ]),
            tier: .delete
        ) { _, args in
            let ids = try args.strings("ids", nonEmpty: true) ?? []
            guard !ids.isEmpty else { throw MCPInvalidParams("argument 'ids' is required") }
            guard ids.count <= maxBatchIds else { throw MCPInvalidParams("at most \(maxBatchIds) ids per call") }
            let wsPath = try args.string("workspace")
            let r = try await MainActor.run { try MCPFacade.shared.deleteExercises(ids, workspacePath: wsPath) }
            return MCPToolResult(text: "Deleted \(r["count"] ?? 0) exercise(s); they are in Recently Deleted.", structured: r)
        }
    }

    /// 清除做题记录（`EXERCISE-PLAN.md §31.1`）：同界面右键「清除做题记录…」，可按 id 或按 `list_exercises` 的条件成批清。
    static func clearExerciseRecordsTool() -> MCPTool {
        MCPTool(
            name: "clear_exercise_records",
            title: "Clear practice records",
            description: "Clear the user's practice records (their answers given in UniReader) for some exercises, so the questions count as not done again — only when the user asks (清除 / 清空 / 重置做题记录). Answers imported from the document (user_answer from import_exercises) stay; the mistakes list is updated to match the answers left. The questions themselves, their stars, notes and tags are not touched. Choose the questions either by exercise_ids, or in bulk the same way as list_exercises: document_id (one book), group (questions not tied to a PDF), all_documents (whole workspace), narrowed by filter, chapter, tag and pages. Questions with no practice record are skipped. Everything cleared goes to Recently Deleted as one item the user can put back. Use dry_run first to see how many questions would be cleared and tell the user before clearing a large batch.",
            inputSchema: MCPSchema.object(writeTargetProperties.merging([
                "exercise_ids": MCPSchema.array(of: MCPSchema.string("exercise id (full, or its first 8 characters)"), "Only these exercises (at most \(maxBatchIds)); document_id, all_documents, group, pages, filter, chapter and tag are then ignored. If any id is not found, nothing is cleared."),
                "all_documents": MCPSchema.boolean("Every question in the workspace (questions not tied to a PDF included)", default: false),
                "group": MCPSchema.string("Only the questions not tied to a PDF in this group (a name from list_exercises groups); \"\" = the ones in no group; chapter is a path inside the group"),
                "pages": MCPSchema.pageSpec,
                "filter": MCPSchema.enumeration(["all", "mistakes", "starred"], "Only the user's mistakes or starred ones", default: "all"),
                "chapter": MCPSchema.array(of: MCPSchema.string("level"), "Only this chapter and its sub-sections (path, top level first); [] = only questions with no chapter"),
                "tag": MCPSchema.string("Only questions carrying this tag (case-insensitive)"),
                "dry_run": MCPSchema.boolean("Only count what would be cleared; change nothing", default: false),
            ]) { a, _ in a }),
            outputSchema: MCPSchema.object([
                "workspace": MCPSchema.string("workspace name"),
                "matched": MCPSchema.integer("questions chosen"),
                "count": MCPSchema.integer("questions whose practice records were cleared (or would be, with dry_run)"),
                "skipped": MCPSchema.integer("chosen questions with no practice record"),
                "dry_run": MCPSchema.boolean("nothing was changed"),
                "ids": MCPSchema.array(of: MCPSchema.string("full exercise id"), "the cleared questions, in practice order (at most \(MCPFacade.maxReportedIds))"),
                "ids_truncated": MCPSchema.boolean("ids lists only the first ones"),
            ]),
            tier: .delete
        ) { _, args in
            let docId = try args.string("document_id"), wsPath = try args.string("workspace")
            let all = try args.bool("all_documents", default: false)
            let pages = try args.pages("pages")
            let filter = try args.string("filter") ?? "all"
            guard ["all", "mistakes", "starred"].contains(filter) else { throw MCPInvalidParams("filter must be all, mistakes or starred") }
            let chapter = try args.strings("chapter")
            let tag = try args.string("tag")
            let ids = try args.strings("exercise_ids")
            if let ids, ids.count > maxBatchIds { throw MCPInvalidParams("at most \(maxBatchIds) exercise_ids per call") }
            let group = try args.string("group")
            let dry = try args.bool("dry_run", default: false)
            let r = try await MainActor.run {
                try MCPFacade.shared.clearExerciseRecords(exerciseIds: ids, documentId: docId, workspacePath: wsPath,
                                                          allDocuments: all, pages: pages, filter: filter, chapter: chapter,
                                                          tag: tag, group: group, dryRun: dry)
            }
            let n = r["count"] as? Int ?? 0, skipped = r["skipped"] as? Int ?? 0
            let text = dry
                ? "Would clear the practice records of \(n) question(s); \(skipped) chosen question(s) have none. Nothing changed."
                : n == 0 ? "None of the \(r["matched"] ?? 0) chosen question(s) has a practice record; nothing cleared."
                : "Cleared the practice records of \(n) question(s) (\(skipped) had none); they are in Recently Deleted."
            return MCPToolResult(text: text, structured: r)
        }
    }

}
