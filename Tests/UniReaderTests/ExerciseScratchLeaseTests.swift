import AppKit
import XCTest
@testable import UniReader
import UniCore

/// 习题草稿纸靠租约占着（清理方案 P0-41）：原来要持有者记得调 `release()`，漏一次就一直挂在静态字典里。
final class ExerciseScratchLeaseTests: XCTestCase {
    private var temp: TestWorkspaces!
    override func setUp() { super.setUp(); temp = MainActor.assumeIsolated { TestWorkspaces() } }
    override func tearDown() { MainActor.assumeIsolated { temp.cleanUp() }; super.tearDown() }

    @MainActor func testTheScratchIsReleasedWhenTheLastHolderLetsGo() throws {
        let ws = try temp.make()
        let app = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.appModel)
        let id = UUID().uuidString
        var pane: ExerciseScratchHost.Lease? = try XCTUnwrap(ExerciseScratchHost.acquire(exerciseId: id, workspace: ws, app: app))
        var pad: ExerciseScratchHost.Lease? = try XCTUnwrap(ExerciseScratchHost.acquire(exerciseId: id, workspace: ws, app: app))
        XCTAssertTrue(pane?.host === pad?.host, "同一道题：习题页与平板共用一份会话")
        XCTAssertEqual(ExerciseScratchHost.open(in: ws).count, 1)
        pane = nil
        XCTAssertEqual(ExerciseScratchHost.open(in: ws).count, 1, "还有人拿着：留着")
        pad = nil
        XCTAssertEqual(ExerciseScratchHost.open(in: ws).count, 0, "最后一个放手：自动放掉（不用谁记得调 release）")
        XCTAssertNil(ExerciseScratchHost.acquire(exerciseId: "不是 UUID", workspace: ws, app: app))
    }
}
