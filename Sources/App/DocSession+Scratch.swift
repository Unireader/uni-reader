import Foundation
import UniCore

/// 草稿纸上的落墨、擦除与增删纸，Mac（平板上行、本机落墨）与 iOS 版共用（iOS 也编这个文件，docs/IOS-PLAN.md §3）。
/// 只改会话里的数组，落库走 `DocTabModel` 的订阅。
extension DocSession {
    func scratchBegin(pad: UUID, color: InkColor, width: Double, type: PenBrushType, points: [InkPoint]) {
        scratchLive = InkStroke(page: 0, color: color, width: width, type: type, points: points, padId: pad)
    }

    func scratchAppend(_ pts: [InkPoint]) {
        guard var st = scratchLive else { return }
        st.points.append(contentsOf: pts)
        scratchLive = st
    }

    func scratchEnd() {
        guard let st = scratchLive else { return }
        scratchLive = nil
        guard st.points.count >= 1 else { return }
        scratchStrokes.append(st)   // @Published → `DocTabModel` 对账落库 + 广播
        scratchUndo.recordAdded(label: "Draw", kind: .draw, strokes: [st])   // 纯追加免 diff
    }

    /// 抬笔前放弃这一笔（关草稿纸 / 切纸时用）。
    func scratchCancel() {
        guard scratchLive != nil else { return }
        scratchLive = nil
    }

    /// 擦眼下开着的那张纸。半径是「页宽归一化」的，按 `ScratchPad.eraserRefWidth` 折成画布点（三端同一个数）。
    /// 整笔 / 局部两种模式与页内同一份（`InkEdit.erase`）；没擦到就不写回，下游的落库对账不白过一遍。
    /// 撤销记账：一次拖动里的多批并成一步，抬笔封口。
    func scratchErase(_ pts: [InkPoint], radius: Double, wholeStroke: Bool) {
        guard let padId = openPadID else { return }
        let before = scratchStrokes    // COW 快照，O(1)
        let eps = pts.map { InkPoint($0.x, $0.y, 0) }   // z 槽位在页内是页号，草稿纸只有一张，恒 0
        if let out = InkEdit.erase(before, points: eps, radius: radius * ScratchPad.eraserRefWidth,
                                   wholeStroke: wholeStroke, include: { $0.padId == padId }) { scratchStrokes = out }
        scratchUndo.record(label: "Erase", kind: .erase, strokesBefore: before, strokesAfter: scratchStrokes)
    }

    /// 新建一张草稿纸并立刻打开。返回新纸。
    @discardableResult
    func addScratchPad(page: Int, nx: Double, ny: Double) -> ScratchPad {
        if isBoard, let pad = openPad { return pad }   // 画板上没有「再建一张纸」这回事
        scratchCancel()
        let pad = ScratchPad(anchorPage: page, anchorX: nx, anchorY: ny)
        scratchPads.append(pad)
        openPadID = pad.id
        return pad
    }

    /// 删除一张草稿纸：连同纸上的笔迹一起摘掉（两个数组各自的对账会把库里也清干净）。
    func removeScratchPad(id: UUID) {
        guard !isBoard else { return }   // 删画板走侧栏（进回收站），不走这里
        if openPadID == id { scratchCancel(); openPadID = nil }
        scratchPads.removeAll { $0.id == id }
        scratchStrokes.removeAll { $0.padId == id }
    }
}
