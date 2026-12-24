import AppKit
import XCTest
@testable import UniReader

/// 「设置原题区域…」框选表（`EXERCISE-PLAN.md` 第 100、101、110、111、202、204、205 条，原写「待用户实测」）：
/// 画布上拖出框、拖框内挪、拖角改大小、方向键挪 1 点 / Shift 10 点 / ⌥ 改大小；表上保存 / 「用整页」回调的框；
/// 选两页时第二页先给一个框、存成 next；「不显示这一页」两页都勾上时保存变灰，只勾一页存成 skip。
@MainActor
final class ExerciseRegionPickerTests: XCTestCase {
    private func page() -> NSImage {
        let img = NSImage(size: NSSize(width: 600, height: 800))
        img.lockFocus(); NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 600, height: 800).fill(); img.unlockFocus()
        return img
    }

    private func mouse(_ v: NSView, _ type: NSEvent.EventType, _ p: NSPoint, in win: NSWindow) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: v.convert(p, to: nil), modifierFlags: [], timestamp: 0, windowNumber: win.windowNumber,
                           context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    private func drag(_ v: NSView, from a: NSPoint, to b: NSPoint, in win: NSWindow) {
        v.mouseDown(with: mouse(v, .leftMouseDown, a, in: win))
        v.mouseDragged(with: mouse(v, .leftMouseDragged, b, in: win))
        v.mouseUp(with: mouse(v, .leftMouseUp, b, in: win))
    }

    private func arrow(_ v: NSView, _ key: Int, _ mods: NSEvent.ModifierFlags = [], in win: NSWindow) {
        let ch = String(Character(UnicodeScalar(key)!))
        v.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: win.windowNumber,
                                         context: nil, characters: ch, charactersIgnoringModifiers: ch, isARepeat: false, keyCode: 0)!)
    }

    private func near(_ a: CGRect?, _ b: CGRect, _ eps: CGFloat = 0.004) -> Bool {
        guard let a else { return false }
        return abs(a.minX - b.minX) < eps && abs(a.minY - b.minY) < eps && abs(a.width - b.width) < eps && abs(a.height - b.height) < eps
    }

    func testCanvasDragMoveResizeAndArrowKeys() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        defer { win.close() }
        let c = ExerciseRegionCanvas(frame: NSRect(x: 0, y: 0, width: 400, height: 500))
        win.contentView?.addSubview(c)
        var changes = 0
        c.onChange = { changes += 1 }

        drag(c, from: NSPoint(x: 100, y: 100), to: NSPoint(x: 300, y: 250), in: win)
        XCTAssertTrue(near(c.region, CGRect(x: 0.25, y: 0.2, width: 0.5, height: 0.3)), "拖出框（\(String(describing: c.region))）")
        XCTAssertGreaterThan(changes, 0, "框改了会报出去（表据此刷新「保存」）")
        drag(c, from: NSPoint(x: 200, y: 175), to: NSPoint(x: 240, y: 225), in: win)
        XCTAssertTrue(near(c.region, CGRect(x: 0.35, y: 0.3, width: 0.5, height: 0.3)), "拖框内：整个挪走、大小不变（\(String(describing: c.region))）")
        drag(c, from: NSPoint(x: 340, y: 300), to: NSPoint(x: 380, y: 400), in: win)   // 右下角
        XCTAssertTrue(near(c.region, CGRect(x: 0.35, y: 0.3, width: 0.6, height: 0.5)), "拖右下角：改大小（\(String(describing: c.region))）")

        win.makeFirstResponder(c)
        let r0 = c.region!
        arrow(c, NSLeftArrowFunctionKey, in: win)
        XCTAssertEqual(c.region!.minX, r0.minX - 1.0 / 400, accuracy: 1e-6, "← 挪 1 点")
        arrow(c, NSUpArrowFunctionKey, .shift, in: win)
        XCTAssertEqual(c.region!.minY, r0.minY - 10.0 / 500, accuracy: 1e-6, "⇧↑ 挪 10 点")
        let w0 = c.region!.width
        arrow(c, NSRightArrowFunctionKey, .option, in: win)
        XCTAssertEqual(c.region!.width, w0 + 1.0 / 400, accuracy: 1e-6, "⌥→ 右边往外 1 点（改大小）")
    }

    /// 框选表放大（`EXERCISE-PLAN.md` 第 201 条，原写「待用户实测」）：放大后框线在屏幕上粗细不变、边上可拖的范围按屏幕点算；
    /// 「适合宽度」回到整页宽（页宽 = 可见宽）。拖到边上跟着滚走的是系统 `autoscroll(with:)`，不另测。
    func testZoomKeepsLineAndGrabInScreenPointsAndFitWidthRestores() throws {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 1000), styleMask: [.titled], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        defer { win.close() }
        win.orderBack(nil)
        let temp = TestWorkspaces()
        defer { temp.cleanUp() }
        let ws = try temp.make()
        let p = ExerciseRegionSheet(documentId: "d", firstPage: 0, maxPages: 1, workspace: ws, first: page(),
                                    region: [0.2, 0.2, 0.4, 0.3], next: nil, skip: nil) { _, _, _ in }
        p.show(on: win)
        defer { if let s = win.attachedSheet { win.endSheet(s, returnCode: .cancel) } }
        let sv = p.selfTestScroll, c = p.selfTestCanvas(0)
        let pageW = c.frame.width
        XCTAssertEqual(sv.magnification, 1, accuracy: 0.001)
        XCTAssertEqual(c.outlineWidth * sv.magnification, 1.5, accuracy: 0.001, "原大：框线 1.5 屏幕点")
        func pressRightOfBox(by viewPts: CGFloat) -> Bool {   // 在框右边外侧按下拖一下：是不是改了大小（而不是另画一个框）
            let r0 = try! XCTUnwrap(c.region)
            let x = r0.maxX * c.bounds.width + viewPts, y = r0.midY * c.bounds.height
            drag(c, from: NSPoint(x: x, y: y), to: NSPoint(x: x + 20, y: y), in: win)
            let changedSize = abs(c.region!.minX - r0.minX) < 1e-6 && c.region!.width > r0.width
            c.region = r0
            return changedSize
        }
        XCTAssertTrue(pressRightOfBox(by: 5), "原大：边外 5 点（< 7 屏幕点）能拖边改大小")
        p.selfTestZoomIn(); p.selfTestZoomIn()
        XCTAssertEqual(sv.magnification, 2.25, accuracy: 0.01, "点两次放大：2.25 倍")
        XCTAssertEqual(c.outlineWidth * sv.magnification, 1.5, accuracy: 0.001, "放大后：框线在屏幕上还是 1.5 点（不跟着变粗）")
        XCTAssertFalse(pressRightOfBox(by: 5), "放大后：边外 5 视图点 = 11 屏幕点，超出可拖范围（另画框）")
        XCTAssertTrue(pressRightOfBox(by: 2.5), "放大后：边外 2.5 视图点 ≈ 5.6 屏幕点，照样能拖边")
        p.selfTestZoomFit()
        XCTAssertEqual(sv.magnification, 1, accuracy: 0.001, "「适合宽度」：回到原大")
        XCTAssertEqual(c.frame.width, pageW, accuracy: 0.5)
        // 可见宽里还留着竖滚动条那一条（滚动区按页宽 + 滚动条宽建的；页不用竖滚时滚动条藏起来，那一条空着）
        // 那一条留多宽，照被测代码的口径算（`ExerciseRegionPicker`：系统偏好是传统滚动条才留）。原来按 `sv.scrollerStyle` 算：
        // 没接鼠标时系统偏好是浮动滚动条、留 0，而离屏的滚动区自己报的仍是传统样式 → 期望 17、实际 0（2026-12-24 拔掉鼠标后稳定失败）。
        let bar = NSScroller.preferredScrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
        XCTAssertEqual(sv.contentView.bounds.width - pageW, sv.hasVerticalScroller && sv.verticalScroller?.isHidden == false ? 0 : bar, accuracy: 1,
                       "「适合宽度」：页宽 = 可见宽（扣掉滚动条那一条）")
        XCTAssertEqual(sv.contentView.bounds.origin.x, 0, accuracy: 0.5, "「适合宽度」：横向回到最左")
    }

    func testPickerSaveWholePagePagesAndSkip() throws {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 1000), styleMask: [.titled], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        defer { win.close() }
        win.orderBack(nil)
        let temp = TestWorkspaces()
        defer { temp.cleanUp() }
        let ws = try temp.make()
        var got: ([Double]?, [[Double]]?, [Int]?)?
        func open(region: [Double]?, next: [[Double]]? = nil, skip: [Int]? = nil) -> ExerciseRegionSheet {
            got = nil
            let p = ExerciseRegionSheet(documentId: "d", firstPage: 4, maxPages: 2, workspace: ws, first: page(),
                                         region: region, next: next, skip: skip) { got = ($0, $1, $2) }
            p.show(on: win)
            return p
        }
        func end(_ code: NSApplication.ModalResponse) {
            guard let sheet = win.attachedSheet else { return XCTFail("表没弹出来") }
            win.endSheet(sheet, returnCode: code)
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        }

        // 100：还没框时「保存」灰，框好了能存，回调的就是那个框
        var p = open(region: nil)
        XCTAssertFalse(p.selfTestSaveEnabled, "还没框：保存灰")
        let c0 = p.selfTestCanvas(0)
        c0.region = CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.25)
        c0.onChange()
        XCTAssertTrue(p.selfTestSaveEnabled, "框好了：保存能点")
        end(.alertFirstButtonReturn)
        XCTAssertEqual(got?.0, [0.1, 0.2, 0.5, 0.25], "保存：回调的就是那个框")
        XCTAssertNil(got?.1)

        // 101：再打开上次的框在；「用整页」= 去掉框
        p = open(region: [0.1, 0.2, 0.5, 0.25])
        XCTAssertTrue(near(p.selfTestCanvas(0).region, CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.25)), "再打开：上次的框在")
        end(.alertThirdButtonReturn)
        XCTAssertNotNil(got, "「用整页」也回调")
        XCTAssertNil(got?.0, "「用整页」：框去掉、回到整页")

        // 110 / 111：选两页 → 第二页先给一个页顶的框（左右对齐上一页），存成 next；再打开停在两页、两框都在；改回一页只剩第一块
        p = open(region: [0.1, 0.5, 0.8, 0.4])
        p.selfTestSetPages(2)
        let second = p.selfTestCanvas(1).region
        XCTAssertTrue(near(second, CGRect(x: 0.1, y: 0.03, width: 0.8, height: 0.3)), "第二页先给一个页顶的框、左右对齐（\(String(describing: second))）")
        end(.alertFirstButtonReturn)
        XCTAssertEqual(got?.1?.count, 1, "存成第一块 + next 一块")
        p = open(region: [0.1, 0.5, 0.8, 0.4], next: got?.1 ?? [])
        XCTAssertNotNil(p.selfTestCanvas(1).region, "再打开：停在两页、第二块在")
        p.selfTestSetPages(1)
        end(.alertFirstButtonReturn)
        XCTAssertNil(got?.1, "改回只在第 N 页：只剩第一块")

        // 204 / 205：两页都不显示 → 保存灰；只不显示第一页 → 存成 skip [0]
        p = open(region: [0.1, 0.5, 0.8, 0.4], next: [[0.1, 0.03, 0.8, 0.3]])
        p.selfTestSkip(0, true); p.selfTestSkip(1, true)
        XCTAssertFalse(p.selfTestSaveEnabled, "两页都勾「不显示」：保存灰")
        p.selfTestSkip(1, false)
        XCTAssertTrue(p.selfTestSaveEnabled)
        end(.alertFirstButtonReturn)
        XCTAssertEqual(got?.2, [0], "只勾第一页：存成 skip [0]")
        p = open(region: [0.1, 0.5, 0.8, 0.4], next: [[0.1, 0.03, 0.8, 0.3]], skip: [0])
        XCTAssertTrue(p.selfTestSaveEnabled, "再打开：勾选还在（只勾第一页，能存）")
        p.selfTestSkip(1, true)
        XCTAssertFalse(p.selfTestSaveEnabled, "再勾第二页：保存灰——说明第一页的勾是从上次带回来的")
        end(.alertSecondButtonReturn)
    }
}
