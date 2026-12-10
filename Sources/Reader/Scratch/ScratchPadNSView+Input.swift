import AppKit
import Combine
import PDFKit
import UniCore
import UniStore

/// 草稿纸的输入：指针 / 光标、滚轮 / 捏合、拖动（平移 / 落墨 / 框选）、右键菜单（清理方案 T18 / RD C 从 ScratchPadNSView 拆出）。
extension ScratchPadNSView {
    // MARK: 指针 / 光标

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate,
                                                     .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    override func mouseMoved(with event: NSEvent) {
        cursor = convert(event.locationInWindow, from: nil)
        refreshEraserRing()
    }
    override func mouseExited(with event: NSEvent) {
        cursor = nil
        refreshEraserRing()
    }

    /// 光标反馈：十字 = 会落墨，箭头 = 框选，手型 = 拖动即平移。
    override func cursorUpdate(with event: NSEvent) { currentCursor().set() }
    private func currentCursor() -> NSCursor {
        switch app.pointerTool {
        case .ink: return .crosshair
        case .lasso: return .arrow
        default:
            if case .pan = drag { return .closedHand }
            return .openHand
        }
    }

    // MARK: 滚轮 / 捏合

    override func scrollWheel(with event: NSEvent) {
        stopFollow()
        var dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
        if !event.hasPreciseScrollingDeltas { dx *= 10; dy *= 10 }
        if event.modifierFlags.contains(.command) {
            guard dy != 0, event.momentumPhase == [] else { return }
            let factor = min(max(exp(-dy * 0.008), 0.5), 2)   // 手感旋钮同阅读区 ⌘滚轮
            let anchor = convert(event.locationInWindow, from: nil)
            vp = clamped(vp.zoomed(by: factor, anchorScreen: anchor))
            viewportChanged()
            return
        }
        // 分页「到底上拉加页」：手指在触控板上的这段手势才算（惯性甩出去的不算，免得一甩就多一页）；
        // 普通滚轮没有手势阶段，停手 0.6s 后重新计。
        if event.phase.contains(.began) || (event.phase == [] && event.momentumPhase == []
                                            && CACurrentMediaTime() - lastPullAt > 0.6) {
            notePull(0, ended: true)
        }
        guard dx != 0 || dy != 0 else {
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) { notePull(0, ended: true) }
            return
        }
        let wantY = vp.origin.y - dy / vp.zoom
        vp.origin = CGPoint(x: vp.origin.x - dx / vp.zoom, y: wantY)
        clampViewport()
        if paged, event.momentumPhase == [] {
            lastPullAt = CACurrentMediaTime()
            notePull((wantY - vp.origin.y) * vp.zoom, ended: false)
        }
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) { notePull(0, ended: true) }
        viewportChanged()
    }

    override func magnify(with event: NSEvent) {
        stopFollow()
        let anchor = convert(event.locationInWindow, from: nil)
        vp = clamped(vp.zoomed(by: 1 + event.magnification, anchorScreen: anchor))
        viewportChanged()
    }

    // MARK: 拖动（平移 / 落墨 / 框选）

    override func mouseDown(with event: NSEvent) {
        stopFollow()
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow, from: nil)
        dragStartView = p
        cursor = p
        // 画板上双击一张图 = 看大图（落墨工具下双击仍是写字）
        if event.clickCount == 2, app.pointerTool != .ink, let im = image(atView: p) {
            showLargeImage(im)
            return
        }
        switch app.pointerTool {
        case .ink:
            drag = .ink
            let c = vp.toCanvas(p)
            let start = InkPoint(Double(c.x), Double(c.y), 0.5)
            if isErasing {
                app.scratchErase([start], in: session)
            } else {
                guard let pen = app.pens.indices.contains(app.padPenIndex) ? app.pens[app.padPenIndex] : app.pens.first
                else { drag = nil; return }
                // 相对粗细模式：本机纸/画板知道自己当前的视口缩放，按它折算（见 `AppModel.relativeInkWidth`）。
                let w = app.relativeInkWidth ? pen.width / max(0.05, Double(vp.zoom)) : pen.width
                app.scratchInkBegin(in: session, pad: padID, color: pen.color, width: w, type: pen.type, points: [start])
            }
        case .lasso:
            drag = .lasso(lassoBeginMode(at: p))
        case .textSelect, .snip:
            // 框选截图在草稿纸上不适用（纸上没有 PDF 页可重渲），当平移处理
            drag = .pan(start: vp.origin, mouse: p)
            NSCursor.closedHand.set()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        cursor = p
        switch drag {
        case .pan(let start, let mouse):
            let wantY = start.y - (p.y - mouse.y) / vp.zoom
            vp.origin = CGPoint(x: start.x - (p.x - mouse.x) / vp.zoom, y: wantY)
            clampViewport()
            if paged {   // 拖着纸往上拉过了底：拉够一段就加一页（这次拖动只加一页）
                pullOver = 0
                notePull((wantY - vp.origin.y) * vp.zoom, ended: false)
            }
            viewportChanged()
        case .ink:
            let c = vp.toCanvas(p)
            let pt = InkPoint(Double(c.x), Double(c.y), 0.5)
            if isErasing {
                app.scratchErase([pt], in: session)
                refreshEraserRing()
            } else if event.modifierFlags.contains(.shift) {
                // ⇧ 尺子：整笔替换为「起点 → 45° 吸附终点」两点直线（画布等比 → aspect = 1）
                guard let live = session.scratchLive, let a = live.points.first else { return }
                let s = InkEdit.rulerSnap(start: SIMD2(a.dx, a.dy), current: SIMD2(pt.dx, pt.dy), aspect: 1)
                app.scratchInkLineTo(InkPoint(s.x, s.y, 0.5), in: session)
            } else {
                app.scratchInkAppend([pt], in: session)
            }
        case .lasso(let mode):
            lassoDragged(mode, to: p, shift: event.modifierFlags.contains(.shift))
        case nil:
            break
        }
    }

    override func mouseUp(with event: NSEvent) {
        let d = drag
        drag = nil
        switch d {
        case .ink:
            if !isErasing { app.scratchInkEnd(in: session) }   // 擦除每批即时生效，无需收尾
            session.scratchUndo.seal()                          // 抬笔 = 这一组擦除封口
        case .lasso(let mode):
            lassoEnded(mode)
        case .pan:
            notePull(0, ended: true)
        default:
            break
        }
        window?.invalidateCursorRects(for: self)
        currentCursor().set()
    }

    // MARK: 右键菜单（有选中集给四项；没有就只给「粘贴」）

    override func menu(for event: NSEvent) -> NSMenu? {
        cursor = convert(event.locationInWindow, from: nil)
        let m = NSMenu()
        let paste = ClosureMenuItem(L("Paste"), action: { [weak self] in self?.pasteInk() })
        if !InkClipboard.hasInk() && !(standalone && NSImage.canInit(with: .general)) { paste.action = nil }
        defer {
            if standalone {
                m.addItem(.separator())
                m.addItem(ClosureMenuItem(L("Insert Image…"), action: { [weak self] in self?.chooseImageFile() }))
                if let c = cursor, let im = image(atView: c) {
                    m.addItem(ClosureMenuItem(L("View Image"), action: { [weak self] in self?.showLargeImage(im) }))
                }
            }
            if paged, let c = cursor { addPageItems(to: m, at: c) }
        }
        if lassoSel != nil {
            m.addItem(ClosureMenuItem(L("Cut"), action: { [weak self] in self?.cutLassoSelection() }))
            m.addItem(ClosureMenuItem(L("Copy"), action: { [weak self] in self?.copyLassoSelection() }))
            m.addItem(paste)
            m.addItem(ClosureMenuItem(L("Delete"), action: { [weak self] in self?.deleteLassoSelection() }))
        } else {
            m.addItem(paste)
        }
        return m
    }
}
