import AppKit
import XCTest
@testable import UniCore
@testable import UniReader

/// 手写公式识别的结果面板（`FormulaSheetController`，`HANDWRITING-MATH-PLAN.md §9.2`）：识别出来的 LaTeX 进编辑框和预览；
/// 改了预览跟着变；「插入为文字笔记」带上改过的内容和「删不删笔迹」；失败说原因、能重试；没内容不能插入。
final class FormulaSheetTests: XCTestCase {
    private var image: Data { FormulaInkImage.png(polylines: [[CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 40)]])! }

    @MainActor private func make(_ recognize: @escaping () async throws -> String)
        -> (FormulaSheetController, NSWindow, () -> [(String, Bool)], () -> Int) {
        var inserted: [(String, Bool)] = []
        var cancels = 0
        let vc = FormulaSheetController(.init(image: image, recognize: recognize,
                                              onInsert: { inserted.append(($0, $1)) }, onCancel: { cancels += 1 }))
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.contentViewController = vc
        vc.pasteboard = NSPasteboard.withUniqueName()
        return (vc, win, { inserted }, { cancels })
    }

    @MainActor private func type(_ vc: FormulaSheetController, _ s: String) {
        vc.editor.string = s
        vc.editor.didChangeText()
    }

    @MainActor func testResultGoesIntoEditorAndPreviewThenInsertCarriesEdits() async throws {
        let (vc, win, inserted, _) = make { "\\frac{a}{b}" }
        defer { win.close() }
        XCTAssertEqual(vc.state, .working, "面板一出来就是「正在识别」")
        XCTAssertFalse(vc.insertButton.isEnabled, "还没结果：不能插入")
        vc.run()
        await vc.recognition?.value
        XCTAssertEqual(vc.state, .done)
        XCTAssertEqual(vc.editor.string, "\\frac{a}{b}")
        XCTAssertEqual(vc.preview.text, "$$\n\\frac{a}{b}\n$$", "预览是排成公式的那一块")
        XCTAssertTrue(vc.insertButton.isEnabled && vc.copyButton.isEnabled)
        XCTAssertTrue(vc.retryButton.isHidden)
        XCTAssertEqual(vc.deleteInk.state, .off, "默认不删笔迹")

        type(vc, "  \\frac{a}{c}  ")
        XCTAssertEqual(vc.preview.text, "$$\n\\frac{a}{c}\n$$", "改了预览跟着变")
        vc.copyButton.performClick(nil)
        XCTAssertEqual(vc.pasteboard.string(forType: .string), "\\frac{a}{c}", "复制的是去掉两头空白的 LaTeX")
        vc.insertButton.performClick(nil)
        vc.deleteInk.state = .on
        vc.insertButton.performClick(nil)
        XCTAssertEqual(inserted().map(\.0), ["\\frac{a}{c}", "\\frac{a}{c}"])
        XCTAssertEqual(inserted().map(\.1), [false, true], "删不删笔迹照勾选的交出去")
    }

    @MainActor func testFailureSaysWhyAndRetryRecovers() async throws {
        var calls = 0
        let (vc, win, inserted, cancels) = make {
            calls += 1
            if calls == 1 { throw FormulaVision.Failure.http(401, "Invalid API key") }
            return "x^2"
        }
        defer { win.close() }
        vc.run()
        await vc.recognition?.value
        let why = String(format: L("The service answered with an error (%d): %@"), 401, "Invalid API key")
        XCTAssertEqual(vc.state, .failed(why))
        XCTAssertEqual(vc.statusLabel.stringValue, why, "原因写在面板上")
        XCTAssertFalse(vc.retryButton.isHidden)
        XCTAssertFalse(vc.insertButton.isEnabled, "没有内容：不能插入")
        vc.insertButton.performClick(nil)
        XCTAssertTrue(inserted().isEmpty)

        // 失败后自己打一段也行
        type(vc, "y=kx+b")
        XCTAssertTrue(vc.insertButton.isEnabled)
        type(vc, "   ")
        XCTAssertFalse(vc.insertButton.isEnabled)
        XCTAssertEqual(vc.preview.text, "", "清空了预览也空")

        vc.retryButton.performClick(nil)
        await vc.recognition?.value
        XCTAssertEqual(vc.state, .done)
        XCTAssertEqual(vc.editor.string, "x^2")
        XCTAssertEqual(calls, 2)

        XCTAssertEqual(cancels(), 0)
        (vc.view.window?.contentView?.window ?? win).makeFirstResponder(nil)
    }

    @MainActor func testOtherErrorsShowTheSystemMessage() async throws {
        let (vc, win, _, _) = make { throw URLError(.notConnectedToInternet) }
        defer { win.close() }
        vc.run()
        await vc.recognition?.value
        XCTAssertEqual(vc.state, .failed(URLError(.notConnectedToInternet).localizedDescription))
    }

    func testSettingsNeedAddressAndModel() {
        let d = UserDefaults.standard
        let url0 = d.string(forKey: FormulaRecognitionSettings.urlKey), model0 = d.string(forKey: FormulaRecognitionSettings.modelKey)
        FormulaRecognitionSettings.selfTestAPIKey = ""   // 不碰钥匙串
        defer {
            d.set(url0, forKey: FormulaRecognitionSettings.urlKey)
            d.set(model0, forKey: FormulaRecognitionSettings.modelKey)
            FormulaRecognitionSettings.selfTestAPIKey = nil
        }
        d.removeObject(forKey: FormulaRecognitionSettings.urlKey)
        d.removeObject(forKey: FormulaRecognitionSettings.modelKey)
        XCTAssertNil(FormulaRecognitionSettings.client(), "什么都没填：没配好")
        d.set(" https://a.b/v1 ", forKey: FormulaRecognitionSettings.urlKey)
        XCTAssertNil(FormulaRecognitionSettings.client(), "只填了地址")
        d.set(" vl-max ", forKey: FormulaRecognitionSettings.modelKey)
        FormulaRecognitionSettings.apiKey = " sk-1 "
        let c = FormulaRecognitionSettings.client()
        XCTAssertEqual(c?.baseURL, "https://a.b/v1")
        XCTAssertEqual(c?.model, "vl-max")
        XCTAssertEqual(c?.apiKey.trimmingCharacters(in: .whitespaces), "sk-1")
    }
}
