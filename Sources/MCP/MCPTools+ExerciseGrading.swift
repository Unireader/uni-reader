import Foundation
import UniCore

/// 习题工具：作答记录与批改（`EXERCISE-PLAN.md §11.4`；清理方案 T18 从 MCPTools+Exercises 拆出）。
extension MCPTools {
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
            description: "List the user's answers to exercises, newest first — with the question, its reference answer and the verdict — so you can grade fill-in-the-blank and subjective answers (then save your verdict with grade_exercise_attempts). Narrow it with exercise_ids or document_id; ungraded_only lists only fill / subjective answers nobody has graded yet; wrong_only only the wrong ones; since / until a time range. Handwritten answers have has_handwriting: look at them with render_exercise_answer.",
            inputSchema: MCPSchema.object(writeTargetProperties.merging([
                "exercise_ids": MCPSchema.array(of: MCPSchema.string("exercise id (full, or its first 8 characters)"), "Only answers to these exercises"),
                "ungraded_only": MCPSchema.boolean("Only fill / subjective answers that are not graded yet", default: false),
                "wrong_only": MCPSchema.boolean("Only answers judged wrong", default: false),
                "since": MCPSchema.string("Only answers given at or after this time: a day (2026-12-01 = from that day's start, local time) or an ISO 8601 time"),
                "until": MCPSchema.string("Only answers given before this time: a day (2026-12-08 = before that day starts, local time) or an ISO 8601 time"),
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
            let ids = try args.strings("exercise_ids")
            let open = try args.bool("ungraded_only", default: false)
            let wrong = try args.bool("wrong_only", default: false)
            let since = try args.date("since"), until = try args.date("until")
            let offset = max(0, try args.int("offset") ?? 0)
            let limit = try args.int("limit") ?? 20
            let r = try await MainActor.run {
                try MCPFacade.shared.listExerciseAttempts(exerciseIds: ids, documentId: docId, workspacePath: wsPath,
                                                          ungradedOnly: open, wrongOnly: wrong, since: since, until: until,
                                                          offset: offset, limit: limit)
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
                "workspace": MCPSchema.string("Workspace (its .unrd path or its name), only when it could be ambiguous."),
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
            let chapter = try args.strings("chapter")
            let list = try args.string("list") ?? "all"
            guard ["all", "mistakes", "starred"].contains(list) else { throw MCPInvalidParams("list must be all, mistakes or starred") }
            let filter = try args.string("filter"), tag = try args.string("tag")
            let group = try args.string("group")
            let view = try args.string("view")
            if let view, !["practice", "list"].contains(view) { throw MCPInvalidParams("view must be practice or list") }
            let activate = try args.bool("activate", default: true)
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
            description: "Render an exercise as it is printed in its PDF — the same picture the user sees under Original while practicing: the question's box (region; with next_regions the parts on the following pages are stacked below), or the whole page when it has no box. Use it to see figures, tables and layout the text cannot carry. When the whole page is too small to read, pass region to zoom into part of the question's page. JPEG.",
            inputSchema: MCPSchema.object([
                "workspace": MCPSchema.string("Workspace (its .unrd path or its name), only when the id could be in several open workspaces."),
                "exercise_id": MCPSchema.string("Exercise id (full, or its first 8 characters)"),
                "width": MCPSchema.integer("Image width in pixels (default 1400)", min: 400, max: 2400),
                "region": MCPSchema.array(of: MCPSchema.number("0…1"), "Only this part of the question's page, [x, y, w, h] normalized with the top-left origin (as in render_page and update_exercises region), instead of the saved box or the whole page; width then applies to the part — e.g. to zoom into a timing diagram"),
            ], required: ["exercise_id"]),
            outputSchema: MCPSchema.object([
                "exercise_id": MCPSchema.string("full exercise id"),
                "pages": MCPSchema.array(of: MCPSchema.integer("1-based"), "the pages in the picture, top to bottom"),
                "cropped": MCPSchema.boolean("true = only the question's box (or the region you passed); false = the whole page (the question has no box yet)"),
                "region": MCPSchema.array(of: MCPSchema.number("0…1"), "the region rendered, if region was given"),
                "width": MCPSchema.integer("pixels"), "height": MCPSchema.integer("pixels"),
            ]),
            tier: .read
        ) { _, args in
            guard let id = try args.string("exercise_id"), !id.isEmpty else { throw MCPInvalidParams("exercise_id is required") }
            let wsPath = try args.string("workspace")
            let width = min(2400, max(400, try args.int("width") ?? 1400))
            let region = try args.rect("region")
            var (r, src) = try await MainActor.run { try MCPFacade.shared.exerciseImageSource(id, workspacePath: wsPath, region: region) }
            // 出图在 `ExerciseOriginal` 自己的队列上（同一本 PDF 只许一条队列碰），别占着并发线程池等
            let out = await withCheckedContinuation { cont in
                DispatchQueue.global(qos: .userInitiated).async { cont.resume(returning: ExerciseOriginal.jpegSized(src, pixelWidth: width)) }
            }
            guard let out else { throw MCPToolError("could not render the page of exercise \(id)") }
            r["width"] = out.width
            r["height"] = out.height
            let pages = (r["pages"] as? [Int] ?? []).map(String.init).joined(separator: ", ")
            // 整页（题没框）：告诉 Agent 怎么放大、怎么把框存下来（2026-12-12：整页双页扫描图里的时序图太小，它不知道能裁）
            let whole = (r["cropped"] as? Bool) == true ? ""
                : " (whole page: no box set — if it is too small to read, call again with region [x, y, w, h] of the part you need; to save the question's box so the user sees it under Original too, use update_exercises region)"
            return MCPToolResult(text: "Exercise \(r["exercise_id"] ?? id) as printed, page(s) \(pages)\(whole), \(out.width)×\(out.height) px.",
                                 structured: r, image: (out.data, "image/jpeg"))
        }
    }

    static func renderExerciseAnswerTool() -> MCPTool {
        MCPTool(
            name: "render_exercise_answer",
            title: "Show a handwritten answer",
            description: "Render the user's handwriting for an answer as a PNG: the question's scratch paper (each question has one; the user works on it before and after answering), or, for older answers without one, the handwriting saved with the answer. Use it when list_exercise_attempts says has_handwriting.",
            inputSchema: MCPSchema.object([
                "workspace": MCPSchema.string("Workspace (its .unrd path or its name), only when the id could be in several open workspaces."),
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
                "workspace": MCPSchema.string("Workspace (its .unrd path or its name), only when the ids could be in several open workspaces."),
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
