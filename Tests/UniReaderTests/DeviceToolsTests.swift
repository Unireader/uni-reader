import XCTest
@testable import UniReader
import UniCore

/// 设备工具设置的双向同步（`AppModel.DeviceTools`，清理方案 66.7）：原来三个「正在应用平板的值」重入标记挡回声，
/// 橡皮三项每改一项发一次。现在和平板手上那份比：哪段不一样发哪段；平板改的写回来先记成平板那份，不回发。
final class DeviceToolsTests: XCTestCase {
    private let base = AppModel.DeviceTools(eraserRadius: 0.02, eraserMode: .partial, eraserRing: true, locked: false, relativeInk: false)

    @MainActor func testMessagesOnlyForWhatDiffers() {
        XCTAssertEqual(AppModel.DeviceTools.messages(from: nil, to: base).compactMap { $0["type"] as? String },
                       ["eraser", "lock", "relInk"], "平板那份不知道：全发")
        XCTAssertTrue(AppModel.DeviceTools.messages(from: base, to: base).isEmpty, "一样：不发")
        var t = base
        t.locked = true
        XCTAssertEqual(AppModel.DeviceTools.messages(from: base, to: t).compactMap { $0["type"] as? String }, ["lock"])
        t = base
        t.eraserRadius = 0.05; t.eraserMode = .stroke; t.eraserRing = false
        let m = AppModel.DeviceTools.messages(from: base, to: t)
        XCTAssertEqual(m.count, 1, "橡皮三项一起变：只发一条")
        XCTAssertEqual(m.first?["size"] as? Double, 0.05)
        XCTAssertEqual(m.first?["mode"] as? Int, 0)
        XCTAssertEqual(m.first?["ring"] as? Int, 0)
    }

    @MainActor func testPadValuesAreNotEchoedBack() throws {
        let app = try XCTUnwrap(AppDelegate.shared?.appModel)
        let saved = app.deviceTools
        defer {
            app.eraserRadius = saved.eraserRadius; app.eraserMode = saved.eraserMode; app.eraserRing = saved.eraserRing
            app.writingLocked = saved.locked; app.relativeInkWidth = saved.relativeInk
        }
        app.applyPadTools(["type": "eraser", "size": 0.037, "mode": 0, "ring": 0])
        XCTAssertEqual(app.eraserRadius, 0.037)
        XCTAssertEqual(app.eraserMode, .stroke)
        XCTAssertFalse(app.eraserRing)
        app.applyPadTools(["type": "lock", "on": !saved.locked])
        XCTAssertEqual(app.writingLocked, !saved.locked)
        XCTAssertEqual(app.padTools, app.deviceTools, "平板改的写回来：先记成平板手上的样子")
        XCTAssertTrue(AppModel.DeviceTools.messages(from: app.padTools, to: app.deviceTools).isEmpty, "随后的对账：不回发")
    }
}
