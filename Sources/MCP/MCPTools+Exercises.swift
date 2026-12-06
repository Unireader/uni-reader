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
            "exercise_link": MCPSchema.string("unireader:// link that opens this question in UniReader's practice view (give it to the user to click)"),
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
        ]
    }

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

    private static func stringsArg(_ v: Any?, _ name: String, at path: String) throws -> [String]? {
        guard let v, !(v is NSNull) else { return nil }
        guard let a = v as? [Any], a.allSatisfy({ $0 is String }) else {
            throw MCPInvalidParams("\(path).\(name) must be an array of strings")
        }
        return a.compactMap { $0 as? String }
    }

    /// 选项数组 `[{key, text}]` → 元组（类型不对就是 `MCPInvalidParams`）。
    private static func optionsArg(_ v: Any?, at path: String) throws -> [(key: String?, text: String?)]? {
        guard let v, !(v is NSNull) else { return nil }
        guard let list = v as? [Any] else { throw MCPInvalidParams("\(path).options must be an array of {key, text}") }
        return try list.map { o in
            guard let d = o as? [String: Any] else { throw MCPInvalidParams("\(path).options must be an array of {key, text}") }
            return (key: d["key"] as? String, text: d["text"] as? String)
        }
    }

    private static func chapterArg(_ v: Any?, at path: String) throws -> [String]? {
        guard let v, !(v is NSNull) else { return nil }
        guard let a = v as? [Any], a.allSatisfy({ $0 is String }) else {
            throw MCPInvalidParams("\(path).chapter must be an array of strings (top level first)")
        }
        return a.compactMap { $0 as? String }
    }

    /// `import_exercises` 的 `chapters`（`EXERCISE-PLAN.md §14`）：`"toc"` / `"none"`；没给 = nil（按这本书现在的样子）。
    private static func chapterModeArg(_ v: Any?) throws -> ExerciseChapterMode? {
        guard let v, !(v is NSNull) else { return nil }
        guard let s = v as? String, let m = ExerciseChapterMode(rawValue: s) else {
            throw MCPInvalidParams("chapters must be \"toc\" or \"none\"")
        }
        return m
    }

    private static func regionArg(_ v: Any?, at path: String) throws -> [Double]? {
        guard let v, !(v is NSNull) else { return nil }
        guard let a = v as? [NSNumber] else { throw MCPInvalidParams("\(path).region must be [x, y, w, h]") }
        return a.map(\.doubleValue)
    }

    /// `next_regions`：`[[x, y, w, h], …]`（跨页的题后面每页一个框，`EXERCISE-PLAN.md §26`）。框本身合不合格交给 `validate`。
    private static func nextRegionsArg(_ v: Any?, at path: String) throws -> [[Double]]? {
        guard let v, !(v is NSNull) else { return nil }
        guard let list = v as? [Any] else { throw MCPInvalidParams("\(path).next_regions must be an array of [x, y, w, h] boxes") }
        return try list.map { b in
            guard let a = b as? [NSNumber] else {
                throw MCPInvalidParams("\(path).next_regions must be an array of [x, y, w, h] boxes, one per following page")
            }
            return a.map(\.doubleValue)
        }
    }

    /// `skip_pages`：整数数组（偏移，0 = 题目所在页，`EXERCISE-PLAN.md §30`）。范围交给 `validate`。
    private static func skipPagesArg(_ v: Any?, at path: String) throws -> [Int]? {
        guard let v, !(v is NSNull) else { return nil }
        guard let a = v as? [NSNumber], a.allSatisfy({ Double($0.intValue) == $0.doubleValue }) else {
            throw MCPInvalidParams("\(path).skip_pages must be an array of whole numbers (offsets from page)")
        }
        return a.map(\.intValue)
    }

    private static func stringField(_ d: [String: Any], _ k: String, at path: String) throws -> String? {
        guard let v = d[k], !(v is NSNull) else { return nil }
        guard let s = v as? String else { throw MCPInvalidParams("\(path).\(k) must be a string") }
        return s
    }

    private static func boolField(_ d: [String: Any], _ k: String, at path: String) throws -> Bool? {
        guard let v = d[k], !(v is NSNull) else { return nil }
        guard let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else {
            throw MCPInvalidParams("\(path).\(k) must be a boolean")
        }
        return n.boolValue
    }

    static func importExercisesTool() -> MCPTool {
        let option = MCPSchema.object([
            "key": MCPSchema.string("Option letter as printed: A, B, C … (A–H)"),
            "text": MCPSchema.string("Option text exactly as printed (Markdown + $math$). May be empty only when has_figure is true and the options are pictures."),
        ], required: ["key", "text"])
        let blank = MCPSchema.object([
            "answer": MCPSchema.string("Reference answer for this blank (Markdown + $math$). Omit for every blank when the answers are not known yet."),
            "accept": MCPSchema.array(of: MCPSchema.string("form"), "Other forms that also count as right, e.g. [\"0.5\"] for $\\frac{1}{2}$ (optional)"),
        ])
        let item = MCPSchema.object([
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
            group instead: pass group (and no document_id); they have no page and no original image.
            """,
            inputSchema: MCPSchema.object(writeTargetProperties.merging([
                "exercises": MCPSchema.array(of: item, "Questions to save (1–\(maxImportExercises))"),
                "group": MCPSchema.string("Save the questions without a PDF, into the group with this name (shown in the sidebar next to the books; created if it does not exist — reuse the exact name of an existing group from list_exercises' groups to add to it). document_id is then not used; page, region, next_regions and has_figure are ignored (there is no page to show), chapter is a path inside the group, and chapters is not used. Importing the same question again (same group + section + number, or the same text) updates it. Ask the user for the group name when they did not say."),
                "passages": MCPSchema.array(of: passageInputSchema("A passage"), "Reading comprehension and cloze: the passages the questions in this call point to (each question gives passage = an id here). Send a passage again with every call that imports questions of it; re-sending one replaces its text in all its questions."),
                "chapters": MCPSchema.enumeration(["toc", "none"], "How the questions that carry no chapter of their own are grouped in the sidebar. The first time you import into a book (it has no questions yet), ask the user how to group them: \"toc\" = by the PDF's table of contents (UniReader looks up each page); their own way = give each question a chapter and pass \"none\"; not at all = \"none\" (the book stays one flat list). Omit it on later imports of a book grouped by the table of contents or not grouped: the book keeps the way it is (a book the user took the chapters off stays flat). A question's own chapter always wins."),
            ]) { a, _ in a }, required: ["exercises"]),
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
            guard let list = args.raw["exercises"] as? [Any], !list.isEmpty else {
                throw MCPInvalidParams("exercises must be a non-empty array")
            }
            guard list.count <= maxImportExercises else {
                throw MCPInvalidParams("at most \(maxImportExercises) exercises per call; split the rest into another call")
            }
            let docId = try args.string("document_id"), wsPath = try args.string("workspace")
            let mode = try chapterModeArg(args.raw["chapters"])
            // 文章（阅读理解 / 完形填空）：先逐篇校验，坏的那篇让指向它的题退回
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
            // 分组：给了 = 不关联 PDF 的题（`EXERCISE-PLAN.md §33`），没有文档、没有页码
            let group = try args.string("group")?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let group {
                guard !group.isEmpty else { throw MCPInvalidParams("group cannot be empty; give the group a name, or leave it out to import into a PDF") }
                guard group.count <= ExerciseImport.maxGroupName else { throw MCPInvalidParams("group name is too long (at most \(ExerciseImport.maxGroupName) characters)") }
                guard docId?.isEmpty != false else { throw MCPInvalidParams("pass document_id or group, not both") }
            }
            var target: MCPFacade.WriteTarget?
            if group == nil {
                target = try await MainActor.run { try MCPFacade.shared.writeTarget(documentId: docId, workspacePath: wsPath) }
            }
            let t = target
            var items: [Result<ExerciseDraft, ExerciseImport.Rejected>] = []
            for (i, raw) in list.enumerated() {
                let path = "exercises[\(i)]"
                guard let d = raw as? [String: Any] else { throw MCPInvalidParams("\(path) must be an object") }
                var page: Int?
                if let t {
                    do {
                        guard let p = try MCPArgs(d).int("page") else {
                            items.append(.failure("page is required")); continue
                        }
                        page = try PageNo.index(p, pageCount: t.pageCount)
                    } catch let e as MCPToolError {
                        items.append(.failure(ExerciseImport.Rejected(stringLiteral: e.message))); continue
                    }
                }
                var passage: ExercisePassage?
                if let pid = try stringField(d, "passage", at: path)?.trimmingCharacters(in: .whitespacesAndNewlines), !pid.isEmpty {
                    switch passages[pid] {
                    case nil: items.append(.failure("passage \(pid) is not in passages")); continue
                    case .failure(let why)?: items.append(.failure(why)); continue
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
                var r = ExerciseImport.validate(input, seq: i)
                // 跨页的题后面几页不能越过最后一页（`validate` 不知道页数）
                if case .success(let d) = r, let t, let page,
                   ExerciseRegion.runsPastEnd(page: page, next: d.payload.nextRegions, pageCount: t.pageCount) {
                    r = .failure(ExerciseImport.Rejected(stringLiteral: "next_regions runs past the last page (the document has \(t.pageCount) pages)"))
                }
                items.append(r)
            }
            // 章节没给的按页码从 PDF 自带目录里查（`EXERCISE-PLAN.md §2.3`）；文件不在 / 没目录 → 空。
            // 不分章节的书（用户移除过分级 / 第一次导入时选了不分）保持不分，除非这次明说 `chapters: "toc"`（§14）。
            var keptFlat = false
            if mode != .flat, let t, let path = t.path,
               items.contains(where: { if case .success(let d) = $0 { d.chapter == nil } else { false } }) {
                let toc = (try? await DocReader.shared.withDocument(path: path) { ExerciseChapterNode.toc(of: $0) }) ?? []
                if !toc.isEmpty {
                    let existing = await MainActor.run {
                        t.ws.exercises(in: .document(t.id)).map { (page: $0.page, chapter: $0.chapter) }
                    }
                    if ExerciseChapter.usesTOC(mode, existing: existing, toc: toc) {
                        items = items.map { r in
                            guard case .success(var d) = r, let p = d.page else { return r }
                            d.autoChapter = ExerciseChapter.path(page: p, in: toc)
                            return .success(d)
                        }
                    } else {
                        keptFlat = true
                    }
                }
            }
            let client = ctx.clientName
            let checked = items
            let sent = passages.values.compactMap { if case .success(let p) = $0 { p } else { nil } }
            let r = try await MainActor.run {
                if let t { return try MCPFacade.shared.importExercises(t, items: checked, client: client, passages: sent) }
                return try MCPFacade.shared.importExercises(group: group ?? "", workspacePath: wsPath, items: checked,
                                                            client: client, passages: sent)
            }
            var lines = ["Saved exercises into \(group != nil ? "the group " : "")“\(r["title"] ?? "")”: \(r["created"] ?? 0) new, \(r["updated"] ?? 0) updated, \(r["rejected"] ?? 0) rejected."]
            for o in (r["results"] as? [MCPObject]) ?? [] where o["status"] as? String == "rejected" {
                lines.append("- #\(o["index"] ?? "") rejected: \(o["reason"] ?? "")")
            }
            if keptFlat {
                lines.append("This book is not grouped into chapters (the user took them off or chose no chapters), so these questions got none. Pass chapters: \"toc\" only if the user now asks for chapters.")
            }
            return MCPToolResult(text: lines.joined(separator: "\n"), structured: r)
        }
    }

    static func listExercisesTool() -> MCPTool {
        MCPTool(
            name: "list_exercises",
            title: "List exercises",
            description: "List the exercises saved in UniReader for a document (or the whole workspace with all_documents, or one group of questions not tied to a PDF with group), in practice order, with ids, question numbers, answers and the user's practice stats. Use it before update_exercises to match questions by number, e.g. when filling in answers from an answer key. With exercise_ids it returns just those questions (e.g. one the user referenced in the chat). groups in the result names the groups that exist.",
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
            let limit = min(200, max(1, try args.int("limit") ?? 50))
            let chapter = try chapterArg(args.raw["chapter"], at: "arguments")
            let tag = try args.string("tag")
            let ids = try stringsArg(args.raw["exercise_ids"], "exercise_ids", at: "arguments")
            let group = try args.string("group")
            let r = try await MainActor.run {
                try MCPFacade.shared.listExercises(documentId: docId, workspacePath: wsPath, allDocuments: all,
                                                   pages: pages, filter: filter, chapter: chapter, tag: tag,
                                                   exerciseIds: ids, group: group, offset: offset, limit: limit)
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
                "workspace": MCPSchema.string("Workspace .unrd path, only when the ids could be in several open workspaces."),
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
            let patches = try list.enumerated().map { i, raw -> MCPFacade.ExercisePatch in
                let path = "updates[\(i)]"
                guard let d = raw as? [String: Any] else { throw MCPInvalidParams("\(path) must be an object") }
                guard let id = try stringField(d, "id", at: path), !id.isEmpty else { throw MCPInvalidParams("\(path).id is required") }
                return MCPFacade.ExercisePatch(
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
                "workspace": MCPSchema.string("Workspace .unrd path, only when the ids could be in several open workspaces."),
                "ids": MCPSchema.array(of: MCPSchema.string("exercise id (full, or its first 8 characters)"), "Ids to delete (at most \(maxDeleteIds))"),
            ], required: ["ids"]),
            outputSchema: MCPSchema.object([
                "count": MCPSchema.integer("how many were deleted"),
                "ids": MCPSchema.array(of: MCPSchema.string("full id")),
            ]),
            tier: .delete
        ) { _, args in
            guard let list = args.raw["ids"] as? [Any], !list.isEmpty else { throw MCPInvalidParams("ids must be a non-empty array of strings") }
            let ids = try list.map { v -> String in
                guard let s = v as? String else { throw MCPInvalidParams("ids must be strings") }
                return s
            }
            guard ids.count <= maxDeleteIds else { throw MCPInvalidParams("at most \(maxDeleteIds) ids per call") }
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
                "exercise_ids": MCPSchema.array(of: MCPSchema.string("exercise id (full, or its first 8 characters)"), "Only these exercises (at most \(maxDeleteIds)); document_id, all_documents, group, pages, filter, chapter and tag are then ignored. If any id is not found, nothing is cleared."),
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
            let chapter = try chapterArg(args.raw["chapter"], at: "arguments")
            let tag = try args.string("tag")
            let ids = try stringsArg(args.raw["exercise_ids"], "exercise_ids", at: "arguments")
            if let ids, ids.count > maxDeleteIds { throw MCPInvalidParams("at most \(maxDeleteIds) exercise_ids per call") }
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

    // MARK: - 作答与批改（`EXERCISE-PLAN.md §11.4`）

    static let maxGrades = 50

    /// 一次作答在输出里的样子（`list_exercise_attempts` / `grade_exercise_attempts` 共用）。
    static var attemptOutputSchema: MCPObject {
        MCPSchema.object([
            "id": MCPSchema.string("attempt id"),
            "exercise_id": MCPSchema.string("exercise id"),
            "document_id": MCPSchema.string("source document"),
            "page": MCPSchema.integer("source page, 1-based"),
            "number": MCPSchema.string("question number as printed"),
            "type": MCPSchema.enumeration(["single", "multiple", "fill", "subjective"], "question type"),
            "stem": MCPSchema.string("question text (Markdown + $math$)"),
            "reference_answer": MCPSchema.string("the reference answer: option letters, the blanks in order (other accepted forms in brackets), or the worked answer; empty = none yet"),
            "reference_source": MCPSchema.enumeration(["book", "agent"], "where the reference answer came from"),
            "explanation": MCPSchema.string("explanation saved with the question"),
            "source": MCPSchema.enumeration(["practice", "book"], "practiced in UniReader, or written in the document and imported"),
            "created_at": MCPSchema.string("when it was answered (ISO 8601)"),
            "answer": MCPSchema.string("what the user wrote: option letters (choice), the text (subjective), or the blanks joined with \" / \" (fill)"),
            "blanks": MCPSchema.array(of: MCPSchema.string("one blank"), "fill questions: what the user wrote in each blank"),
            "blank_matches": MCPSchema.array(of: MCPSchema.boolean("matches"), "fill questions: whether each blank matches the reference answer exactly (after ignoring spaces and full-width forms); a false one may still be an equivalent form"),
            "has_handwriting": MCPSchema.boolean("the user wrote by hand for this question (its scratch paper, or handwriting saved with this answer); see it with render_exercise_answer"),
            "correct": MCPSchema.boolean("the verdict (absent = not graded yet)"),
            "judged_by": MCPSchema.enumeration(["app", "user", "agent"], "who gave the verdict: the app (choice / exactly matching blanks), the user, or an agent"),
            "feedback": MCPSchema.string("the agent's feedback (Markdown)"),
            "elapsed_ms": MCPSchema.integer("time spent, milliseconds"),
        ])
    }

    static func listExerciseAttemptsTool() -> MCPTool {
        MCPTool(
            name: "list_exercise_attempts",
            title: "List exercise answers",
            description: "List the user's answers to exercises, newest first — with the question, its reference answer and the verdict — so you can grade fill-in-the-blank and subjective answers (then save your verdict with grade_exercise_attempts). Narrow it with exercise_ids or document_id; ungraded_only lists only fill / subjective answers nobody has graded yet. Handwritten answers have has_handwriting: look at them with render_exercise_answer.",
            inputSchema: MCPSchema.object(writeTargetProperties.merging([
                "exercise_ids": MCPSchema.array(of: MCPSchema.string("exercise id (full, or its first 8 characters)"), "Only answers to these exercises"),
                "ungraded_only": MCPSchema.boolean("Only fill / subjective answers that are not graded yet", default: false),
                "offset": MCPSchema.integer("Skip this many (paging)", min: 0),
                "limit": MCPSchema.integer("At most this many (default 20)", min: 1, max: 100),
            ]) { a, _ in a }),
            outputSchema: MCPSchema.object([
                "workspace": MCPSchema.string("workspace name"),
                "total": MCPSchema.integer("matching answers in all"), "offset": MCPSchema.integer("offset used"),
                "attempts": MCPSchema.array(of: attemptOutputSchema),
            ]),
            tier: .read
        ) { _, args in
            let docId = try args.string("document_id"), wsPath = try args.string("workspace")
            let ids = try stringsArg(args.raw["exercise_ids"], "exercise_ids", at: "arguments")
            let open = try args.bool("ungraded_only", default: false)
            let offset = max(0, try args.int("offset") ?? 0)
            let limit = min(100, max(1, try args.int("limit") ?? 20))
            let r = try await MainActor.run {
                try MCPFacade.shared.listExerciseAttempts(exerciseIds: ids, documentId: docId, workspacePath: wsPath,
                                                          ungradedOnly: open, offset: offset, limit: limit)
            }
            let list = (r["attempts"] as? [MCPObject]) ?? []
            var lines = ["\(r["total"] ?? 0) answer(s); showing \(list.count) from \(offset)."]
            for a in list {
                let verdict = (a["correct"] as? Bool).map { $0 ? "right" : "wrong" } ?? "ungraded"
                let hand = a["has_handwriting"] as? Bool == true ? " + handwriting" : ""
                let ans = Exercise.collapse(a["answer"] as? String ?? "")
                lines.append("- [\((a["id"] as? String ?? "").prefix(8))] #\(a["number"] ?? "") \(a["type"] ?? "") · \(verdict) · \(ans.prefix(60))\(hand)")
            }
            return MCPToolResult(text: lines.joined(separator: "\n"), structured: r)
        }
    }

    static func openExercisesTool() -> MCPTool {
        MCPTool(
            name: "open_exercises",
            title: "Open exercises",
            description: "Show exercises in UniReader's practice tab: a book's questions, one chapter, the mistakes (错题本) or the starred ones (收藏), optionally only one tag, the ones not done yet or the ones wrong last time — and stop on one question with exercise_id (e.g. the one you are explaining, or the next one the user should do). With just exercise_id it opens that question in its own book. Moves the user's view like open_document.",
            inputSchema: MCPSchema.object([
                "workspace": MCPSchema.string("Workspace .unrd path, only when it could be ambiguous."),
                "exercise_id": MCPSchema.string("Stop on this question (full id or its first 8 characters); it must be in the group you open."),
                "document_id": MCPSchema.string("Only this book. Default: the book of exercise_id (for list all); none for mistakes / starred = every book."),
                "group": MCPSchema.string("Only this group of questions not tied to a PDF (a name from list_exercises' groups; \"\" = the ones in no group) instead of a book. Default: the group of exercise_id when that question is not tied to a PDF."),
                "chapter": MCPSchema.array(of: MCPSchema.string("level"), "Only this chapter and its sub-sections (path, top level first, as in list_exercises); needs a book or a group."),
                "list": MCPSchema.enumeration(["all", "mistakes", "starred"], "All questions, the mistakes or the starred ones", default: "all"),
                "filter": MCPSchema.enumeration(["all", "not_done", "last_wrong"], "Only the questions not done yet, or a redo round of the ones wrong last time (not_done is not offered for mistakes). Omit to keep the tab's current filter."),
                "tag": MCPSchema.string("Only questions with this tag; \"\" = no tag filter. Omit to keep the tab's current one."),
                "view": MCPSchema.enumeration(["practice", "list"], "One question at a time, or the list. Default: practice when exercise_id is given, otherwise unchanged."),
                "activate": MCPSchema.boolean("Bring UniReader and the window to front", default: true),
            ]),
            outputSchema: MCPSchema.object(exerciseTabProperties.merging([
                "window_id": MCPSchema.string("window id"), "session_id": MCPSchema.string("tab / session id"),
            ]) { a, _ in a }),
            tier: .navigate
        ) { ctx, args in
            let id = try args.string("exercise_id")
            let docId = try args.string("document_id"), wsPath = try args.string("workspace")
            let chapter = try chapterArg(args.raw["chapter"], at: "arguments")
            let list = try args.string("list") ?? "all"
            guard ["all", "mistakes", "starred"].contains(list) else { throw MCPInvalidParams("list must be all, mistakes or starred") }
            let filter = try args.string("filter"), tag = try args.string("tag")
            let group = try args.string("group")
            let view = try args.string("view")
            if let view, !["practice", "list"].contains(view) { throw MCPInvalidParams("view must be practice or list") }
            let activate = try args.bool("activate", default: true)
            if ctx.fromInAppAgent, !AgentFollow.enabled {
                return MCPToolResult(text: AgentFollow.declined, structured: [:])
            }
            let r = try await MainActor.run {
                try MCPFacade.shared.openExercises(exerciseId: id, documentId: docId, chapter: chapter, list: list, view: view,
                                                   filter: filter, tag: tag, group: group, workspacePath: wsPath, activate: activate)
            }
            return MCPToolResult(text: "Opened " + exerciseTabSummary(r), structured: r)
        }
    }

    /// 习题标签状态的一段文字（`open_exercises` / `get_current_view` 共用）。
    static func exerciseTabSummary(_ r: MCPObject) -> String {
        var lines = ["“\(r["group"] ?? "")” · \(r["view"] ?? "practice") view · \(r["count"] ?? 0) question(s)"
                     + ((r["filter"] as? String).flatMap { $0 == "all" ? nil : " · filter \($0)" } ?? "")
                     + ((r["tag"] as? String).map { " · tag \($0)" } ?? "")
                     + " · this round \(r["done_this_round"] ?? 0) done, \(r["right_this_round"] ?? 0) right"]
        if let c = r["current"] as? MCPObject {
            let pages = (c["last_page"] as? Int).map { "p.\(c["page"] ?? "?")–\($0)" } ?? "p.\(c["page"] ?? "?")"
            lines.append("Current: question \(r["position"] ?? 0) of \(r["count"] ?? 0) — exercise_id \(c["id"] ?? "") · \(pages) #\(c["number"] ?? "") \(c["type"] ?? "")")
            lines.append("Stem: " + String(Exercise.collapse(c["stem"] as? String ?? "").prefix(200)))
            if let s = c["on_screen"] as? MCPObject {
                if s["answered"] as? Bool == true {
                    let ans = (s["blanks"] as? [String]).map { $0.joined(separator: " / ") } ?? (s["answer"] as? String ?? "")
                    let verdict = (s["correct"] as? Bool).map { $0 ? "right" : "wrong" } ?? "not judged"
                    lines.append("On screen: answered “\(Exercise.collapse(ans).prefix(120))” (\(verdict), \(s["from"] ?? "")\((s["attempt_id"] as? String).map { ", attempt_id \($0)" } ?? ""))")
                } else {
                    lines.append("On screen: not answered yet")
                }
            }
        } else {
            lines.append("No question to show in this view.")
        }
        if let sel = r["selected_ids"] as? [String], !sel.isEmpty { lines.append("Selected in the list: \(sel.joined(separator: ", "))") }
        if let w = r["window_id"] { lines.append("session_id \(r["session_id"] ?? "") · window_id \(w)") }
        return lines.joined(separator: "\n")
    }

    static func renderExerciseTool() -> MCPTool {
        MCPTool(
            name: "render_exercise",
            title: "Show a question as printed",
            description: "Render an exercise as it is printed in its PDF — the same picture the user sees under Original while practicing: the question's box (region; with next_regions the parts on the following pages are stacked below), or the whole page when it has no box. Use it to see figures, tables and layout the text cannot carry. JPEG.",
            inputSchema: MCPSchema.object([
                "workspace": MCPSchema.string("Workspace .unrd path, only when the id could be in several open workspaces."),
                "exercise_id": MCPSchema.string("Exercise id (full, or its first 8 characters)"),
                "width": MCPSchema.integer("Image width in pixels (default 1400)", min: 400, max: 2400),
            ], required: ["exercise_id"]),
            outputSchema: MCPSchema.object([
                "exercise_id": MCPSchema.string("full exercise id"),
                "pages": MCPSchema.array(of: MCPSchema.integer("1-based"), "the pages in the picture, top to bottom"),
                "cropped": MCPSchema.boolean("true = only the question's box; false = the whole page (the question has no box yet)"),
                "width": MCPSchema.integer("pixels"), "height": MCPSchema.integer("pixels"),
            ]),
            tier: .read
        ) { _, args in
            guard let id = try args.string("exercise_id"), !id.isEmpty else { throw MCPInvalidParams("exercise_id is required") }
            let wsPath = try args.string("workspace")
            let width = min(2400, max(400, try args.int("width") ?? 1400))
            var (r, src) = try await MainActor.run { try MCPFacade.shared.exerciseImageSource(id, workspacePath: wsPath) }
            // 出图在 `ExerciseOriginal` 自己的队列上（同一本 PDF 只许一条队列碰），别占着并发线程池等
            let out = await withCheckedContinuation { cont in
                DispatchQueue.global(qos: .userInitiated).async { cont.resume(returning: ExerciseOriginal.jpegSized(src, pixelWidth: width)) }
            }
            guard let out else { throw MCPToolError("could not render the page of exercise \(id)") }
            r["width"] = out.width
            r["height"] = out.height
            let pages = (r["pages"] as? [Int] ?? []).map(String.init).joined(separator: ", ")
            return MCPToolResult(text: "Exercise \(r["exercise_id"] ?? id) as printed, page(s) \(pages)\((r["cropped"] as? Bool) == true ? "" : " (whole page: no box set)"), \(out.width)×\(out.height) px.",
                                 structured: r, image: (out.data, "image/jpeg"))
        }
    }

    static func renderExerciseAnswerTool() -> MCPTool {
        MCPTool(
            name: "render_exercise_answer",
            title: "Show a handwritten answer",
            description: "Render the user's handwriting for an answer as a PNG: the question's scratch paper (each question has one; the user works on it before and after answering), or, for older answers without one, the handwriting saved with the answer. Use it when list_exercise_attempts says has_handwriting.",
            inputSchema: MCPSchema.object([
                "workspace": MCPSchema.string("Workspace .unrd path, only when the id could be in several open workspaces."),
                "attempt_id": MCPSchema.string("Attempt id from list_exercise_attempts (full, or its first 8 characters)"),
                "width": MCPSchema.integer("Image width in pixels (default 1200)", min: 400, max: 2400),
            ], required: ["attempt_id"]),
            outputSchema: MCPSchema.object([
                "attempt_id": MCPSchema.string("full attempt id"),
                "exercise_id": MCPSchema.string("exercise id"),
                "width": MCPSchema.integer("pixels"), "height": MCPSchema.integer("pixels"),
                "from": MCPSchema.string("scratch_paper = the question's scratch paper; answer = handwriting saved with this answer (older answers)"),
            ]),
            tier: .read
        ) { _, args in
            guard let id = try args.string("attempt_id"), !id.isEmpty else { throw MCPInvalidParams("attempt_id is required") }
            let wsPath = try args.string("workspace")
            let width = min(2400, max(400, try args.int("width") ?? 1200))
            let (r, png) = try await MainActor.run {
                try MCPFacade.shared.renderExerciseAnswer(id, workspacePath: wsPath, width: width)
            }
            return MCPToolResult(text: "Handwritten answer \(String(describing: r["attempt_id"] ?? "")), \(r["width"] ?? 0)×\(r["height"] ?? 0) px.",
                                 structured: r, image: (png, "image/png"))
        }
    }

    static func gradeExerciseAttemptsTool() -> MCPTool {
        let grade = MCPSchema.object([
            "attempt_id": MCPSchema.string("Attempt id from list_exercise_attempts (full, or its first 8 characters)"),
            "correct": MCPSchema.boolean("Your verdict: true = right, false = wrong"),
            "feedback": MCPSchema.string("Short feedback for the user (Markdown + $math$): what is right, what is missing or wrong, how to fix it. Write it in the user's language. \(MCPGuidance.math)"),
        ], required: ["attempt_id", "correct"])
        return MCPTool(
            name: "grade_exercise_attempts",
            title: "Grade exercise answers",
            description: "Save your verdict (right / wrong) and feedback on the user's fill-in-the-blank or subjective answers, after comparing them with the reference answer (list_exercise_attempts, render_exercise_answer for handwriting). Your verdict replaces any earlier one, including the user's own; a wrong answer puts the question into the user's mistake list. When there is no reference answer, judge it yourself and say so in the feedback. Choice questions are judged by the app and cannot be graded here. Every grade is checked first; if any one is invalid, nothing is saved.",
            inputSchema: MCPSchema.object([
                "workspace": MCPSchema.string("Workspace .unrd path, only when the ids could be in several open workspaces."),
                "grades": MCPSchema.array(of: grade, "Verdicts, one per answer (at most \(maxGrades))"),
            ], required: ["grades"]),
            outputSchema: MCPSchema.object([
                "count": MCPSchema.integer("answers graded"),
                "attempts": MCPSchema.array(of: attemptOutputSchema),
            ]),
            tier: .write
        ) { _, args in
            guard let list = args.raw["grades"] as? [Any], !list.isEmpty else {
                throw MCPInvalidParams("grades must be a non-empty array")
            }
            guard list.count <= maxGrades else { throw MCPInvalidParams("at most \(maxGrades) grades per call") }
            let grades = try list.enumerated().map { i, raw -> MCPFacade.ExerciseGrade in
                let path = "grades[\(i)]"
                guard let d = raw as? [String: Any] else { throw MCPInvalidParams("\(path) must be an object") }
                guard let id = try stringField(d, "attempt_id", at: path), !id.isEmpty else {
                    throw MCPInvalidParams("\(path).attempt_id is required")
                }
                guard let c = try boolField(d, "correct", at: path) else { throw MCPInvalidParams("\(path).correct is required") }
                return MCPFacade.ExerciseGrade(attemptId: id, correct: c, feedback: try stringField(d, "feedback", at: path))
            }
            let wsPath = try args.string("workspace")
            let r = try await MainActor.run { try MCPFacade.shared.gradeExerciseAttempts(grades, workspacePath: wsPath) }
            return MCPToolResult(text: "Graded \(r["count"] ?? 0) answer(s).", structured: r)
        }
    }
}
