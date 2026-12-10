import Foundation
import Testing
@testable import UniCore
@testable import UniStore

/// 习题范围 = 清单 × 位置（清理方案 T13）：九种组合的范围键逐字钉住（安卓 `ExScope`、`PROTOCOL.md §4.9`、标签存档都认这串），
/// 来回解析一致；属性按两维各算一次。
@Suite struct ExerciseScopeTests {
    let doc = "0F1E2D3C-0000-4000-8000-000000000001"

    @Test func keysAreTheContract() {
        let chap = ["第一章", "1.1"]
        let path = LibraryStore.chapterText(chap)
        let want: [(ExerciseScope, String)] = [
            (.all, "all"), (.wrong, "wrong"), (.starred, "starred"),
            (.document(doc), "doc:" + doc), (.chapter(doc, chap), "chap:\(doc):" + path),
            (.wrongDocument(doc), "wrong:doc:" + doc), (.wrongChapter(doc, chap), "wrong:chap:\(doc):" + path),
            (.starredDocument(doc), "starred:doc:" + doc), (.starredChapter(doc, chap), "starred:chap:\(doc):" + path),
            (.chapter(ExerciseScope.looseId, []), "chap:-:" + LibraryStore.chapterText([])),
        ]
        for (scope, key) in want {
            #expect(scope.key == key)
            #expect(ExerciseScope(key: key) == scope, "\(key) 解析回来")
            #expect(ExerciseScope(rowID: scope.rowID) == scope)
        }
        // 坏键
        for bad in ["", "x", "doc:", "chap:", "chap::[]", "wrong:wrong", "wrong:all", "starred:starred", "wrong:starred:doc:a", "ex:all"] {
            #expect(ExerciseScope(key: bad) == nil, "\(bad) 不认")
        }
        #expect(ExerciseScope(rowID: "all") == nil)
    }

    @Test func propertiesByDimension() {
        let mistakesChapter = ExerciseScope.wrongChapter(doc, ["a"])
        #expect(mistakesChapter.list == .mistakes && mistakesChapter.place == .chapter(doc, ["a"]))
        #expect(mistakesChapter.isMistakes && mistakesChapter.ownerId == doc && mistakesChapter.documentId == doc)
        #expect(mistakesChapter.chapterPath == ["a"] && mistakesChapter.loosePath == nil)
        #expect(mistakesChapter.at(.document(doc)) == .wrongDocument(doc))
        let loose = ExerciseScope.starredChapter(ExerciseScope.looseId, ["组"])
        #expect(loose.isLoose && loose.documentId == nil && loose.loosePath == ["组"])
        #expect(ExerciseScope.all.ownerId == nil && ExerciseScope.all.chapterPath == nil && !ExerciseScope.all.isMistakes)
        #expect(ExerciseScope.wrong.symbolName == "xmark.circle" && ExerciseScope.starred.symbolName == "star")
        #expect(ExerciseScope.wrongDocument(doc).symbolName == "doc.questionmark")
        #expect(ExerciseScope.chapter(ExerciseScope.looseId, ["组"]).symbolName == "folder")
        #expect(ExerciseScope.chapter(doc, []).symbolName == "questionmark.folder")
        #expect(ExerciseScope.starredChapter(doc, ["a", "b"]).symbolName == "list.bullet.indent")
    }

    @Test func includesBothDimensions() throws {
        func ex(owner: String?, chapter: [String], wrong: Bool, starred: Bool) throws -> Exercise {
            let p = ExercisePayload(stem: "s", options: [ExerciseOption(key: "A", text: "甲")])
            let row = LibExercise(id: UUID().uuidString, documentId: owner, page: 0, seq: 0, kind: ExerciseKind.single.rawValue,
                                  number: "", section: "", payload: try p.data(), starred: starred, wrong: wrong, source: "t",
                                  createdAt: .now, updatedAt: .now, chapter: chapter)
            return try #require(Exercise(row: row))
        }
        let a = try ex(owner: doc, chapter: ["一", "1"], wrong: true, starred: false)
        let b = try ex(owner: doc, chapter: [], wrong: false, starred: true)
        let c = try ex(owner: "other", chapter: ["一"], wrong: true, starred: true)
        let all = [a, b, c]
        func ids(_ s: ExerciseScope) -> [String] { all.filter(s.includes).map(\.id) }
        #expect(ids(.all) == [a.id, b.id, c.id])
        #expect(ids(.wrong) == [a.id, c.id])
        #expect(ids(.starred) == [b.id, c.id])
        #expect(ids(.document(doc)) == [a.id, b.id])
        #expect(ids(.wrongDocument(doc)) == [a.id])
        #expect(ids(.starredDocument(doc)) == [b.id])
        #expect(ids(.chapter(doc, ["一"])) == [a.id])
        #expect(ids(.chapter(doc, [])) == [b.id])          // 空路径 = 没设章节的
        #expect(ids(.wrongChapter(doc, ["一", "1"])) == [a.id])
        #expect(ids(.starredChapter(doc, ["一"])).isEmpty)
    }

    @Test func summaryCountsAndDone() {
        let s = ExerciseSummary(total: 10, wrong: 3, starred: 2, byDocument: [doc: 6],
                                chapters: [doc: [["一"]: ExerciseChapterStat(count: 4, firstPage: 0, wrong: 2, starred: 1),
                                                 ["一", "1"]: ExerciseChapterStat(count: 1, firstPage: 1, wrong: 1, starred: 0),
                                                 []: ExerciseChapterStat(count: 1, firstPage: 2, wrong: 0, starred: 1)]])
        #expect(s.count(.all) == 10 && s.count(.wrong) == 3 && s.count(.starred) == 2)
        #expect(s.count(.document(doc)) == 6)                 // 「全部」那份按 byDocument
        #expect(s.count(.wrongDocument(doc)) == 3 && s.count(.starredDocument(doc)) == 2)
        #expect(s.count(.chapter(doc, ["一"])) == 5 && s.count(.wrongChapter(doc, ["一"])) == 3)
        #expect(s.count(.starredChapter(doc, [])) == 1)
        let d = ExerciseDoneSummary(chapters: [doc: [["一"]: ExerciseDoneStat(done: 2, starred: 1)]])
        #expect(d.done(.all) == 2 && d.done(.starred) == 1 && d.done(.chapter(doc, ["一"])) == 2)
        #expect(d.done(.wrong) == nil && d.done(.wrongChapter(doc, ["一"])) == nil)   // 错题本那一支不显示「已做」
    }

    /// 和书并列的那一级（侧栏能拖、顶层顺序里占位置）：书、不关联 PDF 的分组与「未分组」，三个清单底下都算；章节不算。
    /// 错题本 / 收藏底下那一行跟着顶层排，顶层键去掉清单前缀。
    @Test func bookLevelRowsAndTheirTopLevelKey() {
        let loose = ExerciseScope.looseId
        for s in [ExerciseScope.document(doc), .wrongDocument(doc), .starredDocument(doc),
                  .chapter(loose, ["分组"]), .wrongChapter(loose, ["分组"]), .starredChapter(loose, ["分组"]), .chapter(loose, [])] {
            #expect(s.isBookLevel, "\(s.key) 和书并列")
        }
        for s in [ExerciseScope.all, .wrong, .starred, .chapter(doc, ["第一章"]), .chapter(doc, []), .chapter(loose, ["分组", "小节"]),
                  .document(loose)] {
            #expect(!s.isBookLevel, "\(s.key) 不和书并列")
        }
        #expect(ExerciseScope.wrongChapter(loose, ["分组"]).topLevelKey == ExerciseScope.chapter(loose, ["分组"]).key)
        #expect(ExerciseScope.starredDocument(doc).topLevelKey == ExerciseScope.document(doc).key)
        #expect(ExerciseScope.document(doc).topLevelKey == ExerciseScope.document(doc).key)
    }
}

/// 原题框一处校验（清理方案 T13；原来导入、改题、App 拖框三处规则不一）。
@Suite struct ExerciseRegionValidateTests {
    let box: [Double] = [0.1, 0.1, 0.5, 0.3]

    func reason(_ f: () throws -> Void) -> String? {
        do { try f(); return nil } catch { return (error as? ExerciseImport.Rejected)?.reason ?? "\(error)" }
    }

    @Test func rules() throws {
        let ok = try ExerciseRegion.validate(region: box, next: [box, box], skip: [2, 0, 2], page: 3, pageCount: 6)
        #expect(ok.region == box && ok.next?.count == 2 && ok.skip == [0, 2])
        // 空数组 = 不跨页 / 每页都显示
        let plain = try ExerciseRegion.validate(region: box, next: [], skip: [])
        #expect(plain.next == nil && plain.skip == nil)
        #expect(reason { _ = try ExerciseRegion.validate(region: [0, 0, 0, 1], next: nil, skip: nil) }?.hasPrefix("region must be") == true)
        #expect(reason { _ = try ExerciseRegion.validate(region: nil, next: [box], skip: nil) }?.hasPrefix("next_regions needs region") == true)
        #expect(reason { _ = try ExerciseRegion.validate(region: box, next: [box, box, box, box], skip: nil) }?.contains("at most 3") == true)
        #expect(reason { _ = try ExerciseRegion.validate(region: box, next: [[2, 0, 1, 1]], skip: nil) }?.hasPrefix("each box") == true)
        #expect(reason { _ = try ExerciseRegion.validate(region: box, next: [box], skip: nil, page: 4, pageCount: 5) }
                == "next_regions runs past the last page (the document has 5 pages)")
        #expect(reason { _ = try ExerciseRegion.validate(region: box, next: [box], skip: nil, page: 3, pageCount: 5) } == nil)
        #expect(reason { _ = try ExerciseRegion.validate(region: box, next: [box], skip: nil) } == nil)   // 不知道页数就不查
        #expect(reason { _ = try ExerciseRegion.validate(region: nil, next: nil, skip: [0]) } == "skip_pages needs region")
        #expect(reason { _ = try ExerciseRegion.validate(region: box, next: [box], skip: [2]) }?.hasPrefix("skip_pages entries") == true)
        #expect(reason { _ = try ExerciseRegion.validate(region: box, next: [box], skip: [0, 1]) } == "skip_pages cannot skip every page")
    }

    /// 导入时给了页数，跨页越界也在 `validate` 里退回（原来 MCP 两处各自补查）。
    @Test func importChecksPageCount() {
        let i = ExerciseInput(page: 9, type: "single", number: "1", stem: "s",
                              options: [(key: "A", text: "a"), (key: "B", text: "b")], region: box, nextRegions: [box])
        guard case .failure(let r) = ExerciseImport.validate(i, seq: 0, pageCount: 10) else { Issue.record("应退回"); return }
        #expect(r.reason == "next_regions runs past the last page (the document has 10 pages)")
        guard case .success = ExerciseImport.validate(i, seq: 0, pageCount: 11) else { Issue.record("应通过"); return }
        guard case .success = ExerciseImport.validate(i, seq: 0) else { Issue.record("不知道页数就不查"); return }
    }
}
