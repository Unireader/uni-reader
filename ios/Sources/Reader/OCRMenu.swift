import SwiftUI
import UIKit
import UniCore

/// 文字识别的菜单项（书的「更多」、书库里长按一本书共用）。排队、出图、落库都在共用的 `OCRJobs`；识别过的页存在库里，不重跑。
@MainActor
enum OCRMenu {
    /// 识别全部页 / 停止。没配好引擎时换成「去设置」。
    static func actions(documentId id: String, in ws: WorkspaceManager, from vc: UIViewController) -> [UIMenuElement] {
        if let p = ws.ocrJobs.progress(documentId: id) {
            return [UIAction(title: String(format: L("Stop OCR (%d of %d pages recognized)"), p.stored, p.total), image: UIImage(systemName: "stop.circle")) { [weak ws] _ in
                ws?.ocrJobs.cancel(documentId: id)
            }]
        }
        guard OCRBackend.current.isReady else {
            return [UIAction(title: L("Set Up OCR…"), image: UIImage(systemName: "gearshape")) { [weak vc] _ in
                vc?.present(UIHostingController(rootView: SettingsView()), animated: true)
            }]
        }
        return [UIAction(title: L("OCR All Pages"), image: UIImage(systemName: "text.viewfinder")) { [weak ws, weak vc] _ in
            guard let ws, !ws.ocrJobs.enqueue(documentId: id, pages: nil, front: false) else { return }
            Alerts.tell(String(format: L("Can’t start OCR for %@: the PDF file can’t be opened."), ws.document(id: id)?.title ?? ""), in: vc)
        }]
    }

    /// 书的「更多」里那一组：上面两样，加上这本书用不用识别出来的文字、滤不滤水印。
    static func submenu(session s: DocSession, documentId id: String, in ws: WorkspaceManager, from vc: UIViewController) -> UIMenu {
        var items = actions(documentId: id, in: ws, from: vc)
        if OCRBackend.current.isReady || s.ocrStoredCount > 0 {
            items.append(UIMenu(options: .displayInline, children: [
                UIAction(title: L("Use OCR text for this document"), state: s.ocrEnabled ? .on : .off) { [weak s, weak vc] _ in
                    guard let s else { return }
                    s.setOCREnabled(!s.ocrEnabled)
                    (vc as? ReaderViewController)?.reader?.updateRealized()   // 屏幕上露着的几页都要，不只当前页
                },
                UIAction(title: L("Ignore tiled watermark blocks"), state: s.ocrIgnoreWatermark ? .on : .off) { [weak s] _ in s?.ocrIgnoreWatermark.toggle() },
            ]))
        }
        if !s.ocrRunning, let why = s.ocrLastError { items.insert(UIAction(title: why, attributes: .disabled) { _ in }, at: 0) }
        return UIMenu(title: L("Text Recognition (OCR)"), image: UIImage(systemName: "text.viewfinder"), children: items)
    }

    /// 标题下面那一行：正在识别时的进度，或上次没识别成（原因在菜单里）。手机上标题那一格很窄，要写得短。
    static func status(of s: DocSession) -> String? {
        s.ocrRunning ? "OCR \(s.ocrDoneCount)/\(s.ocrTotalPages)" : s.ocrLastError == nil ? nil : L("OCR Failed")
    }
}
