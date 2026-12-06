import AppKit
import XCTest
@testable import UniReader
import UniCore
import UniStore

/// 主线程上不做慢的读写（清理方案 P0-30）：本机网页服务每个请求原来在主线程取文件属性、整份读 html；
/// 练习页每次刷新都同步查一次库拿评语。
final class MainThreadIOTests: XCTestCase {
    private var temp: TestWorkspaces!
    override func setUp() {
        super.setUp()
        temp = MainActor.assumeIsolated { TestWorkspaces() }
        Probe.enabled = true
        _ = Probe.take()
    }
    override func tearDown() {
        Probe.enabled = false
        MainActor.assumeIsolated { temp.cleanUp() }
        super.tearDown()
    }

    @MainActor private func fetch(_ url: URL) throws -> (status: Int, body: String) {
        var out: (Int, String)?
        URLSession.shared.dataTask(with: url) { data, resp, _ in
            out = ((resp as? HTTPURLResponse)?.statusCode ?? 0, String(decoding: data ?? Data(), as: UTF8.self))
        }.resume()
        let deadline = Date().addingTimeInterval(10)
        while out == nil, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return try XCTUnwrap(out, "取到了 \(url.lastPathComponent)")
    }

    @MainActor func testTheLocalWebServerReadsFilesOffTheMainThread() throws {
        let ws = try temp.make()
        let web = try ws.createWebDoc(title: "自测网页", files: ["index.html": Data("<html><body><p>自测页面</p></body></html>".utf8),
                                                         "style.css": Data("p { color: red }".utf8)], entry: "index.html")
        var page: URL?
        try WebDocLocalServer.shared.address(webId: web.id, workspace: ws, path: nil) { page = try? $0.get() }
        let deadline = Date().addingTimeInterval(5)
        while page == nil, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        let url = try XCTUnwrap(page, "本机网页服务给出了地址（只连 127.0.0.1）")
        _ = Probe.take()
        let html = try fetch(url)
        XCTAssertEqual(html.status, 200)
        XCTAssertTrue(html.body.contains("自测页面") && html.body.contains("window.unireader"), "入口页带着塞进去的桥接脚本")
        let css = try fetch(url.deletingLastPathComponent().appendingPathComponent("style.css"))
        XCTAssertEqual(css.body, "p { color: red }")
        XCTAssertEqual(Probe.take()["web.fileOnMain"] ?? 0, 0, "读文件都不在主线程")
    }

    @MainActor func testPracticeFeedbackIsLookedUpOncePerAttempt() throws {
        let ws = try temp.make()
        var input = ExerciseInput(page: nil, type: "fill", number: "1", section: nil, stem: "1 + 1 = ___",
                                  options: [], answer: nil, answerSource: "book", explanation: nil, region: nil, figure: nil)
        input.blanks = [(answer: "2", accept: [])]
        _ = try ws.importExercises(documentId: nil, group: "评语", [try ExerciseImport.validate(input, seq: 0).get()], source: "test")
        let e = try XCTUnwrap(ws.exercises(in: .all).first)
        let aid = try ws.recordExerciseAttempt(id: e.id, kind: e.kind, response: ExerciseResponse(blanks: ["3"]), correct: nil, elapsedMs: 1000)
        _ = try ws.judgeExerciseAttempt(id: aid, correct: false, by: ExerciseJudge.byAgent, feedback: "差一点：1 + 1 = 2")
        let deck = ExerciseDeck.shared(scope: .all, workspace: ws)
        defer { ExerciseDeck.forget(workspace: ws) }
        _ = Probe.take()
        for _ in 0..<5 { XCTAssertEqual(deck.feedback(attemptId: aid), "差一点：1 + 1 = 2") }   // 练习页每次刷新都会问
        XCTAssertEqual(Probe.take()["ws.exerciseAttempt"] ?? 0, 1, "同一条作答只查一次库")
        deck.reload()
        XCTAssertEqual(deck.feedback(attemptId: aid), "差一点：1 + 1 = 2")
        XCTAssertEqual(Probe.take()["ws.exerciseAttempt"] ?? 0, 1, "重新加载之后再取一次（Agent 可能改过评语）")
    }
}
