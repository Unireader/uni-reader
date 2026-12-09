import Combine
import XCTest
@testable import UniReader
import UniCore
import UniStore

/// 工作区的领域变化发对了事件（`WorkspaceEvent`，清理方案 66.1）：原来是 13 个 `NotificationCenter` 名字，
/// 漏发一条就是「改了没刷新」。这里每种写一次，查本工作区的 `events` 与 App 级的 `WorkspaceEvents.all` 都收到、带对东西。
final class WorkspaceEventTests: XCTestCase {
    private var temp: TestWorkspaces!

    override func setUp() {
        super.setUp()
        temp = MainActor.assumeIsolated { TestWorkspaces() }
    }

    override func tearDown() {
        MainActor.assumeIsolated { temp.cleanUp() }
        super.tearDown()
    }

    @MainActor func testWritesEmitTheirEvents() throws {
        let ws = try temp.make(), other = try temp.make()
        let store = try XCTUnwrap(ws.store)
        let doc = try store.findOrCreate(hash: "h-ev", title: "事件", pageCount: 5, path: "e.pdf").document
        ws.refresh()
        var mine: [WorkspaceEvent] = [], all: [WorkspaceEvent] = []
        let subs = [ws.events.sink { mine.append($0) },
                    WorkspaceEvents.all.sink { w, e in if w === ws { all.append(e) } }]
        let otherSub = other.events.sink { XCTFail("别的工作区不该收到：\($0)") }
        defer { subs.forEach { $0.cancel() }; otherSub.cancel() }

        func expect(_ want: WorkspaceEvent, _ what: String, _ action: () throws -> Void) rethrows {
            mine = []; all = []
            try action()
            XCTAssertTrue(mine.contains(want), "\(what)：本工作区收到 \(want)（收到 \(mine)）")
            XCTAssertTrue(all.contains(want), "\(what)：App 级的流也收到")
        }

        try expect(.customTOCChanged(documentId: doc.id), "加一条自建目录") {
            try ws.saveCustomTOCItem(documentId: doc.id, CustomTOCItem(page: 1, frac: 0, level: 0, title: "第一章"))
        }
        try expect(.reviewMarksChanged(documentIds: [doc.id]), "加一个回顾点") {
            try ws.saveReviewMarks([ReviewMark(documentId: doc.id, page: 2, frac: 0.3, tag: "复习")])
        }
        let note = try ws.createNote(title: "事件-笔记")
        try expect(.noteSavedInApp(key: note.key, text: "正文"), "存一篇笔记") {
            try ws.saveNoteBody(note, text: "正文")
        }
        try expect(.scheduleChanged, "加一件日程") {
            _ = try ws.addScheduleItems([.init(title: "复习", day: "2026-12-10")], planId: "", agent: "")
        }
        let input = ExerciseInput(page: nil, type: "single", number: "1", section: nil, stem: "1 + 1 = ?",
                                  options: [(key: "A", text: "2"), (key: "B", text: "3")], answer: "A", answerSource: "book",
                                  explanation: nil, region: nil, figure: nil)
        try expect(.exercisesChanged, "导入一道题") {
            _ = try ws.importExercises(documentId: nil, group: "事件", [try ExerciseImport.validate(input, seq: 0).get()], source: "test")
        }
        let ex = try XCTUnwrap(ws.exercises(in: .all).first)
        try expect(.exerciseAttemptRecorded, "答一道题") {
            _ = try ws.recordExerciseAttempt(id: ex.id, kind: ex.kind, response: ExerciseResponse(keys: ["A"]), correct: true, elapsedMs: 10)
        }
        XCTAssertTrue(mine.contains(.exerciseDoneChanged), "答了一道新题：做过几道也变了（收到 \(mine)）")
    }
}
