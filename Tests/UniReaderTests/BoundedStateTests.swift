import AppKit
import XCTest
@testable import UniReader
import UniCore
import UniStore

/// 只增不减的缓存与记忆（清理方案 P0-27）：工作区关了、网页删了、看过的事项多了，留下的东西要跟着收掉。
final class BoundedStateTests: XCTestCase {
    private var temp: TestWorkspaces!
    override func setUp() { super.setUp(); temp = MainActor.assumeIsolated { TestWorkspaces() } }
    override func tearDown() { MainActor.assumeIsolated { temp.cleanUp() }; super.tearDown() }

    @MainActor func testExerciseDecksGoAwayWithTheirWorkspace() throws {
        let a = try temp.make(), b = try temp.make()
        let before = ExerciseDeck.liveCount
        _ = ExerciseDeck.shared(scope: .all, workspace: a)
        _ = ExerciseDeck.shared(scope: .starred, workspace: a)
        _ = ExerciseDeck.shared(scope: .all, workspace: b)
        XCTAssertEqual(ExerciseDeck.liveCount, before + 3)
        ExerciseDeck.forget(workspace: a)   // a 的最后一扇窗口关了（`ReaderWindowController.shutdown` 调）
        XCTAssertEqual(ExerciseDeck.liveCount, before + 1, "a 的两份放掉，b 的那份留着")
        ExerciseDeck.forget(workspace: b)
    }

    @MainActor func testDeletingAWebPageForgetsWhatThisMacRememberedAboutIt() throws {
        let ws = try temp.make()
        let web = try ws.createWebDoc(title: "网页", files: ["index.html": Data("<p>x</p>".utf8)], entry: "index.html")
        let keys = WebDocView.rememberedKeys(webId: web.id)
        XCTAssertEqual(keys.count, 3)
        UserDefaults.standard.set("page2.html", forKey: keys[0])
        UserDefaults.standard.set(["p": "/page2.html", "x": 0, "y": 120], forKey: keys[1])
        UserDefaults.standard.set(["page2.html": "第二页"], forKey: keys[2])
        try ws.trashWebDoc(id: web.id)
        for k in keys { XCTAssertNil(UserDefaults.standard.object(forKey: k), "删了网页：\(k) 清掉") }
    }

    @MainActor func testTheDurationMenuKeepsAtMostOneUncommonDuration() throws {
        let editor = ScheduleItemEditor()
        func item(_ minutes: Int) -> LibScheduleItem {
            LibScheduleItem(id: UUID().uuidString, planId: "", title: "事", detail: "", day: "2026-12-06", startMin: -1,
                            durationMin: minutes, result: "", seq: 1, agent: "", createdAt: Date(), updatedAt: Date())
        }
        func popup(_ v: NSView) -> NSPopUpButton? {
            if let p = v as? NSPopUpButton, p.toolTip == L("How long it should take") { return p }
            for s in v.subviews { if let p = popup(s) { return p } }
            return nil
        }
        editor.show(item(30), plan: nil)
        let menu = try XCTUnwrap(popup(editor), "时长下拉")
        let common = menu.numberOfItems
        for m in [50, 70, 50, 100, 30] { editor.show(item(m), plan: nil) }
        XCTAssertEqual(menu.numberOfItems, common, "最后看的是常用时长：没有临时项")
        editor.show(item(50), plan: nil)
        XCTAssertEqual(menu.numberOfItems, common + 1, "不常见的时长只临时加一项")
        XCTAssertEqual(menu.selectedTag(), 50)
    }
}
