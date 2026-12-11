import AppKit
import UniCore

/// 右键菜单里的后台 OCR 两项（侧栏 PDF 行、阅读区共用，2026-12-11 用户要「右键加上 OCR 全部」）：
/// 没在跑的书 →「OCR 全部页」（交给工作区的 `OCRJobs`，排在队尾，库里已有的页跳过，标签关了照跑）；
/// 正在跑的 →「停止 OCR」（只选了一本时带上已识别 / 总页数）。多选里两种都有就两项都给。
/// 没配 OCR 引擎时「OCR 全部页」灰着、悬停说去设置里配。
@MainActor
enum OCRMenuItems {
    static func make(documentIds ids: [String], in ws: WorkspaceManager, window: @escaping () -> NSWindow?) -> [NSMenuItem] {
        guard !ids.isEmpty else { return [] }
        let jobs = ws.ocrJobs
        let running = ids.filter { jobs.progress(documentId: $0) != nil }
        let idle = ids.filter { jobs.progress(documentId: $0) == nil }
        var items: [NSMenuItem] = []
        if !idle.isEmpty {
            let ready = OCRBackend.current.isReady
            let ocr = ClosureMenuItem(L("OCR All Pages")) { [weak ws] in
                guard let ws else { return }
                let failed = idle.filter { !ws.ocrJobs.enqueue(documentId: $0, pages: nil, front: false) }
                guard !failed.isEmpty else { return }
                let names = failed.compactMap { ws.document(id: $0)?.title }.joined(separator: "、")
                Alerts.report(message: String(format: L("Can’t start OCR for %@: the PDF file can’t be opened."), names), in: window())
            }
            ocr.image = NSImage(systemSymbolName: "text.viewfinder", accessibilityDescription: nil)
            ocr.isEnabled = ready
            if !ready { ocr.toolTip = L("OCR isn’t set up. Choose an engine in Settings (the cloud one also needs a key).") }
            items.append(ocr)
        }
        if !running.isEmpty {
            var title = L("Stop OCR")
            if ids.count == 1, let p = jobs.progress(documentId: ids[0]) {
                title = String(format: L("Stop OCR (%d of %d pages recognized)"), p.stored, p.total)
            }
            let stop = ClosureMenuItem(title) { [weak ws] in running.forEach { ws?.ocrJobs.cancel(documentId: $0) } }
            stop.image = NSImage(systemSymbolName: "stop.circle", accessibilityDescription: nil)
            items.append(stop)
        }
        return items
    }
}
