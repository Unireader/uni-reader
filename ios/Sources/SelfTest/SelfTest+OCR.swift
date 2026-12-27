#if DEBUG
import SwiftUI
import UIKit
import UniCore
import UniStore

/// 文字识别：一本只有图的书，识别结果用假的（不连外面的服务）。偏好设置用完改回去：真机上跑时那是用户自己的。
extension SelfTest {
    func ocr(_ split: WorkspaceSplitController) async throws {
        let ws = split.workspace, d = UserDefaults.standard, keys = [PaddleOCR.engineKey, LocalOCR.addressKey]
        let old = keys.map { d.string(forKey: $0) }, recognizer = OCRJobs.recognizer
        defer {
            for (k, v) in zip(keys, old) { d.set(v, forKey: k) }
            OCRJobs.recognizer = recognizer
        }
        d.removeObject(forKey: LocalOCR.addressKey)
        d.set(OCRBackend.local.rawValue, forKey: PaddleOCR.engineKey)
        check(!OCRBackend.current.isReady, "没填服务地址：算没配好")
        let id = try await importScan(into: ws)
        func titles() -> [String] { OCRMenu.actions(documentId: id, in: ws, from: split).compactMap { ($0 as? UIAction)?.title } }
        func run() { (OCRMenu.actions(documentId: id, in: ws, from: split).first as? UIAction)?.performWithSender(nil, target: nil) }
        check(titles() == [L("Set Up OCR…")], "没配好时给的是「设置 OCR」", titles().joined())
        d.set("127.0.0.1:9", forKey: LocalOCR.addressKey)
        check(titles() == [L("OCR All Pages")], "配好后是「OCR 全部页」", titles().joined())

        split.present(UIHostingController(rootView: SettingsView()), animated: false)
        await pause(0.6)
        shot("23a-识别设置")
        split.dismiss(animated: false)
        await pause(0.2)

        split.open(documentId: id)
        guard await wait(8, { split.reader?.reader?.didSetup == true }), let vc = split.reader, let r = vc.reader else { throw Stop(description: "扫描书没打开") }
        let s = vc.session
        // 停：在跑的不要了，排队的不跑了
        OCRJobs.recognizer = { _, _ in try await Task.sleep(nanoseconds: 3_000_000_000); return [] }
        run()
        check(await wait { s.ocrRunning && vc.navigationItem.subtitle?.isEmpty == false }, "开始后标题下面有进度", vc.navigationItem.subtitle ?? "没有")
        await pause(0.4)
        shot("23-识别中")
        check(titles().first?.hasPrefix(L("Stop OCR")) == true, "菜单换成「停止」", titles().joined())
        run()
        check(await wait { !s.ocrRunning && vc.navigationItem.subtitle == nil }, "停止：进度收起", vc.navigationItem.subtitle ?? "")
        check(s.ocrStoredCount == 0, "停下的页不落库", "\(s.ocrStoredCount)")

        // 出错：原因写在标题下面
        OCRJobs.recognizer = { _, _ in throw PaddleOCR.OCRError.timeout }
        run()
        check(await wait { !s.ocrRunning && vc.navigationItem.subtitle == L("OCR Failed") }, "出错：标题下面说没成功", vc.navigationItem.subtitle ?? "没有")
        let menu = OCRMenu.submenu(session: s, documentId: id, in: ws, from: vc)
        check((menu.children.first as? UIAction)?.title == L("Recognition timed out."), "原因写在菜单里", menu.children.first?.title ?? "")

        OCRJobs.recognizer = { img, _ in
            guard img.width >= OCRJobs.renderWidth else { return [] }
            return [TextRun(text: "识别出来的第一行", x: 0.1, y: 0.1, w: 0.6, h: 0.03), TextRun(text: "second line of text", x: 0.1, y: 0.2, w: 0.6, h: 0.03)]
        }
        run()
        check(await wait(8) { s.ocrStoredCount == 3 && !s.ocrRunning && vc.navigationItem.subtitle == nil }, "三页都识别完、进度收起", "\(s.ocrStoredCount) 页，\(vc.navigationItem.subtitle ?? "")")
        r.pickWord(atDoc: r.docPoint(page: 0, nx: 0.15, ny: 0.215))
        check(r.selection?.text.isEmpty == false && "second line of text".contains(r.selection?.text ?? "?"), "识别出来的字能长按选中", r.selection?.text ?? "没选中")
        r.selectedWord = nil
        r.selection = nil
        s.searchQuery = "第一行"
        s.scheduleSearch()
        check(await wait { s.searchMatches.count == 3 }, "识别出来的字搜得到", "\(s.searchMatches.count) 处")
        s.searchQuery = ""
        s.clearSearch()

        // 合上再开：直接用库里的，不再识别
        var calls = 0
        OCRJobs.recognizer = { _, _ in await MainActor.run { calls += 1 }; return [] }
        vc.close()
        split.open(documentId: id)
        check(await wait(8) { split.reader?.session.ocrRuns[0]?.count == 2 }, "重开：识别过的文字还在")
        run()
        check(await wait { split.reader?.session.ocrRunning == false } && calls == 0, "再点全部识别：已有的页不重跑", "又跑了 \(calls) 页")
        split.reader?.close()
        try ws.trashDocument(id: id)
    }

    /// 三页只有图的 PDF。
    private func importScan(into ws: WorkspaceManager) async throws -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("扫描书.pdf"), page = CGRect(x: 0, y: 0, width: 595, height: 842)
        defer { try? FileManager.default.removeItem(at: url) }
        try UIGraphicsPDFRenderer(bounds: page).writePDF(to: url) { c in
            for i in 1...3 {
                c.beginPage()
                UIGraphicsImageRenderer(bounds: page).image { _ in
                    UIColor.white.setFill()
                    UIRectFill(page)
                    ("扫描页 \(i)：识别出来的第一行" as NSString).draw(at: CGPoint(x: 60, y: 84), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
                }.draw(in: page)
            }
        }
        return try await ws.importPDF(at: url).0.id
    }
}
#endif
