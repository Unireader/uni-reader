import Combine
import Foundation
import PDFKit
import UniCore
import UniStore
import UniSync

/// 扫描页对齐的开关、测量与确认（`SCAN-ALIGN-PLAN.md`；清理方案 T18 / AS C 从 DocTabModel 拆出）。
extension DocTabModel {
    // MARK: - 扫描页对齐（`SCAN-ALIGN-PLAN.md`）

    var isScanAlignOn: Bool { session.scanAlign != nil }

    /// 菜单「对齐扫描页」。有批注或 OCR 结果会受影响时先弹窗确认（用户 2026-09-17 定：不换算、提示条数），否则直接切。
    func toggleScanAlign() {
        guard session.pdf != nil, let id = docID, !session.contentHash.isEmpty, scanAlignProgress == nil else { return }
        let turnOn = !isScanAlignOn
        let impact = workspace.scanAlignImpact(documentId: id, contentHash: session.contentHash)
        let c = ScanAlignConfirm(turnOn: turnOn, notes: impact.notes, ocrPages: impact.ocrPages,
                                 needsMeasure: turnOn && !workspace.hasScanAlignParams(
                                    contentHash: session.contentHash, pageCount: session.pdf?.pageCount ?? 0))
        if c.notes == 0 && c.ocrPages == 0 { applyScanAlign(c) } else { scanAlignConfirm = c }
    }

    /// 确认后真正切换：关 = 只改开关；开 = 测过就只改开关，没测过先在后台测全书、落库。
    /// 两条路最后都是「清这份内容的 OCR → 存进度 → 整篇重载」——页面长相变了，布局 / 页图 / 平板广播全得按新的来，
    /// 重载是现成的、验熟了的那条路（重定位也走它），别在这里一件件手动刷新。
    func applyScanAlign(_ c: ScanAlignConfirm) {
        scanAlignConfirm = nil
        guard let pdf = session.pdf, let id = docID, !session.contentHash.isEmpty, scanAlignProgress == nil else { return }
        let hash = session.contentHash, n = pdf.pageCount
        guard c.turnOn else {
            workspace.setScanAlignEnabled(contentHash: hash, on: false)
            finishScanAlignSwitch(hash)
            return
        }
        if workspace.hasScanAlignParams(contentHash: hash, pageCount: n) {
            workspace.setScanAlignEnabled(contentHash: hash, on: true)
            finishScanAlignSwitch(hash)
            return
        }
        guard let url = pdf.documentURL else { return }
        let flag = CancelFlag()
        scanAlignCancel = flag
        scanAlignProgress = ScanAlignProgress(done: 0, total: n)
        let step = max(1, n / 60)   // 进度最多报 60 次：每次都是一次 @Published → 阅读区那一层重算
        let t0 = CFAbsoluteTimeGetCurrent()
        Task.detached(priority: .userInitiated) { [weak self] in
            let ms = ScanAlignRunner.measure(url: url, pageCount: n, isCancelled: { flag.isCancelled }) { done in
                guard done % step == 0 || done == n else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, !flag.isCancelled, self.scanAlignProgress != nil else { return }
                    self.scanAlignProgress = ScanAlignProgress(done: done, total: n)
                }
            }
            let table = ms.map { ScanAlignSolver.solve($0) }
            let secs = CFAbsoluteTimeGetCurrent() - t0
            await MainActor.run { [weak self] in
                guard let self else { return }
                if self.scanAlignCancel === flag { self.scanAlignCancel = nil; self.scanAlignProgress = nil }
                guard let table, !flag.isCancelled, !self.closed, self.docID == id, self.session.contentHash == hash else { return }
                DiagLog.ws(String(format: "扫描页对齐：测完 %d 页 %.1fs，戳 %@", n, secs, table.stamp))
                self.workspace.saveScanAlign(contentHash: hash, table: table)
                self.finishScanAlignSwitch(hash)
            }
        }
    }

    private func finishScanAlignSwitch(_ hash: String) {
        workspace.deleteOCR(contentHash: hash)   // 行框按切换前的页面存的，留着就错位（方案 §1）
        // 参考索引平时只在书库变了才重建，开关不算书库变化——作废一次，
        // 否则平板参考窗看这本书时还按切换前的页面出图
        workspace.invalidateRefDocIndex()
        saveProgress(why: "扫描页对齐切换")        // 重载按库里的进度恢复位置
        reload()
    }
}
