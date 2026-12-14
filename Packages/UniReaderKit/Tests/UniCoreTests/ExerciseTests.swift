import Foundation
import Testing
@testable import UniCore
@testable import UniStore

/// 习题（`EXERCISE-PLAN.md`）回归测试：导入校验 / 规整、去重、库读写、错题本规则、作答统计、
/// 删文档级联、回收站归档与恢复、「关联为同一文档」带走习题。
/// （由 `spike/exercise-test.swift` 迁来，2026-12-05，清理方案 §2.4。）
@Suite struct ExerciseTests {
    @Test func exercise() throws {

        setvbuf(stdout, nil, _IONBF, 0)
        var pass = 0, fail = 0
        func check(_ cond: Bool, _ msg: @autoclosure () -> String, sourceLocation: SourceLocation = #_sourceLocation) {
            if cond { pass += 1 } else { fail += 1 }
            #expect(cond, Comment(rawValue: msg()), sourceLocation: sourceLocation)
        }

        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ex_test_\(UInt64.random(in: 0..<1_000_000))")
        try? FileManager.default.removeItem(at: tmp)
        try! FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let store = try LibraryStore(workspaceFolder: tmp)

        func doc(_ title: String, _ hash: String) -> LibDocument {
            try! store.findOrCreate(hash: hash, title: title, pageCount: 20, path: "PDFs/\(hash).pdf", isRelative: false).document
        }
        func input(_ stem: String?, _ opts: [(String?, String?)] = [("A", "甲"), ("B", "乙"), ("C", "丙"), ("D", "丁")],
                   type: String? = nil, answer: String? = nil, src: String? = nil, number: String? = nil,
                   section: String? = nil, page: Int? = 0, region: [Double]? = nil, figure: Bool? = nil) -> ExerciseInput {
            ExerciseInput(page: page, type: type, number: number, section: section, stem: stem,
                          options: opts.map { (key: $0.0, text: $0.1) }, answer: answer, answerSource: src,
                          explanation: nil, region: region, figure: figure)
        }
        func ok(_ i: ExerciseInput, seq: Int = 0) -> ExerciseDraft? {
            if case .success(let d) = ExerciseImport.validate(i, seq: seq) { return d }
            return nil
        }
        func reason(_ i: ExerciseInput) -> String? {
            if case .failure(let r) = ExerciseImport.validate(i, seq: 0) { return r.reason }
            return nil
        }
        func row(_ d: ExerciseDraft, doc: String, id: String = UUID().uuidString) throws -> LibExercise {
            LibExercise(id: id, documentId: doc, page: d.page, seq: d.seq, kind: d.kind.rawValue, number: d.number,
                        section: d.section, payload: try d.payload.data(), starred: false, wrong: false, source: "test",
                        createdAt: .now, updatedAt: .now)
        }

        print("— 建表")
        check(LibraryStore.schemaVersion >= 28, "schema 版本不低于 28（v28 = 习题可以不关联 PDF，不改表；v27 = 题目上的高亮；v26 = 日程；v25 = Agent 记忆与对话记录；v24 = 题目标签；v21 = 填空 / 主观题，作答多三列；v22 = 题目笔记；v23 = Agent 上下文）")
        check((try? store.exercises()) != nil, "exercise 表可查")

        print("— 校验与规整")
        let good = ok(input("设 $f(x)=x^2$，则 $f'(1)=$", answer: "c", src: "book", number: " 5 "))
        check(good != nil, "合格单选题通过")
        check(good?.kind == .single, "没写题型、答案 1 个 → 单选")
        check(good?.payload.answer == ["C"], "答案小写规整成大写")
        check(good?.payload.answerSource == "book", "答案来源保留")
        check(good?.number == "5", "题号去首尾空白")
        check(ok(input("多选", answer: "A, C", src: "agent"))?.kind == .multiple, "没写题型、答案 2 个 → 多选")
        check(ok(input("多选", answer: "C、A", src: "agent"))?.payload.answer == ["A", "C"], "「C、A」→ [A, C]（排序）")
        check(ok(input("键", [("(a)", "x"), ("B.", "y")]))?.payload.options.map(\.key) == ["A", "B"], "「(a)」「B.」规整成 A / B")
        check(reason(input("   ")) == "stem is empty", "空题干退回")
        check(reason(input("x", [("A", "1")]))?.contains("at least 2") == true, "只有 1 个选项退回")
        check(reason(input("x", (0..<9).map { _ in ("A", "1") }))?.contains("at most 8") == true, "9 个选项退回")
        check(reason(input("x", [("A", "1"), ("AB", "2")]))?.contains("invalid key") == true, "选项键不是单字母退回")
        check(reason(input("x", [("A", "1"), ("a", "2")]))?.contains("duplicate") == true, "重复选项键退回")
        check(reason(input("x", [("A", "1"), ("B", " ")]))?.contains("figure") == true, "选项没文字且没标 figure 退回")
        check(ok(input("x", [("A", ""), ("B", "")], figure: true)) != nil, "选项是图（figure）时文字可以空")
        check(reason(input("x", answer: "E", src: "book"))?.contains("not one of the options") == true, "答案不在选项里退回")
        check(reason(input("x", answer: "1", src: "book"))?.contains("option letters") == true, "答案不是字母退回")
        check(reason(input("x", type: "single", answer: "AB", src: "book"))?.contains("exactly one") == true, "单选给两个答案退回")
        check(reason(input("x", answer: "A"))?.contains("answer_source") == true, "有答案没写来源退回")
        check(reason(input("x", answer: "A", src: "guess"))?.contains("answer_source") == true, "答案来源写错退回")
        check(ok(input("x")) != nil && ok(input("x"))?.payload.answer == [], "没有答案也能导入")
        check(reason(input("x", type: "judge"))?.contains("type") == true, "不认识的题型退回")
        check(reason(input("x", region: [0.1, 0.2, 0, 0.3]))?.contains("region") == true, "region 宽为 0 退回")
        check(reason(input("x", region: [0.1, 0.2, 0.3]))?.contains("region") == true, "region 不是 4 个数退回")
        check(reason(input("x", region: [0.1, 1.2, 0.3, 0.3]))?.contains("region") == true, "region 越出 0~1 退回")
        check(ok(input("x", region: [0.1, 0.2, 0.8, 0.1]))?.payload.region == [0.1, 0.2, 0.8, 0.1], "合格 region 保留")

        print("— payload 编解码")
        let p = ExercisePayload(stem: "s", options: [ExerciseOption(key: "A", text: "a"), ExerciseOption(key: "B", text: "b")],
                                answer: ["B"], answerSource: "book", explanation: "因为", region: [0, 0, 1, 0.5], figure: true)
        check((try? JSONDecoder().decode(ExercisePayload.self, from: (try p.data()))) == p, "编解码回环一致")
        let json = String(data: (try p.data()), encoding: .utf8) ?? ""
        check(json.contains("\"answer_source\""), "键是 snake_case")
        let old = try! JSONDecoder().decode(ExercisePayload.self, from: Data(#"{"stem":"s","options":[{"key":"A","text":"a"}]}"#.utf8))
        check(old.answer == [] && old.figure == false && old.region == nil, "缺键的老 payload 按默认值读出")
        check(!String(data: (try ExercisePayload(stem: "s", options: []).data()), encoding: .utf8)!.contains("figure"),
              "figure=false 不写进 JSON（省字节）")

        print("— 判题")
        var ex = Exercise(row: try row(good!, doc: "x"))!
        check(ex.judge(["C"]) == true, "选对 → 对")
        check(ex.judge(["A"]) == false, "选错 → 错")
        check(ex.judge(["A", "C"]) == false, "多选了 → 错")
        ex.payload.answer = ["A", "C"]
        check(ex.judge(["A"]) == false, "多选题少选 → 错")
        check(ex.judge(["C", "A"]) == true, "多选题全对（顺序无关）→ 对")
        ex.payload.answer = []
        check(ex.judge(["A"]) == nil, "没有答案 → 没法判（nil）")
        check(Exercise.answerString(["C", "A"]) == "AC", "作答串按字母序")
        check(Exercise(row: LibExercise(id: "z", documentId: nil, page: nil, seq: 0, kind: 9, number: "", section: "",
                                        payload: (try p.data()), starred: false, wrong: false, source: "", createdAt: .now,
                                        updatedAt: .now)) == nil, "不认识的题型（以后的新题型）解码为 nil，跳过")

        print("— 库读写与去重")
        let d1 = doc("线代习题", "h1")
        let a = ok(input("第一题", answer: "A", src: "book", number: "1", section: "第一章"), seq: 0)!
        let b = ok(input("第二题", number: "2", section: "第一章"), seq: 1)!
        let ra = try row(a, doc: d1.id), rb = try row(b, doc: d1.id)
        try store.upsertExercises([ra, rb])
        check(try store.exercises(documentId: d1.id).map(\.id) == [ra.id, rb.id], "按页内先后读回")
        check(try store.exercises(documentId: d1.id, page: 0).count == 2, "按页取")
        check(try store.exercises(documentId: d1.id, page: nil).isEmpty, "page IS NULL 那一组是空的")
        // 同题号同章节再导一次 → 命中
        let again = ok(input("第二题（改）", answer: "B", src: "book", number: "2", section: "第一章"), seq: 1)!
        check(ExerciseImport.match(again, in: try store.exercises(documentId: d1.id, page: 0))?.id == rb.id, "题号 + 章节相同 → 认作同一道")
        let other = ok(input("第二题", number: "2", section: "第二章"))!
        check(ExerciseImport.match(other, in: try store.exercises(documentId: d1.id, page: 0)) == nil, "章节不同的同号题不算同一道")
        // 没题号：按规整后的题干认
        let n1 = ok(input("无题号 的 题"))!
        let rn = try row(n1, doc: d1.id)
        try store.upsertExercise(rn)
        check(ExerciseImport.match(ok(input("无题号的题"))!, in: try store.exercises(documentId: d1.id, page: 0))?.id == rn.id,
              "没题号 → 题干去空白后相同即同一道")
        check(ExerciseImport.match(ok(input("无题号的另一题"))!, in: try store.exercises(documentId: d1.id, page: 0)) == nil,
              "题干不同不算")

        print("— 收藏 / 错题本不被重导冲掉")
        try store.setExerciseStarred(id: rb.id, true)
        try store.setExerciseWrong(id: rb.id, true)
        var rb2 = try row(again, doc: d1.id, id: rb.id)
        rb2.starred = false; rb2.wrong = false        // 重导时带的是默认值
        try store.upsertExercise(rb2)
        let back = try store.exercise(id: rb.id)!
        check(back.starred && back.wrong, "upsert 只覆盖内容列，收藏与错题本保持")
        check(Exercise(row: back)?.payload.stem == "第二题（改）", "内容确实更新了")

        print("— 错题本规则（答错进，只能手动出）")
        try store.setExerciseWrong(id: ra.id, false)
        try store.recordExerciseAttempt(LibExerciseAttempt(id: UUID().uuidString, exerciseId: ra.id, answer: "A",
                                                           correct: true, elapsedMs: 1200, createdAt: .now))
        check(try store.exercise(id: ra.id)?.wrong == false, "答对不进错题本")
        try store.recordExerciseAttempt(LibExerciseAttempt(id: UUID().uuidString, exerciseId: ra.id, answer: "B",
                                                           correct: false, elapsedMs: 800,
                                                           createdAt: Date(timeIntervalSinceNow: 1)))
        check(try store.exercise(id: ra.id)?.wrong == true, "答错 → 进错题本")
        try store.recordExerciseAttempt(LibExerciseAttempt(id: UUID().uuidString, exerciseId: ra.id, answer: "A",
                                                           correct: true, elapsedMs: 500,
                                                           createdAt: Date(timeIntervalSinceNow: 2)))
        check(try store.exercise(id: ra.id)?.wrong == true, "之后答对也不自动出")
        try store.recordExerciseAttempt(LibExerciseAttempt(id: UUID().uuidString, exerciseId: rn.id, answer: "C",
                                                           correct: nil, elapsedMs: 0, createdAt: .now))
        check(try store.exercise(id: rn.id)?.wrong == false, "没答案的题（correct=nil）不进错题本")
        try store.setExerciseWrong(id: ra.id, false)
        check(try store.exercise(id: ra.id)?.wrong == false, "手动移出")
        let attempts = try store.exerciseAttempts(exerciseId: ra.id)
        check(attempts.count == 3 && attempts.map(\.answer) == ["A", "B", "A"], "作答记录按时间读回")
        check(attempts[1].correct == false && attempts[1].elapsedMs == 800, "作答的对错与用时存对")
        check(try store.exerciseAttempts(exerciseId: rn.id).first?.correct == nil, "correct=nil 存成 NULL 读回 nil")

        print("— 统计")
        let st = try store.exerciseAttemptStats()
        let sa = st[ra.id]
        check(sa?.attempts == 3 && sa?.correct == 2 && sa?.wrong == 1 && sa?.lastCorrect == true, "做过的题：次数 / 对 / 错 / 最近一次")
        check(sa?.lastAnswer == "A" && sa?.lastAt != nil && sa?.markedAnswer == nil, "最近一次在 App 里的作答：选了什么、什么时候")
        check(st[rn.id]?.attempts == 1 && st[rn.id]?.lastCorrect == nil, "最近一次没法判 → lastCorrect nil")
        check(try store.exerciseAttemptStats(ids: [ra.id]) == [ra.id: sa!], "只算一道：与整表汇总里那一道相同")
        check(try store.exerciseAttemptStats(ids: [ra.id, rn.id, "没做过"]) == st.filter { [ra.id, rn.id].contains($0.key) },
              "几道一起算；没做过的不在结果里")
        check(try store.exerciseAttemptStats(ids: []).isEmpty, "一道都不给：空")
        check(st[rb.id] == nil, "没做过的题不在统计里")
        let c = try store.exerciseCounts()
        check(c.total == 3 && c.wrong == 1 && c.starred == 1 && c.byDocument[d1.id] == 3, "侧栏的数：总 3 / 错 1 / 藏 1 / 本篇 3")

        print("— 标签范围")
        check(ExerciseScope(key: "all") == .all && ExerciseScope(key: "wrong") == .wrong, "范围键回环")
        check(ExerciseScope(rowID: ExerciseScope.document("ABC").rowID) == .document("ABC"), "文档范围 rowID 回环")
        check(ExerciseScope(key: "doc:") == nil && ExerciseScope(key: "x") == nil, "坏键 → nil")
        check(ExerciseScope.wrong.includes(Exercise(row: try store.exercise(id: rb.id)!)!), "错题本范围含错题")
        check(!ExerciseScope.starred.includes(Exercise(row: try store.exercise(id: ra.id)!)!), "收藏范围不含没收藏的")

        print("— 回收站：删几道题")
        let snap1 = tmp.appendingPathComponent("trash1.sqlite").path
        let arc = try store.archiveExercises(ids: [ra.id, rb.id], to: snap1)
        check(arc.counts.exercise == 2 && arc.counts.total == 2, "归档数到 2 道")
        try store.deleteExercises(ids: [ra.id, rb.id])
        check(try store.exercises(documentId: d1.id).count == 1, "删掉 2 道，剩 1 道")
        check(try store.exerciseAttempts(exerciseId: ra.id).isEmpty, "作答记录随题级联删掉")
        let n = try store.restoreTrash(snapshot: snap1, remapDocumentId: nil)
        check(n == 5, "恢复 5 行（2 道题 + 3 次作答），实际 \(n)")
        check(try store.exerciseAttempts(exerciseId: ra.id).count == 3, "作答记录一起回来")
        check(try store.exercise(id: rb.id)?.starred == true, "收藏状态一起回来")
        _ = try store.restoreTrash(snapshot: snap1, remapDocumentId: nil)
        check(try store.exercises(documentId: d1.id).count == 3 && (try store.exerciseAttempts(exerciseId: ra.id).count) == 3,
              "重复恢复幂等（OR IGNORE 不把作答记录冲掉）")

        print("— 回收站：删整篇文档")
        let snap2 = tmp.appendingPathComponent("trash2.sqlite").path
        let arc2 = try store.archiveDocument(id: d1.id, to: snap2)
        check(arc2.counts.exercise == 3, "文档快照里带着 3 道题")
        try store.deleteDocument(id: d1.id)
        check(try store.exercises().isEmpty, "删文档 → 题级联删掉")
        check(try store.exerciseAttemptStats().isEmpty, "作答记录也没了")
        _ = try store.restoreTrash(snapshot: snap2, remapDocumentId: nil)
        check(try store.exercises(documentId: d1.id).count == 3, "恢复文档 → 题回来")
        check(try store.exerciseAttemptStats()[ra.id]?.attempts == 3, "作答记录回来")
        // 重新导入过 → 并入现有那篇
        let snap3 = tmp.appendingPathComponent("trash3.sqlite").path
        _ = try store.archiveDocument(id: d1.id, to: snap3)
        try store.deleteDocument(id: d1.id)
        let d1b = doc("线代习题（重导）", "h1")
        check(try store.trashMergeTarget(snapshot: snap3) == d1b.id, "认出同一份 PDF 已重新导入")
        _ = try store.restoreTrash(snapshot: snap3, remapDocumentId: d1b.id)
        check(try store.exercises(documentId: d1b.id).count == 3, "题并入现有那篇（document_id 改写）")

        print("— 关联为同一文档")
        let d2 = doc("另一版", "h2")
        let r2 = try row(ok(input("第二版里的题"))!, doc: d2.id)
        try store.upsertExercise(r2)
        check(try store.mergeDocument(sourceId: d2.id, intoTargetId: d1b.id), "合并成功")
        check(try store.exercise(id: r2.id)?.documentId == d1b.id, "题跟着挪到目标文档（没被级联删掉）")

        // MARK: - 2026-10-11：章节 / 书上的作答 / 重判 / 筛选

        print("— 章节：目录查页")
        let toc = [
            ExerciseChapterNode(label: "前言", page: 0),
            ExerciseChapterNode(label: " 第一章 函数 ", page: 2, children: [
                ExerciseChapterNode(label: "1.1 映射", page: 3),
                ExerciseChapterNode(label: "1.2 极限", page: 8),
            ]),
            ExerciseChapterNode(label: "第二章 导数", page: nil, children: [   // 自己没落点：按第一个子项算
                ExerciseChapterNode(label: "2.1 定义", page: 15),
                ExerciseChapterNode(label: "2.2 法则", page: 20, children: [ExerciseChapterNode(label: "习题 2.2", page: 24)]),
            ]),
        ]
        check(ExerciseChapter.path(page: 1, in: toc) == ["前言"], "第 2 页在「前言」")
        check(ExerciseChapter.path(page: 2, in: toc) == ["第一章 函数"], "章开头、第一小节之前 → 停在章这一级（标题去空白）")
        check(ExerciseChapter.path(page: 9, in: toc) == ["第一章 函数", "1.2 极限"], "落在 1.2")
        check(ExerciseChapter.path(page: 16, in: toc) == ["第二章 导数", "2.1 定义"], "没落点的章按第一个子项起算")
        check(ExerciseChapter.path(page: 30, in: toc) == ["第二章 导数", "2.2 法则", "习题 2.2"], "一直走到最深一级")
        check(ExerciseChapter.path(page: 5, in: []) == [], "没目录 → 空")
        check(ExerciseChapter.flatten(toc).count == 8 && ExerciseChapter.flatten(toc)[2] == ["第一章 函数", "1.1 映射"],
              "目录摊平：每项是完整路径、先序")
        check(ExerciseChapter.clean([" a ", "", "  "]) == ["a"], "路径规整：去空白、丢空段")
        check(LibraryStore.chapterPath(LibraryStore.chapterText(["第二章 导数", "2.3 \"引号\""])) == ["第二章 导数", "2.3 \"引号\""],
              "章节列 JSON 回环（含引号）")
        check(LibraryStore.chapterText([]) == "" && LibraryStore.chapterPath("") == [], "空路径存空串")

        print("— 章节：库读写 / 范围 / 树")
        let d3 = doc("高数", "h3")
        var c1 = try row(ok(input("c1", number: "1"), seq: 0)!, doc: d3.id); c1.chapter = ["第一章 函数", "1.1 映射"]
        var c2 = try row(ok(input("c2", number: "2"), seq: 1)!, doc: d3.id); c2.chapter = ["第一章 函数", "1.2 极限"]; c2.page = 8
        var c3 = try row(ok(input("c3", number: "3"), seq: 2)!, doc: d3.id); c3.chapter = ["第一章 函数"]
        var c4 = try row(ok(input("c4", number: "4"), seq: 3)!, doc: d3.id); c4.page = 40
        try store.upsertExercises([c1, c2, c3, c4])
        check(try store.exercise(id: c1.id)?.chapter == ["第一章 函数", "1.1 映射"], "章节读回")
        let cc = try store.exerciseChapterCounts().filter { $0.documentId == d3.id }
        check(cc.count == 4 && cc.first { $0.chapter.isEmpty }?.count == 1, "按章节分组计数（含未分章节）")
        check(cc.first { $0.chapter == ["第一章 函数", "1.2 极限"] }?.firstPage == 8, "每组带最早页码")
        var stats3: [[String]: ExerciseChapterStat] = [:]
        for r in cc { stats3[r.chapter] = ExerciseChapterStat(count: r.count, firstPage: r.firstPage) }
        let sum3 = ExerciseSummary(total: 4, byDocument: [d3.id: 4], chapters: [d3.id: stats3])
        check(sum3.count(.chapter(d3.id, ["第一章 函数"])) == 3, "章的数 = 它自己 + 各小节")
        check(sum3.count(.chapter(d3.id, [])) == 1, "空路径范围只数没设章节的")
        let tree = ExerciseChapterTree.build(stats3)
        check(tree.count == 1 && tree[0].count == 3 && tree[0].children.map(\.label) == ["1.1 映射", "1.2 极限"],
              "建树：一级「第一章」3 道，下面两个小节按页排")
        let e1 = Exercise(row: try store.exercise(id: c1.id)!)!, e3 = Exercise(row: try store.exercise(id: c3.id)!)!
        let e4 = Exercise(row: try store.exercise(id: c4.id)!)!
        check(ExerciseScope.chapter(d3.id, ["第一章 函数"]).includes(e1), "章范围含其下小节的题")
        check(!ExerciseScope.chapter(d3.id, ["第一章 函数", "1.2 极限"]).includes(e1), "小节范围不含兄弟小节")
        check(ExerciseScope.chapter(d3.id, []).includes(e4) && !ExerciseScope.chapter(d3.id, []).includes(e3), "未分章节范围")
        check(!ExerciseScope.chapter("other", ["第一章 函数"]).includes(e1), "别的书的同名章不算")
        let sc = ExerciseScope.chapter(d3.id, ["第一章 函数", "1.1: 冒号"])
        check(ExerciseScope(rowID: sc.rowID) == sc, "章节范围键回环（名字里有冒号也行）")
        check(ExerciseScope(rowID: ExerciseScope.chapter(d3.id, []).rowID) == .chapter(d3.id, []), "未分章节范围键回环")
        try store.setExerciseChapter(ids: [c4.id], ["第三章"])
        check(try store.exercise(id: c4.id)?.chapter == ["第三章"], "手动设章节")

        print("— 错题本按书 / 按章展开")
        try store.setExerciseWrong(id: c1.id, true)
        try store.setExerciseWrong(id: c4.id, true)
        let cw = try store.exerciseChapterCounts().filter { $0.documentId == d3.id }
        check(cw.first { $0.chapter == ["第一章 函数", "1.1 映射"] }?.wrong == 1 && cw.first { $0.chapter == ["第一章 函数", "1.2 极限"] }?.wrong == 0,
              "章节计数带错题数")
        var statsW: [[String]: ExerciseChapterStat] = [:]
        for r in cw { statsW[r.chapter] = ExerciseChapterStat(count: r.count, firstPage: r.firstPage, wrong: r.wrong) }
        let sumW = ExerciseSummary(total: 4, wrong: 2, byDocument: [d3.id: 4], chapters: [d3.id: statsW])
        check(sumW.count(.wrongDocument(d3.id)) == 2, "一本书的错题数")
        check(sumW.count(.wrongChapter(d3.id, ["第一章 函数"])) == 1 && sumW.count(.chapter(d3.id, ["第一章 函数"])) == 3,
              "一章的错题数（含小节），全部题数不受影响")
        let mc = sumW.mistakeChapters(d3.id)
        check(Set(mc.keys) == [["第一章 函数", "1.1 映射"], ["第三章"]] && mc.values.allSatisfy { $0.count == 1 },
              "错题本的章节分布：只留有错题的章节，数是错题数")
        let wtree = ExerciseChapterTree.build(mc)
        check(wtree.map(\.label) == ["第一章 函数", "第三章"] && wtree[0].count == 1 && wtree[0].children.map(\.label) == ["1.1 映射"],
              "错题本底下的章节树（按页排）")
        let ew1 = Exercise(row: try store.exercise(id: c1.id)!)!, ew2 = Exercise(row: try store.exercise(id: c2.id)!)!
        check(ExerciseScope.wrongChapter(d3.id, ["第一章 函数"]).includes(ew1) && !ExerciseScope.wrongChapter(d3.id, ["第一章 函数"]).includes(ew2),
              "错题本按章：只含这一章里在错题本的")
        check(ExerciseScope.wrongDocument(d3.id).includes(ew1) && !ExerciseScope.wrongDocument("other").includes(ew1), "错题本按书")
        for sc in [ExerciseScope.wrongDocument(d3.id), .wrongChapter(d3.id, ["第一章 函数", "1.1: 冒号"]), .wrongChapter(d3.id, [])] {
            check(ExerciseScope(rowID: sc.rowID) == sc, "错题范围键回环：\(sc.key)")
        }
        check(ExerciseScope(key: "wrong:all") == nil && ExerciseScope(key: "wrong:wrong") == nil && ExerciseScope(key: "wrong") == .wrong,
              "错题前缀只接书 / 章，「wrong」本身仍是错题本")
        check(ExerciseScope.wrong.isMistakes && ExerciseScope.wrongChapter(d3.id, []).isMistakes && !ExerciseScope.chapter(d3.id, []).isMistakes
              && !ExerciseScope.all.isMistakes, "错题那一支（公用错题标签管的）")
        check(ExerciseScope.wrongChapter(d3.id, ["x"]).documentId == d3.id, "错题范围也认得是哪本书（删书时标签跟着退）")

        print("— 收藏按书 / 按章展开（同错题本）")
        try store.setExerciseStarred(id: c2.id, true)
        try store.setExerciseStarred(id: c4.id, true)
        let cs = try store.exerciseChapterCounts().filter { $0.documentId == d3.id }
        check(cs.first { $0.chapter == ["第一章 函数", "1.2 极限"] }?.starred == 1 && cs.first { $0.chapter == ["第一章 函数", "1.1 映射"] }?.starred == 0,
              "章节计数带收藏数")
        var statsS: [[String]: ExerciseChapterStat] = [:]
        for r in cs { statsS[r.chapter] = ExerciseChapterStat(count: r.count, firstPage: r.firstPage, wrong: r.wrong, starred: r.starred) }
        let sumS = ExerciseSummary(total: 4, wrong: 2, starred: 2, byDocument: [d3.id: 4], chapters: [d3.id: statsS])
        check(sumS.count(.starredDocument(d3.id)) == 2 && sumS.count(.starredChapter(d3.id, ["第一章 函数"])) == 1
              && sumS.count(.wrongChapter(d3.id, ["第一章 函数"])) == 1, "一本书 / 一章的收藏数（错题数不受影响）")
        let sch = sumS.starredChapters(d3.id)
        check(Set(sch.keys) == [["第一章 函数", "1.2 极限"], ["第三章"]] && sch.values.allSatisfy { $0.count == 1 },
              "收藏的章节分布：只留有收藏的章节，数是收藏数")
        let es2 = Exercise(row: try store.exercise(id: c2.id)!)!, es1 = Exercise(row: try store.exercise(id: c1.id)!)!
        check(ExerciseScope.starredChapter(d3.id, ["第一章 函数"]).includes(es2) && !ExerciseScope.starredChapter(d3.id, ["第一章 函数"]).includes(es1),
              "收藏按章：只含这一章里收藏了的")
        check(ExerciseScope.starredDocument(d3.id).includes(es2) && !ExerciseScope.starredDocument("other").includes(es2), "收藏按书")
        for sc in [ExerciseScope.starredDocument(d3.id), .starredChapter(d3.id, ["第一章 函数", "1.1: 冒号"]), .starredChapter(d3.id, [])] {
            check(ExerciseScope(rowID: sc.rowID) == sc, "收藏范围键回环：\(sc.key)")
        }
        check(ExerciseScope(key: "starred:all") == nil && ExerciseScope(key: "starred") == .starred
              && ExerciseScope(key: "starred:doc:" + d3.id) == .starredDocument(d3.id), "收藏前缀只接书 / 章，「starred」本身仍是收藏")
        check(!ExerciseScope.starredChapter(d3.id, []).isMistakes && ExerciseScope.starredChapter(d3.id, ["x"]).documentId == d3.id,
              "收藏那一支在公用标签里换、认得是哪本书")

        print("— 侧栏 / 平板抽屉的分组（ExerciseGroupNode，安卓模式1 逐条照抄）")
        let gdocs: [(id: String, title: String)] = [("nodoc", "没题的书"), (d3.id, "书三")]
        let groups = ExerciseGroupNode.build(sumS, documents: gdocs, title: { $0.key }, noChapter: "未分章节", noGroup: "未分组")
        check(groups.map(\.scope) == [.all, .wrong, .starred, .document(d3.id)], "全部 / 错题本 / 收藏恒在，之后只列有题的书")
        check(groups.map(\.count) == [4, 2, 2, 4] && groups[0].title == "all" && groups[3].title == "书三", "各行的数与名字")
        check(groups[1].children.map(\.scope) == [.wrongDocument(d3.id)]
              && groups[1].children[0].children.map(\.title) == wtree.map(\.label), "错题本底下：有错题的书 → 错题章节树")
        check(groups[1].children[0].children[0].children.map(\.scope) == [.wrongChapter(d3.id, ["第一章 函数", "1.1 映射"])],
              "错题本底下的章节是错题范围")
        check(groups[2].children.map(\.scope) == [.starredDocument(d3.id)] && groups[2].children[0].count == 2
              && groups[2].children[0].children.map(\.title) == ["第一章 函数", "第三章"]
              && groups[2].children[0].children[0].children.map(\.scope) == [.starredChapter(d3.id, ["第一章 函数", "1.2 极限"])],
              "收藏底下：有收藏的书 → 收藏章节树，章节是收藏范围")
        check(ExerciseGroupNode.build(sumW, documents: gdocs, title: { $0.key }, noChapter: "x", noGroup: "y")[2].children.isEmpty,
              "没有收藏 → 收藏那一行不展开")
        try store.setExerciseStarred(id: c2.id, false)
        try store.setExerciseStarred(id: c4.id, false)
        let gnone = statsW[[]].map { $0.count > 0 } ?? false
        check(groups[3].children.map(\.title) == ExerciseChapterTree.build(statsW).map(\.label) + (gnone ? ["未分章节"] : []),
              "书底下的章节树（有没设章节的题时末尾一行「未分章节」）")
        let flat = ExerciseGroupNode.flatten(groups)
        func countNodes(_ ns: [ExerciseGroupNode]) -> Int { ns.reduce(0) { $0 + 1 + countNodes($1.children) } }
        check(flat.count == countNodes(groups) && flat[0].depth == 0 && flat[1].scope == .wrong && flat[2].depth == 1
              && flat[2].scope == .wrongDocument(d3.id) && flat[3].depth == 2, "摊平：先父后子、depth 是缩进层级")
        check(ExerciseGroupNode.build(ExerciseSummary(), documents: gdocs, title: { $0.key }, noChapter: "x", noGroup: "y").isEmpty,
              "没有题 → 整段不出现")

        print("— 书上的作答（source = mark）")
        let m = ok(input("m", answer: "B", src: "book", number: "9"))!
        let rm = try row(m, doc: d3.id)
        try store.upsertExercise(rm)
        func mark(_ id: String, _ ans: String, _ c: Bool?) -> LibExerciseAttempt {
            LibExerciseAttempt(id: UUID().uuidString, exerciseId: id, answer: ans, correct: c, elapsedMs: 0, createdAt: .now,
                               source: LibExerciseAttempt.markSource)
        }
        try store.recordMarkedAttempts([mark(rm.id, "C", false)])
        check(try store.exercise(id: rm.id)?.wrong == true, "书上答错 → 进错题本")
        try store.recordMarkedAttempts([mark(rm.id, "B", true)])
        let ma = try store.exerciseAttempts(exerciseId: rm.id)
        check(ma.count == 1 && ma[0].answer == "B" && ma[0].source == "mark", "每道题书上的作答只留一条（重写替换）")
        check(try store.exercise(id: rm.id)?.wrong == true, "书上改成对的也不自动出错题本")
        try store.recordExerciseAttempt(LibExerciseAttempt(id: UUID().uuidString, exerciseId: rm.id, answer: "A", correct: false,
                                                           elapsedMs: 100, createdAt: .now))
        let ms = try store.exerciseAttemptStats()[rm.id]
        check(ms?.attempts == 2 && ms?.markedAnswer == "B" && ms?.markedCorrect == true, "统计：总次数含书上那条，单独给出书上的作答")
        check(ms?.lastAnswer == "A", "最近一次只算 App 里练的")
        var laterMark = mark(rm.id, "D", false); laterMark.createdAt = Date(timeIntervalSinceNow: 5)
        try store.recordMarkedAttempts([laterMark])
        check(try store.exerciseAttemptStats()[rm.id]?.lastAnswer == "A", "书上的作答后来重导，也不盖过 App 里的练习")
        try store.deleteMarkedAttempt(exerciseId: rm.id)
        check(try store.exerciseAttempts(exerciseId: rm.id).map(\.source) == [""], "撤掉书上的作答，App 里的练习记录不动")

        print("— 答案后补：重判")
        let q = ok(input("q", number: "10"))!          // 先没有答案
        let rq = try row(q, doc: d3.id)
        try store.upsertExercise(rq)
        try store.recordMarkedAttempts([mark(rq.id, "A", nil)])
        try store.recordExerciseAttempt(LibExerciseAttempt(id: UUID().uuidString, exerciseId: rq.id, answer: "C", correct: nil,
                                                           elapsedMs: 0, createdAt: Date(timeIntervalSinceNow: 1)))
        check(try store.exercise(id: rq.id)?.wrong == false, "没答案时作答都没法判，不进错题本")
        var withAns = Exercise(row: try store.exercise(id: rq.id)!)!
        withAns.payload.answer = ["C"]
        let changed = try store.rejudgeExerciseAttempts(exerciseId: rq.id) { withAns.judge(Set($0.map { String($0) })) }
        let rj = try store.exerciseAttempts(exerciseId: rq.id)
        check(changed == 2 && rj.first { $0.answer == "A" }?.correct == false && rj.first { $0.answer == "C" }?.correct == true,
              "补上答案 C：书上的 A 判错、练习的 C 判对")
        check(try store.exercise(id: rq.id)?.wrong == true, "重判出错 → 进错题本")
        withAns.payload.answer = ["A"]
        _ = try store.rejudgeExerciseAttempts(exerciseId: rq.id) { withAns.judge(Set($0.map { String($0) })) }
        check(try store.exercise(id: rq.id)?.wrong == true, "答案改成 A 后 A 变对，错题本不自动出（只能手动）")
        check(try store.rejudgeExerciseAttempts(exerciseId: rq.id) { withAns.judge(Set($0.map { String($0) })) } == 0,
              "答案没变再重判：一条不改")

        print("— 校验：user_answer / chapter")
        check(ok(input("u", answer: "B", src: "book")).map { $0.userAnswer } == .some(nil), "没给 user_answer → nil")
        var ui = input("u"); ui.userAnswer = "c, a"
        check(ok(ui)?.userAnswer == ["A", "C"], "user_answer 规整排序")
        ui.userAnswer = " "
        check(ok(ui)?.userAnswer == [], "user_answer 空串 = 撤掉")
        ui.userAnswer = "E"
        check(reason(ui)?.contains("user_answer key E") == true, "user_answer 不在选项里退回")
        var ci = input("c"); ci.chapter = [" 第一章 ", ""]
        check(ok(ci)?.chapter == ["第一章"], "chapter 规整")
        check(ok(input("c"))?.chapter == nil, "没给 chapter → nil（让 App 按目录自动定）")

        print("— 筛选")
        let fe = Exercise(row: try store.exercise(id: rq.id)!)!
        check(ExerciseFilter.unanswered.includes(fe, stats: nil)
              && !ExerciseFilter.unanswered.includes(fe, stats: ExerciseAttemptStats(attempts: 1)), "没做过")
        check(ExerciseFilter.all.includes(fe, stats: ExerciseAttemptStats(attempts: 2))
              && ExerciseFilter.allCases == [.all, .unanswered, .lastWrong]
              && ExerciseFilter(rawValue: 2) == nil && ExerciseFilter(rawValue: 3) == nil && ExerciseFilter(rawValue: 4) == .lastWrong,
              "全部 / 只看没做过 / 重做上次做错的 = 0 / 1 / 4（老平板发来的 2 错题 / 3 收藏不认）")

        print("— 做过的题显示以前的作答")
        var pe = Exercise(row: try store.exercise(id: rm.id)!)!      // 答案 B
        let peStats = try store.exerciseAttemptStats()[rm.id]
        let pa = pe.earlierAnswer(peStats)
        check(pa?.chosen == ["A"] && pa?.correct == false, "App 里练过：显示最近一次（A，错）")
        if case .practiced(let at)? = pa?.from { check(at != nil, "带那次的时间") } else { check(false, "来源应是 App 里练的") }
        let bookOnly = ExerciseAttemptStats(attempts: 1, markedAnswer: "B", markedCorrect: true)
        check(pe.earlierAnswer(bookOnly).map { $0.chosen == ["B"] && $0.correct == true && $0.from == .book } == true,
              "App 里没练过：拿书上的作答")
        check(pe.earlierAnswer(nil) == nil, "没做过 → nil（等着作答）")
        check(pe.earlierAnswer(ExerciseAttemptStats(attempts: 1, markedAnswer: "?", lastAnswer: "")) == nil, "作答串认不出 → 当没做过")
        pe.payload.answer = ["A"]
        check(pe.earlierAnswer(peStats)?.correct == true, "答案后来改了：按现在的答案判")
        pe.payload.answer = []
        check(pe.earlierAnswer(peStats).map { $0.correct == nil } == true, "题目没答案：显示作答、不判对错")
        check(pe.earlierAnswer(ExerciseAttemptStats(attempts: 1, lastAnswer: "AC"))?.chosen == ["A", "C"], "多选的作答串拆回几个键")

        print("— 补列迁移（开发包里已建过 v20 表的库）")
        let oldWS = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ex_old_\(UInt64.random(in: 0..<1_000_000))")
        try! FileManager.default.createDirectory(at: oldWS.appendingPathComponent("UniReader"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: oldWS) }
        do {
            let raw = try SQLiteDB(path: oldWS.appendingPathComponent("UniReader/library.sqlite").path)
            try raw.exec("""
            CREATE TABLE exercise (id TEXT PRIMARY KEY, document_id TEXT, page INTEGER, seq INTEGER NOT NULL DEFAULT 0,
              kind INTEGER NOT NULL DEFAULT 0, number TEXT NOT NULL DEFAULT '', section TEXT NOT NULL DEFAULT '',
              payload BLOB NOT NULL, starred INTEGER NOT NULL DEFAULT 0, wrong INTEGER NOT NULL DEFAULT 0,
              source TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL, updated_at TEXT NOT NULL);
            CREATE TABLE exercise_attempt (id TEXT PRIMARY KEY, exercise_id TEXT NOT NULL, answer TEXT NOT NULL,
              correct INTEGER, elapsed_ms INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL);
            """)
            raw.close()
        }
        let oldStore = try LibraryStore(workspaceFolder: oldWS)
        let od = try! oldStore.findOrCreate(hash: "o1", title: "旧", pageCount: 5, path: "PDFs/o1.pdf", isRelative: false).document
        var orow = try row(ok(input("o"))!, doc: od.id); orow.chapter = ["补列后"]
        try oldStore.upsertExercise(orow)
        check(try oldStore.exercise(id: orow.id)?.chapter == ["补列后"], "exercise.chapter 补上了、能写能读")
        try oldStore.recordMarkedAttempts([mark(orow.id, "A", nil)])
        check(try oldStore.exerciseAttempts(exerciseId: orow.id).first?.source == "mark", "exercise_attempt.source 补上了")
        var oa = mark(orow.id, "A", nil); oa.source = ""; oa.ink = Data("{}".utf8); oa.judgedBy = "self"; oa.feedback = "f"
        try oldStore.recordExerciseAttempt(oa)
        let oaBack = try oldStore.exerciseAttempt(id: oa.id)
        check(oaBack?.ink == Data("{}".utf8) && oaBack?.judgedBy == "self" && oaBack?.feedback == "f",
              "v21 三列（ink / judged_by / feedback）在老库上补上了、能写能读")
        try oldStore.setExerciseNote(id: orow.id, "老库补列")
        check(try oldStore.exercise(id: orow.id)?.note == "老库补列", "v22 exercise.note 在老库上补上了、能写能读")
        oldStore.close()

        // MARK: - v21 填空 / 主观题（`EXERCISE-PLAN.md §11`）

        func freeInput(_ stem: String, type: String?, answer: String? = nil, src: String? = nil,
                       blanks: [(answer: String?, accept: [String])]? = nil, userAnswer: String? = nil,
                       userBlanks: [String]? = nil, opts: [(String?, String?)] = [], number: String? = nil) -> ExerciseInput {
            var i = input(stem, opts, type: type, answer: answer, src: src, number: number)
            i.blanks = blanks; i.userAnswer = userAnswer; i.userBlanks = userBlanks
            return i
        }

        print("— v21 题型")
        check(ExerciseKind(wire: "fill") == .fill && ExerciseKind(wire: " Subjective ") == .subjective, "fill / subjective 认得")
        check(ExerciseKind.fill.rawValue == 3 && ExerciseKind.subjective.rawValue == 4, "库里 3 填空 / 4 主观题（2 留给判断题）")
        check(!ExerciseKind.fill.isChoice && ExerciseKind.multiple.isChoice, "isChoice")
        var k2 = try row(ok(input("x"))!, doc: od.id); k2.kind = 2
        check(Exercise(row: k2) == nil, "不认识的题型（2）照旧跳过")

        print("— v21 填空校验")
        let fillD = ok(freeInput("$f'(1)=$____，$f'(2)=$____", type: "fill", src: "book",
                                 blanks: [(answer: "2", accept: ["2.0", " 2 "]), (answer: "4", accept: [])]))
        check(fillD?.kind == .fill, "填空题通过")
        check(fillD?.payload.blanks == 2 && fillD?.payload.answer == ["2", "4"], "空数 + 每空参考答案")
        check(fillD?.payload.accept == [["2.0"], []], "另外认可的写法：去空白、去掉与参考答案相同的")
        check(fillD?.payload.options.isEmpty == true, "填空没有选项")
        check(ok(freeInput("x", type: nil, blanks: [(answer: nil, accept: [])]))?.kind == .fill, "没写题型、给了 blanks → 填空")
        let fillNo = ok(freeInput("x", type: "fill", blanks: [(answer: nil, accept: []), (answer: "", accept: [])]))
        check(fillNo?.payload.blanks == 2 && fillNo?.payload.answer == [] && fillNo?.payload.answerSource == nil,
              "填空没答案：只记空数")
        check(reason(freeInput("x", type: "fill"))?.contains("needs blanks") == true, "填空没给 blanks 退回")
        check(reason(freeInput("x", type: "fill", blanks: [(answer: "1", accept: [])], opts: [("A", "1"), ("B", "2")]))?
                .contains("no options") == true, "填空带选项退回")
        check(reason(freeInput("x", type: "fill", src: "book", blanks: [(answer: "1", accept: []), (answer: nil, accept: [])]))?
                .contains("every blank or for none") == true, "只给了一部分空的答案退回")
        check(reason(freeInput("x", type: "fill", answer: "1", src: "book", blanks: [(answer: nil, accept: [])]))?
                .contains("blanks[].answer") == true, "填空把答案写在 answer 里退回")
        check(reason(freeInput("x", type: "fill", blanks: [(answer: "1", accept: [])]))?.contains("answer_source") == true,
              "填空有答案没写来源退回")
        check(reason(freeInput("x", type: "fill", blanks: [(answer: nil, accept: ["1"])]))?.contains("accept needs") == true,
              "只给 accept 不给答案退回")
        check(reason(freeInput("x", type: "fill", blanks: Array(repeating: (answer: nil, accept: []), count: 21)))?
                .contains("at most 20") == true, "21 个空退回")
        check(reason(freeInput("x", type: "single", blanks: [(answer: nil, accept: [])], opts: [("A", "1"), ("B", "2")]))?
                .contains("only for fill") == true, "选择题带 blanks 退回")
        let fillU = ok(freeInput("x", type: "fill", blanks: [(answer: nil, accept: []), (answer: nil, accept: [])],
                                 userBlanks: [" 3 ", ""]))
        check(fillU?.userResponse == ExerciseResponse(blanks: ["3", ""]) && fillU?.userMark == fillU?.userResponse,
              "user_blanks → 书上的作答（去空白，空的空留空串）")
        check(ok(freeInput("x", type: "fill", blanks: [(answer: nil, accept: [])], userBlanks: [" "]))?.userResponse
                .map { $0.isEmpty(.fill) } == true, "user_blanks 全空 = 撤掉")
        check(reason(freeInput("x", type: "fill", blanks: [(answer: nil, accept: [])], userBlanks: ["1", "2"]))?
                .contains("user_blanks has 2") == true, "user_blanks 个数不对退回")
        check(reason(freeInput("x", type: "fill", blanks: [(answer: nil, accept: [])], userAnswer: "1"))?
                .contains("user_blanks") == true, "填空把书上作答写在 user_answer 里退回")

        print("— v21 主观题校验")
        let subD = ok(freeInput("证明 $\\sqrt2$ 是无理数。", type: "subjective", answer: " 反证法：设 $\\sqrt2=p/q$… ", src: "book",
                                userAnswer: " 设它是有理数 "))
        check(subD?.kind == .subjective && subD?.payload.answer == ["反证法：设 $\\sqrt2=p/q$…"], "主观题：参考答案去首尾空白")
        check(subD?.userResponse == ExerciseResponse(text: "设它是有理数"), "主观题书上的作答 = 文字")
        check(ok(freeInput("论述", type: "subjective"))?.payload.answer == [], "主观题可以没有参考答案")
        check(reason(freeInput("论述", type: "subjective", opts: [("A", "1"), ("B", "2")]))?.contains("no options") == true,
              "主观题带选项退回")
        check(reason(freeInput("论述", type: "subjective", answer: "x"))?.contains("answer_source") == true, "参考答案没写来源退回")
        check(reason(freeInput("论述", type: "subjective", blanks: [(answer: nil, accept: [])]))?.contains("only for fill") == true,
              "主观题带 blanks 退回")
        check(ok(freeInput("论述", type: "subjective", userAnswer: " "))?.userResponse.map { $0.isEmpty(.subjective) } == true,
              "主观题 user_answer 空串 = 撤掉")

        print("— v21 payload 编码不影响老题")
        let choiceJSON = String(data: (try good!.payload.data()), encoding: .utf8) ?? ""
        check(!choiceJSON.contains("blanks") && !choiceJSON.contains("accept"), "选择题 payload 不多出新键")
        let fillJSON = String(data: (try fillD!.payload.data()), encoding: .utf8) ?? ""
        check(fillJSON.contains("\"blanks\":2") && fillJSON.contains("\"accept\""), "填空 payload 带空数与 accept")
        check(try fillNo.map { String(data: try $0.payload.data(), encoding: .utf8)?.contains("accept") == false } == true,
              "accept 全空不写这个键")
        let fillBack = try JSONDecoder().decode(ExercisePayload.self, from: (try fillD!.payload.data()))
        check(fillBack == fillD!.payload, "填空 payload 编解码回环")

        print("— v21 填空规整与判题")
        check(Exercise.normalizeBlank(" １／２ ") == "1/2", "全角转半角、去空白")
        check(Exercise.normalizeBlank("$\\dfrac{1}{2}$") == Exercise.normalizeBlank("\\frac {1}{2}"), "\\dfrac = \\frac，去 $ 与空白")
        check(Exercise.normalizeBlank("\\left( x \\right)。") == "(x)", "去 \\left \\right 与句末标点")
        check(Exercise.normalizeBlank("x") != Exercise.normalizeBlank("X"), "大小写不并（宁可交给人判）")
        let fillE = Exercise(row: try row(fillD!, doc: od.id))!
        check(fillE.blankCount == 2 && fillE.hasAnswer, "空数 / 有答案")
        check(fillE.autoJudge(ExerciseResponse(blanks: ["2", "4"])) == true, "每空都对 → 判对")
        check(fillE.autoJudge(ExerciseResponse(blanks: ["2.0", " 4 "])) == true, "accept 里的写法、多了空白 → 判对")
        check(fillE.autoJudge(ExerciseResponse(blanks: ["2", "5"])) == nil, "有一空对不上 → 交给人判（nil，不判错）")
        check(fillE.blankMatches(["2", "5"]) == [true, false], "逐空对不对得上")
        check(fillE.blankMatches(["2"]) == [true, false], "少填的空 = 对不上")
        check(fillE.autoJudge(ExerciseResponse(ink: ExerciseInk(strokes: [.init(width: 2, points: [[1, 2, 0.5]])]))) == nil,
              "只写在画板上 → 交给人判")
        check(fillE.judge(["A"]) == nil, "选择题的 judge 不管填空")
        let fillNoE = Exercise(row: try row(fillNo!, doc: od.id))!
        check(fillNoE.blankCount == 2 && !fillNoE.hasAnswer && fillNoE.autoJudge(ExerciseResponse(blanks: ["1", "2"])) == nil,
              "填空没答案：空数照旧、判不了")
        let subE = Exercise(row: try row(subD!, doc: od.id))!
        check(subE.referenceText == "反证法：设 $\\sqrt2=p/q$…" && subE.autoJudge(ExerciseResponse(text: "反证法")) == nil,
              "主观题：参考答案，程序不判")
        check(ex.autoJudge(ExerciseResponse(keys: ["C"])) == ex.judge(["C"]), "选择题 autoJudge = judge")

        print("— v21 作答编解码")
        let rf = ExerciseResponse(blanks: ["2", "a/b \"q\""])
        check(ExerciseResponse.decode(.fill, answer: rf.answerString(.fill)) == rf, "填空作答 JSON 回环（含引号、斜杠）")
        check(rf.answerString(.fill).contains("a/b"), "斜杠不转义")
        check(ExerciseResponse.decode(.fill, answer: "7").blanks == ["7"], "认不出的填空串当成一空")
        check(ExerciseResponse.decode(.subjective, answer: "多行\n正文").text == "多行\n正文", "主观题原文")
        check(ExerciseResponse.decode(.multiple, answer: "AC").keys == ["A", "C"], "选择题照旧")
        check(ExerciseResponse(blanks: ["", " "]).isEmpty(.fill) && !ExerciseResponse(blanks: ["", "1"]).isEmpty(.fill), "填空空不空")
        let inkOne = ExerciseInk(height: 400, strokes: [.init(width: 2.4, points: [[10, 20, 0.5], [11.5, 21, 0.6]])])
        check(ExerciseResponse(ink: inkOne).isEmpty(.subjective) == false && ExerciseResponse().isEmpty(.subjective), "只有手写也算作答")
        check(ExerciseInk.decode(inkOne.data()) == inkOne, "手写 JSON 回环")
        check(ExerciseInk.decode(Data("{}".utf8)) == nil && ExerciseInk.decode(nil) == nil
                && ExerciseInk.decode(ExerciseInk().data()) == nil, "坏数据 / 没笔画 → nil")
        check(rf.summary(.fill) == "2 / a/b \"q\"" && ExerciseResponse(blanks: ["", "1"]).summary(.fill) == "— / 1", "填空摘要")
        check(ExerciseResponse(text: "a\n  b").summary(.subjective) == "a b" && ExerciseResponse(ink: inkOne).summary(.subjective) == "",
              "主观题摘要并成一行；只有手写 = 空串")

        print("— v21 库：作答 / 自己判 / Agent 判 / 重判")
        let dv = doc("v21 习题", "hv21")
        let fillRow = try row(fillD!, doc: dv.id); try store.upsertExercise(fillRow)
        let subRow = try row(subD!, doc: dv.id); try store.upsertExercise(subRow)
        func attempt(_ ex: String, _ answer: String, _ c: Bool?, ink: Data? = nil, at: Date = .now) -> LibExerciseAttempt {
            LibExerciseAttempt(id: UUID().uuidString, exerciseId: ex, answer: answer, correct: c, elapsedMs: 10, createdAt: at, ink: ink)
        }
        let fa1 = attempt(fillRow.id, ExerciseResponse(blanks: ["2", "4"]).answerString(.fill), true, at: Date(timeIntervalSinceNow: -30))
        let fa2 = attempt(fillRow.id, ExerciseResponse(blanks: ["2", "5"]).answerString(.fill), nil, at: Date(timeIntervalSinceNow: -20))
        try store.recordExerciseAttempt(fa1); try store.recordExerciseAttempt(fa2)
        check(try store.exercise(id: fillRow.id)?.wrong == false, "待判的作答不进错题本")
        let sa1 = attempt(subRow.id, "设它是有理数", nil, ink: inkOne.data())
        try store.recordExerciseAttempt(sa1)
        check(ExerciseInk.decode(try store.exerciseAttempt(id: sa1.id)?.ink) == inkOne, "手写落库读回")
        var fst = try store.exerciseAttemptStats()
        check(fst[subRow.id]?.ungraded == 1 && fst[fillRow.id]?.ungraded == 1, "还没判的次数")
        check(fst[fillRow.id]?.lastId == fa2.id && fst[fillRow.id]?.lastPracticedCorrect == nil
                && fst[fillRow.id]?.lastJudgedBy == "", "最近一次的 id / 库里的对错 / 谁判的")

        check(try store.judgeExerciseAttempt(id: fa2.id, correct: false, by: ExerciseJudge.bySelf) == fillRow.id, "自己判 → 返回所属的题")
        var fa2b = try store.exerciseAttempt(id: fa2.id)
        check(fa2b?.correct == false && fa2b?.judgedBy == "self", "自己判错：对错 + 谁判的")
        check(try store.exercise(id: fillRow.id)?.wrong == true, "判错 → 进错题本")
        try store.judgeExerciseAttempt(id: fa2.id, correct: true, by: ExerciseJudge.byAgent, feedback: "**等价**写法，算对")
        fa2b = try store.exerciseAttempt(id: fa2.id)
        check(fa2b?.correct == true && fa2b?.judgedBy == "agent" && fa2b?.feedback == "**等价**写法，算对", "Agent 后判覆盖自己判，带评语")
        check(try store.exercise(id: fillRow.id)?.wrong == true, "判对不移出错题本（拍板 ③）")
        try store.judgeExerciseAttempt(id: fa2.id, correct: false, by: ExerciseJudge.bySelf)
        fa2b = try store.exerciseAttempt(id: fa2.id)
        check(fa2b?.judgedBy == "self" && fa2b?.feedback == "**等价**写法，算对", "再改判：评语不动")
        check(try store.judgeExerciseAttempt(id: "nope", correct: true, by: "self") == nil, "没有这一条 → nil")

        // 答案改了：程序判的那条重判，人判过的不动
        var fillE2 = Exercise(row: try store.exercise(id: fillRow.id)!)!
        fillE2.payload.answer = ["2", "5"]; fillE2.payload.accept = nil
        let rjFill = try store.rejudgeExerciseAttempts(exerciseId: fillRow.id) {
            fillE2.autoJudge(ExerciseResponse.decode(.fill, answer: $0))
        }
        check(rjFill == 1, "只重判程序判的那条")
        check(try store.exerciseAttempt(id: fa1.id)?.correct == nil, "原来全对、答案改了对不上 → 待判")
        check(try store.exerciseAttempt(id: fa2.id)?.correct == false, "自己判过的不重判（仍是错）")

        fst = try store.exerciseAttemptStats()
        check(fst[fillRow.id]?.lastPracticedCorrect == false && fst[fillRow.id]?.lastJudgedBy == "self", "统计跟着判定变")
        let fillEx = Exercise(row: try store.exercise(id: fillRow.id)!)!
        let er = fillEx.earlierResponse(fst[fillRow.id])
        check(er?.attemptId == fa2.id && er?.response.blanks == ["2", "5"] && er?.correct == false && er?.judgedBy == "self",
              "以前的作答：App 里练的最近一次，对错用库里的")
        check(fillEx.earlierAnswer(fst[fillRow.id]) == nil, "填空不走选择题那条")
        check(ex.earlierResponse(st[ra.id]) == nil, "选择题不走这条")

        try store.recordMarkedAttempts([LibExerciseAttempt(id: UUID().uuidString, exerciseId: subRow.id, answer: "书上写的",
                                                           correct: nil, elapsedMs: 0, createdAt: .now, source: "mark")])
        let subEx = Exercise(row: subRow)!
        var sst = try store.exerciseAttemptStats()[subRow.id]
        check(sst?.markedId != nil && sst?.markedAnswer == "书上写的", "书上的作答 id")
        check(subEx.earlierResponse(sst)?.from == .practiced(sa1.createdAt) || subEx.earlierResponse(sst)?.attemptId == sa1.id,
              "主观题：App 里练过 → 显示练的那次")
        sst?.lastId = nil; sst?.lastAnswer = nil
        check(subEx.earlierResponse(sst).map { $0.from == .book && $0.response.text == "书上写的" } == true, "没练过 → 书上的作答")

        print("— v21 作答一览（MCP list_exercise_attempts）")
        let pageAll = try store.exerciseAttemptPage(documentId: dv.id)
        check(pageAll.total >= 4 && pageAll.rows.first.map { $0.createdAt >= pageAll.rows.last!.createdAt } == true, "新的在前")
        let pageOpen = try store.exerciseAttemptPage(documentId: dv.id, ungradedOnly: true)
        check(Set(pageOpen.rows.map(\.exerciseId)) == [fillRow.id, subRow.id] && pageOpen.rows.allSatisfy { $0.correct == nil },
              "只要还没判的填空 / 主观题（选择题没答案的不列）")
        check(try store.exerciseAttemptPage(exerciseIds: [subRow.id]).total == 2, "按题列")
        check(try store.exerciseAttemptPage(exerciseIds: []).total == 0, "空的 id 表 → 空")
        check(try store.exerciseAttemptPage(prefix: String(sa1.id.prefix(8)).lowercased()).rows.map(\.id) == [sa1.id], "按 8 位前缀认（不分大小写）")
        check(try store.exerciseAttemptPage(documentId: dv.id, limit: 1).rows.count == 1, "分页")
        // 按 id 前缀认题（短链接，2026-12-12）
        let pre = String(subRow.id.prefix(8))
        check(try store.exercises(idPrefix: pre.lowercased()).map(\.id) == [subRow.id], "8 位前缀（不分大小写）认出那一道")
        check(try store.exercises(idPrefix: "ZZZZZZZZ").isEmpty, "对不上 → 空")
        check(try store.exercises(idPrefix: "", limit: 2).count == 2, "取 2 道就够判断唯不唯一")
        // 只看错的、按日期筛（2026-12-12）
        let wrongs = try store.exerciseAttemptPage(documentId: dv.id, wrongOnly: true)
        check(wrongs.total > 0 && wrongs.rows.allSatisfy { $0.correct == false } && wrongs.total < pageAll.total, "只看错的")
        let times = pageAll.rows.map(\.createdAt).sorted()
        let mid = times[times.count / 2]
        let after = try store.exerciseAttemptPage(documentId: dv.id, since: mid, limit: 200)
        let before = try store.exerciseAttemptPage(documentId: dv.id, until: mid, limit: 200)
        check(after.rows.allSatisfy { $0.createdAt >= mid } && before.rows.allSatisfy { $0.createdAt < mid }, "since 含、until 不含")
        check(after.total + before.total == pageAll.total, "两段拼起来正好是全部")
        check(try store.exerciseAttemptPage(documentId: dv.id, since: .distantFuture).total == 0, "以后的 → 空")
        let byEx = try store.exerciseAttempts(exerciseIds: [subRow.id, fillRow.id, "没有这道"])
        check(byEx[subRow.id]?.count == (try store.exerciseAttemptPage(exerciseIds: [subRow.id]).total) && byEx["没有这道"] == nil, "按题取全部作答（含书上那条），没做过的不在结果里")
        check(byEx[fillRow.id].map { zip($0, $0.dropFirst()).allSatisfy { $0.createdAt <= $1.createdAt } } == true, "老的在前")

        print("— v21 update 的起点还原")
        let backF = ExerciseImport.input(from: fillE)
        check(backF.blanks?.count == 2 && backF.blanks?[0].answer == "2" && backF.blanks?[0].accept == ["2.0"] && backF.answer == nil,
              "填空还原成 blanks（参考答案 + accept），answer 留空")
        if case .success(let d) = ExerciseImport.validate(backF, seq: 0) { check(d.payload == fillE.payload, "还原后再校验 = 原样") }
        else { check(false, "还原后再校验 = 原样") }
        let backS = ExerciseImport.input(from: subE)
        check(backS.answer == subE.referenceText && backS.blanks == nil, "主观题还原：answer = 参考答案")

        print("— 原题框：update 去掉框（`region: []` → nil，EXERCISE-PLAN.md §25）")
        let regE = Exercise(row: try row(ok(input("框题", answer: "B", src: "book", region: [0.1, 0.2, 0.8, 0.1], figure: true))!, doc: dv.id))!
        var backR = ExerciseImport.input(from: regE)
        check(backR.region == [0.1, 0.2, 0.8, 0.1], "还原时带着原来的框")
        backR.region = nil   // MCPFacade.updateExercises 把 `region: []` 换成 nil
        if case .success(let d) = ExerciseImport.validate(backR, seq: 0) {
            check(d.payload.region == nil && d.payload.stem == regE.payload.stem && d.payload.answer == regE.payload.answer
                  && d.payload.figure == regE.payload.figure, "去掉框后再校验：框没了，题干 / 答案 / 带图标记不变")
        } else { check(false, "去掉框后再校验：框没了，题干 / 答案 / 带图标记不变") }
        check(reason(input("x", region: []))?.contains("region") == true, "导入时给空框照旧退回（[] 只在 update 里表示去掉）")

        print("— 跨页的题：next_regions（EXERCISE-PLAN.md §26）")
        do {
            func cross(_ next: [[Double]]?, region: [Double]? = [0.1, 0.8, 0.8, 0.18], page: Int? = 4) -> ExerciseInput {
                var i = input("跨页题", answer: "B", src: "book", page: page, region: region, figure: true)
                i.nextRegions = next
                return i
            }
            let d2 = ok(cross([[0.1, 0.02, 0.8, 0.3]]))
            check(d2?.payload.nextRegions == [[0.1, 0.02, 0.8, 0.3]], "合格的后一页框保留")
            check(ok(cross([]))?.payload.nextRegions == nil, "空数组 = 不跨页")
            check(reason(cross([[0.1, 0.02, 0.8, 0.3]], region: nil))?.contains("needs region") == true, "没有起始页的框 → 退回")
            check(reason(cross([[0.1, 0.02, 0, 0.3]]))?.contains("next_regions") == true, "后一页框宽为 0 → 退回")
            check(reason(cross([[0.1, 0.02, 0.8]]))?.contains("next_regions") == true, "后一页框不是 4 个数 → 退回")
            check(reason(cross(Array(repeating: [0, 0, 1, 1], count: ExerciseRegion.maxNextPages + 1)))?.contains("at most") == true,
                  "往后超过 \(ExerciseRegion.maxNextPages) 页 → 退回")
            check(ok(cross(Array(repeating: [0, 0, 1, 1], count: ExerciseRegion.maxNextPages))) != nil, "恰好 \(ExerciseRegion.maxNextPages) 页可以")

            // 编解码：老版本读不到这个键也不坏；没有起始页框时不写出去；坏了当不跨页
            let json2 = String(data: (try d2!.payload.data()), encoding: .utf8) ?? ""
            check(json2.contains("\"next_regions\":[[0.1,0.02,0.8,0.3]]"), "键名 next_regions、二维数组")
            check((try? JSONDecoder().decode(ExercisePayload.self, from: (try d2!.payload.data()))) == d2!.payload, "跨页 payload 编解码回环一致")
            var orphan = d2!.payload; orphan.region = nil
            check(!(String(data: (try orphan.data()), encoding: .utf8) ?? "").contains("next_regions"), "没有起始页框时不写 next_regions")
            let bad = try? JSONDecoder().decode(ExercisePayload.self, from: Data(#"{"stem":"s","options":[],"region":[0,0,1,1],"next_regions":[[0,0,1,1],[0,0,2,1],[0,0,1,1]]}"#.utf8))
            check(bad?.nextRegions == [[0, 0, 1, 1]], "读库：截到第一个不合格的框之前")
            let junk = try? JSONDecoder().decode(ExercisePayload.self, from: Data(#"{"stem":"s","options":[],"region":[0,0,1,1],"next_regions":"x"}"#.utf8))
            check(junk != nil && junk?.nextRegions == nil, "next_regions 类型不对 → 当不跨页，整道题照样读得出")

            // 看原题的几段 / 印到第几页
            let ce = Exercise(row: try row(d2!, doc: dv.id))!
            let sl = ce.originalSlices(pageCount: 20)
            check(sl.count == 2 && sl[0].page == 4 && sl[0].region == [0.1, 0.8, 0.8, 0.18] && sl[1].page == 5
                  && sl[1].region == [0.1, 0.02, 0.8, 0.3], "两段：起始页那块 + 下一页那块")
            check(ce.originalSlices(pageCount: 5).count == 1, "下一页越过最后一页 → 只剩起始页那段")
            check(ce.lastPage == 5, "印到下一页为止")
            var whole = ce; whole.payload.region = nil
            check(whole.originalSlices(pageCount: 20).count == 1 && whole.originalSlices(pageCount: 20)[0].region == nil
                  && whole.lastPage == 4, "没有起始页框 = 整页一段（后面几页的框不算）")
            var nopage = ce; nopage.page = nil
            check(nopage.originalSlices().isEmpty && nopage.lastPage == nil, "没页码 → 没有原题")
            check(ExerciseRegion.runsPastEnd(page: 4, next: [[0, 0, 1, 1]], pageCount: 5)
                  && !ExerciseRegion.runsPastEnd(page: 4, next: [[0, 0, 1, 1]], pageCount: 6)
                  && !ExerciseRegion.runsPastEnd(page: 4, next: nil, pageCount: 5), "越没越过最后一页")

            // update：还原带着后几页；去掉起始页框（MCPFacade 同时把 next 置 nil）后再校验通过
            var back = ExerciseImport.input(from: ce)
            check(back.nextRegions == [[0.1, 0.02, 0.8, 0.3]], "还原时带着后几页的框")
            if case .success(let d) = ExerciseImport.validate(back, seq: 0) { check(d.payload == ce.payload, "还原后再校验 = 原样") }
            else { check(false, "还原后再校验 = 原样") }
            back.region = nil
            check(reason(back)?.contains("needs region") == true, "只去掉起始页框、留着后几页 → 退回（MCPFacade 会一并去掉）")
            back.nextRegions = nil
            check(ok(back)?.payload.nextRegions == nil && ok(back)?.payload.region == nil, "两样都去掉 → 整页")
        }

        print("— 跳过的页：skip_pages（EXERCISE-PLAN.md §30，安卓 ExerciseTest.skipPages 同一段）")
        do {
            func sk(_ skip: [Int]?, next: [[Double]]? = [[0.1, 0.02, 0.8, 0.3]], region: [Double]? = [0.1, 0.8, 0.8, 0.18]) -> ExerciseInput {
                var i = input("跳页题", answer: "B", src: "book", page: 4, region: region)
                i.nextRegions = next
                i.skipPages = skip
                return i
            }
            let d = ok(sk([0]))
            check(d?.payload.skipPages == [0], "只留第 N+1 页：skip_pages [0]")
            check(ok(sk([]))?.payload.skipPages == nil, "空数组 = 每页都显示")
            check(reason(sk([0, 1]))?.contains("every page") == true, "全跳过 → 退回")
            check(reason(sk([2]))?.contains("offsets") == true, "越界 → 退回")
            check(reason(sk([0], next: nil))?.contains("every page") == true, "只有一页还跳过它 → 退回")
            check(reason(sk([0], next: nil, region: nil))?.contains("needs region") == true, "没有框 → 退回")
            check(ok(sk([1, 1]))?.payload.skipPages == [1], "去重")

            let json = String(data: try d!.payload.data(), encoding: .utf8) ?? ""
            check(json.contains("\"skip_pages\":[0]"), "键名 skip_pages")
            check((try? JSONDecoder().decode(ExercisePayload.self, from: d!.payload.data())) == d!.payload, "编解码回环一致")
            let junk = try? JSONDecoder().decode(ExercisePayload.self, from: Data(#"{"stem":"s","options":[],"region":[0,0,1,1],"next_regions":[[0,0,1,1]],"skip_pages":[0,1]}"#.utf8))
            check(junk != nil && junk?.skipPages == nil, "读库：全跳过 → 当没给")
            let odd = try? JSONDecoder().decode(ExercisePayload.self, from: Data(#"{"stem":"s","options":[],"region":[0,0,1,1],"next_regions":[[0,0,1,1]],"skip_pages":"x"}"#.utf8))
            check(odd != nil && odd?.skipPages == nil, "类型不对 → 当没给，整道题照样读得出")

            let e = Exercise(row: try row(d!, doc: dv.id))!
            let sl = e.originalSlices(pageCount: 20)
            check(sl.count == 1 && sl[0].page == 5 && sl[0].region == [0.1, 0.02, 0.8, 0.3], "原题只剩第 N+1 页那块")
            check(e.firstPage == 5 && e.lastPage == 5, "显示页码 = 第 N+1 页")
            check(e.originalSlices(pageCount: 5).first?.page == 4, "下一页越界 → 退回起始页那块")
            check(ExerciseImport.input(from: e).skipPages == [0], "还原时带着 skip_pages")
        }

        // MARK: - v22 题目笔记 + 重做上次做错的（`EXERCISE-PLAN.md §12`）

        print("— v22 题目笔记")
        let dn = doc("笔记书", "n1")
        var nrow = try row(ok(input("笔记题", answer: "B", src: "book", number: "8"))!, doc: dn.id)
        check(Exercise(row: nrow)?.note == "", "没写笔记 = 空串")
        nrow.note = "新建时带的笔记"
        try store.upsertExercise(nrow)
        check(try store.exercise(id: nrow.id)?.note == "新建时带的笔记", "新建一道题时 note 写得进去")
        var nrow2 = nrow; nrow2.note = "重导不该冲掉"; nrow2.section = "改了题组"
        try store.upsertExercise(nrow2)
        check(try store.exercise(id: nrow.id).map { $0.note == "新建时带的笔记" && $0.section == "改了题组" } == true,
              "已有的题重导：内容更新、笔记不动（同收藏 / 错题是用户状态）")
        let nBefore = try store.exercise(id: nrow.id)!.updatedAt
        try store.setExerciseNote(id: nrow.id, "**易错**：$f'(x)=2x$", at: nBefore.addingTimeInterval(5))
        let nBack = try store.exercise(id: nrow.id)!
        check(nBack.note == "**易错**：$f'(x)=2x$" && nBack.updatedAt > nBefore, "setExerciseNote 写笔记并改 updated_at（离线镜像按它取新）")
        let ne = Exercise(row: nBack)!
        check(try ne.note == nBack.note && ne.toRow().note == nBack.note, "Exercise ↔ 库行带着笔记")
        try store.setExerciseNote(id: nrow.id, "")
        check(try store.exercise(id: nrow.id)?.note == "", "空串 = 删掉笔记")

        print("— v22 上一次的结果是错的（重做上次做错的）")
        let lw = Exercise(row: nBack)!     // 单选，答案 B
        check(!lw.lastResultWrong(nil), "没做过 → 不算")
        check(lw.lastResultWrong(ExerciseAttemptStats(attempts: 1, wrong: 1, lastAnswer: "A")), "最近一次选 A（错）→ 算")
        check(!lw.lastResultWrong(ExerciseAttemptStats(attempts: 2, correct: 1, wrong: 1, lastAnswer: "B")),
              "错过、最近一次答对 → 不算（做对一次就不用再做）")
        check(lw.lastResultWrong(ExerciseAttemptStats(attempts: 2, correct: 1, wrong: 1, lastAnswer: "C")),
              "答对过、最近一次又错 → 算（用户 2026-10-27 选的「最近一次是错的」）")
        check(lw.lastResultWrong(ExerciseAttemptStats(attempts: 1, markedAnswer: "A", markedCorrect: false)), "只有书上的作答、错 → 算")
        check(!lw.lastResultWrong(ExerciseAttemptStats(attempts: 2, markedAnswer: "A", markedCorrect: false, lastAnswer: "B")),
              "书上错、App 里练对了 → 不算（同练习页：App 里最近一次优先）")
        var lwNo = lw; lwNo.payload.answer = []
        check(!lwNo.lastResultWrong(ExerciseAttemptStats(attempts: 1, lastAnswer: "A")), "题目没答案（没法判）→ 不算")
        var lwNow = lw; lwNow.payload.answer = ["A"]
        check(!lwNow.lastResultWrong(ExerciseAttemptStats(attempts: 1, wrong: 1, lastAnswer: "A")), "答案后来改了：按现在的答案判（同练习页）")
        let subLW = Exercise(row: try row(ok(ExerciseInput(page: 0, type: "subjective", number: nil, section: nil, stem: "证明 $\\sqrt2$ 无理",
                                                        options: [], answer: "反证", answerSource: "book", explanation: nil,
                                                        region: nil, figure: nil))!, doc: dn.id))!
        check(subLW.lastResultWrong(ExerciseAttemptStats(attempts: 1, wrong: 1, lastAnswer: "x", lastId: "a1", lastPracticedCorrect: false)),
              "主观题判了错 → 算")
        check(!subLW.lastResultWrong(ExerciseAttemptStats(attempts: 1, lastAnswer: "x", lastId: "a1", lastPracticedCorrect: nil)),
              "主观题还没判 → 不算错")
        check(!subLW.lastResultWrong(ExerciseAttemptStats(attempts: 2, lastAnswer: "x", lastId: "a2", lastPracticedCorrect: true)),
              "主观题最近一次判了对 → 不算")
        check(subLW.lastResultWrong(ExerciseAttemptStats(attempts: 1, markedAnswer: "y", markedCorrect: false, markedId: "m1")),
              "主观题只有书上的作答、判了错 → 算")

        print("— 第一次 / 最近一次作答（MCP list_exercises，2026-12-12）")
        func att(_ ans: String, _ c: Bool?, _ t: Double, book: Bool = false) -> LibExerciseAttempt {
            LibExerciseAttempt(id: UUID().uuidString, exerciseId: lw.id, answer: ans, correct: c, elapsedMs: 0,
                               createdAt: Date(timeIntervalSince1970: t), source: book ? LibExerciseAttempt.markSource : "")
        }
        check(lw.attemptEnds([]).first == nil && lw.attemptEnds([]).last == nil, "没做过：两个都没有")
        let flip = lw.attemptEnds([att("A", false, 1), att("C", false, 2), att("B", true, 3)])
        check(flip.first?.attempt.answer == "A" && flip.first?.correct == false && flip.last?.attempt.answer == "B" && flip.last?.correct == true,
              "先错后对：第一次错、最近一次对")
        let one = lw.attemptEnds([att("B", true, 1)])
        check(one.first == one.last && one.first?.correct == true, "只做过一次：同一条")
        let withBook = lw.attemptEnds([att("A", true, 5, book: true), att("B", true, 1)])
        check(withBook.first?.fromBook == true && withBook.first?.correct == false, "书上的作答算第一次（不按时间：它的时间是导入那一刻）；选择题按现在的答案现判")
        check(withBook.last?.attempt.answer == "B" && withBook.last?.fromBook == false, "最近一次 = App 里练的")
        check(lw.attemptEnds([att("A", false, 5, book: true)]).last?.fromBook == true, "只有书上的：最近一次也是它")
        let subj = subLW.attemptEnds([att("x", nil, 1), att("y", true, 2)])
        check(subj.first?.correct == nil && subj.last?.correct == true, "主观题用库里记的（没判 = nil）")

        print("— 从链接打开要不要重来（2026-12-12）")
        let rightStats = ExerciseAttemptStats(attempts: 1, correct: 1, lastAnswer: "B")
        let wrongStats = ExerciseAttemptStats(attempts: 1, wrong: 1, lastAnswer: "A")
        check(!lw.opensForRedo(rightStats, asked: nil) && !lw.opensForRedo(nil, asked: nil), "做对的 / 没做过的：照常显示")
        check(lw.opensForRedo(wrongStats, asked: nil), "最近一次错：默认重来")
        var inBook = lw; inBook.wrong = true
        check(inBook.opensForRedo(rightStats, asked: nil), "在错题本里（哪怕最近一次对了）：默认重来")
        check(lw.opensForRedo(rightStats, asked: true) && !lw.opensForRedo(wrongStats, asked: false), "链接写了 redo 就照办")

        print("— 做过没有、做得怎样（笔记 / 关联页里习题链接前的图标，2026-12-12）")
        check(lw.progress(nil) == .notDone && lw.progress(ExerciseAttemptStats()) == .notDone, "没做过")
        check(lw.progress(ExerciseAttemptStats(attempts: 1, correct: 1, lastAnswer: "B")) == .right, "选择题最近一次对")
        check(lw.progress(ExerciseAttemptStats(attempts: 2, correct: 1, wrong: 1, lastAnswer: "C")) == .wrong, "答对过、最近一次又错 → 错")
        check(lw.progress(ExerciseAttemptStats(attempts: 1, markedAnswer: "B", markedCorrect: true)) == .right, "只有书上的作答、对 → 对")
        check(lwNo.progress(ExerciseAttemptStats(attempts: 1, lastAnswer: "A")) == .ungraded, "题目没答案 → 待判（做过，但不是没做过）")
        check(subLW.progress(ExerciseAttemptStats(attempts: 1, lastAnswer: "x", lastId: "a1", lastPracticedCorrect: nil)) == .ungraded,
              "主观题还没判 → 待判")
        check(subLW.progress(ExerciseAttemptStats(attempts: 2, lastAnswer: "x", lastId: "a2", lastPracticedCorrect: true)) == .right,
              "主观题判了对 → 对")
        check(subLW.progress(ExerciseAttemptStats(attempts: 1, wrong: 1, lastAnswer: "x", lastId: "a1", lastPracticedCorrect: false)) == .wrong,
              "主观题判了错 → 错")
        check(ExerciseFilter.lastWrong.includes(lw, stats: ExerciseAttemptStats(attempts: 1, wrong: 1, lastAnswer: "A"))
              && !ExerciseFilter.lastWrong.includes(lw, stats: nil)
              && !ExerciseFilter.lastWrong.includes(lw, stats: ExerciseAttemptStats(attempts: 1, correct: 1, lastAnswer: "B")),
              "筛选 lastWrong = 上一次的结果是错的")
        // 库里真记几次作答再取统计：错 → 对 → 错，最近一次错
        let lwRow = try store.exercise(id: nrow.id)!
        for (k, ans) in ["A", "B", "D"].enumerated() {
            try store.recordExerciseAttempt(LibExerciseAttempt(id: UUID().uuidString, exerciseId: lwRow.id, answer: ans,
                                                               correct: ans == "B", elapsedMs: 0,
                                                               createdAt: Date().addingTimeInterval(Double(k)), source: ""))
        }
        check(lw.lastResultWrong(try store.exerciseAttemptStats()[lwRow.id]), "库里 错 → 对 → 错：最近一次错 → 算")
        try store.recordExerciseAttempt(LibExerciseAttempt(id: UUID().uuidString, exerciseId: lwRow.id, answer: "B", correct: true,
                                                           elapsedMs: 0, createdAt: Date().addingTimeInterval(10), source: ""))
        check(!lw.lastResultWrong(try store.exerciseAttemptStats()[lwRow.id]), "再答对一次 → 不算了（下次重做就不在里面）")

        print("— 打开一组题停在第几道（接着上次做的往下，§13）")
        let rsQ = (1...6).map { i -> Exercise in var e = lw; e.id = "rsQ\(i)"; return e }
        let rsT0 = Date(timeIntervalSince1970: 1_800_000_000)
        func rsDone(_ sec: Double) -> ExerciseAttemptStats {
            ExerciseAttemptStats(attempts: 1, correct: 1, lastAnswer: "B", lastAt: rsT0.addingTimeInterval(sec))
        }
        let rsBook = ExerciseAttemptStats(attempts: 1, markedAnswer: "A", markedCorrect: false)
        check(Exercise.resumeIndex([], stats: [:]) == 0, "一道题都没有 → 0")
        check(Exercise.resumeIndex(rsQ, stats: [:]) == 0, "一道都没做过 → 第 1 题")
        check(Exercise.resumeIndex(rsQ, stats: ["rsQ1": rsDone(1), "rsQ2": rsDone(2), "rsQ3": rsDone(3)]) == 3,
              "按顺序做完前 3 道 → 第 4 题")
        check(Exercise.resumeIndex(rsQ, stats: ["rsQ1": rsDone(1), "rsQ2": rsDone(2), "rsQ4": rsDone(4)]) == 4,
              "跳过第 3 题、最近做的是第 4 题 → 第 5 题（不回头找跳过的）")
        check(Exercise.resumeIndex(rsQ, stats: ["rsQ4": rsDone(9), "rsQ5": rsDone(1), "rsQ6": rsDone(2)]) == 0,
              "最近做的那道后面都做过了 → 从头找第一道没做过的")
        check(Exercise.resumeIndex(rsQ, stats: ["rsQ1": rsDone(1), "rsQ5": rsDone(5), "rsQ6": rsDone(6),
                                               "rsQ4": rsDone(3)]) == 1,
              "最近做的是最后一道 → 从头找（第 2 题）")
        check(Exercise.resumeIndex(rsQ, stats: ["rsQ2": rsDone(5), "rsQ3": rsBook]) == 3,
              "书上已有作答的算做过（同「只看没做过」）→ 跳过第 3 题，停第 4 题")
        check(Exercise.resumeIndex(rsQ, stats: ["rsQ1": rsBook, "rsQ2": rsBook]) == 2,
              "只有书上的作答、App 里没练过 → 从头找第一道没做过的")
        check(Exercise.resumeIndex(rsQ, stats: Dictionary(uniqueKeysWithValues: rsQ.enumerated().map { ($1.id, rsDone(Double($0))) })) == 0,
              "全都做过 → 第 1 题")
        check(Exercise.resumeIndex(rsQ, stats: ["rsQ2": rsDone(7), "rsQ4": rsDone(7)]) == 4,
              "两道时间一样 → 取排在后面的那道（停第 5 题）")
        check(Exercise.resumeIndex(rsQ, stats: ["rsQ3": rsDone(2), "rsQ5": rsDone(8), "rsQ6": rsDone(1)]) == 0,
              "最近做的是第 5 题、第 6 题也做过 → 从头找（第 1 题）")

        // MARK: - 2026-10-31：不分章节的书（`EXERCISE-PLAN.md §14`）

        print("— 不分章节的书：导入时要不要按目录自动分")
        // 用上面那份 `toc`：第 1 页（0 起 0）起就在「前言」里；目录管不到的页只有拿空目录模拟
        let lateToc = [ExerciseChapterNode(label: "第一章", page: 10)]   // 第 10 页（0 起）之前的页目录管不到
        typealias Ex = (page: Int?, chapter: [String])
        let flatBook: [Ex] = [(5, []), (9, [])]
        check(ExerciseChapter.bookIsFlat(flatBook, toc: toc), "有题、都没章节、目录本来能分 → 不分章节的书")
        check(!ExerciseChapter.bookIsFlat([], toc: toc), "一道题都没有 → 不算（新书）")
        check(!ExerciseChapter.bookIsFlat([(5, []), (9, ["第一章 函数", "1.2 极限"])], toc: toc), "有一道带章节 → 不算")
        check(!ExerciseChapter.bookIsFlat(flatBook, toc: []), "没目录 → 不算（反正分不出来）")
        check(!ExerciseChapter.bookIsFlat([(2, []), (4, [])], toc: lateToc), "题都在目录管不到的页上 → 不算（不是用户选的不分）")
        check(ExerciseChapter.bookIsFlat([(2, []), (12, [])], toc: lateToc), "有一道落在目录里 → 算")
        check(!ExerciseChapter.bookIsFlat([(nil, [])], toc: toc), "不知道在哪页的题 → 不算")
        check(ExerciseChapter.usesTOC(.toc, existing: flatBook, toc: toc), "明说 toc → 按目录（不分章节的书也一样）")
        check(!ExerciseChapter.usesTOC(.flat, existing: [], toc: toc), "明说 none → 不按目录（新书也一样）")
        check(!ExerciseChapter.usesTOC(nil, existing: flatBook, toc: toc), "没说、不分章节的书 → 保持不分")
        check(ExerciseChapter.usesTOC(nil, existing: [], toc: toc), "没说、新书 → 照旧按目录")
        check(ExerciseChapter.usesTOC(nil, existing: [(5, ["前言"])], toc: toc), "没说、分了章节的书 → 照旧按目录")
        check(ExerciseChapterMode(rawValue: "none") == .flat && ExerciseChapterMode(rawValue: "toc") == .toc
              && ExerciseChapterMode(rawValue: "flat") == nil, "线上写法 toc / none")
        // 移除分级 = 整本书的章节清空（`WorkspaceManager.clearExerciseChapters` 走的就是这条）；题目、收藏、错题、笔记不动
        let d9 = doc("练习册", "h9")
        var f1 = try row(ok(input("f1", answer: "A", src: "book", number: "1"), seq: 0)!, doc: d9.id)
        f1.chapter = ["第一章 函数", "1.1 映射"]; f1.page = 3; f1.starred = true; f1.wrong = true
        var f2 = try row(ok(input("f2", number: "2"), seq: 1)!, doc: d9.id); f2.chapter = ["第一章 函数"]; f2.page = 2
        try store.upsertExercises([f1, f2])
        try store.setExerciseNote(id: f1.id, "笔记", at: .now)
        let f1Before = try store.exercise(id: f1.id)!
        try store.setExerciseChapter(ids: [f1.id, f2.id], [], at: f1Before.updatedAt.addingTimeInterval(5))
        let f1After = try store.exercise(id: f1.id)!
        let f2After = try store.exercise(id: f2.id)
        check(f1After.chapter.isEmpty && f2After?.chapter.isEmpty == true, "整本书的章节清空")
        check(f1After.payload == f1Before.payload && f1After.number == "1" && f1After.starred && f1After.wrong
              && f1After.note == "笔记", "题目内容、收藏、错题、笔记都没动")
        check(f1After.updatedAt > f1Before.updatedAt, "改了 updated_at（同步按它取新）")
        let d9rows = try store.exercises(documentId: d9.id).map { (page: $0.page, chapter: $0.chapter) }
        check(ExerciseChapter.bookIsFlat(d9rows, toc: toc), "清空之后这本书算不分章节 → 再导题不按目录分")
        let d9groups = try store.exerciseChapterCounts().filter { $0.documentId == d9.id }
        check(d9groups.count == 1 && d9groups[0].chapter.isEmpty && d9groups[0].count == 2,
              "侧栏的章节分组只剩「没章节」一组（书那一行不再展开）")

        // MARK: - 2026-10-31：Agent 收藏 / 取消收藏（`EXERCISE-PLAN.md §15`）
        // `update_exercises` 的 `starred` 走 `WorkspaceManager.saveExercise`：先 `upsertExercise` 存内容，再 `setExerciseStarred`。
        print("— Agent 收藏：存内容不冲掉收藏、收藏改 updated_at")
        var s1 = try row(ok(input("s1", number: "1"), seq: 0)!, doc: d9.id); s1.page = 6
        try store.upsertExercises([s1])
        let s1t = try store.exercise(id: s1.id)!.updatedAt
        try store.setExerciseStarred(id: s1.id, true, at: s1t.addingTimeInterval(3))
        let s1Starred = try store.exercise(id: s1.id)!
        check(s1Starred.starred && s1Starred.updatedAt > s1t, "收藏写上、updated_at 跟着变（同步按它取新）")
        var s1Again = s1; s1Again.starred = false; s1Again.updatedAt = s1t.addingTimeInterval(6)
        try store.upsertExercise(s1Again)
        check(try store.exercise(id: s1.id)!.starred, "再存题目内容（行里 starred 是假）不会把收藏冲掉")
        try store.setExerciseStarred(id: s1.id, false, at: s1t.addingTimeInterval(9))
        check(!(try store.exercise(id: s1.id)!.starred), "取消收藏")

        // MARK: - 2026-10-31：侧栏「已做 / 共」（`EXERCISE-PLAN.md §16`）

        print("— 侧栏已做几道")
        let dd = doc("进度", "h10")
        var g1 = try row(ok(input("g1", number: "1"), seq: 0)!, doc: dd.id); g1.chapter = ["第一章", "1.1"]; g1.page = 1
        var g2 = try row(ok(input("g2", number: "2"), seq: 1)!, doc: dd.id); g2.chapter = ["第一章", "1.2"]; g2.page = 2; g2.starred = true
        var g3 = try row(ok(input("g3", number: "3"), seq: 2)!, doc: dd.id); g3.chapter = ["第二章"]; g3.page = 5; g3.starred = true
        var g4 = try row(ok(input("g4", number: "4"), seq: 3)!, doc: dd.id); g4.page = 9
        try store.upsertExercises([g1, g2, g3, g4])
        func attempt(_ id: String, _ src: String = "") -> LibExerciseAttempt {
            LibExerciseAttempt(id: UUID().uuidString, exerciseId: id, answer: "A", correct: true, elapsedMs: 0, createdAt: .now, source: src)
        }
        try store.recordExerciseAttempt(attempt(g1.id))
        try store.recordExerciseAttempt(attempt(g1.id))          // 同一道做两次只算一道
        try store.recordMarkedAttempts([attempt(g2.id, LibExerciseAttempt.markSource)])   // 书上的作答也算做过
        var dsum = ExerciseDoneSummary()
        for r in try store.exerciseDoneCounts() where r.documentId == dd.id {
            dsum.chapters[r.documentId, default: [:]][r.chapter] = ExerciseDoneStat(done: r.done, starred: r.starred)
        }
        check(dsum.done(.document(dd.id)) == 2, "整本书做过 2 道（一道做两次只算一次、书上的作答算）")
        check(dsum.done(.chapter(dd.id, ["第一章"])) == 2 && dsum.done(.chapter(dd.id, ["第一章", "1.1"])) == 1,
              "章 = 自己 + 各小节")
        check(dsum.done(.chapter(dd.id, ["第二章"])) == 0 && dsum.done(.chapter(dd.id, [])) == 0, "没做的章 / 未分章节是 0")
        check(dsum.done(.starredDocument(dd.id)) == 1 && dsum.done(.starredChapter(dd.id, ["第二章"])) == 0,
              "收藏那一支数的是收藏里做过的")
        check(dsum.done(.wrong) == nil && dsum.done(.wrongDocument(dd.id)) == nil, "错题本那一支不给（全都做过）")
        check(dsum.done(.all) == 2, "全部 = 各书相加")
        let gs = ExerciseSummary(total: 4, starred: 2, byDocument: [dd.id: 4],
                                 chapters: [dd.id: [["第一章", "1.1"]: ExerciseChapterStat(count: 1, firstPage: 1),
                                                    ["第一章", "1.2"]: ExerciseChapterStat(count: 1, firstPage: 2, starred: 1),
                                                    ["第二章"]: ExerciseChapterStat(count: 1, firstPage: 5, starred: 1),
                                                    []: ExerciseChapterStat(count: 1, firstPage: 9)]])
        let gtree = ExerciseGroupNode.build(gs, documents: [(dd.id, "进度")], title: { $0.key }, noChapter: "未分章节", noGroup: "未分组")
            .map { $0.withDone(dsum) }
        let book = gtree.first { $0.scope == .document(dd.id) }
        check(book?.done == 2 && book?.count == 4, "书那一行：2/4")
        check(book?.children.first?.done == 2 && book?.children.first?.children.first?.done == 1, "整棵树都填上了")
        check(gtree[1].done == nil && gtree[0].done == 2 && gtree[2].done == 1, "全部 / 错题本（不显示）/ 收藏")

        print("— 题目标签（v24）")
        check(ExerciseTag.clean([" 真题 ", "真题", "2023", "", "Past  Paper", "past paper"]) == ["真题", "2023", "Past Paper"], "规整：去空白 / 去重（不分大小写）/ 折叠空格")
        check(ExerciseTag.clean((0..<30).map { "t\($0)" }).count == ExerciseTag.maxCount, "最多 \(ExerciseTag.maxCount) 个")
        check(ExerciseTag.clean([String(repeating: "长", count: 80)])[0].count == ExerciseTag.maxLength, "过长截断")
        do {
            let tdoc = doc("标签册", "htag").id
            let dt = ok(input("标签题一", answer: "A", src: "book", number: "1"))!
            var r1 = try row(dt, doc: tdoc, id: "tag-ex-1")
            r1.tags = ["真题"]
            try store.upsertExercise(r1)
            var back = try store.exercise(id: "tag-ex-1")
            check(back?.tags == ["真题"], "标签写进库、读回来")
            // 重导同一道题（upsert，不带标签）：写什么就是什么——保留旧标签是 WorkspaceManager.importExercises 的事
            try store.setExerciseTags(id: "tag-ex-1", ["真题", "2023"])
            back = try store.exercise(id: "tag-ex-1")
            check(back?.tags == ["真题", "2023"], "setExerciseTags 整组替换")
            try store.setExercisesTags([("tag-ex-1", [])])
            back = try store.exercise(id: "tag-ex-1")
            check(back?.tags == [], "清空后是空数组")
            check(Exercise(row: back!)?.tags == [], "App 层 Exercise 带 tags")
        } catch { check(false, "标签读写抛错：\(error)") }

        print("— 清除做题记录（§31）：只清 App 里的作答、书上的留着、错题本重算、先归档能恢复")
        do {
            let dc = doc("清除记录", "hash-clear")
            let c1 = try row(ok(input("c1", answer: "A", src: "book", number: "c1"))!, doc: dc.id, id: "clr-1")   // 只有 App 作答（错过）
            let c2 = try row(ok(input("c2", answer: "A", src: "book", number: "c2"))!, doc: dc.id, id: "clr-2")   // App 作答 + 书上答错
            let c3 = try row(ok(input("c3", answer: "A", src: "book", number: "c3"))!, doc: dc.id, id: "clr-3")   // 没做过
            for r in [c1, c2, c3] { try store.upsertExercise(r) }
            func att(_ id: String, _ a: String, _ c: Bool) -> LibExerciseAttempt {
                LibExerciseAttempt(id: UUID().uuidString, exerciseId: id, answer: a, correct: c, elapsedMs: 0, createdAt: .now)
            }
            try store.recordExerciseAttempt(att("clr-1", "B", false))
            try store.recordExerciseAttempt(att("clr-1", "A", true))
            try store.recordExerciseAttempt(att("clr-2", "A", true))
            try store.recordMarkedAttempts([mark("clr-2", "C", false)])
            check(try store.exercise(id: "clr-1")?.wrong == true && store.exercise(id: "clr-2")?.wrong == true, "准备：两道都在错题本")
            let ids = ["clr-1", "clr-2", "clr-3"]
            check(Set(try store.exercisesWithAttempts(ids: ids)) == ["clr-1", "clr-2"], "在 App 里做过的只有前两道")
            let snap = tmp.appendingPathComponent("clear-snap.sqlite").path
            let todo = try store.exercisesWithAttempts(ids: ids)
            let arch = try store.archiveExerciseAttempts(ids: todo, to: snap)
            check(arch.counts.exercise == 2, "归档：两道题的行都在快照里")
            let removed = try store.clearExerciseAttempts(ids: todo)
            check(removed == 3, "删了 3 条 App 作答")
            check(try store.exerciseAttempts(exerciseId: "clr-1").isEmpty, "第一道一条不剩")
            check(try store.exerciseAttempts(exerciseId: "clr-2").map(\.source) == ["mark"], "第二道只剩书上的作答")
            check(try store.exercise(id: "clr-1")?.wrong == false, "第一道移出错题本")
            check(try store.exercise(id: "clr-2")?.wrong == true, "第二道书上答错，留在错题本")
            check(try store.exercise(id: "clr-3")?.wrong == false, "没做过的不动")
            check(try store.exercisesWithAttempts(ids: ids).isEmpty, "清完再看：没有可清的")
            try store.restoreTrash(snapshot: snap, remapDocumentId: nil)
            check(try store.exerciseAttempts(exerciseId: "clr-1").count == 2 && store.exerciseAttempts(exerciseId: "clr-2").count == 2,
                  "从回收站恢复：作答放回去")
        } catch { check(false, "清除做题记录抛错：\(error)") }

        print("— 阅读理解 / 完形填空（EXERCISE-PLAN.md §32，安卓 ExerciseTest.passage 同一段）")
        do {
            func passage(_ type: String?, _ text: String?, id: String? = "p1", title: String? = nil) -> Result<ExercisePassage, ExerciseImport.Rejected> {
                ExerciseImport.validatePassage(id: id, type: type, title: title, text: text)
            }
            guard case .success(let cloze) = passage("cloze", "  We {{21}} the  {{ 22 }} here.\n\nAnd {{23}}.  ", title: " Section I ") else {
                check(false, "完形填空文章合格"); throw CancellationError()
            }
            check(cloze.text == "We {{21}} the  {{ 22 }} here.\n\nAnd {{23}}." && cloze.title == "Section I", "文章去首尾空白、标题规整")
            check(cloze.blankKeys == ["21", "22", "23"], "空号按出现先后（花括号里的空白不算）")
            if case .failure(let r) = passage("cloze", "no blanks here") { check(r.reason.contains("{{21}}"), "完形填空没有空 → 退回并教写法") }
            else { check(false, "完形填空没有空 → 退回") }
            if case .failure = passage("essay", "x") { check(true, "题型只认 reading / cloze") } else { check(false, "题型只认 reading / cloze") }
            if case .failure = passage(nil, "   ") { check(true, "正文空 → 退回") } else { check(false, "正文空 → 退回") }
            if case .failure = passage(nil, "x", id: " ") { check(true, "id 空 → 退回") } else { check(false, "id 空 → 退回") }
            if case .success(let r) = passage(nil, "Text") { check(r.kind == .reading && r.title == nil, "不写题型 = 阅读理解") }
            else { check(false, "不写题型 = 阅读理解") }

            // 完形填空的一空：没有题干、空号默认用题号
            var i = input(nil, [("A", "ability"), ("B", "capacity")], answer: "B", src: "book", number: "22")
            i.passage = cloze
            let d = ok(i)
            check(d?.payload.blank == "22" && d?.number == "22" && d?.payload.stem == "" && d?.kind == .single,
                  "完形填空：题干可空，空号 = 题号")
            var i2 = input("", [("A", "x"), ("B", "y")], answer: "A", src: "book")
            i2.passage = cloze; i2.blank = "23"
            check(ok(i2)?.number == "23", "没题号时题号 = 空号（去重靠它）")
            var i3 = i; i3.number = "30"
            check(reason(i3)?.contains("{{30}}") == true, "空号不在文章里 → 退回")
            var i4 = i; i4.number = nil
            check(reason(i4)?.contains("blank") == true, "完形填空没有空号也没有题号 → 退回")
            var i5 = input("Fill it", [], type: "fill", number: "21"); i5.passage = cloze; i5.blanks = [(answer: "a", accept: [])]
            check(reason(i5)?.contains("choice") == true, "完形填空只能是选择题")
            var i6 = input("Q", answer: "A", src: "book", number: "1"); i6.blank = "1"
            check(reason(i6)?.contains("cloze") == true, "不是完形填空不能给 blank")
            // 阅读理解：题干照样要有
            guard case .success(let reading) = passage("reading", "Long text.", id: "text1") else { throw CancellationError() }
            var r1 = input(nil, answer: "A", src: "book", number: "26"); r1.passage = reading
            check(reason(r1) == "stem is empty", "阅读理解的题题干不能空")
            var r2 = input("What is the main idea?", answer: "A", src: "book", number: "26"); r2.passage = reading
            let rd = ok(r2)
            check(rd?.payload.passage == reading && rd?.payload.blank == nil, "阅读理解的题带文章、没有空号")

            // payload 编解码：老版本没有这两个键；坏的文章当没有
            let enc = try d!.payload.data()
            let back = try JSONDecoder().decode(ExercisePayload.self, from: enc)
            check(back == d!.payload, "payload 带文章 / 空号来回不变")
            let str = String(data: enc, encoding: .utf8) ?? ""
            check(str.contains("\"passage\":{") && str.contains("\"blank\":\"22\""), "键名 passage / blank")
            let plain = try JSONDecoder().decode(ExercisePayload.self, from: Data("{\"stem\":\"x\",\"options\":[],\"answer\":[]}".utf8))
            check(try plain.passage == nil && plain.blank == nil && !String(data: plain.data(), encoding: .utf8)!.contains("passage"),
                  "老题不带这两个键，写回也不带")
            let broken = try JSONDecoder().decode(ExercisePayload.self, from: Data("{\"stem\":\"x\",\"passage\":\"oops\",\"blank\":\"3\"}".utf8))
            check(broken.passage == nil && broken.blank == nil, "文章坏了当没有（题目照样读得出）")
            let readingBlank = try JSONDecoder().decode(ExercisePayload.self, from: Data("{\"stem\":\"x\",\"passage\":{\"id\":\"a\",\"type\":\"reading\",\"text\":\"t\"},\"blank\":\"3\"}".utf8))
            check(readingBlank.passage != nil && readingBlank.blank == nil, "阅读理解的题不认 blank")

            // 显示用的正文：空号变成可点的链接，做过的空接上选的词
            let shown = cloze.displayText(filled: ["22": "capacity [x]"])
            check(shown.contains("[**(\u{202F}21\u{202F})**](exblank:21)"), "空号显示成 (21) 链接")
            check(shown.contains("[**(\u{202F}22\u{202F}) capacity (x)**](exblank:22)"), "做过的空接上选的词（方括号换成圆括号）")
            check(!shown.contains("{{"), "花括号都换掉了")
            check(reading.displayText(filled: ["1": "x"]) == reading.text, "阅读理解的正文原样显示")
            check(ExercisePassage.blankKey(fromLink: URL(string: "exblank:21")!) == "21"
                  && ExercisePassage.blankKey(fromLink: "https://x.com") == nil, "认得空号链接")

            // 列表里一行
            let row1 = Exercise(row: try row(d!, doc: "docP"))!
            check(row1.plainStem == "(22) ability / capacity", "完形填空没有题干：列表写空号 + 选项")
            check(row1.passageKey == "docP|p1", "同一篇文章按 文档 + 文章 id 认")
            let inl = cloze.inlined(into: "", current: "22")
            check(inl.hasPrefix("**Section I**\n\nWe **(21)** the  ==**(22)**== here.") && !inl.contains("---"),
                  "平板模式2：文章拼进题干，当前空用 == 标出，没有题干就不加分隔线")
            check(reading.inlined(into: "Q?", current: nil) == "Long text.\n\n---\n\nQ?", "阅读理解：文章 + 分隔线 + 题干")
            let back2 = ExerciseImport.input(from: row1)
            check(back2.passage == cloze && back2.blank == "22", "update 的起点带着文章和空号")
        } catch { check(false, "阅读理解 / 完形填空抛错：\(error)") }

        print("— 题目上的高亮（v27 marks，EXERCISE-PLAN.md §32）")
        do {
            let plain = "the cat and the cat and the dog"
            let m2 = ExerciseMark.make(field: ExerciseMark.passage, range: NSRange(location: 16, length: 3), in: plain)
            check(m2 == ExerciseMark(field: "passage", text: "cat", nth: 1), "第二处 cat 记成 nth 1")
            check(ExerciseMark.locate("cat", nth: 1, in: plain) == NSRange(location: 16, length: 3), "按 nth 找回原处")
            check(ExerciseMark.locate("cat", nth: 2, in: plain) == nil, "没有第三处 → 找不到")
            check(ExerciseMark.make(field: "stem", range: NSRange(location: 3, length: 1), in: plain) == nil, "只选了空白 → 不记")
            check(ExerciseMark.make(field: "stem", range: NSRange(location: 30, length: 5), in: plain) == nil, "越界 → 不记")
            let aa = "aaaa"
            check(ExerciseMark.make(field: "stem", range: NSRange(location: 1, length: 2), in: aa)?.nth == 1
                  && ExerciseMark.locate("aa", nth: 1, in: aa) == NSRange(location: 1, length: 2), "重叠的同样文字也数得对")
            let list = [ExerciseMark(field: "stem", text: "x", nth: 0), ExerciseMark(field: "stem", text: "x", nth: 0),
                        ExerciseMark(field: "", text: "y", nth: 0), ExerciseMark(field: "option:A", text: "", nth: 0)]
            check(ExerciseMark.clean(list) == [ExerciseMark(field: "stem", text: "x", nth: 0)], "去重、去空")
            check(ExerciseMark.encode([]) == "" && ExerciseMark.decode("").isEmpty && ExerciseMark.decode("garbage").isEmpty, "空 / 坏的 ↔ 空串")
            let enc = ExerciseMark.encode([ExerciseMark(field: "option:B", text: "容量", nth: 0)])
            check(enc == "[{\"field\":\"option:B\",\"nth\":0,\"text\":\"容量\"}]", "JSON 键排好序（三端一致）")

            // 库：新建带着、重导不冲掉、单独改打 updated_at
            let dm = doc("高亮测试", "hash-marks")
            guard let d = ok(input("Q?", answer: "A", src: "book", number: "1")) else { throw CancellationError() }
            var r = try row(d, doc: dm.id, id: "mk-1")
            r.marks = enc
            try store.upsertExercise(r)
            check(Exercise(row: try store.exercise(id: "mk-1")!)?.marks.first?.text == "容量", "新建时写进 marks")
            var r2 = r; r2.marks = ""; r2.number = "1"
            try store.upsertExercise(r2)
            check(try store.exercise(id: "mk-1")?.marks == enc, "重导题目（upsert）不动高亮")
            let before = try store.exercise(id: "mk-1")!.updatedAt
            try store.setExerciseMarks(id: "mk-1", "", at: before.addingTimeInterval(5))
            let after = try store.exercise(id: "mk-1")!
            check(after.marks == "" && after.updatedAt > before, "去掉高亮：清空、改 updated_at")
        } catch { check(false, "高亮抛错：\(error)") }

        // MARK: - 2026-11-16：不关联 PDF 的题与分组（`EXERCISE-PLAN.md §33`，安卓 ExerciseTest.loose 同一段）

        print("— 不关联 PDF 的题：范围 / 分组 / 解除关联（§33）")
        do {
            let L = ExerciseScope.looseId
            check(L == "-" && LibraryStore.looseExerciseOwner == L, "占位的文档 id 是 \"-\"（库里的数和范围键用同一个）")
            let g = ExerciseScope.chapter(L, ["2024 英语一"])
            check(g.key == "chap:-:[\"2024 英语一\"]" && ExerciseScope(key: g.key) == g, "分组的范围键回环")
            check(ExerciseScope(key: "doc:-") == .document(L) && ExerciseScope(key: "wrong:chap:-:[\"A\",\"B\"]") == .wrongChapter(L, ["A", "B"])
                  && ExerciseScope(key: "starred:chap:-:") == .starredChapter(L, []), "全部不关联 PDF 的 / 错题本、收藏底下的分组 也回环")
            check(g.documentId == nil && g.ownerId == L && g.isLoose && g.loosePath == ["2024 英语一"], "分组不属于哪本书（documentId 为 nil），但认得出是不关联 PDF 的那一支")
            check(!ExerciseScope.document("D1").isLoose && ExerciseScope.chapter("D1", ["x"]).loosePath == nil && !ExerciseScope.all.isLoose, "书 / 全部 不是那一支")
            check(g.symbolName == "folder" && ExerciseScope.chapter(L, []).symbolName == "questionmark.folder"
                  && ExerciseScope.chapter(L, ["A", "B"]).symbolName == "list.bullet.indent", "图标：分组 / 没分组 / 分组里的小节")

            // 库：不关联 PDF 的题（document_id 为空）
            let book = doc("解除关联测试", "hash-loose")
            func make(_ id: String, doc: String?, chapter: [String], number: String, page: Int? = nil, seq: Int = 0,
                      region: [Double]? = nil, figure: Bool? = nil) throws -> LibExercise {
                guard let d = ok(input("题 \(id)", answer: "A", src: "book", number: number, page: page ?? 0, region: region, figure: figure)) else {
                    throw CancellationError()
                }
                var r = try row(d, doc: doc ?? "", id: id)
                r.documentId = doc
                r.page = doc == nil ? nil : page
                r.seq = seq
                r.chapter = chapter
                return r
            }
            try store.upsertExercises([
                try make("lo-1", doc: nil, chapter: ["真题"], number: "1", seq: 0),
                try make("lo-2", doc: nil, chapter: ["真题", "阅读"], number: "2", seq: 1),
                try make("lo-3", doc: nil, chapter: ["模拟"], number: "1", seq: 2),
                try make("lo-4", doc: nil, chapter: [], number: "9", seq: 3),
                try make("bk-1", doc: book.id, chapter: ["第一章"], number: "1", page: 3, region: [0.1, 0.2, 0.5, 0.2], figure: true),
            ])
            try store.setExerciseWrong(id: "lo-2", true)
            try store.setExerciseStarred(id: "lo-3", true)
            let loose = try store.looseExercises()
            check(loose.map(\.id) == ["lo-1", "lo-2", "lo-3", "lo-4"], "looseExercises 只取 document_id 为空的，按先后排")
            check(try store.exercise(id: "lo-1")?.documentId == nil && store.exercise(id: "lo-1")?.page == nil, "读回来 document_id / page 都是空")
            let all = (try store.exercises()).compactMap(Exercise.init(row:))
            let e1 = all.first { $0.id == "lo-1" }!, e2 = all.first { $0.id == "lo-2" }!, e4 = all.first { $0.id == "lo-4" }!
            let b1 = all.first { $0.id == "bk-1" }!
            check(e1.ownerId == L && e1.group == "真题" && e1.chapterInGroup == [] && e2.chapterInGroup == ["阅读"], "分组 = 章节路径第一级，对外的章节去掉它")
            check(e4.group == nil && e4.chapterInGroup == [] && b1.group == nil && b1.chapterInGroup == ["第一章"] && b1.ownerId == book.id, "没分组的 / 关联着 PDF 的题没有分组")
            check(ExerciseScope.chapter(L, ["真题"]).includes(e1) && ExerciseScope.chapter(L, ["真题"]).includes(e2)
                  && !ExerciseScope.chapter(L, ["模拟"]).includes(e1), "分组范围：这个分组和它底下的小节")
            check(ExerciseScope.chapter(L, []).includes(e4) && !ExerciseScope.chapter(L, []).includes(e1), "空路径 = 只有没分组的")
            check(ExerciseScope.document(L).includes(e1) && ExerciseScope.document(L).includes(e4) && !ExerciseScope.document(L).includes(b1)
                  && !ExerciseScope.document(book.id).includes(e1) && ExerciseScope.all.includes(e1), "全部不关联 PDF 的 / 某本书 / 全部")
            check(ExerciseScope.wrongChapter(L, ["真题"]).includes(e2) && !ExerciseScope.wrongChapter(L, ["真题"]).includes(e1), "错题本底下的分组只留错题")
            check(e1.homeScope == .chapter(L, ["真题"]) && e4.homeScope == .chapter(L, []) && b1.homeScope == .document(book.id), "只给一道题时打开它那个分组 / 那本书")

            // 侧栏的数
            let c = try store.exerciseCounts()
            check(c.byDocument[L] == 4 && c.byDocument[book.id] == 1, "exerciseCounts：不关联 PDF 的记在 \"-\" 底下")
            var chapters: [String: [[String]: ExerciseChapterStat]] = [:]
            for r in try store.exerciseChapterCounts() {
                chapters[r.documentId, default: [:]][r.chapter] = ExerciseChapterStat(count: r.count, firstPage: r.firstPage, wrong: r.wrong, starred: r.starred)
            }
            check(chapters[L]?[["真题"]]?.count == 1 && chapters[L]?[["真题", "阅读"]]?.wrong == 1 && chapters[L]?[[]]?.count == 1
                  && chapters[L]?[["模拟"]]?.starred == 1, "exerciseChapterCounts：按分组 / 小节分开数")
            let sum = ExerciseSummary(total: c.total, wrong: c.wrong, starred: c.starred, byDocument: c.byDocument, chapters: chapters)
            check(sum.count(.chapter(L, ["真题"])) == 2 && sum.count(.chapter(L, [])) == 1 && sum.count(.document(L)) == 4
                  && sum.count(.wrongChapter(L, ["真题"])) == 1 && sum.count(.starredChapter(L, ["模拟"])) == 1, "ExerciseSummary.count 认分组")
            let rows = ExerciseGroupNode.build(sum, documents: [(id: book.id, title: "解除关联测试")],
                                               title: { "\($0.key)" }, noChapter: "未分章节", noGroup: "未分组")
            let mine = rows.filter { $0.scope.isLoose }
            check(mine.map(\.title) == ["模拟", "真题", "未分组"] && mine.map(\.count) == [1, 2, 1], "侧栏：每个分组一行（按名字排），没分组的在最后")
            check(mine[1].children.map(\.title) == ["阅读"] && mine[1].children.first?.scope == .chapter(L, ["真题", "阅读"]), "分组底下照旧是章节树")
            let bookRow = rows.firstIndex { $0.scope == .document(book.id) }!, firstGroup = rows.firstIndex { $0.scope.isLoose }!
            check(bookRow < firstGroup, "分组排在书后面")
            check(rows[1].children.contains { $0.scope == .wrongChapter(L, ["真题"]) && $0.count == 1 }
                  && rows[2].children.contains { $0.scope == .starredChapter(L, ["模拟"]) && $0.count == 1 }, "错题本 / 收藏底下也有分组那一行")
            try store.recordExerciseAttempt(LibExerciseAttempt(id: "lo-a1", exerciseId: "lo-1", answer: "A", correct: true, elapsedMs: 1, createdAt: .now))
            var done = ExerciseDoneSummary()
            for r in try store.exerciseDoneCounts() { done.chapters[r.documentId, default: [:]][r.chapter] = ExerciseDoneStat(done: r.done, starred: r.starred) }
            check(done.done(.chapter(L, ["真题"])) == 1 && done.done(.chapter(L, ["模拟"])) == 0, "「已做 / 共」认分组")

            // 纯函数：路径 / 排序 / 解除关联 / 文章
            check(Exercise.loosePath(group: "G", sub: ["a"]) == ["G", "a"] && Exercise.loosePath(group: "", sub: ["a"]) == [], "分组路径：没分组时小节挂不住")
            let order = Exercise.looseOrdered(all.filter { $0.documentId == nil }).map(\.id)
            check(order == ["lo-3", "lo-1", "lo-2", "lo-4"], "练习顺序：按分组名、分组在它的小节前面、没分组的最后（\(order)）")
            var marked = b1
            marked.starred = true; marked.wrong = true; marked.note = "记一笔"; marked.tags = ["真题"]
            marked.payload.nextRegions = [[0.1, 0.1, 0.5, 0.2]]; marked.payload.skipPages = [1]
            let d = marked.detached(group: "解除关联测试")
            check(d.documentId == nil && d.page == nil && d.chapter == ["解除关联测试", "第一章"], "解除关联：进以书名命名的分组，原来的章节接在后面")
            check(d.payload.region == nil && d.payload.nextRegions == nil && d.payload.skipPages == nil && d.payload.figure == false, "原题框 / 跨页 / 跳过的页 / 带图 都去掉")
            check(d.starred && d.wrong && d.note == "记一笔" && d.tags == ["真题"] && d.payload.stem == b1.payload.stem
                  && d.payload.answer == b1.payload.answer && d.id == b1.id, "题目内容、收藏、错题、笔记、标签都不动")
            check(b1.payload.region != nil && b1.payload.figure, "（原来确实有框、带图）")
            var p1 = e1, p3 = all.first { $0.id == "lo-3" }!, pb = b1
            let ps = ExercisePassage(id: "p1", type: "reading", title: nil, text: "T")
            p1.payload.passage = ps; p3.payload.passage = ps; pb.payload.passage = ps
            check(p1.passageKey != p3.passageKey && p1.passageKey != pb.passageKey && p1.passageKey == e2.withPassage(ps).passageKey,
                  "文章按「分组 + 文章 id」认：两个分组各有一篇 p1 不是同一篇，同一分组的是")

            // 写回库：解除关联的那一行
            var dr = try d.toRow(); dr.updatedAt = .now
            try store.upsertExercise(dr)
            let back = try store.exercise(id: "bk-1")!
            check(back.documentId == nil && back.page == nil && back.chapter == ["解除关联测试", "第一章"], "upsert 把 document_id / page 写成空")
            check(try store.exerciseCounts().byDocument[book.id] == nil, "那本书底下没有题了")
            try store.deleteDocument(id: book.id)
            check(try store.exercise(id: "bk-1") != nil, "🔴 再删那篇文档，题还在（已经不挂在它上面，级联删不到）")

            // 同步合并（`MirrorApply.write`）：一批里「删文档 + 这道题改成不关联」——作答不能被级联删掉
            let book2 = doc("同步删文档", "hash-loose-sync")
            try store.upsertExercise(try make("sy-1", doc: book2.id, chapter: ["一"], number: "1", page: 1))
            try store.upsertExercise(try make("sy-2", doc: book2.id, chapter: [], number: "2", page: 1))
            try store.recordExerciseAttempt(LibExerciseAttempt(id: "sy-a1", exerciseId: "sy-1", answer: "B", correct: false, elapsedMs: 1, createdAt: .now))
            try store.recordExerciseAttempt(LibExerciseAttempt(id: "sy-a2", exerciseId: "sy-2", answer: "A", correct: true, elapsedMs: 1, createdAt: .now))
            var res = MirrorApply.Result()
            do {
                let db = store.connection
                var r1 = try db.query("SELECT * FROM exercise WHERE id='sy-1'")[0]
                r1["document_id"] = NSNull(); r1["page"] = NSNull(); r1["chapter"] = "[\"同步删文档\",\"一\"]"
                let changes = [
                    MirrorDiff.Change(table: "exercise", rowId: "sy-1", op: .upsert, side: .source, reason: .mirrorModified, row: r1),
                    MirrorDiff.Change(table: "document", rowId: book2.id, op: .delete, side: .source, reason: .mirrorDeleted, row: nil),
                ]
                try db.transaction { try MirrorApply.write(db, changes, result: &res, side: .source) }
            }
            let s1 = try store.exercise(id: "sy-1"), s2 = try store.exercise(id: "sy-2")
            check(s1 != nil && s1?.documentId == nil && s1?.chapter == ["同步删文档", "一"], "🔴 同步：删文档那一批里改成不关联的题还在，内容是对面那一份")
            check(try store.exerciseAttempts(exerciseId: "sy-1").map(\.id) == ["sy-a1"], "🔴 它的作答没有被级联删掉")
            let kept2 = try store.exerciseAttempts(exerciseId: "sy-2").count
            check(s2 != nil && s2?.documentId == nil && kept2 == 1,
                  "🔴 这一批里没带上的那道题也留下了（先摘下来再删文档），作答也在")
            check(try store.document(id: book2.id) == nil && res.orphansSkipped == 0, "文档确实删了，没有行被当成孤儿丢掉")
        } catch { check(false, "不关联 PDF 的题抛错：\(error)") }

        print("\n\(pass) 通过，\(fail) 失败")
    }
}

private extension Exercise {
    func withPassage(_ p: ExercisePassage) -> Exercise { var e = self; e.payload.passage = p; return e }
}
