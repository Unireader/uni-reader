import AppKit
import QuartzCore
import UniCore

/// 覆盖层的摆放：图钉 / 气泡（屏幕固定尺寸，跟着页面走）+ 框选 / 截图 / 平板笔尖等临时形状。
/// 滚动、缩放、实化变化、笔记数据变化、展开状态变化都会调 `layoutOverlay()`——只处理实化窗口里的页，
/// 每次滚动事件跑一遍也只是几十个 frame 赋值。
extension ReaderView {

    // MARK: 图钉落位（与 SwiftUI 版 `PageCellView.markerPos` / `imageMarkerPos` 同一套数，屏幕点）

    /// 文字批注图钉：选区批注落在末端右侧（不遮文字起点）；点批注（无行框）落在锚点处。钳在页内。
    /// 选区批注的图钉被手动拖过（`TextNote.pin`）→ 就在那儿。
    static func notePinCenter(_ n: TextNote, size: CGSize) -> CGPoint {
        if !n.rects.isEmpty, let p = n.pin {
            return CGPoint(x: min(max(p.x * size.width, 12), size.width - 12), y: min(max(p.y * size.height, 10), size.height - 10))
        }
        let x = n.rects.isEmpty ? n.anchor.minX * size.width : n.anchor.maxX * size.width + 9
        let y = n.rects.isEmpty ? n.anchor.minY * size.height : n.anchor.minY * size.height + 7
        return CGPoint(x: min(max(x, 12), size.width - 12), y: min(max(y, 10), size.height - 10))
    }

    /// 图片笔记图钉：PDF 节选（有框）落在框右上角外侧；导入（点锚）落在锚点处。
    static func imagePinCenter(_ n: ImageNote, size: CGSize) -> CGPoint {
        let boxed = n.anchor.width > 0 || n.anchor.height > 0
        let x = boxed ? n.anchor.maxX * size.width + 9 : n.anchor.minX * size.width
        let y = boxed ? n.anchor.minY * size.height + 7 : n.anchor.minY * size.height
        return CGPoint(x: min(max(x, 12), size.width - 12), y: min(max(y, 10), size.height - 10))
    }

    /// 本页两种气泡共用的尺寸口径（设置里的四个数，默认固定尺寸 12pt / 120…280）。
    func bubbleMetrics(pageWidth: CGFloat) -> NoteBubble.Metrics {
        let d = UserDefaults.standard
        let follows = d.bool(forKey: NoteBubble.followsZoomKey)
        let fs = (d.object(forKey: NoteBubble.fontSizeKey) as? Int).map { CGFloat($0) } ?? NoteBubble.fixedFont
        let minW = (d.object(forKey: NoteBubble.minWidthKey) as? Int).map { CGFloat($0) } ?? NoteBubble.fixedMinWidth
        let maxW = (d.object(forKey: NoteBubble.maxWidthKey) as? Int).map { CGFloat($0) } ?? NoteBubble.fixedMaxWidth
        return NoteBubble.metrics(pageWidth: pageWidth, followsZoom: follows, fontSize: fs, minWidth: minW, maxWidth: maxW)
    }

    /// 这条笔记此刻要不要画气泡（空正文没有可展开的东西）。
    func bubbleVisible(_ n: TextNote) -> Bool {
        guard !n.text.isEmpty else { return false }
        switch n.display {
        case .always: return true
        case .tap: return expandedNotes.contains(n.id)
        case .hover: return hoveredNote == n.id
        }
    }

    func imageBubbleVisible(_ n: ImageNote) -> Bool {
        switch n.display {
        case .always: return true
        case .tap: return expandedNotes.contains(n.id)
        case .hover: return hoveredNote == n.id
        }
    }

    /// 笔记卡片能不能拖动 / 改大小：文字工具 + 草稿纸没盖着。
    var cardsInteractive: Bool { app.pointerTool == .textSelect && session.openPadID == nil }

    // MARK: 摆放

    func layoutOverlay() {
        guard didSetup, !tornDown else { return }
        let range = realized
        let padOpen = session.openPadID != nil
        let interactive = cardsInteractive
        var wantPins = Set<String>()
        var wantNotes = Set<UUID>()
        var wantImages = Set<UUID>()
        let types = session.noteTypes
        // 缩放中（每帧都走这里）：已有的图钉 / 气泡只挪位置——图标、悬停文字、气泡正文都不随缩放变，
        // 逐帧重设一遍（正文转纯文字、量字宽、换图标）会把动画拖掉帧（2026-10-07 采样实测）。
        // 新露出来的页上的气泡等停下再建（`settleRender` 会再排一次），图钉照常建。
        let zooming = isZooming
        // 保留范围（同页图的 `keepRange`）：出了实化范围、还在这里面的页，已有的图钉 / 气泡留着（挪到屏幕外），
        // 不拆。为什么：从前一出实化范围就拆，放大停下拆掉、缩小停下又整个新建，气泡的 Markdown 正文
        // 新建一次要排好几遍版（2026-10-07 采样：反复缩放时掉帧的大头）。这里面没建过的不新建。
        let keep = min(range.lowerBound, keepRange.lowerBound)...max(range.upperBound, keepRange.upperBound)

        // 草稿纸盖着时页面上的图钉 / 气泡都不显示（纸归纸）
        if !padOpen {
            for n in session.textNotes where keep.contains(n.page) {
                let key = "n-\(n.id.uuidString)"
                let inRange = range.contains(n.page)
                if zooming || !inRange, let pin = overlay.pins[key] {
                    let pr = displayPageRect(n.page)
                    wantPins.insert(key)
                    let c = Self.notePinCenter(n, size: pr.size)
                    place(pin, center: c, in: pr)
                    if let b = overlay.noteBubbles[n.id], bubbleVisible(n) {
                        wantNotes.insert(n.id)
                        b.move(pageRect: pr, pin: c)
                    }
                    continue
                }
                guard inRange else { continue }   // 保留范围里没建过的不新建
                let pr = displayPageRect(n.page)
                wantPins.insert(key)
                let typed = n.typeId != nil
                let t = NoteType.resolve(n.typeId, in: types)
                let pin = pinView(key)
                pin.kind = .note(symbol: typed ? t.icon : "note.text", color: typed ? t.nsColor : ReaderMarkColors.noteMarker)
                place(pin, center: Self.notePinCenter(n, size: pr.size), in: pr)
                pin.setToolTip(source: [n.display == .hover ? "h" : "", n.text, n.quote]) {
                    n.display == .hover && !n.text.isEmpty ? nil : (n.text.isEmpty ? n.quote : NoteMarkdown.plain(n.text))
                }
                let id = n.id
                pin.onClick = { [weak self] in self?.notePinClicked(id) }
                pin.onHover = { [weak self] inside in self?.pinHover(id, inside) }
                pin.menuProvider = { [weak self] in self?.linkMenu(note: id) }
                // 都能拖：点批注拖的是锚点；选区批注拖的只是图钉（选区与铺色不动，位置记在 `TextNote.pin`）
                pin.clampDrag = { [weak self] t in self?.clampPinDrag(id, t) ?? t }
                pin.onDragEnd = { [weak self] t in self?.commitPinDrag(id, translation: t) }
                if bubbleVisible(n), !zooming {
                    wantNotes.insert(n.id)
                    let b = noteBubble(n.id)
                    let m = bubbleMetrics(pageWidth: pr.width)
                    b.onEdit = n.display == .hover ? nil : { [weak self] in self?.openNoteEditor(id) }
                    b.onCopyLink = { [weak self] in self?.copyLinkToPasteboard(note: id) }
                    b.referenceItem = { [weak self] in self?.referenceInAgentItem(note: id) }
                    b.onCommit = { [weak self] card, zone in self?.commitCard(id, card: card, zone: zone) }
                    b.onReset = { [weak self] in self?.commitCard(id, card: nil, zone: nil) }
                    b.update(text: n.text, documentId: n.id.uuidString, metrics: m, pageRect: pr,
                             pin: Self.notePinCenter(n, size: pr.size), card: n.card,
                             interactive: interactive && n.display != .hover, hasEdit: n.display != .hover)
                }
            }
            for n in session.imageNotes where keep.contains(n.page) {
                let key = "i-\(n.id.uuidString)"
                let inRange = range.contains(n.page)
                if zooming || !inRange, let pin = overlay.pins[key] {   // 同上：缩放中 / 出了实化范围的只挪位置
                    let pr = displayPageRect(n.page)
                    wantPins.insert(key)
                    let c = Self.imagePinCenter(n, size: pr.size)
                    place(pin, center: c, in: pr)
                    if let b = overlay.imageBubbles[n.id], imageBubbleVisible(n) {
                        wantImages.insert(n.id)
                        b.move(pageRect: pr, pin: c)
                    }
                    continue
                }
                guard inRange else { continue }
                let pr = displayPageRect(n.page)
                wantPins.insert(key)
                let pin = pinView(key)
                pin.kind = .image
                place(pin, center: Self.imagePinCenter(n, size: pr.size), in: pr)
                pin.setToolTip(source: [n.display == .hover ? "h" : "", n.caption, n.sourceLabel]) {
                    n.display == .hover ? nil : (n.caption.isEmpty ? n.sourceLabel : NoteMarkdown.plain(n.caption))
                }
                let id = n.id
                pin.onClick = { [weak self] in self?.imagePinClicked(id) }
                pin.onHover = { [weak self] inside in self?.pinHover(id, inside) }
                pin.menuProvider = nil
                pin.clampDrag = { [weak self] t in self?.clampPinDrag(id, t) ?? t }
                pin.onDragEnd = { [weak self] t in self?.commitPinDrag(id, translation: t) }
                if imageBubbleVisible(n), !zooming {
                    wantImages.insert(n.id)
                    let b = imageBubble(n.id)
                    let sticky = n.display != .hover
                    b.onEdit = sticky ? { [weak self] in self?.openImageEditor(id) } : nil
                    b.onView = sticky ? { [weak self] in self?.openImageViewer(id) } : nil
                    b.onDelete = sticky ? { [weak self] in self?.deleteImageNote(id) } : nil
                    b.onCommit = { [weak self] card, zone in self?.commitCard(id, card: card, zone: zone) }
                    b.onReset = { [weak self] in self?.commitCard(id, card: nil, zone: nil) }
                    b.update(note: n, info: workspace.imageInfo(sha256: n.image), metrics: bubbleMetrics(pageWidth: pr.width),
                             pageRect: pr, pin: Self.imagePinCenter(n, size: pr.size), interactive: interactive)
                }
            }
            for (i, p) in session.scratchPads.enumerated() where range.contains(p.anchorPage) {
                let pr = displayPageRect(p.anchorPage)
                let key = "s-\(p.id.uuidString)"
                wantPins.insert(key)
                let pin = pinView(key)
                pin.kind = .scratch
                let c = CGPoint(x: min(max(p.anchorX * pr.width, 12), pr.width - 12),
                                y: min(max(p.anchorY * pr.height, 10), pr.height - 10))
                place(pin, center: c, in: pr)
                let tip = p.displayName(index: i)
                if pin.toolTip != tip { pin.toolTip = tip }   // 滚动时每帧都走到这里：设 toolTip 会重建提示区，没变就别动
                let id = p.id, ny = p.anchorY, page = p.anchorPage
                pin.onClick = { [weak self] in self?.session.openPadID = id }
                pin.onHover = nil
                pin.clampDrag = nil
                pin.onDragEnd = nil
                pin.menuProvider = { [weak self] in
                    let m = NSMenu()
                    m.addItem(ClosureMenuItem(L("Copy Link")) { self?.copyLinkToPasteboard(page: page, frac: ny) })
                    return m
                }
            }
            for b in session.bookmarks where range.contains(b.page) {
                let pr = displayPageRect(b.page)
                let key = "b-\(b.id.uuidString)"
                wantPins.insert(key)
                let pin = pinView(key)
                pin.kind = .bookmark
                let s = ReaderPinView.ribbonSize
                let c = CGPoint(x: pr.width - s.width / 2, y: min(max(b.frac * pr.height, s.height), pr.height - s.height))
                place(pin, center: c, in: pr)
                if pin.toolTip != b.title { pin.toolTip = b.title }
                let id = b.id
                pin.onClick = { [weak self] in self?.showBookmarkPopover(id) }
                pin.onHover = nil
                pin.clampDrag = nil
                pin.onDragEnd = nil
                pin.menuProvider = { [weak self] in
                    let m = NSMenu()
                    m.addItem(ClosureMenuItem(L("Copy Link")) { self?.copyLinkToPasteboard(note: id) })
                    return m
                }
            }
            // 回顾点：页左缘一枚淡紫小圆钉（`TOC-REVIEW-PLAN.md §3`）；同一处几枚往下错开
            var reviewSlots: [String: Int] = [:]
            for m in session.reviewMarks where range.contains(m.page) {
                let pr = displayPageRect(m.page)
                let key = "r-\(m.id.uuidString)"
                wantPins.insert(key)
                let pin = pinView(key)
                pin.kind = .review
                let size = ReaderPinView.scratchSize
                let slotKey = "\(m.page)|\(Int((m.frac * 200).rounded()))"
                let slot = reviewSlots[slotKey, default: 0]
                reviewSlots[slotKey] = slot + 1
                let y = m.frac * pr.height + CGFloat(slot) * (size.height + 2)
                let c = CGPoint(x: size.width / 2 + 4, y: min(max(y, size.height / 2 + 2), pr.height - size.height / 2 - 2))
                place(pin, center: c, in: pr)
                let tip = m.remark.isEmpty ? "\(m.tag) · \(String(format: L("Period %d"), m.period))"
                    : "\(m.tag) · \(String(format: L("Period %d"), m.period))\n\(m.remark)"
                if pin.toolTip != tip { pin.toolTip = tip }
                let id = m.id
                pin.onClick = { [weak self] in self?.showReviewPopover(id) }
                pin.onHover = nil
                pin.clampDrag = nil
                pin.onDragEnd = nil
                pin.menuProvider = nil
            }
        }
        for (k, v) in overlay.pins where !wantPins.contains(k) {
            v.removeFromSuperview()
            overlay.pins.removeValue(forKey: k)
        }
        for (k, v) in overlay.noteBubbles where !wantNotes.contains(k) {
            v.removeFromSuperview()
            overlay.noteBubbles.removeValue(forKey: k)
        }
        for (k, v) in overlay.imageBubbles where !wantImages.contains(k) {
            v.removeFromSuperview()
            overlay.imageBubbles.removeValue(forKey: k)
        }
        layoutTransientOverlay()
    }

    private func pinView(_ key: String) -> ReaderPinView {
        if let v = overlay.pins[key] { return v }
        let v = ReaderPinView(frame: .zero)
        overlay.pinLayerView.addSubview(v)
        overlay.pins[key] = v
        return v
    }

    private func noteBubble(_ id: UUID) -> NoteBubbleNSView {
        if let v = overlay.noteBubbles[id] { return v }
        let v = NoteBubbleNSView(frame: .zero)
        v.wiki = workspace.wiki
        // 收件人是气泡所在的那扇窗口（`ReaderWindowController` 只收自己窗口的）
        v.onOpenNote = { [weak self] id in
            NotificationCenter.default.post(name: .openMarkdownNote, object: self?.window, userInfo: ["id": id])
        }
        overlay.bubbleLayerView.addSubview(v)
        overlay.noteBubbles[id] = v
        return v
    }

    private func imageBubble(_ id: UUID) -> ImageBubbleNSView {
        if let v = overlay.imageBubbles[id] { return v }
        let v = ImageBubbleNSView(frame: .zero)
        v.wiki = workspace.wiki
        overlay.bubbleLayerView.addSubview(v)
        overlay.imageBubbles[id] = v
        return v
    }

    private func place(_ pin: ReaderPinView, center c: CGPoint, in pr: CGRect) {
        let s = ReaderPinView.size(for: pin.kind)
        let f = NSRect(x: pr.minX + c.x - s.width / 2, y: pr.minY + c.y - s.height / 2, width: s.width, height: s.height)
        if pin.frame != f { pin.frame = f }
    }

    // MARK: 临时形状（框选 / 截图 / 平板笔尖 / 长按环 / 选笔盘）

    func layoutTransientOverlay() {
        updateLassoOverlay()
        updateBoxSelectOverlay()
        updateSnipOverlay()
        updateTabletOverlay()
    }

    func updateBoxSelectOverlay() {
        guard let d = boxSelectDrag else { ReaderOverlayView.set(overlay.boxSelect, nil); return }
        let a = displayPoint(ofDoc: d.start), b = displayPoint(ofDoc: d.current)
        let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
        ReaderOverlayView.set(overlay.boxSelect, CGPath(rect: r, transform: nil))
    }

    /// 平板笔尖光标 / 长按进度环 / 环形选笔盘（页锚定、屏幕固定尺寸）。
    func updateTabletOverlay() {
        if let h = session.hover, realized.contains(h.page), session.openPadID == nil {
            let c = displayPoint(ofDoc: docPoint(page: h.page, nx: h.nx, ny: h.ny))
            let d = app.padMode == "erase" && app.eraserRing ? app.eraserRadius * 2 * pageW : 10
            ReaderOverlayView.set(overlay.tabletHover, CGPath(ellipseIn: CGRect(x: c.x - d / 2, y: c.y - d / 2, width: d, height: d), transform: nil))
        } else {
            ReaderOverlayView.set(overlay.tabletHover, nil)
        }
        if let r = session.pressRing, realized.contains(r.page) {
            let c = displayPoint(ofDoc: docPoint(page: r.page, nx: r.nx, ny: r.ny))
            let p = min(1, max(0, (Date().timeIntervalSince(r.start) - 0.3) / 0.7))
            let circle = CGMutablePath()
            circle.addArc(center: c, radius: 15, startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: false)
            ReaderOverlayView.set(overlay.pressTrack, p > 0.001 ? circle : nil)
            ReaderOverlayView.set(overlay.pressFill, p > 0.001 ? circle : nil)
            overlay.pressFill.strokeEnd = CGFloat(p)
            if p < 1 { startFrameLink() }
        } else {
            ReaderOverlayView.set(overlay.pressTrack, nil)
            ReaderOverlayView.set(overlay.pressFill, nil)
        }
        if let r = session.radial, realized.contains(r.page) {
            overlay.radial.show(r, items: app.radialItems, pens: app.pens,
                                center: displayPoint(ofDoc: docPoint(page: r.page, nx: r.cx, ny: r.cy)))
        } else {
            overlay.radial.isHidden = true
        }
    }

    /// 长按进度环在动（逐帧推进填充）。
    var pressRingAnimating: Bool {
        guard let r = session.pressRing else { return false }
        return Date().timeIntervalSince(r.start) < 1.0
    }

    // MARK: 本机橡皮圈（ink 工具 + 擦除模式，跟光标）

    func updateEraserRing() {
        guard app.pointerTool == .ink, app.padMode == "erase", app.eraserRing, let p = cursorDoc,
              session.openPadID == nil else {
            ReaderOverlayView.set(overlay.eraserRing, nil)
            return
        }
        let c = displayPoint(ofDoc: p)
        let d = app.eraserRadius * 2 * pageW
        ReaderOverlayView.set(overlay.eraserRing, CGPath(ellipseIn: CGRect(x: c.x - d / 2, y: c.y - d / 2, width: d, height: d), transform: nil))
    }

    // MARK: 提示条

    func showToast(_ kind: ReaderToastView.Kind, _ text: String) {
        overlay.toast.show(kind, text, in: overlay, trailingInset: panelInset)
    }
}
