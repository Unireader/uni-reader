import UIKit
import UniCore

/// 选区两端的手柄：拖动调整范围，带系统放大镜；拖到屏幕上下边时页面跟着滚。
/// 选字本身在共用的 `ReaderView+TextSelect`（`flowSelect`），手柄由系统画（`SelectionHandlesView`）。
extension ReaderView {
    /// 正在拖的手柄：不动的那一头、手指离文字行中线差多少、手指眼下在哪（屏幕点）。
    struct HandleDrag {
        var anchor: (page: Int, nx: CGFloat, ny: CGFloat)
        var offset: CGSize
        var finger: CGPoint
        var loupe: UITextLoupeSession?
    }

    /// 选区第一行与最后一行（页内归一化）。
    var selectionEnds: (first: (page: Int, rect: CGRect), last: (page: Int, rect: CGRect))? {
        guard let s = selection, let p0 = s.rects.keys.min(), let p1 = s.rects.keys.max(),
              let r0 = s.rects[p0]?.first, let r1 = s.rects[p1]?.last else { return nil }
        return ((p0, r0), (p1, r1))
    }

    /// 选区各行在屏幕上的框。
    var selectionLines: [CGRect] {
        guard let s = selection else { return [] }
        return s.rects.keys.sorted().flatMap { p in (s.rects[p] ?? []).map { displayRect(page: p, norm: $0) } }
    }

    /// 长按还没松手时不出手柄（系统选字也是这样）。
    func updateSelectionHandles() {
        guard didSetup else { return }
        overlay.selectionHandles.lines = selectedWord == nil ? selectionLines : []
    }

    func handleDragged(_ state: UIGestureRecognizer.State, start: Bool, at p: CGPoint) {
        switch state {
        case .began:
            guard let ends = selectionEnds else { return }
            let fixed = start ? ends.last : ends.first, moving = start ? ends.first : ends.last
            let inset = min(fixed.rect.width * 0.1, 0.002)   // 往字里收一点，免得落到隔壁的空格上
            let m = displayRect(page: moving.page, norm: moving.rect)
            handleDrag = HandleDrag(anchor: (fixed.page, start ? fixed.rect.maxX - inset : fixed.rect.minX + inset, fixed.rect.midY),
                                    offset: CGSize(width: (start ? m.minX : m.maxX) - p.x, height: m.midY - p.y), finger: p)
            editMenu?.dismissMenu()
            handleDrag?.loupe = UITextLoupeSession.begin(at: CGPoint(x: start ? m.minX : m.maxX, y: m.midY), fromSelectionWidgetView: nil, in: overlay)
        case .changed:
            handleDrag?.finger = p
            extendToHandle()
            startFrameLink()   // 停在边上不动也要接着滚
        case .ended, .cancelled, .failed:
            guard let d = handleDrag else { return }
            d.loupe?.invalidate()
            handleDrag = nil
            if state == .ended, selection != nil { present(menu: .selection, at: p) }
        default: break
        }
    }

    /// 选到手指那里。拖得和不动的那头重合、选不出字时保持原来的选区。
    private func extendToHandle() {
        guard let d = handleDrag else { return }
        let q = CGPoint(x: d.finger.x + d.offset.width, y: d.finger.y + d.offset.height), old = selection
        flowSelect(anchor: d.anchor, focusDoc: docPoint(ofDisplay: q))
        if selection == nil { selection = old }
        let h = max(12, selectionLines.last?.height ?? 16)
        d.loupe?.move(to: q, withCaretRect: CGRect(x: q.x - 1, y: q.y - h / 2, width: 2, height: h), trackingCaret: false)
    }

    /// 手指停在上下边附近：每帧滚一点，选区跟着长。
    func autoScrollForHandle() {
        guard let d = handleDrag else { return }
        let inset = scrollView.adjustedContentInset
        let top = inset.top + 30, bottom = bounds.height - inset.bottom - 30
        let over = d.finger.y < top ? d.finger.y - top : d.finger.y > bottom ? d.finger.y - bottom : 0
        guard over != 0 else { return }
        let maxY = max(-inset.top, scrollView.contentSize.height + inset.bottom - scrollView.bounds.height)
        let y = min(max(scrollView.contentOffset.y + max(-12, min(12, over / 4)), -inset.top), maxY)
        guard y != scrollView.contentOffset.y else { return }
        scrollView.contentOffset.y = y
        extendToHandle()
    }
}
